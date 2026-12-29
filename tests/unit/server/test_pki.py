#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

"""ovpn-pki with the real easyrsa: a command cut at any point must work when it is run again."""

import os
import pathlib
import shutil
import subprocess

import pytest

SCRIPT = pathlib.Path(__file__).resolve().parents[3] / "openvpn-server/ovpn-pki"
PKI = pathlib.Path("/etc/openvpn/pki")

# These tests erase /etc/openvpn/pki: only the throwaway container of run.sh may run them
pytestmark = pytest.mark.skipif("THROWAWAY_CONTAINER" not in os.environ, reason="run it with tests/unit/run.sh server")


def pki(*args):
    return subprocess.run(["sh", str(SCRIPT), *args], check=True, capture_output=True, text=True).stdout


def easyrsa(*args):
    env = {**os.environ, "EASYRSA_PKI": str(PKI), "EASYRSA_BATCH": "1"}
    subprocess.run(["/usr/share/easy-rsa/easyrsa", *args], check=True, capture_output=True, env=env)


@pytest.fixture(scope="module")
def saved(tmp_path_factory):
    shutil.rmtree(PKI, ignore_errors=True)
    pki("init")
    return shutil.copytree(PKI, tmp_path_factory.mktemp("pki") / "pki")


@pytest.fixture(autouse=True)
def fresh(saved):
    shutil.rmtree(PKI)
    shutil.copytree(saved, PKI)


def serials(name, status):
    rows = [line.split("\t") for line in (PKI / "index.txt").read_text().splitlines()]
    return [row[3] for row in rows if row[5] == f"/CN={name}" and row[0] == status]


def in_crl(serial):
    crl = subprocess.run(["openssl", "crl", "-in", str(PKI / "crl.pem"), "-noout", "-text"],
                         check=True, capture_output=True, text=True).stdout
    return f"Serial Number: {serial}" in crl


def assert_one_certificate(name, revoked):
    assert len(serials(name, "V")) == 1
    assert len(serials(name, "R")) == revoked
    assert all(in_crl(serial) for serial in serials(name, "R"))
    assert "<key>" in pki("profile", name)


@pytest.mark.parametrize("command", ["add", "renew"])
def test_name_with_a_leftover_certificate(command):
    pki("add", "alice")
    pki(command, "alice")
    assert_one_certificate("alice", revoked=1)


def test_leftover_without_its_file():
    pki("add", "alice")
    (PKI / "issued/alice.crt").unlink()
    pki("add", "alice")
    assert_one_certificate("alice", revoked=1)


def test_renew_cut_before_the_crl():
    pki("add", "alice")
    easyrsa("revoke", "alice")
    serial = serials("alice", "R")[0]
    assert not in_crl(serial)
    pki("renew", "alice")
    assert_one_certificate("alice", revoked=1)


def test_lock_file_of_a_killed_easyrsa():
    (PKI / "lock.file").write_text("")
    pki("add", "alice")
    assert_one_certificate("alice", revoked=0)


def test_revoke():
    pki("add", "alice")
    pki("revoke", "alice")
    assert serials("alice", "V") == [] and in_crl(serials("alice", "R")[0])
    pki("add", "alice")
    assert_one_certificate("alice", revoked=1)


def test_dot_is_not_a_wildcard():
    pki("add", "axb")
    pki("add", "a.b")
    assert_one_certificate("axb", revoked=0)
    assert_one_certificate("a.b", revoked=0)
