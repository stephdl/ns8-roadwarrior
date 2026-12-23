#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

"""What the VPN users can reach: networks, node addresses, names."""

import ipaddress

import pytest

VPN = [ipaddress.ip_network("10.8.0.0/23")]


@pytest.mark.parametrize("entry, error", [
    ("not-a-network", "invalid_lan_network"),
    ("192.168.1.1/24", "invalid_lan_network"),
    ("fd00::/8", "invalid_lan_network"),
    ("8.8.8.0/24", "lan_network_not_private"),
    ("127.0.0.0/8", "lan_network_not_private"),
    ("169.254.0.0/16", "lan_network_not_private"),
    ("192.168.0.0/15", "lan_network_not_private"),
    ("0.0.0.0/0", "lan_network_not_private"),
    ("10.0.0.0/8", "lan_network_overlap"),
    ("10.8.1.5", "lan_network_overlap"),
])
def test_lan_network_refused(om, entry, error):
    assert om.check_lan_networks(["192.168.1.0/24", entry], VPN) == (None, (entry, error))


def test_lan_networks_are_normalized(om):
    networks, error = om.check_lan_networks([" 192.168.1.0/24", "192.168.1.0/24", "172.16.0.9"], VPN)
    assert error is None
    assert networks == ["192.168.1.0/24", "172.16.0.9/32"]


def test_lan_networks_limit(om):
    entries = [f"192.168.{i}.0/24" for i in range(om.MAX_LAN_NETWORKS + 1)]
    assert om.check_lan_networks(entries[:-1], VPN)[1] is None
    assert om.check_lan_networks(entries, VPN) == (None, (len(entries), "too_many_lan_networks"))


@pytest.mark.parametrize("network, supernet, s2s, hub_ip, local_ip", [
    ("10.8.0.0/24", "10.8.0.0/23", "10.8.1.0/24", "10.8.1.1", "10.8.1.2"),
    # The users hold the upper half: the link takes the lower one
    ("10.8.1.0/24", "10.8.0.0/23", "10.8.0.0/24", "10.8.0.1", "10.8.0.2"),
])
def test_link_is_the_other_half(om, network, supernet, s2s, hub_ip, local_ip):
    link = om.s2s_networks(network)
    assert (str(link["supernet"]), str(link["s2s"])) == (supernet, s2s)
    assert (link["hub_ip"], link["local_ip"]) == (hub_ip, local_ip)


def test_node_keeps_its_link_address(om):
    spokes = {"uuid-a": {"ip": "10.8.1.7"}}
    assert om.assign_spoke_ip(spokes, "uuid-a") == "10.8.1.7"


def test_node_loses_the_address_of_an_older_network(om):
    spokes = {"uuid-a": {"ip": "10.9.1.7"}}
    assert om.assign_spoke_ip(spokes, "uuid-a") == "10.8.1.3"


def test_new_node_takes_the_first_free_address(om):
    spokes = {"uuid-a": {"ip": "10.8.1.3"}, "uuid-b": {"ip": "10.8.1.5"}}
    assert om.assign_spoke_ip(spokes, "uuid-c") == "10.8.1.4"
    assert om.assign_spoke_ip(spokes, "uuid-hub") == "10.8.1.2"


def test_link_network_full(om, monkeypatch):
    monkeypatch.setenv("OVPN_NETWORK", "10.8.0.0/29")
    # .9 is the hub, .10 its own node: four addresses are left
    spokes = {f"uuid-{i}": {"ip": f"10.8.0.{i}"} for i in range(11, 15)}
    with pytest.raises(RuntimeError, match="no free address"):
        om.assign_spoke_ip(spokes, "uuid-new")


def test_unknown_node_addresses_close_the_exit(om):
    spokes = {"uuid-a": {"node_addrs": ["192.168.1.20"]}}
    assert om.firewall_node_addrs([], ["192.168.1.0/24"], spokes, []) == []


def test_nodes_and_dcs_of_the_lan_are_refused(om):
    spokes = {"uuid-a": {"node_addrs": ["192.168.1.20", "203.0.113.5", "broken"]}}
    dcs = [("samba1", "ad.example.org", "192.168.1.30"), ("samba2", "ad2.example.org", "10.5.4.1")]
    addrs = om.firewall_node_addrs(["192.168.1.10"], ["192.168.1.0/24"], spokes, dcs)
    assert addrs == ["192.168.1.10", "192.168.1.20", "192.168.1.30"]


def test_lan_waits_for_the_addresses_of_present_nodes(om):
    spokes = {
        "uuid-hub": {"module_id": "roadwarrior1", "present": True, "node_addrs": []},
        "uuid-a": {"module_id": "roadwarrior2", "present": True, "node_addrs": []},
        "uuid-b": {"module_id": "roadwarrior3", "present": True, "node_addrs": ["192.168.1.20"]},
        "uuid-c": {"module_id": "roadwarrior4", "present": False, "node_addrs": []},
    }
    assert om.lan_blockers(spokes) == ["roadwarrior2"]


def test_names_are_grouped_by_the_node_domain(om):
    hosts = ["app.example.org", "mail.example.org", "shop.example.com"]
    assert om.vpn_domains(hosts, "vpn.example.net") == {"example.org", "shop.example.com"}


def test_vpn_host_is_never_sent_into_the_tunnel(om):
    # example.org would also catch vpn.example.org: the names go one by one
    assert om.vpn_domains(["app.example.org"], "vpn.example.org") == {"app.example.org"}
    assert om.vpn_domains(["example.org"], "vpn.example.org") == set()


def test_ssh_rule_of_the_zone(om):
    opened, closed = om.zone_rules(True, ["2222/tcp"]), om.zone_rules(False, ["2222/tcp"])
    rule = "rule family=ipv4 source address=10.8.0.0/24 port port=2222 protocol=tcp "
    assert (opened, closed) == ([rule + "accept"], [rule + "reject"])
