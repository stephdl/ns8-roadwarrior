#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

import builtins
import json
import pathlib
import subprocess
import sys
from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader

import pytest

SERVER = pathlib.Path(__file__).resolve().parents[3] / "openvpn-server"
sys.path.insert(0, str(SERVER))

import ovpn_common  # noqa: E402

HOOK_ENV = ("common_name", "ifconfig_pool_remote_ip", "trusted_ip", "untrusted_ip", "IV_PLAT", "session_state",
            "auth_control_file", "auth_failed_reason_file", "time_duration", "bytes_received", "bytes_sent")


class Server:
    """The files of the server container, in a temporary directory, and the commands the scripts ran."""

    def __init__(self, root, monkeypatch):
        self.root = root
        self.monkeypatch = monkeypatch
        self.calls = []
        self.nft_exit = 0
        self.nft_sets = {}

    def path(self, name):
        path = self.root / name.lstrip("/")
        path.parent.mkdir(parents=True, exist_ok=True)
        return path

    def write(self, name, data):
        self.path(name).write_text(data if isinstance(data, str) else json.dumps(data))

    def read(self, name):
        return json.loads(self.path(name).read_text())

    def redirect(self, module):
        """Send the fixed paths of a script into the temporary directory."""
        def moved(path):
            return str(self.path(path)) if str(path).startswith(("/run/ovpn", "/etc/openvpn")) else path

        for key, value in list(vars(module).items()):
            if key.isupper() and isinstance(value, str) and moved(value) != value:
                self.monkeypatch.setattr(module, key, moved(value))
        self.monkeypatch.setattr(module, "open", lambda path, *a, **k: builtins.open(moved(path), *a, **k), raising=False)

    def load(self, name):
        loader = SourceFileLoader(name.replace("-", "_"), str(SERVER / name))
        module = module_from_spec(spec_from_loader(loader.name, loader))
        loader.exec_module(module)
        self.redirect(module)
        return module

    def run(self, cmd, **kwargs):
        self.calls.append([*cmd, kwargs["input"]] if kwargs.get("input") else list(cmd))
        if cmd[0] == ovpn_common.NFT:
            if cmd[1] == "list":
                if self.nft_sets is None:
                    return subprocess.CompletedProcess(cmd, 1, "", "no such set")
                members = ", ".join(self.nft_sets.get(cmd[-1], []))
                return subprocess.CompletedProcess(cmd, 0, f"elements = {{ {members} }}" if members else "", "")
            return subprocess.CompletedProcess(cmd, self.nft_exit, "", "nft failed" if self.nft_exit else "")
        assert cmd[0] == "/usr/local/bin/ovpn-history", f"command not faked: {cmd}"
        return subprocess.CompletedProcess(cmd, 0)

    def history(self):
        return [call[1:] for call in self.calls if call[0] == "/usr/local/bin/ovpn-history"]


@pytest.fixture
def server(tmp_path, monkeypatch):
    for key in HOOK_ENV:
        monkeypatch.delenv(key, raising=False)
    state = Server(tmp_path, monkeypatch)
    state.redirect(ovpn_common)
    state.path("/etc/openvpn/run/x")
    monkeypatch.setattr(subprocess, "run", state.run)
    return state
