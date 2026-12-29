#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

"""configure-module: the settings refused before anything is saved."""

import json
import subprocess

import pytest

VALID = {"mode": "hub", "host": "vpn.example.org", "port": 1194, "network": "10.8.0.0/24", "auth_mode": "certificate"}


class Redis:
    def get(self, key):
        return {"cluster/network": "10.5.4.0/24"}.get(key)


@pytest.fixture
def validate(step, om, monkeypatch):
    """Run 10validate on a node with 192.168.1.10/24. Return the error, or None."""
    addrs = [{"ifname": "eth0", "addr_info": [{"local": "192.168.1.10", "prefixlen": 24}]},
             {"ifname": "tunrw1", "addr_info": [{"local": "10.8.1.2", "prefixlen": 23}]}]

    def run(cmd, **kwargs):
        if cmd[0] == "systemctl":
            return subprocess.CompletedProcess(cmd, 3)
        assert cmd == ["ip", "-j", "-4", "addr"]
        return subprocess.CompletedProcess(cmd, 0, json.dumps(addrs), "")

    class Domains:
        def get_domains_list(self):
            return ["example.org"]

    monkeypatch.setattr(om.subprocess, "run", run)
    monkeypatch.setattr(om.agent, "redis_connect", lambda **kwargs: Redis())
    monkeypatch.setattr("agent.ldapproxy.Ldapproxy", Domains)
    monkeypatch.setattr(om, "udp_port_in_use", lambda port: port == 53)

    def call(**changes):
        result = step("configure-module", "10validate", {**VALID, **changes})
        return result.output[0]["error"] if result.code else None

    return call


def test_valid_settings(validate):
    # The tun of this module is on the wanted network: that is no overlap
    assert validate() is None


@pytest.mark.parametrize("changes, expected", [
    ({"network": "10.8.0.1/24"}, "invalid_network"),
    ({"network": "8.8.8.0/24"}, "network_not_allowed"),
    ({"network": "10.8.0.0/29"}, "network_not_allowed"),
    ({"network": "192.168.0.0/16"}, "link_not_private"),
    ({"network": "192.168.1.0/24"}, "network_overlap"),
    # The link of the nodes takes the network next to the one of the users
    ({"network": "192.168.0.0/24"}, "network_overlap"),
    ({"network": "10.5.4.0/24"}, "network_overlap"),
    ({"port": 53}, "port_in_use"),
    ({"totp_required": True}, "totp_needs_password"),
    ({"auth_mode": "certificate_password"}, "user_domain_required"),
    ({"auth_mode": "certificate_password", "user_domain": "other.org"}, "user_domain_not_found"),
    ({"lan_access": True}, "lan_networks_required"),
    ({"lan_access": True, "lan_networks": ["10.8.1.0/24"]}, "lan_network_overlap"),
])
def test_refused_settings(validate, changes, expected):
    assert validate(**changes) == expected


def test_password_settings(validate):
    assert validate(auth_mode="certificate_password", user_domain="example.org", totp_required=True) is None


@pytest.mark.parametrize("changes, expected", [
    ({"host": "other.example.org"}, "host_locked"),
    ({"port": 1195}, "port_locked"),
    ({"network": "10.9.0.0/24"}, "network_locked"),
    ({"auth_mode": "certificate_password", "user_domain": "example.org"}, "auth_mode_locked"),
    ({}, None),
])
def test_settings_of_sent_profiles_are_locked(validate, om, monkeypatch, changes, expected):
    monkeypatch.setenv("OVPN_PORT", "1194")
    monkeypatch.setenv("OVPN_AUTH_MODE", "certificate")
    om.save_json(om.ACCOUNTS, {"alice": {}})
    assert validate(**changes) == expected


def test_hub_with_nodes_keeps_its_network(validate, om):
    om.save_json(om.SPOKES, {"uuid-other": {}})
    assert validate(network="10.9.0.0/24") == "hub_has_spokes"
