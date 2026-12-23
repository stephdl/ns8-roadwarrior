#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

"""Settings, and the state of the Internet exit and of the LAN shown to the administrator."""

import pytest

OPEN = {"exit": "open", "lan": "open"}
CLOSED = {"exit": "closed", "lan": "closed"}
UNKNOWN = {"exit": "unknown", "lan": "unknown"}


def conf(om, **values):
    return om.settings({f"OVPN_{key.upper()}": value for key, value in values.items()})


def test_empty_setting_takes_the_default(om):
    assert conf(om, port="")["OVPN_PORT"] == "1194"
    assert conf(om, port="1195")["OVPN_PORT"] == "1195"


def test_list_is_kept_while_the_lan_is_off(om):
    off = conf(om, lan_networks="192.168.1.0/24 192.168.2.0/24", lan_access="False")
    assert om.lan_networks(off) == []
    assert om.saved_lan_networks(off) == ["192.168.1.0/24", "192.168.2.0/24"]


def test_list_saved_before_the_switch_stays_open(om):
    assert om.lan_networks(conf(om, lan_networks="192.168.1.0/24")) == ["192.168.1.0/24"]


@pytest.mark.parametrize("full_tunnel, status, state", [
    ("True", OPEN, "open"),
    ("True", CLOSED, "closed"),
    ("True", UNKNOWN, "unknown"),
    ("False", CLOSED, "off"),
    ("False", UNKNOWN, "off"),
    # A failed reload left the old rules
    ("False", OPEN, "open"),
])
def test_exit_state(om, full_tunnel, status, state):
    assert om.exit_state(conf(om, full_tunnel=full_tunnel), status) == state


@pytest.mark.parametrize("networks, blockers, status, state", [
    ("192.168.1.0/24", [], OPEN, "open"),
    ("192.168.1.0/24", [], CLOSED, "closed"),
    ("192.168.1.0/24", [], UNKNOWN, "unknown"),
    ("192.168.1.0/24", ["roadwarrior2"], UNKNOWN, "closed"),
    ("192.168.1.0/24", ["roadwarrior2"], OPEN, "open"),
    ("", [], CLOSED, "off"),
    ("", [], OPEN, "open"),
])
def test_lan_state(om, networks, blockers, status, state):
    assert om.lan_state(conf(om, lan_networks=networks), blockers, status) == state


def test_a_node_of_a_hub_has_no_exit(om, monkeypatch):
    monkeypatch.setenv("OVPN_MODE", "spoke")
    settings = conf(om, full_tunnel="True", lan_networks="192.168.1.0/24")
    assert om.exit_state(settings, OPEN) == "off"
    assert om.lan_state(settings, status=OPEN) == "off"


@pytest.mark.parametrize("module_id, tun", [
    ("roadwarrior1", "tunrw1"),
    ("roadwarrior12", "tunrw12"),
    ("averylongmodulename", "tunaverylongmod"),
])
def test_tun_name(om, monkeypatch, module_id, tun):
    monkeypatch.setenv("MODULE_ID", module_id)
    assert om.tun_name() == tun


def test_unchanged_file_needs_no_restart(om):
    assert om.write_if_changed("file", "one") is True
    assert om.write_if_changed("file", "one") is False
    assert om.write_if_changed("file", "two") is True
