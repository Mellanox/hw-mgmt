# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# DESC: ONIE EEPROM programming with dd: write protection, write and verify, restore
# TAGS: write
#
# Config: ONIE_EEPROM_RAW, ONIE_EEPROM_WP_ATTR, ONIE_EEPROM_SCRATCH_OFFSET,
#         ONIE_EEPROM_SCRATCH_LEN, ONIE_EEPROM_IMAGE, ONIE_EEPROM_KEEP, ONIE_TLV_MAX
#
# By default a scratch area past the TLV data is written and restored, the
# TLV content is never touched. With ONIE_EEPROM_IMAGE the whole image is
# programmed, then the original content is restored unless ONIE_EEPROM_KEEP=1.
# A full backup is kept in the output directory.

EE=
WP=
WP_ORIG=
BACKUP=
SCR_OFF=
SCR_ORIG=
DIRTY=0

ee_size()
{
	local s

	s=$(stat -L -c %s "$1" 2>/dev/null)
	[ -n "$s" ] && [ "$s" -gt 0 ] && { echo "$s"; return; }
	wc -c < "$1" | tr -d ' '
}

# Binary file $2 from the decimal byte list $1.
bytes_to_file()
{
	local fmt

	fmt=$(printf '%s\n' $1 | awk '{ printf "\\%03o", $1 }')
	# shellcheck disable=SC2059
	printf "$fmt" > "$2"
}

ee_write()
{
	dd if="$2" of="$EE" bs=1 seek="$1" conv=notrunc 2>"$BU_TMP/dd.err"
}

set_wp()
{
	echo "$1" > "$WP" 2>/dev/null && [ "$(bu_read "$WP")" = "$1" ]
}

cleanup()
{
	if [ "$DIRTY" = 1 ] && [ -n "$SCR_ORIG" ]; then
		[ -n "$WP" ] && set_wp 0
		bytes_to_file "$SCR_ORIG" "$BU_TMP/orig.bin"
		ee_write "$SCR_OFF" "$BU_TMP/orig.bin"
		DIRTY=0
		echo "  INFO  scratch area restored"
	fi
	if [ "$DIRTY" = 2 ] && [ -s "$BACKUP" ]; then
		[ -n "$WP" ] && set_wp 0
		dd if="$BACKUP" of="$EE" bs=256 conv=notrunc 2>/dev/null
		DIRTY=0
		echo "  INFO  EEPROM content restored from $BACKUP"
	fi
	if [ -n "$WP" ] && [ -n "$WP_ORIG" ] && [ "$(bu_read "$WP")" != "$WP_ORIG" ]; then
		set_wp "$WP_ORIG"
		echo "  INFO  write protection restored to $WP_ORIG"
	fi
}

check_wp_blocks()
{
	local pattern="$1" got

	bu_section "Write protected"
	if ! set_wp 1; then
		bu_fail "cannot set $ONIE_EEPROM_WP_ATTR to 1"
		return
	fi
	DIRTY=1
	ee_write "$SCR_OFF" "$BU_TMP/pattern.bin"
	got=$(bu_peek "$EE" "$SCR_OFF" "$ONIE_EEPROM_SCRATCH_LEN")
	if [ "$got" = "$SCR_ORIG" ]; then
		bu_pass "write ignored while $ONIE_EEPROM_WP_ATTR=1"
		DIRTY=0
	elif [ "$got" = "$pattern" ]; then
		bu_fail "EEPROM written although $ONIE_EEPROM_WP_ATTR=1"
	else
		bu_fail "EEPROM content changed while protected: $got"
	fi
}

scratch_test()
{
	local size="$1" tlv_end="$2" floor pattern got

	floor=$tlv_end
	[ "$floor" -lt "$ONIE_TLV_MAX" ] && floor=$ONIE_TLV_MAX
	SCR_OFF=${ONIE_EEPROM_SCRATCH_OFFSET:-$((size - ONIE_EEPROM_SCRATCH_LEN))}
	if [ "$SCR_OFF" -lt "$floor" ] || [ $((SCR_OFF + ONIE_EEPROM_SCRATCH_LEN)) -gt "$size" ]; then
		bu_fail "scratch area $SCR_OFF+$ONIE_EEPROM_SCRATCH_LEN overlaps the TLV area (< $floor) or the end ($size)"
		return
	fi
	if [ "$ONIE_EEPROM_SCRATCH_LEN" -gt 128 ]; then
		bu_fail "ONIE_EEPROM_SCRATCH_LEN above 128"
		return
	fi
	SCR_ORIG=$(bu_peek "$EE" "$SCR_OFF" "$ONIE_EEPROM_SCRATCH_LEN")
	bu_info "scratch area at $SCR_OFF, $ONIE_EEPROM_SCRATCH_LEN bytes: $SCR_ORIG"
	# Every pattern byte differs from the original one.
	pattern=$(printf '%s\n' $SCR_ORIG | awk '{ printf "%s%d", (NR > 1 ? " " : ""), ($1 + 90 + NR) % 256 }')
	bytes_to_file "$pattern" "$BU_TMP/pattern.bin"

	if [ -n "$WP" ]; then
		check_wp_blocks "$pattern"
		cleanup
		bu_section "Write enabled"
		if ! set_wp 0; then
			bu_fail "cannot set $ONIE_EEPROM_WP_ATTR to 0"
			return
		fi
		bu_pass "$ONIE_EEPROM_WP_ATTR set to 0"
	else
		bu_section "Write"
	fi
	DIRTY=1
	if ! ee_write "$SCR_OFF" "$BU_TMP/pattern.bin"; then
		bu_fail "dd write failed: $(cat "$BU_TMP/dd.err")"
	fi
	got=$(bu_peek "$EE" "$SCR_OFF" "$ONIE_EEPROM_SCRATCH_LEN")
	if [ "$got" = "$pattern" ]; then
		bu_pass "pattern written and read back"
	else
		bu_fail "read back '$got', wrote '$pattern'"
	fi

	bu_section "Restore"
	bytes_to_file "$SCR_ORIG" "$BU_TMP/orig.bin"
	ee_write "$SCR_OFF" "$BU_TMP/orig.bin"
	got=$(bu_peek "$EE" "$SCR_OFF" "$ONIE_EEPROM_SCRATCH_LEN")
	if [ "$got" = "$SCR_ORIG" ]; then
		DIRTY=0
		bu_pass "original scratch content restored"
	else
		bu_fail "scratch area reads '$got' after restore"
	fi
}

image_test()
{
	local size="$1" isize

	bu_section "Program $ONIE_EEPROM_IMAGE"
	[ -r "$ONIE_EEPROM_IMAGE" ] || { bu_fail "cannot read $ONIE_EEPROM_IMAGE"; return; }
	isize=$(wc -c < "$ONIE_EEPROM_IMAGE" | tr -d ' ')
	[ "$isize" -le "$size" ] || { bu_fail "image of $isize bytes larger than the EEPROM ($size)"; return; }
	if [ -n "$WP" ] && ! set_wp 0; then
		bu_fail "cannot set $ONIE_EEPROM_WP_ATTR to 0"
		return
	fi
	DIRTY=2
	if ! dd if="$ONIE_EEPROM_IMAGE" of="$EE" bs=256 conv=notrunc 2>"$BU_TMP/dd.err"; then
		bu_fail "dd write failed: $(cat "$BU_TMP/dd.err")"
	fi
	dd if="$EE" of="$BU_TMP/readback.bin" bs=256 count=$(((isize + 255) / 256)) 2>/dev/null
	head -c "$isize" "$BU_TMP/readback.bin" > "$BU_TMP/readback.cut"
	if cmp -s "$ONIE_EEPROM_IMAGE" "$BU_TMP/readback.cut"; then
		bu_pass "$isize bytes programmed and verified"
	else
		bu_fail "read back differs from the image"
	fi
	bu_tlv_decode "$BU_TMP/readback.bin" > "$BU_TMP/tlv.new"
	bu_detail < "$BU_TMP/tlv.new"
	if [ "$(awk -F'\t' '$1 == "CRC" { print $2 }' "$BU_TMP/tlv.new")" = ok ]; then
		bu_pass "programmed image has a valid TLV CRC"
	else
		bu_fail "programmed image has no valid TLV CRC"
	fi
	if [ "$ONIE_EEPROM_KEEP" = 1 ]; then
		DIRTY=0
		bu_info "new image kept, original saved in $BACKUP"
	fi
}

run_test()
{
	local size tlv_end

	bu_need_root "EEPROM programming" || return
	EE=$(readlink -f "$ONIE_EEPROM_RAW")
	[ -e "$EE" ] || { bu_fail "no EEPROM at $ONIE_EEPROM_RAW"; return; }
	if [ -n "$ONIE_EEPROM_WP_ATTR" ]; then
		WP=$BU_HWM/system/$ONIE_EEPROM_WP_ATTR
		WP_ORIG=$(bu_read "$WP") || { bu_fail "no write protection attribute $WP"; return; }
		bu_info "$ONIE_EEPROM_WP_ATTR is $WP_ORIG"
	else
		bu_info "no write protection control configured"
	fi
	size=$(ee_size "$EE")
	bu_info "EEPROM $EE, $size bytes"

	bu_section "Backup"
	BACKUP=$BU_OUT/onie-eeprom-backup.bin
	trap cleanup EXIT
	trap 'cleanup; exit 1' INT TERM
	if ! dd if="$EE" of="$BACKUP" bs=256 2>"$BU_TMP/dd.err" || [ ! -s "$BACKUP" ]; then
		bu_fail "backup failed: $(cat "$BU_TMP/dd.err")"
		return
	fi
	bu_pass "backup of $(wc -c < "$BACKUP" | tr -d ' ') bytes in $BACKUP"
	bu_tlv_decode "$BACKUP" > "$BU_TMP/tlv"
	tlv_end=$(awk -F'\t' '$1 == "END" { print $2 }' "$BU_TMP/tlv")
	if [ -z "$tlv_end" ]; then
		bu_fail "no valid TLV data in the EEPROM, refusing to write"
		return
	fi

	if bu_ask "Program the ONIE EEPROM $EE?"; then :; elif [ $? -eq 1 ]; then
		bu_skip "operator declined"
		return
	fi

	scratch_test "$size" "$tlv_end"
	cleanup
	if [ -n "$ONIE_EEPROM_IMAGE" ]; then
		image_test "$size"
		cleanup
	fi

	bu_section "Final check"
	dd if="$EE" of="$BU_TMP/final.bin" bs=256 2>/dev/null
	if [ "$ONIE_EEPROM_KEEP" = 1 ] && [ -n "$ONIE_EEPROM_IMAGE" ]; then
		:
	elif cmp -s "$BACKUP" "$BU_TMP/final.bin"; then
		bu_pass "EEPROM content identical to the backup"
	else
		bu_fail "EEPROM differs from the backup $BACKUP, restore with: dd if=$BACKUP of=$EE bs=256 conv=notrunc"
	fi
	if [ -n "$WP" ]; then
		if [ "$(bu_read "$WP")" = "$WP_ORIG" ]; then
			bu_pass "$ONIE_EEPROM_WP_ATTR back to $WP_ORIG"
		else
			bu_fail "$ONIE_EEPROM_WP_ATTR is $(bu_read "$WP"), was $WP_ORIG"
		fi
	fi
	trap - EXIT INT TERM
}
