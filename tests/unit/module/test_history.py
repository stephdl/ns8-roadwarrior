#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

"""get-login-history: period, then compression and encryption for a public key."""

import base64
import gzip
import json
import subprocess

import pytest
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding, rsa
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

EVENTS = [
    {"time": 300, "event": "logout", "name": "alice", "ip": "203.0.113.7"},
    {"time": 200, "event": "refused", "name": "bob", "ip": "198.51.100.9", "reason": "wrong_password"},
    {"time": 100, "event": "login", "name": "alice", "ip": "203.0.113.7"},
    {"time": 0, "event": "login", "name": "carol", "ip": "192.0.2.1"},
]


@pytest.fixture(scope="module")
def private_key():
    return rsa.generate_private_key(public_exponent=65537, key_size=2048)


@pytest.fixture
def public_key(private_key):
    der = private_key.public_key().public_bytes(
        serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)
    return base64.b64encode(der).decode()


@pytest.fixture
def server(om, monkeypatch):
    """Fake systemctl and ovpn-history. calls holds every command run."""
    state = {"calls": [], "active": True, "history": EVENTS, "exit": 0}

    def run(cmd, **kwargs):
        state["calls"].append(cmd)
        if cmd[0] == "systemctl":
            return subprocess.CompletedProcess(cmd, 0 if state["active"] else 3)
        assert cmd[:4] == ["podman", "exec", om.CONTAINER, "ovpn-history"]
        return subprocess.CompletedProcess(cmd, state["exit"], json.dumps(state["history"]), "")

    monkeypatch.setattr(om.subprocess, "run", run)
    return state


def open_sealed(private_key, sealed):
    aes_key = private_key.decrypt(
        base64.b64decode(sealed["key"]),
        padding.OAEP(mgf=padding.MGF1(hashes.SHA256()), algorithm=hashes.SHA256(), label=None))
    return AESGCM(aes_key).decrypt(base64.b64decode(sealed["iv"]), base64.b64decode(sealed["data"]), None)


def times(result):
    return [e["time"] for e in result.output["events"]]


def history(step, request):
    return step("get-login-history", "20read", request)


def test_plain_output_is_unchanged(step, server):
    result = history(step, {})
    assert result.code == 0
    assert result.output == {"name": "", "events": EVENTS}
    assert server["calls"][-1] == ["podman", "exec", "openvpn-server", "ovpn-history", "list"]


def test_name_is_sent_to_the_history(step, server):
    result = history(step, {"name": "alice"})
    assert result.output == {"name": "alice", "events": EVENTS}
    assert server["calls"][-1][-3:] == ["ovpn-history", "list", "alice"]


def test_seal_without_compress_keeps_its_format(om, private_key, public_key):
    sealed = om.seal({"secret": "x"}, public_key)["sealed"]
    assert set(sealed) == {"key", "iv", "data"}
    assert json.loads(open_sealed(private_key, sealed)) == {"secret": "x"}


def test_seal_without_key_returns_the_payload(om):
    assert om.seal({"secret": "x"}, None, compress=True) == {"secret": "x"}


def test_from_is_included_and_to_is_not(step, server):
    assert times(history(step, {"from": 100, "to": 300})) == [200, 100]


def test_from_alone(step, server):
    assert times(history(step, {"from": 200})) == [300, 200]


def test_to_alone(step, server):
    assert times(history(step, {"to": 200})) == [100, 0]


def test_from_zero_is_a_bound(step, server):
    assert times(history(step, {"from": 0, "to": 1})) == [0]


@pytest.mark.parametrize("start, end", [(100, 100), (200, 100), (0, 0)])
def test_empty_or_reversed_period_is_refused(step, server, start, end):
    result = history(step, {"from": start, "to": end})
    assert result.code == 2
    assert result.statuses == ["validation-failed"]
    assert result.output == [{"field": "from", "parameter": "from", "value": start, "error": "invalid_period"}]
    assert server["calls"] == []


def test_key_gives_only_sealed_gzip(step, server, private_key, public_key):
    result = history(step, {"public_key": public_key})
    assert result.code == 0
    assert set(result.output) == {"sealed"}
    assert result.output["sealed"]["encoding"] == "gzip"
    plain = gzip.decompress(open_sealed(private_key, result.output["sealed"]))
    assert json.loads(plain) == {"name": "", "events": EVENTS}
    for word in ("alice", "bob", "203.0.113.7", "wrong_password"):
        assert word not in result.stdout


def test_key_and_period_together(step, server, private_key, public_key):
    result = history(step, {"public_key": public_key, "from": 100, "to": 300})
    plain = gzip.decompress(open_sealed(private_key, result.output["sealed"]))
    assert [e["time"] for e in json.loads(plain)["events"]] == [200, 100]


@pytest.mark.parametrize("key", ["", "not base64!", "QUJD"])
def test_bad_key_is_refused_before_any_command(step, server, key):
    result = history(step, {"public_key": key})
    assert result.code == 2
    assert result.output[0]["field"] == "public_key"
    assert result.output[0]["error"] == "invalid_public_key"
    assert server["calls"] == []


def test_too_large_result_is_refused_without_event(step, server, public_key, monkeypatch, om):
    monkeypatch.setattr(om, "SEAL_MAX_GZIP", 10)
    result = history(step, {"public_key": public_key, "from": 5})
    assert result.code == 2
    assert result.output == [{"field": "from", "parameter": "from", "value": 5, "error": "history_too_large"}]
    assert "alice" not in result.stdout


def test_result_at_the_limit_passes(step, server, public_key, monkeypatch, om):
    size = len(gzip.compress(json.dumps({"name": "", "events": EVENTS}).encode(), compresslevel=6))
    monkeypatch.setattr(om, "SEAL_MAX_GZIP", size)
    assert history(step, {"public_key": public_key}).code == 0
    monkeypatch.setattr(om, "SEAL_MAX_GZIP", size - 1)
    assert history(step, {"public_key": public_key}).code == 2


def test_the_limit_is_7_5_mb_of_gzip(om):
    assert om.SEAL_MAX_GZIP == 7_500_000


@pytest.mark.parametrize("with_key", [False, True])
def test_failed_read_fails_the_action(step, server, public_key, with_key):
    server["exit"] = 1
    request = {"public_key": public_key} if with_key else {}
    with pytest.raises(RuntimeError, match="ovpn-history list failed"):
        history(step, request)


def test_unreadable_output_fails_the_action(step, server, om, monkeypatch):
    monkeypatch.setattr(om.subprocess, "run", lambda cmd, **kw: subprocess.CompletedProcess(
        cmd, 0, "not json", ""))
    with pytest.raises(ValueError):
        history(step, {})


def test_stopped_server_with_a_key(step, server, public_key):
    server["active"] = False
    result = history(step, {"public_key": public_key})
    assert result.code == 2
    assert result.output[0]["error"] == "server_not_running"
    assert all(call[0] == "systemctl" for call in server["calls"])


def test_stopped_server_without_a_key(step, server):
    server["active"] = False
    result = history(step, {})
    assert result.code == 0
    assert result.output == {"name": "", "events": []}
