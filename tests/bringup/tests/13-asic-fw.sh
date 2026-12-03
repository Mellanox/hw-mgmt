# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# DESC: ASIC firmware version and PSID queried by flint
#
# Config: ASIC_PCI_IDS, ASIC_FW_VERSION, ASIC_FW_PSID, FLINT_CMDS, FLINT_TIMEOUT

flint_field()
{
	sed -n "s/^$1:[[:space:]]*//p" "$2" | head -n 1 | sed 's/[[:space:]]*$//'
}

run_test()
{
	local flint='' c d vid did bdf n=0 ver psid first_ver='' first_psid=''

	[ -n "$ASIC_PCI_IDS" ] || { bu_skip "ASIC_PCI_IDS not configured"; return; }
	for c in $FLINT_CMDS; do
		bu_have "$c" && { flint=$c; break; }
	done
	[ -n "$flint" ] || { bu_fail "none of $FLINT_CMDS installed"; return; }
	bu_need_root "flint" || return

	for d in "$BU_SYS"/bus/pci/devices/*; do
		[ -e "$d/vendor" ] || continue
		vid=$(bu_read "$d/vendor")
		did=$(bu_read "$d/device")
		bu_in_list "$ASIC_PCI_IDS" "${vid#0x}:${did#0x}" || continue
		n=$((n + 1))
		bdf=${d##*/}
		bu_section "ASIC $bdf"
		printf '        $ %s -d %s q\n' "$flint" "$bdf"
		if ! bu_timeout "$FLINT_TIMEOUT" "$flint" -d "$bdf" q > "$BU_TMP/q.$n" 2>&1; then
			bu_detail < "$BU_TMP/q.$n"
			bu_fail "$bdf: $flint query failed"
			continue
		fi
		bu_detail < "$BU_TMP/q.$n"
		ver=$(flint_field "FW Version" "$BU_TMP/q.$n")
		psid=$(flint_field "PSID" "$BU_TMP/q.$n")
		if [ -z "$ver" ]; then
			bu_fail "$bdf: no FW Version in the $flint output"
		elif bu_match "$ver" "$ASIC_FW_VERSION"; then
			bu_pass "$bdf: FW $ver"
		else
			bu_fail "$bdf: FW $ver, expected $(bu_spec_desc "$ASIC_FW_VERSION")"
		fi
		if bu_match "$psid" "$ASIC_FW_PSID"; then
			bu_pass "$bdf: PSID ${psid:-n/a}"
		else
			bu_fail "$bdf: PSID '$psid', expected $(bu_spec_desc "$ASIC_FW_PSID")"
		fi
		if [ -z "$first_ver" ]; then
			first_ver=$ver
			first_psid=$psid
		else
			[ "$ver" = "$first_ver" ] || bu_fail "$bdf: FW $ver differs from the first ASIC ($first_ver)"
			[ "$psid" = "$first_psid" ] || bu_warn "$bdf: PSID $psid differs from the first ASIC ($first_psid)"
		fi
	done
	[ "$n" -gt 0 ] || bu_fail "no ASIC on PCIe ($ASIC_PCI_IDS)"
}
