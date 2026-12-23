#!/bin/bash
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only OR BSD-3-Clause
#
# Input files shared by the DPC offline tests. Sourced, not executed.

# Write the MPS package CSV and the CRC files into directory $1.
dpc_write_fixtures()
{
	local dir="$1"

	# 15 columns: device, command, W/R, then a name/byte/value triplet for pages 0, 1, 2 and 4.
	cat > "$dir/pkg_15col.csv" <<'CSV'
Device Address,Command code,W/R,Page0.Command name,Page0.Byte,Page0.Value,Page1.Command name,Page1.Byte,Page1.Value,Page2.Command name,Page2.Byte,Page2.Value,Page4.Command name,Page4.Byte,Page4.Value
0x66,0x05,RW,MFR_RESISOR_DCR_RDSON,2,0x640A,MFR_RESISOR_DCR_RDSON,2,0x7714,,,,,,
0x66,0x1D,RW,,,,,,,MFR_PRODUCT_ID2,2,0xB816,,,
0x66,0x40,RW,,,,,,,,,,MFR_TEST_P4,2,0x1234
0x66,0xF0,RW,,,,EXPECTED_USER_CRC,2,0x2947,,,,,,
CSV
	printf '0x2947\n' > "$dir/crc_bare"
	printf '0x2947' > "$dir/crc_bare_nonl"
	printf 'crc normal 96CA\ncrc multi 1234\n' > "$dir/crc_legacy"
	printf 'not-a-crc\n' > "$dir/crc_garbage"
}
