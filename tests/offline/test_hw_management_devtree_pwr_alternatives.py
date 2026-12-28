#!/usr/bin/env python3
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only OR BSD-3-Clause

"""
Tests for the hardcoded power-board tables selected by
devtr_check_supported_system_init_alternatives() in hw-management-devtree.sh.

The real script is sourced (it only declares tables and functions) and the
real function is called with a chosen board_type/sku; the resulting
pwr_alternatives array is compared with the table it must be copied from.
"""

import subprocess
from pathlib import Path

import pytest

PROJECT_ROOT = (Path(__file__).parent / ".." / "..").resolve()
DEVTREE_SH = PROJECT_ROOT / "usr" / "usr" / "bin" / "hw-management-devtree.sh"

HARNESS = r'''
source "$1"
log_info() { :; }
devtree_json_parser=   # never take the per-SKU devtree.json path, whatever the host has installed
AMD_FRNG_CPU=test_cpu
cpu_type=$AMD_FRNG_CPU     # CPU case is a no-op, keeps the test independent of comex
board_type=$2
sku=$3
devtr_check_supported_system_init_alternatives || exit 10
declare -n expected="$4"
for key in "${!pwr_alternatives[@]}"; do
    echo "GOT|$key|${pwr_alternatives[$key]}"
done
for key in "${!expected[@]}"; do
    echo "EXP|$key|${expected[$key]}"
done
'''


def _run(board_type, sku, table):
    res = subprocess.run(["bash", "-c", HARNESS, "harness", str(DEVTREE_SH), board_type, sku, table],
                         capture_output=True, text=True, check=False)
    assert res.returncode == 0, res.stderr
    got, exp = {}, {}
    for line in res.stdout.splitlines():
        kind, key, val = line.split("|", 2)
        (got if kind == "GOT" else exp)[key] = val
    return got, exp


@pytest.mark.parametrize("board_type,sku,table", [
    ("VMOD0010", "HI173", "pwr_type4_alternatives"),   # MQM9701 (DGX), type4 power board since 8c28b434
    ("VMOD0021", "HI162", "pwr_type3_alternatives"),   # N5110LD
    ("VMOD0013", "HI174", "pwr_type4_alternatives"),   # SN5600
])
def test_pwr_alternatives_come_from_expected_table(board_type, sku, table):
    got, exp = _run(board_type, sku, table)
    assert exp, f"{table} is empty"
    assert got == exp
    assert all(v.strip() for v in got.values()), f"empty entries: {[k for k, v in got.items() if not v.strip()]}"
