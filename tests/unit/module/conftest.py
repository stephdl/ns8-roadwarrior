#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

import io
import json
import os
import pathlib
import runpy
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


class StepResult:
    def __init__(self, code, stdout, statuses):
        self.code = code
        self.stdout = stdout
        self.statuses = statuses

    @property
    def output(self):
        return json.loads(self.stdout)


@pytest.fixture
def step(om, monkeypatch):
    """Run an action step with a JSON request on stdin. Return its exit code, output and status.

    An exception the step does not catch goes up to the test, as a failed action does.
    """
    statuses = []
    monkeypatch.setattr(om.agent, "set_status", statuses.append)

    def run(action, name, request):
        monkeypatch.setattr(sys, "stdin", io.StringIO(json.dumps(request)))
        out = io.StringIO()
        monkeypatch.setattr(sys, "stdout", out)
        code = 0
        try:
            runpy.run_path(str(ROOT / "imageroot/actions" / action / name), run_name="__main__")
        except SystemExit as exc:
            code = exc.code or 0
        finally:
            # The next step of the action starts a new process, so it takes a new lock
            om.unlock_state()
        return StepResult(code, out.getvalue(), statuses)

    return run
