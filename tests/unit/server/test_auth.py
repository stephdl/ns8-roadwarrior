#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

"""ovpn-auth: password, authenticator code and session token."""

import base64
import re
import sys
import time

import pytest

# Secret of the RFC 6238 test vectors
SECRET = base64.b32encode(b"12345678901234567890").decode()
NOW = 1111111111
CODE = "050471"


@pytest.fixture
def auth(server, monkeypatch):
    server.write("/run/ovpn/auth.json", {"totp_required": False})
    module = server.load("ovpn-auth")
    monkeypatch.setattr(time, "time", lambda: NOW)
    monkeypatch.setattr(module, "ldap_ok", lambda conf, user, password: password == "good")
    return module


@pytest.fixture
def enrolled(server):
    server.write("/run/ovpn-secrets/totp.json", {"alice": {"secret": SECRET, "confirmed": True}})


def challenge_id(challenge):
    return challenge.split(":")[2]


def reason(server):
    assert len(server.history()) == 1
    return server.history()[0][2]


def test_password(auth, server):
    assert auth.run_check("Alice", "good", "alice") == (True, None)
    assert server.read("/etc/openvpn/last-full-auth.json") == {"alice": NOW}


@pytest.mark.parametrize("password", ["bad", ""])
def test_wrong_password(auth, server, password):
    assert auth.run_check("alice", password, "alice") == (False, None)
    assert reason(server) == "wrong_password"


def test_certificate_of_another_user(auth, server):
    assert auth.run_check("alice", "good", "bob") == (False, None)
    assert reason(server) == "certificate_mismatch"


@pytest.mark.parametrize("prefix", ["untrusted", "trusted"])
@pytest.mark.parametrize("user, password", [("alice", "bad"), ("alice", "CRV1::{id}::000000"), ("bob", "good")])
def test_guess_is_logged_for_crowdsec(auth, enrolled, monkeypatch, capsys, prefix, user, password):
    monkeypatch.setenv(f"{prefix}_ip", "203.0.113.7")
    monkeypatch.setenv(f"{prefix}_port", "54638")
    password = password.format(id=challenge_id(auth.new_challenge("alice")))
    assert auth.run_check(user, password, "alice") == (False, None)
    line = capsys.readouterr().err
    assert re.match(r"\d{4}-\d\d-\d\d \d\d:\d\d:\d\d 203\.0\.113\.7:54638 TLS Auth Error: ovpn-auth: user ", line)


def test_closed_account_is_not_a_guess(auth, server, monkeypatch, capsys):
    monkeypatch.setenv("untrusted_ip", "203.0.113.7")
    server.write("/run/ovpn/disabled.json", ["alice"])
    assert auth.run_check("alice", "good", "alice") == (False, None)
    assert capsys.readouterr().err == "ovpn-auth: user 'alice': account disabled\n"


@pytest.mark.parametrize("name, content, expected", [
    ("disabled", ["alice"], "account_disabled"),
    ("expiry", {"alice": NOW}, "account_expired"),
    ("expiry", "{broken", "error"),
])
def test_closed_account_never_reaches_the_user_domain(auth, server, monkeypatch, name, content, expected):
    monkeypatch.setattr(auth, "ldap_ok", lambda *args: pytest.fail("LDAP bind"))
    server.write(f"/run/ovpn/{name}.json", content)
    assert auth.run_check("alice", "good", "alice") == (False, None)
    assert reason(server) == expected


def test_authenticator_required_but_not_enrolled(auth, server):
    server.write("/run/ovpn/auth.json", {"totp_required": True})
    assert auth.run_check("alice", "good", "alice") == (False, None)
    assert reason(server) == "totp_not_enrolled"


def test_code_after_the_password(auth, server, enrolled):
    accepted, challenge = auth.run_check("alice", "good", "alice")
    assert not accepted and challenge.startswith("CRV1:R,E:")
    # The password alone is not a full login
    assert not server.path("/etc/openvpn/last-full-auth.json").exists()
    assert auth.run_check("alice", f"CRV1::{challenge_id(challenge)}::{CODE}", "alice") == (True, None)


def test_code_works_once(auth, server, enrolled):
    for expected in (True, False):
        _, challenge = auth.run_check("alice", "good", "alice")
        accepted, _ = auth.run_check("alice", f"CRV1::{challenge_id(challenge)}::{CODE}", "alice")
        assert accepted is expected
    assert reason(server) == "code_reused"


def test_wrong_code_spends_the_challenge(auth, server, enrolled):
    _, challenge = auth.run_check("alice", "good", "alice")
    state = challenge_id(challenge)
    assert auth.run_check("alice", f"CRV1::{state}::000000", "alice")[0] is False
    assert auth.run_check("alice", f"CRV1::{state}::{CODE}", "alice")[0] is False
    assert [event[2] for event in server.history()] == ["wrong_code", "challenge_expired"]


def test_challenge_of_another_user_stays(auth, server, enrolled):
    _, challenge = auth.run_check("alice", "good", "alice")
    answer = f"CRV1::{challenge_id(challenge)}::{CODE}"
    assert auth.run_check("bob", answer, "bob")[0] is False
    assert auth.run_check("alice", answer, "alice")[0] is True


def test_old_challenge(auth, enrolled, monkeypatch):
    _, challenge = auth.run_check("alice", "good", "alice")
    monkeypatch.setattr(time, "time", lambda: NOW + auth.CHALLENGE_TTL)
    assert auth.run_check("alice", f"CRV1::{challenge_id(challenge)}::{CODE}", "alice")[0] is False


@pytest.mark.parametrize("shift, ok", [(-60, False), (-30, True), (0, True), (30, True), (60, False)])
def test_code_window(auth, monkeypatch, shift, ok):
    monkeypatch.setattr(time, "time", lambda: NOW + shift)
    assert (auth.totp_counter(SECRET, CODE) is not None) is ok


@pytest.mark.parametrize("code", ["", "05047", "0504711", "abcdef"])
def test_malformed_code(auth, code):
    assert auth.totp_counter(SECRET, code) is None


@pytest.mark.parametrize("cutoff, last, cut", [(None, 100, False), (99, 100, False), (100, 100, True), (100, None, True)])
def test_token_cut_by_a_disconnect(auth, server, cutoff, last, cut):
    if cutoff is not None:
        server.write("/etc/openvpn/token-cutoff.json", {"alice": cutoff})
    if last is not None:
        server.write("/etc/openvpn/last-full-auth.json", {"alice": last})
    assert auth.token_cut("Alice") is cut


@pytest.mark.parametrize("state, end, code", [
    ("Authenticated", NOW + 1, 0), ("Authenticated", NOW, 1), ("Expired", NOW + 1, 1), ("Invalid", NOW + 1, 1),
])
def test_session_token(auth, server, monkeypatch, state, end, code):
    server.write("/run/ovpn/expiry.json", {"alice": end})
    monkeypatch.setenv("common_name", "alice")
    monkeypatch.setenv("session_state", state)
    with pytest.raises(SystemExit) as exc:
        auth.main()
    assert exc.value.code == code


def test_login_without_deferred_auth(auth, server, monkeypatch, tmp_path):
    credentials = tmp_path / "credentials"
    credentials.write_text("alice\ngood\n")
    monkeypatch.setenv("common_name", "alice")
    monkeypatch.setattr(sys, "argv", ["ovpn-auth", str(credentials)])
    with pytest.raises(SystemExit) as exc:
        auth.main()
    assert exc.value.code == 0
