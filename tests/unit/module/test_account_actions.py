#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

"""Actions on the accounts: validation errors, saved files and closed sessions."""

import json
import subprocess

import pytest

ALICE = {"alice": {"created": "2026-01-01T00:00:00+00:00"}}
PAST, SOON, LATER = "2020-01-01T00:00:00Z", "2100-01-01T00:00:00Z", "2101-01-01T00:00:00Z"


@pytest.fixture
def server(om, monkeypatch):
    """Fake systemctl and podman. calls holds the commands run in the server, exits the failing ones."""
    state = {"calls": [], "active": True, "exits": {}, "stderr": ""}

    def run(cmd, **kwargs):
        if cmd[0] == "systemctl":
            return subprocess.CompletedProcess(cmd, 0 if state["active"] else 3)
        args = [arg for arg in cmd[2:] if arg not in ("-i", om.CONTAINER)]
        state["calls"].append(args)
        return subprocess.CompletedProcess(cmd, state["exits"].get(args[0], 0), "", state["stderr"])

    monkeypatch.setattr(om.subprocess, "run", run)
    om.save_json(om.ACCOUNTS, ALICE)
    return state


def load(path):
    with open(path) as f:
        return json.load(f)


def error(result):
    assert result.code == 2 and result.statuses == ["validation-failed"]
    return result.output[0]["error"]


@pytest.mark.parametrize("action, name, request_data", [
    ("remove-account", "20remove", {}),
    ("disable-account", "20disable", {}),
    ("enable-account", "20enable", {}),
    ("renew-account", "20renew", {}),
    ("reset-totp", "20reset", {}),
    ("confirm-totp", "20confirm", {"code": "123456"}),
    ("set-account-expiry", "20set", {"expires_at": ""}),
    ("set-account-rights", "20set", {"allow_internet": True, "allow_lan": True}),
])
def test_unknown_account(step, server, action, name, request_data):
    assert error(step(action, name, {"name": "bob", **request_data})) == "account_not_found"
    assert server["calls"] == []


@pytest.mark.parametrize("request_data, expected", [
    ({"name": "Alice"}, "account_exists"),
    ({"name": "server"}, "name_reserved"),
    ({"name": "bob", "expires_at": "tomorrow"}, "invalid_expires_at"),
    ({"name": "bob", "expires_at": PAST}, "expires_at_past"),
])
def test_add_refused_before_any_certificate(step, server, request_data, expected):
    assert error(step("add-account", "20add", request_data)) == expected
    assert server["calls"] == []


@pytest.mark.parametrize("action, name", [("add-account", "20add"), ("remove-account", "20remove"),
                                          ("renew-account", "20renew"), ("kill-session", "20kill")])
def test_server_needed(step, server, monkeypatch, action, name):
    server["active"] = False
    assert error(step(action, name, {"name": "alice"})) == "server_not_running"
    monkeypatch.setenv("OVPN_MODE", "spoke")
    result = step(action, name, {"name": "alice"})
    assert result.code == 2 and result.output[0]["error"] == "spoke_has_no_accounts"


def test_disable_then_enable(step, server, om):
    assert step("disable-account", "20disable", {"name": "alice"}).code == 0
    assert load(om.DISABLED) == ["alice"]
    assert server["calls"] == [["ovpn-mgmt", "kill", "alice"]]
    assert step("enable-account", "20enable", {"name": "alice"}).code == 0
    assert load(om.DISABLED) == []


def test_disabled_even_if_the_session_stays(step, server, om):
    server["exits"]["ovpn-mgmt"] = 1
    assert step("disable-account", "20disable", {"name": "alice"}).code == 1
    assert load(om.DISABLED) == ["alice"]


def test_disabled_account_is_not_renewed(step, server, om):
    om.save_json(om.ACCOUNTS, {"alice": {"disabled": True}})
    assert error(step("renew-account", "20renew", {"name": "alice"})) == "account_disabled"


def test_kill_without_session(step, server):
    server["exits"]["ovpn-mgmt"] = 1
    server["stderr"] = "ERROR: common name 'alice' not found"
    assert error(step("kill-session", "20kill", {"name": "alice"})) == "no_session"


def expiry(step, value):
    return step("set-account-expiry", "20set", {"name": "alice", "expires_at": value})


@pytest.mark.parametrize("value, expected", [("tomorrow", "invalid_expires_at"), (PAST, "expires_at_past")])
def test_bad_expiry(step, server, value, expected):
    assert error(expiry(step, value)) == expected


def test_only_a_sooner_end_closes_the_session(step, server, om):
    kill = ["ovpn-mgmt", "kill", "alice"]
    for value, kills in ((LATER, 1), (SOON, 2), (LATER, 2), ("", 2)):
        assert expiry(step, value).code == 0
        assert server["calls"].count(kill) == kills
        assert load(om.ACCOUNTS)["alice"].get("expires_at", "") == value


def test_same_date_retries_a_failed_kill(step, server):
    server["exits"]["ovpn-mgmt"] = 1
    assert expiry(step, SOON).code == 1
    server["exits"].clear()
    assert expiry(step, SOON).code == 0
    assert len(server["calls"]) == 2
    # Nothing is pending any more
    assert expiry(step, SOON).code == 0
    assert len(server["calls"]) == 2


def test_same_rights_retry_a_failed_kill(step, server, om):
    request = {"name": "alice", "allow_internet": True, "allow_lan": False}
    server["exits"]["ovpn-mgmt"] = 1
    assert step("set-account-rights", "20set", request).code == 1
    assert load(om.RIGHTS)["alice"] == {"allow_internet": True, "allow_lan": False}
    server["exits"].clear()
    for _ in range(2):
        assert step("set-account-rights", "20set", request).code == 0
    enforce = ["ovpn-mgmt", "enforce", "alice"]
    assert server["calls"] == [enforce, enforce + ["--retry"], enforce]


def test_authenticator_enrollment(step, server, om, monkeypatch):
    enroll = {"name": "alice"}
    assert error(step("enroll-totp", "20enroll", enroll)) == "totp_needs_password"
    monkeypatch.setenv("OVPN_AUTH_MODE", "certificate_password")
    secret = step("enroll-totp", "20enroll", enroll).output["secret"]
    assert load(om.TOTP_FILE) == {"alice": {"pending": secret}}

    confirm = {"name": "alice", "code": "123456"}
    server["exits"]["ovpn-auth"] = 1
    result = step("confirm-totp", "20confirm", confirm)
    assert result.output[0]["error"] == "wrong_code"
    assert "confirmed" not in load(om.TOTP_FILE)["alice"]
    server["exits"].clear()
    assert step("confirm-totp", "20confirm", confirm).code == 0
    entry = load(om.TOTP_FILE)["alice"]
    assert entry["secret"] == secret and entry["confirmed"] is True and "pending" not in entry
    assert step("confirm-totp", "20confirm", confirm).output[0]["error"] == "no_pending_enrollment"

    # A new enrollment keeps the confirmed secret until its own code
    step("enroll-totp", "20enroll", enroll)
    assert load(om.TOTP_FILE)["alice"]["secret"] == secret
    assert step("reset-totp", "20reset", enroll).code == 0
    assert load(om.TOTP_FILE) == {}
