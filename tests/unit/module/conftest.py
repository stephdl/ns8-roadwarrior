#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

import os
import pathlib
import socket
import sys

import pytest

ROOT = pathlib.Path(__file__).resolve().parents[3]
sys.path[:0] = [str(ROOT / "tests/unit/stubs"), str(ROOT / "imageroot/pypkg")]

import ovpn_module  # noqa: E402


@pytest.fixture
def om(tmp_path, monkeypatch):
    """The module library, in an empty state directory and with the environment of a configured hub."""
    for key in list(os.environ):
        if key.startswith("OVPN_"):
            monkeypatch.delenv(key)
    for key, value in {
        "MODULE_ID": "roadwarrior1",
        "MODULE_UUID": "uuid-hub",
        "NODE_ID": "1",
        "AGENT_ID": "module/roadwarrior1",
        "OVPN_HOST": "vpn.example.org",
        "OVPN_NETWORK": "10.8.0.0/24",
        "OVPN_TUN": "tunrw1",
    }.items():
        monkeypatch.setenv(key, value)
    # Every path of the module is relative to its state directory
    monkeypatch.chdir(tmp_path)

    def not_faked(*args, **kwargs):
        pytest.fail(f"command not faked by this test: {args}")

    monkeypatch.setattr(ovpn_module.subprocess, "run", not_faked)
    monkeypatch.setattr(ovpn_module.subprocess, "Popen", not_faked)
    monkeypatch.setattr(socket, "getfqdn", lambda: "node1.example.org")
    yield ovpn_module
    # A real action frees the lock when its process ends
    ovpn_module.unlock_state()
