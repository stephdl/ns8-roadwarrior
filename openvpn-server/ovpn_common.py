#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

# Helpers shared by the OpenVPN hooks of the server image

import json
import re
import subprocess

DISABLED = "/run/ovpn/disabled.json"
EXPIRY = "/run/ovpn/expiry.json"
# Rights of every account, written by the module: {"alice": {"allow_internet": true, "allow_lan": false}}
RIGHTS = "/run/ovpn/rights.json"
# OpenVPN runs the hooks with no PATH
NFT = "/usr/sbin/nft"
TABLE = "inet roadwarrior"
# Each right and the nft set of the addresses that hold it, read by the exit rules of ovpn-firewall
RIGHT_SETS = {"allow_internet": "internet_users", "allow_lan": "lan_users"}
NO_RIGHTS = {right: False for right in RIGHT_SETS}


class ExpiryError(Exception):
    pass


def is_disabled(name):
    """True if the module lists the account as disabled. Names compare without case, like logins."""
    try:
        with open(DISABLED) as f:
            return name.lower() in {n.lower() for n in json.load(f)}
    except (FileNotFoundError, ValueError):
        return False


def end_time(name):
    """First second of refusal of the account, or None without a date. Names compare without case.

    Raise ExpiryError when the end of this account cannot be known: the hooks then refuse the login.
    """
    try:
        with open(EXPIRY) as f:
            ends = {key.lower(): value for key, value in json.load(f).items()}
    except FileNotFoundError:
        # The module writes the file at each start: missing means no account has a date yet
        return None
    except (OSError, ValueError, AttributeError) as exc:
        # An expired account must not get in with no limit because of a disk or permission fault
        raise ExpiryError(f"cannot read {EXPIRY}: {exc}") from exc
    end = ends.get(name.lower())
    if end is None:
        return None
    if type(end) is not int:
        raise ExpiryError(f"bad end date {end!r} for {name!r} in {EXPIRY}")
    return end


def rights(name, log):
    """Rights of an account, {"allow_internet": bool, "allow_lan": bool}. Names compare without case.

    Only a clear true gives a right: a fault of the file gives none, and log tells why.
    """
    try:
        with open(RIGHTS) as f:
            saved = {key.lower(): value for key, value in json.load(f).items()}
    except (OSError, ValueError, AttributeError) as exc:
        log(f"cannot read {RIGHTS}, {name!r} reaches the nodes only: {exc}")
        return dict(NO_RIGHTS)
    entry = saved.get(name.lower())
    if not isinstance(entry, dict):
        log(f"{name!r} has no rights in {RIGHTS}, it reaches the nodes only")
        return dict(NO_RIGHTS)
    result = {}
    for right in RIGHT_SETS:
        result[right] = entry.get(right) is True
        # Not "in (True, False)": 1 equals True there
        if not isinstance(entry.get(right), bool):
            log(f"bad {right} {entry.get(right)!r} for {name!r} in {RIGHTS}, the right is not given")
    return result


def nft(script=None, *args):
    """Run nft with a script on stdin, or with args. Return the completed process, never raise."""
    cmd = [NFT, "-f", "-"] if script is not None else [NFT, *args]
    try:
        return subprocess.run(cmd, input=script, capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.SubprocessError) as exc:
        return subprocess.CompletedProcess(cmd, 1, "", str(exc))


def set_rights(address, granted):
    """Put an address in the sets of its rights and out of the others, in one transaction.

    Return None, or the error of nft: then nothing changed.
    """
    lines = []
    for right, name in RIGHT_SETS.items():
        # A delete alone fails when the address is absent: add it first
        lines.append(f"add element {TABLE} {name} {{ {address} }}")
        lines.append(f"delete element {TABLE} {name} {{ {address} }}")
    for right, name in RIGHT_SETS.items():
        if granted.get(right) is True:
            lines.append(f"add element {TABLE} {name} {{ {address} }}")
    proc = nft("\n".join(lines) + "\n")
    if proc.returncode != 0:
        return (proc.stderr or proc.stdout).strip() or f"nft exit code {proc.returncode}"
    return None


def leave_sets(address, names):
    """Take an address out of the named sets, in one transaction. Return None, or the error of nft."""
    lines = []
    for name in names:
        # A delete alone fails when the address is absent: add it first
        lines.append(f"add element {TABLE} {name} {{ {address} }}")
        lines.append(f"delete element {TABLE} {name} {{ {address} }}")
    proc = nft("\n".join(lines) + "\n")
    if proc.returncode != 0:
        return (proc.stderr or proc.stdout).strip() or f"nft exit code {proc.returncode}"
    return None


def set_members():
    """{"internet_users": {address, ...}, "lan_users": {...}} as loaded now. Raise OSError if a set cannot be read."""
    members = {}
    for name in RIGHT_SETS.values():
        proc = nft(None, "list", "set", *TABLE.split(), name)
        if proc.returncode != 0:
            raise OSError(f"cannot read the set {name}: {(proc.stderr or proc.stdout).strip()}")
        match = re.search(r"elements\s*=\s*\{([^}]*)\}", proc.stdout)
        members[name] = set(re.findall(r"[0-9]+(?:\.[0-9]+){3}", match.group(1))) if match else set()
    return members
