#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

"""ovpn-mgmt: a disconnect and a removed right must close the open sessions."""

import pytest

HEADER = "HEADER\tCLIENT_LIST\tCommon Name\tReal Address\tVirtual Address\tClient ID\n"


@pytest.fixture
def mgmt(server, monkeypatch):
    """The script on a fake management socket. sessions holds (name, VPN address, client id)."""
    module = server.load("ovpn-mgmt")
    module.sessions = [("alice", "10.8.0.6", "3"), ("bob", "10.8.0.7", "4")]
    module.sent = []
    module.kill_answer = "SUCCESS: client-kill command succeeded\n"

    def command(cmd, end, path=None):
        if cmd == "status 3":
            return HEADER + "".join(f"CLIENT_LIST\t{n}\t203.0.113.7:1\t{a}\t{c}\n" for n, a, c in module.sessions) + "END\n"
        module.sent.append(cmd)
        return module.kill_answer

    monkeypatch.setattr(module, "command", command)
    server.write("/run/ovpn/rights.json", {"alice": {"allow_internet": True, "allow_lan": False}})
    server.nft_sets = {"internet_users": ["10.8.0.6"], "lan_users": []}
    return module


def exit_code(call, *args, **kwargs):
    try:
        call(*args, **kwargs)
    except SystemExit as exc:
        return exc.code
    return 0


def test_kill_only_this_account_and_its_token(mgmt, server):
    assert exit_code(mgmt.kill, "Alice") == 0
    assert mgmt.sent == ["client-kill 3 HALT"]
    assert list(server.read("/etc/openvpn/token-cutoff.json")) == ["alice"]


def test_kill_without_session_still_cuts_the_token(mgmt, server, capsys):
    assert exit_code(mgmt.kill, "carol") == 1
    # The module reads this message to tell "no session" from a failure
    assert "common name 'carol' not found" in capsys.readouterr().err
    assert "carol" in server.read("/etc/openvpn/token-cutoff.json")


def test_failed_kill(mgmt):
    mgmt.kill_answer = "ERROR: client-kill command failed\n"
    assert exit_code(mgmt.kill, "alice") == 1


def test_enforce_leaves_a_session_with_its_rights(mgmt):
    assert exit_code(mgmt.enforce, "alice") == 0
    assert mgmt.sent == []


def test_enforce_closes_a_removed_right(mgmt, server):
    server.nft_sets["lan_users"] = ["10.8.0.6"]
    assert exit_code(mgmt.enforce, "alice") == 0
    assert "delete element inet roadwarrior lan_users { 10.8.0.6 }" in server.calls[-1][-1]
    assert "internet_users" not in server.calls[-1][-1]
    assert mgmt.sent == ["client-kill 3 HALT"]


def test_enforce_retry_kills_again(mgmt):
    assert exit_code(mgmt.enforce, "alice", retry=True) == 0
    assert mgmt.sent == ["client-kill 3 HALT"]


def test_enforce_with_unknown_sets_disconnects(mgmt, server):
    server.nft_sets = None
    exit_code(mgmt.enforce, "alice")
    assert mgmt.sent == ["client-kill 3 HALT"]


def test_enforce_reports_a_failed_kill(mgmt, server):
    server.nft_sets["lan_users"] = ["10.8.0.6"]
    mgmt.kill_answer = "ERROR: client-kill command failed\n"
    assert exit_code(mgmt.enforce, "alice") == 1


def test_enforce_on_a_stopped_server(mgmt, monkeypatch):
    def stopped(*args):
        raise ConnectionRefusedError
    monkeypatch.setattr(mgmt, "command", stopped)
    assert exit_code(mgmt.enforce, "alice") == 0
