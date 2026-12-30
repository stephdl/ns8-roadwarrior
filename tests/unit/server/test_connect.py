#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

"""ovpn-connect: who may open a session, and what it reaches."""

import sys
import time

import pytest

PUSH = {"dns_server": "10.8.0.1", "routes": ["10.9.0.0/255.255.255.0"], "domains": ["example.org"],
        "full_tunnel": False, "lan_routes": ["192.168.1.0/24"], "hub_addresses": ["192.168.1.10"]}
ALL = {"allow_internet": True, "allow_lan": True}


@pytest.fixture
def connect(server, monkeypatch, tmp_path):
    """Run the hook for alice. Return its exit code and the options given to OpenVPN."""
    server.write("/run/ovpn/push.json", PUSH)
    server.write("/run/ovpn/rights.json", {"alice": ALL})
    hook = server.load("ovpn-connect")

    def run(name="alice", address="10.8.0.6", trusted_ip="203.0.113.7", platform="linux", options=True):
        for key, value in {"common_name": name, "ifconfig_pool_remote_ip": address,
                           "trusted_ip": trusted_ip, "IV_PLAT": platform}.items():
            monkeypatch.setenv(key, value)
        out = tmp_path / "options"
        out.write_text("")
        monkeypatch.setattr(sys, "argv", ["ovpn-connect", str(out)] if options else ["ovpn-connect"])
        code = 0
        try:
            hook.main()
        except SystemExit as exc:
            code = exc.code or 0
        return code, out.read_text()

    return run


def test_account_with_rights(connect, server):
    code, options = connect()
    assert code == 0
    assert 'push "route 10.9.0.0 255.255.255.0"' in options
    assert 'push "route 192.168.1.0 255.255.255.0"' in options
    assert "redirect-gateway" not in options and "session-timeout" not in options
    assert server.history() == [["connect"]]


def test_disabled_account_is_refused_without_case(connect, server):
    server.write("/run/ovpn/disabled.json", ["Alice"])
    assert connect() == (1, "")
    assert server.history() == [["refused", "alice", "account_disabled"]]


def test_expired_account_is_refused(connect, server):
    server.write("/run/ovpn/expiry.json", {"alice": int(time.time()) - 1})
    assert connect() == (1, "")
    assert server.history() == [["refused", "alice", "account_expired"]]


@pytest.mark.parametrize("content", ["{broken", {"alice": "2027-01-01"}, {"alice": True}, []])
def test_unknown_end_date_is_refused(connect, server, content):
    server.write("/run/ovpn/expiry.json", content)
    assert connect() == (1, "")
    assert server.history() == [["refused", "alice", "error"]]


def test_session_ends_with_the_account(connect, server):
    server.write("/run/ovpn/expiry.json", {"ALICE": int(time.time()) + 600})
    _, options = connect()
    left = int(options.split("session-timeout ")[1])
    assert 595 <= left <= 600


def test_far_end_date_keeps_a_limit(connect, server):
    server.write("/run/ovpn/expiry.json", {"alice": int(time.time()) + 2**33})
    assert connect()[1].endswith("session-timeout 2147483647\n")


def test_end_date_without_options_file_is_refused(connect, server):
    server.write("/run/ovpn/expiry.json", {"alice": int(time.time()) + 600})
    assert connect(options=False)[0] == 1


def test_no_right_gives_the_nodes_only(connect, server):
    server.write("/run/ovpn/push.json", {**PUSH, "full_tunnel": True})
    server.write("/run/ovpn/rights.json", {})
    code, options = connect()
    assert code == 0
    assert "10.9.0.0" in options
    assert "192.168.1.0" not in options and "redirect-gateway" not in options


def test_rights_not_applied_are_not_pushed(connect, server):
    server.nft_exit = 1
    code, options = connect()
    assert code == 0
    assert "192.168.1.0" not in options


def test_address_with_the_right_of_its_last_user_is_refused(connect, server):
    server.nft_exit = 1
    server.nft_sets = {"lan_users": ["10.8.0.6"]}
    assert connect()[0] == 1


def test_unknown_sets_are_refused(connect, server):
    server.nft_exit = 1
    server.nft_sets = None
    assert connect()[0] == 1


@pytest.mark.parametrize("platform, blocked", [("win", True), ("linux", False), ("", False)])
def test_full_tunnel(connect, server, platform, blocked):
    server.write("/run/ovpn/push.json", {**PUSH, "full_tunnel": True})
    _, options = connect(platform=platform)
    assert 'push "redirect-gateway def1 ipv6"' in options and 'push "block-ipv6"' in options
    assert ("block-outside-dns" in options) is blocked


def test_lan_of_the_user_is_not_pushed(connect):
    assert "192.168.1.0" not in connect(trusted_ip="192.168.1.50")[1]


def test_lan_with_the_server_is_not_pushed_to_an_office_user(connect):
    assert "192.168.1.0" not in connect(trusted_ip="172.16.0.5")[1]


@pytest.mark.parametrize("full_tunnel, expected", [
    (False, ["dns server 0 resolve-domains", "dns search-domains"]), (True, ["dns search-domains"]),
])
@pytest.mark.parametrize("label", ["a", "long-label-" * 5 + "a"])
def test_many_domains_fit_the_option_lines(connect, server, full_tunnel, expected, label):
    domains = [f"{label}{number}.example.org" for number in range(40)]
    server.write("/run/ovpn/push.json", {**PUSH, "domains": domains, "full_tunnel": full_tunnel})
    _, options = connect()
    # Limits of OpenVPN: it drops the whole line above them
    assert all(len(line) < 256 and len(line.split()) <= 16 for line in options.splitlines())
    for option in ("dns server 0 resolve-domains", "dns search-domains"):
        pushed = [line[len(f'push "{option} '):-1].split() for line in options.splitlines()
                  if line.startswith(f'push "{option} ')]
        assert sum(pushed, []) == (domains if option in expected else [])


def test_missing_push_file_still_connects(connect, server):
    server.path("/run/ovpn/push.json").unlink()
    assert connect() == (0, "")


def test_disconnect_takes_the_rights_back(server, monkeypatch):
    monkeypatch.setenv("common_name", "alice")
    monkeypatch.setenv("ifconfig_pool_remote_ip", "10.8.0.6")
    with pytest.raises(SystemExit) as exc:
        server.load("ovpn-disconnect")
    assert exc.value.code == 0
    script = server.calls[0][-1].splitlines()
    assert script[-1].startswith("delete element") and "lan_users { 10.8.0.6 }" in script[-1]
    assert server.history() == [["disconnect"]]
