#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

"""ovpn-history: what is recorded, and what is dropped."""

import json
import sys
import time

import pytest

NOW = 2_000_000_000
FILE = "/etc/openvpn/history.jsonl"


@pytest.fixture
def history(server, monkeypatch, capsys):
    module = server.load("ovpn-history")
    monkeypatch.setattr(time, "time", lambda: NOW)

    def run(*args):
        monkeypatch.setattr(sys, "argv", ["ovpn-history", *args])
        module.main()
        out = capsys.readouterr().out
        return json.loads(out) if out else None

    run.module = module
    return run


def lines(*events):
    return "".join(json.dumps(event) + "\n" for event in events)


def test_login_logout_and_refusal(history, monkeypatch):
    monkeypatch.setenv("common_name", "alice")
    monkeypatch.setenv("trusted_ip", "203.0.113.7")
    monkeypatch.setenv("time_duration", "60")
    monkeypatch.setenv("bytes_sent", "not a number")
    history("connect")
    history("disconnect")
    history("refused", "bob", "wrong_password")
    refused, logout, login = history("list")
    assert (login["event"], login["name"], login["address"]) == ("login", "alice", "203.0.113.7")
    assert (logout["event"], logout["duration"], logout["bytes_sent"]) == ("logout", 60, 0)
    assert (refused["event"], refused["name"], refused["reason"]) == ("refused", "bob", "wrong_password")
    assert [event["name"] for event in history("list", "bob")] == ["bob"]
    assert history("last") == {"alice": NOW}


def test_old_and_unreadable_lines_are_hidden(history, server):
    old = {"name": "old", "event": "login", "time": NOW - history.module.MAX_AGE - 1}
    server.write(FILE, lines(old) + "{broken\n[]\n" + lines({"name": "new", "event": "login", "time": NOW}))
    assert [event["name"] for event in history("list")] == ["new"]


def test_old_events_leave_the_file(history, server):
    old = {"name": "old", "event": "login", "time": NOW - history.module.MAX_AGE - 2 * 86400}
    server.write(FILE, lines(old))
    history("refused", "bob", "wrong_password")
    assert "old" not in server.path(FILE).read_text()


def test_large_file_keeps_the_newest_events(history, server, monkeypatch):
    monkeypatch.setattr(history.module, "MAX_BYTES", 100)
    monkeypatch.setattr(history.module, "KEEP_LINES", 2)
    server.write(FILE, lines(*({"name": f"u{i}", "event": "logout", "time": NOW - 10 + i} for i in range(5))))
    history("refused", "bob", "wrong_password")
    assert [event["name"] for event in history("list")] == ["bob", "u4"]


def test_last_login_is_built_from_an_older_history(history, server):
    server.write(FILE, lines({"name": "alice", "event": "login", "time": NOW - 5},
                             {"name": "alice", "event": "logout", "time": NOW - 1}))
    assert history("last") == {"alice": NOW - 5}


def test_no_history(history):
    assert history("list") == [] and history("last") == {}
