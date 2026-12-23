#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

"""Stand-in for the agent package of the NS8 core. A call that a test did not fake fails."""

import pytest

SD_ERR = "<3>"
SD_WARNING = "<4>"


def _not_faked(*args, **kwargs):
    # Not an AssertionError: the module catches every Exception in some places
    pytest.fail(f"agent call not faked by this test: {args} {kwargs}")


# The real set_env writes the environment file and leaves os.environ alone: a fake must do the same
set_env = _not_faked
set_status = _not_faked
redis_connect = _not_faked


class tasks:
    run = staticmethod(_not_faked)
