# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# DESC: Board FRU EEPROMs other than the ONIE one (switch board, ...): parsed fields
#
# Config: EEPROM_FIELDS, EEPROM_EQUAL (rows of files other than ONIE_EEPROM_DATA),
#         BOARDS_ABSENT

run_test()
{
	bu_check_eeprom_fields fru && return
	bu_section "FRU EEPROM fields"
	bu_skip "no EEPROM_FIELDS row of a board FRU EEPROM"
}
