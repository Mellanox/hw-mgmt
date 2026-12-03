# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# DESC: ONIE EEPROM customization: parsed vpd_data fields, raw TLV image and CRC, FRU template layout
#
# Config: EEPROM_FIELDS, EEPROM_EQUAL, BOARDS_ABSENT, ONIE_EEPROM_RAW, ONIE_EEPROM_DATA,
#         ONIE_TLV_REQUIRED, ONIE_TLV_MAX, ONIE_LAYOUT

check_fields()
{
	bu_check_eeprom_fields onie && return
	bu_section "ONIE EEPROM fields"
	bu_skip "no EEPROM_FIELDS row of $(basename "$ONIE_EEPROM_DATA")"
}

check_raw()
{
	local raw="$ONIE_EEPROM_RAW" data="$ONIE_EEPROM_DATA" code name val dval st stored calc tlv_end n

	bu_section "Raw ONIE EEPROM $raw"
	[ -n "$raw" ] || { bu_skip "ONIE_EEPROM_RAW not set"; return; }
	bu_need_root "reading the raw EEPROM" || return
	[ -e "$raw" ] || { bu_fail "no raw EEPROM at $raw"; return; }

	# Read in 256 byte blocks, a single large read of an at24 sysfs file may
	# return short.
	dd if="$raw" of="$BU_TMP/onie.bin" bs=256 count=$((ONIE_TLV_MAX / 256)) 2>/dev/null
	[ -s "$BU_TMP/onie.bin" ] || { bu_fail "cannot read $raw"; return; }
	bu_tlv_decode "$BU_TMP/onie.bin" > "$BU_TMP/tlv"
	bu_detail < "$BU_TMP/tlv"

	awk -F'\t' '$1 == "ERR" { print $2 }' "$BU_TMP/tlv" > "$BU_TMP/err"
	while IFS= read -r m; do
		bu_fail "TLV: $m"
	done < "$BU_TMP/err"
	awk -F'\t' '$1 == "CRC" { print $2, $3, $4 }' "$BU_TMP/tlv" > "$BU_TMP/crc"
	if read -r st stored calc < "$BU_TMP/crc"; then
		if [ "$st" = ok ]; then
			bu_pass "TLV CRC-32 $stored is correct"
		else
			bu_fail "TLV CRC-32 is $stored, computed $calc"
		fi
	fi
	tlv_end=$(awk -F'\t' '$1 == "END" { print $2 }' "$BU_TMP/tlv")
	[ -n "$tlv_end" ] && bu_info "TLV area ends at offset $tlv_end"

	awk -F'\t' '$1 == "TLV" { print $2 }' "$BU_TMP/tlv" > "$BU_TMP/codes"
	for code in $ONIE_TLV_REQUIRED; do
		if grep -qx "$code" "$BU_TMP/codes"; then
			bu_pass "TLV $code present"
		else
			bu_fail "TLV $code missing"
		fi
	done
	sort "$BU_TMP/codes" | uniq -d > "$BU_TMP/dup"
	while IFS= read -r code; do
		[ "$code" = 0xfd ] || bu_warn "TLV $code appears more than once"
	done < "$BU_TMP/dup"

	# The raw image and the parsed vpd_data must tell the same story.
	[ -s "$data" ] || return
	n=0
	awk -F'\t' '$1 == "TLV" && $2 != "0xfd" && $2 != "0xfe" { print $2 "|" $3 "|" $4 }' \
		"$BU_TMP/tlv" > "$BU_TMP/tlv_fields"
	while IFS='|' read -r code name val; do
		dval=$(bu_field_of "$data" "$name") || continue
		n=$((n + 1))
		if bu_same_value "$val" "$dval"; then
			bu_pass "vpd_data '$name' matches the raw TLV"
		else
			bu_fail "vpd_data '$name' is '$dval', raw TLV $code holds '$val'"
		fi
	done < "$BU_TMP/tlv_fields"
	[ "$n" -gt 0 ] || bu_warn "no raw TLV field found in $data"
}

check_layout()
{
	local need verdict msg

	bu_section "ONIE EEPROM layout"
	bu_rows "$ONIE_LAYOUT" > "$BU_TMP/layout"
	[ -s "$BU_TMP/layout" ] || { bu_skip "no ONIE_LAYOUT configured"; return; }
	bu_need_root "reading the raw EEPROM" || return
	[ -e "$ONIE_EEPROM_RAW" ] || { bu_fail "no raw EEPROM at $ONIE_EEPROM_RAW"; return; }
	need=$(awk -F'|' '$1 + $2 > n { n = $1 + $2 } END { print n + 0 }' "$BU_TMP/layout")
	dd if="$ONIE_EEPROM_RAW" bs=256 count=$(((need + 255) / 256)) 2>/dev/null |
		od -An -v -tu1 > "$BU_TMP/layout.bytes"
	awk -f "$BU_DIR/lib/onie_layout.awk" "$BU_TMP/layout" "$BU_TMP/layout.bytes" > "$BU_TMP/layout.out"
	while IFS="$(printf '\t')" read -r verdict msg; do
		case $verdict in
		PASS) bu_pass "$msg" ;;
		FAIL) bu_fail "$msg" ;;
		*) bu_info "$msg" ;;
		esac
	done < "$BU_TMP/layout.out"
}

run_test()
{
	bu_section "Parsed ONIE EEPROM $ONIE_EEPROM_DATA"
	if [ -s "$ONIE_EEPROM_DATA" ]; then
		bu_pass "$ONIE_EEPROM_DATA present"
		bu_detail < "$ONIE_EEPROM_DATA"
	else
		bu_fail "$ONIE_EEPROM_DATA missing or empty"
	fi
	check_fields
	check_raw
	check_layout
}
