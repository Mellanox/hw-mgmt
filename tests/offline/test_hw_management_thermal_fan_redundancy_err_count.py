#!/usr/bin/env python3
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only OR BSD-3-Clause

"""
Bug 5533913 (BIN-3, BIN-6): fan drawer redundancy (min_err_cnt) error counting.

With redundancy {"fan_err": {"min_err_cnt": 2}} the first failed drawer is
tolerated, but once the second drawer fails the group is no longer redundant
and BOTH failures must count towards total_err_count. Before the fix the
tolerated drawer's count was subtracted and never added back, so two failed
drawers produced total_err_count == 1 and the PWM_MAX override
("total_err_cnt(N)>=2") never fired.

The test drives the real main loop ThermalManagement.run() for one iteration
(2.0 and 2.5 daemons) with real fan_sensor fault bookkeeping.
"""

import sys
import threading
from pathlib import Path
from unittest.mock import MagicMock

import pytest

TESTS_DIR = Path(__file__).parent
PROJECT_ROOT = TESTS_DIR.parent.parent
HW_MGMT_BIN = PROJECT_ROOT / "usr" / "usr" / "bin"
if str(HW_MGMT_BIN) not in sys.path:
    sys.path.insert(0, str(HW_MGMT_BIN))

pytestmark = pytest.mark.offline

MODULES = ["hw_management_thermal_control", "hw_management_thermal_control_2_5"]
DRWR_COUNT = 4


def _make_drwr(tc, name, faulty):
    """Real fan_sensor fault bookkeeping, hardware-facing methods stubbed."""

    class _Drwr(tc.fan_sensor):
        def __init__(self):  # pylint: disable=super-init-not-called
            self.name = name
            self.enable = True
            self.state = tc.CONST.RUNNING
            self.mask_fault_list = []
            self.static_mask_fault_list = []
            self.dynamic_mask_fault_list = list(tc.CONST.DRWR_ERR_LIST)
            self.fault_list = []
            self.fault_list_static_filtered = []
            self.fault_list_dynamic = []
            self.fault_list_dynamic_filtered = []
            self.dynamic_filter_ena = False
            if faulty:
                self.append_fault(tc.CONST.TACHO)

        def __del__(self):
            pass

        def process(self, *_args):
            pass

        def handle_err(self, *_args):
            pass

        def get_timestamp(self):
            return 0

        def update_timestamp(self):
            pass

        def get_pwm(self):
            return tc.CONST.PWM_MIN

    return _Drwr()


def _run_one_cycle(module_name, failed_drawers):
    """Run one iteration of the main loop, return (pwm_list, total_err_count key or None)."""
    tc = __import__(module_name)
    tm = object.__new__(tc.ThermalManagement)
    tm.log = MagicMock()
    tm.exit = threading.Event()
    tm.cmd_arg = {"verbosity": 3}
    tm.emergency = False
    tm.attention_fans = False
    tm.amb_tmp = 25
    tm.system_flow_dir = tc.CONST.UNKNOWN
    tm.sys_config = {tc.CONST.SYS_CONF_DMIN: {}}
    tm.dev_err_exclusion_conf = {
        # same structure as add_fan_drwr_sensor() builds for min_err_cnt = 2
        tc.CONST.FAN_ERR: {"name_mask": r"drwr\d+", "min_err_cnt": 2, "curr_err_cnt": 0}}
    tm.dev_obj_list = [_make_drwr(tc, "drwr{}".format(i + 1), i < failed_drawers) for i in range(DRWR_COUNT)]

    captured = {}

    def _pwm_get_max(pwm_list):
        captured.update(pwm_list)
        tm.exit.set()  # stop after the first iteration
        return tc.CONST.PWM_MIN, "none"

    tm.is_fan_tacho_init = lambda: True
    tm.is_pwm_exists = lambda: True
    tm._is_i2c_control_with_bmc = lambda: False
    tm._is_suspend = lambda: False
    tm._is_attention_fan_insertion_fail = lambda: False
    tm.start = lambda reason="": None
    tm.module_scan = lambda: None
    tm.read_file = lambda *_a, **_k: "3"
    tm._pwm_get_max = _pwm_get_max
    tm._set_pwm = lambda *_a, **_k: None

    tm.run()
    keys = [k for k in captured if k.startswith("total_err_cnt(")]
    return tc, captured, keys


@pytest.mark.parametrize("module_name", MODULES)
@pytest.mark.parametrize("failed,expected_total", [(0, None), (1, None), (2, 2), (3, 3)])
def test_fan_drawer_redundancy_err_count(module_name, failed, expected_total):
    tc, pwm_list, keys = _run_one_cycle(module_name, failed)
    if expected_total is None:
        # 0 or 1 failed drawer: redundancy holds, no PWM_MAX override
        assert keys == []
    else:
        key = "total_err_cnt({})>={}".format(expected_total, tc.CONST.TOTAL_MAX_ERR_COUNT)
        assert keys == [key]
        assert pwm_list[key] == tc.CONST.PWM_MAX
