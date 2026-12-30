#!/usr/bin/env python3
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only OR BSD-3-Clause

"""
Static consistency check for hw-management.sh connection tables.

A misspelled array name in "${name[@]}" expands to nothing in bash, so a
platform silently loses its devices (e.g. P4300 voltage monitors). Verify that
every array expanded as an argument of add_i2c_dynamic_bus_dev_connection_table
or appended to connect_table is assigned somewhere in the same file.
"""

import re
from pathlib import Path

PROJECT_ROOT = (Path(__file__).parent / ".." / "..").resolve()
HW_MGMT_SH = PROJECT_ROOT / "usr" / "usr" / "bin" / "hw-management.sh"

ASSIGNED_RE = re.compile(r"^\s*(?:local\s+|declare\s+(?:-\w+\s+)?)?(\w+)\+?=\(", re.M)
CALL_RE = re.compile(r'add_i2c_dynamic_bus_dev_connection_table\s+"\$\{(\w+)\[@\]\}"')
APPEND_RE = re.compile(r"connect_table\+=\(\$\{(\w+)\[@\]\}\)")


def _uses():
    text = HW_MGMT_SH.read_text()
    assigned = set(ASSIGNED_RE.findall(text))
    uses = {}
    for lineno, line in enumerate(text.splitlines(), 1):
        if line.lstrip().startswith("#"):
            continue
        for regex in (CALL_RE, APPEND_RE):
            for name in regex.findall(line):
                uses.setdefault(name, lineno)
    return assigned, uses


def test_connect_table_arrays_are_defined():
    assigned, uses = _uses()
    assert uses, "no connection table uses found; patterns are stale"
    undefined = {name: line for name, line in uses.items() if name not in assigned}
    assert not undefined, f"undefined connection tables (name: first line): {undefined}"
