#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

"""A call that a test did not fake must fail it, even where the module catches every Exception."""

import pytest


def test_agent_call_not_faked(om):
    with pytest.raises(pytest.fail.Exception, match="agent call not faked"):
        om.run_local_task("module/traefik1", "list-routes")


def test_command_not_faked(om):
    with pytest.raises(pytest.fail.Exception, match="command not faked"):
        om.server_running()
    with pytest.raises(pytest.fail.Exception, match="command not faked"):
        om.subprocess.Popen(["true"])
