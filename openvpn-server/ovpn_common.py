#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

# Helpers shared by the OpenVPN hooks of the server image

import json

DISABLED = "/run/ovpn/disabled.json"
EXPIRY = "/run/ovpn/expiry.json"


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
