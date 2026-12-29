#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

"""Restart of the user server: a save cut at any point must not lose it, and nothing else may ask for it."""

import os
import subprocess

import pytest


class FakeRedis:
    def get(self, key):
        return None


@pytest.fixture
def hub(om, monkeypatch):
    """A running hub with certificate logins and no other node."""
    monkeypatch.setenv("OVPN_AUTH_MODE", "certificate")
    monkeypatch.setattr(om.agent, "redis_connect", lambda **kwargs: FakeRedis())
    monkeypatch.setattr(om, "spoke_hub_endpoint", lambda rdb: ("10.5.4.1", "20001"))
    monkeypatch.setattr(om, "current_spokes", lambda rdb: {})
    monkeypatch.setattr(om, "node_names", lambda *args: set())
    monkeypatch.setattr(om, "hub_addresses", lambda vpn_host: [])
    monkeypatch.setattr(om, "node_addresses", lambda vpn_nets: [])
    monkeypatch.setattr(om, "server_running", lambda: True)
    # The state after a finished save
    om.write_runtime()
    om.unlock_state()
    os.unlink(om.RESTART_NEEDED)
    return om


@pytest.fixture
def applied(om, monkeypatch):
    calls = []
    monkeypatch.setattr(om, "apply_runtime", lambda changed, strict=False: calls.append((changed, strict)))
    return calls


@pytest.fixture
def systemctl(om, monkeypatch):
    calls = []

    def run(cmd, check=False):
        calls.append(cmd[2:])
        if run.fails and "restart" in cmd:
            raise subprocess.CalledProcessError(1, cmd)

    run.fails = False
    monkeypatch.setattr(om.subprocess, "run", run)
    run.calls = calls
    return run


def test_unchanged_save_restarts_nothing(hub, step, applied):
    step("configure-module", "40runtime", {})
    assert not os.path.exists(hub.RESTART_NEEDED)
    assert applied == [(set(), True)]


def test_changed_setting_asks_for_the_restart(hub, step, applied, monkeypatch):
    monkeypatch.setenv("OVPN_REQUIRE_POST_QUANTUM", "True")
    step("configure-module", "40runtime", {})
    assert os.path.exists(hub.RESTART_NEEDED)
    assert applied == []


def test_save_cut_before_server_env_keeps_the_restart(hub, monkeypatch):
    monkeypatch.setenv("OVPN_REQUIRE_POST_QUANTUM", "True")
    real = hub.write_text

    def cut(path, text):
        if path == hub.SERVER_ENV:
            raise KeyboardInterrupt
        real(path, text)

    monkeypatch.setattr(hub, "write_text", cut)
    with pytest.raises(KeyboardInterrupt):
        hub.write_runtime()
    assert os.path.exists(hub.RESTART_NEEDED)


def test_restart_dropped_by_an_event_comes_with_the_next_save(hub, step, applied, monkeypatch):
    monkeypatch.setenv("OVPN_REQUIRE_POST_QUANTUM", "True")
    # The event handler writes the files, the save finds them unchanged
    assert hub.SERVER_UNIT in hub.write_runtime()
    hub.unlock_state()
    step("configure-module", "40runtime", {})
    assert os.path.exists(hub.RESTART_NEEDED)
    assert applied == []


@pytest.mark.parametrize("mode, running", [("hub", False), ("spoke", True)])
def test_stopped_hub_and_spoke_always_restart(om, step, applied, monkeypatch, mode, running):
    monkeypatch.setenv("OVPN_MODE", mode)
    monkeypatch.setattr(om, "write_runtime", lambda: os.makedirs(om.RUNTIME_DIR, exist_ok=True) or set())
    monkeypatch.setattr(om, "server_running", lambda: running)
    step("configure-module", "40runtime", {})
    assert os.path.exists(om.RESTART_NEEDED)
    assert applied == []


def test_marker_goes_after_the_restart(hub, step, systemctl):
    hub.touch(hub.RESTART_NEEDED)
    step("configure-module", "80start_services", {})
    assert ["restart", "openvpn-hub.service", hub.SERVER_UNIT, hub.DNS_UNIT, "openvpn-s2s.service"] in \
        [cmd for cmd in systemctl.calls]
    assert not os.path.exists(hub.RESTART_NEEDED)


def test_failed_restart_keeps_the_marker(hub, step, systemctl):
    hub.touch(hub.RESTART_NEEDED)
    systemctl.fails = True
    with pytest.raises(subprocess.CalledProcessError):
        step("configure-module", "80start_services", {})
    assert os.path.exists(hub.RESTART_NEEDED)
