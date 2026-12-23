#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

"""End date and rights of the accounts: a bad value must close the access, never open it."""

import json

import pytest


def read(path):
    with open(path) as f:
        return json.load(f)


def test_end_time(om):
    assert om.end_time("1970-01-02T00:00:00Z") == 86400


@pytest.mark.parametrize("value", [
    "", "tomorrow", "2027-01-01", "2027-01-01T00:00:00", "2027-01-01T00:00:00+01:00",
    "2027-02-30T00:00:00Z", "2027-01-01T00:00:00Z\n", "27-01-01T00:00:00Z",
])
def test_bad_end_time(om, value):
    with pytest.raises(ValueError):
        om.end_time(value)


def test_unreadable_date_refuses_the_account(om, capsys):
    om.write_expiry({"alice": {}, "bob": {"expires_at": "1970-01-02T00:00:00Z"},
                     "carol": {"expires_at": "soon"}, "dave": {"expires_at": 12}})
    assert read(om.EXPIRY) == {"bob": 86400, "carol": 0, "dave": 0}
    assert "account carol: bad expires_at" in capsys.readouterr().err


def test_rights_are_given_unless_removed(om):
    assert om.account_rights({}) == ({"allow_internet": True, "allow_lan": True}, [])
    assert om.account_rights({"allow_lan": False}) == ({"allow_internet": True, "allow_lan": False}, [])


@pytest.mark.parametrize("value", [1, 0, "true", "", None, []])
def test_bad_right_is_not_given(om, value):
    assert om.account_rights({"allow_lan": value}) == ({"allow_internet": True, "allow_lan": False}, ["allow_lan"])


def test_save_writes_the_files_of_the_server(om):
    om.save_accounts({"bob": {"disabled": True, "allow_internet": False}, "alice": {}})
    assert read(om.DISABLED) == ["bob"]
    assert read(om.EXPIRY) == {}
    assert read(om.RIGHTS) == {"alice": {"allow_internet": True, "allow_lan": True},
                               "bob": {"allow_internet": False, "allow_lan": True}}


def test_secrets_are_private(om, tmp_path):
    om.save_totp({"alice": {"pending": "x"}})
    assert (tmp_path / om.TOTP_FILE).stat().st_mode & 0o777 == 0o600
    assert (tmp_path / om.TOTP_FILE).parent.stat().st_mode & 0o777 == 0o700
