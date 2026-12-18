# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# DESC: Board FRU EEPROMs other than the ONIE one (switch board, ...): parsed fields, distinct serial numbers
#
# Config: EEPROM_FIELDS, EEPROM_EQUAL (rows of files other than ONIE_EEPROM_DATA),
#         BOARDS_ABSENT

# Every board has its own serial number: the "Serial Number" fields of the
# EEPROM_FIELDS rows of present boards must all differ.
check_serials()
{
	local dir="$BU_HWM/eeprom" onie absent f field val dup

	onie=$(basename "$ONIE_EEPROM_DATA")
	bu_rows "$EEPROM_FIELDS" | awk -F'|' -v o="$onie" '$1 != o && $2 ~ /Serial Number/ { print $1 "|" $2 }' |
		awk '!seen[$0]++' > "$BU_TMP/serial.rows"
	[ -s "$BU_TMP/serial.rows" ] || return 0
	absent=$(bu_i2c_absent | awk -F'|' '$5 != "-" { print $5; sub(/_info$/, "_data", $5); print $5 }')
	: > "$BU_TMP/serials"
	while IFS='|' read -r f field; do
		bu_in_list "$absent" "$f" && continue
		val=$(bu_field_of "$dir/$f" "$field") || continue
		[ -n "$val" ] && printf '%s|%s\n' "$val" "$(bu_eeprom_name "$f")" >> "$BU_TMP/serials"
	done < "$BU_TMP/serial.rows"
	[ "$(wc -l < "$BU_TMP/serials")" -ge 2 ] || return 0

	bu_section "Board serial numbers"
	dup=$(awk -F'|' '{ n[$1]++; b[$1] = b[$1] ", " $2 }
		END { for (v in n) if (n[v] > 1) print v ": " substr(b[v], 3) }' "$BU_TMP/serials")
	if [ -n "$dup" ]; then
		printf '%s\n' "$dup" | while read -r f; do
			bu_warn "same serial number $f"
		done
	else
		bu_pass "$(wc -l < "$BU_TMP/serials") board serial numbers, all different"
	fi
}

run_test()
{
	if bu_check_eeprom_fields fru; then
		check_serials
		return
	fi
	bu_section "FRU EEPROM fields"
	bu_skip "no EEPROM_FIELDS row of a board FRU EEPROM"
}
