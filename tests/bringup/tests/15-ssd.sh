# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# DESC: SSD model, firmware and health reported by smartctl
#
# Config: SSD_DEVICE, SSD_MODEL, SSD_FW, SSD_CAPACITY, SSD_MAX_WEAR_PCT,
#         SSD_PCIE_WIDTH

# First non-removable NVMe or SATA disk.
find_disk()
{
	local b

	for b in "$BU_SYS"/block/nvme*n1 "$BU_SYS"/block/sd*; do
		[ -e "$b" ] || continue
		[ "$(bu_read "$b/removable")" = 1 ] && continue
		echo "$BU_DEV/${b##*/}"
		return 0
	done
	return 1
}

field()
{
	sed -n "s/^$1:[[:space:]]*//p" "$BU_TMP/smart" | head -n 1 | sed 's/[[:space:]]*$//'
}

# Raw value of an ATA SMART attribute.
ata_raw()
{
	awk -v a="$1" '$2 == a { print $10; exit }' "$BU_TMP/smart"
}

check_spec()
{
	local what="$1" val="$2" spec="$3"

	if bu_match "$val" "$spec"; then
		bu_pass "$what: ${val:-n/a}"
	else
		bu_fail "$what: '$val', expected $(bu_spec_desc "$spec")"
	fi
}

# PCIe link width of an NVMe disk, nvme0n1 -> controller nvme0 -> PCI device.
check_link()
{
	local pci cw mw

	case $1 in
	nvme*) ;;
	*) return ;;
	esac
	[ -n "$SSD_PCIE_WIDTH" ] || return
	pci="$BU_SYS/class/nvme/${1%n[0-9]*}/device"
	cw=$(bu_read "$pci/current_link_width")
	mw=$(bu_read "$pci/max_link_width")
	if [ -z "$cw" ]; then
		bu_fail "no PCIe link width in $pci"
	elif [ "$cw" = "$SSD_PCIE_WIDTH" ]; then
		bu_pass "PCIe width x$cw, $(bu_read "$pci/current_link_speed")"
	else
		bu_fail "PCIe width x$cw, expected x$SSD_PCIE_WIDTH (capable x$mw)"
	fi
}

run_test()
{
	local dev="$SSD_DEVICE" rc model fw cap health v

	bu_have smartctl || { bu_fail "smartctl not installed"; return; }
	bu_need_root "smartctl" || return
	if [ -z "$dev" ]; then
		dev=$(find_disk) || { bu_fail "no NVMe or SATA disk found"; return; }
	fi
	bu_section "smartctl -i -H -A $dev"
	smartctl -i -H -A "$dev" > "$BU_TMP/smart" 2>&1
	rc=$?
	bu_detail < "$BU_TMP/smart"

	# smartctl exit status is a bit mask, see smartctl(8).
	[ $((rc & 1)) -ne 0 ] && bu_fail "smartctl command line not accepted"
	[ $((rc & 2)) -ne 0 ] && { bu_fail "cannot open $dev"; return; }
	[ $((rc & 4)) -ne 0 ] && bu_fail "a SMART command failed or the data is corrupted"
	[ $((rc & 8)) -ne 0 ] && bu_fail "SMART status: disk failing"
	[ $((rc & 16)) -ne 0 ] && bu_fail "prefail attribute below threshold"
	[ $((rc & 32)) -ne 0 ] && bu_warn "an attribute was past its threshold in the past"
	[ $((rc & 64)) -ne 0 ] && bu_warn "the device error log has errors"
	[ $((rc & 128)) -ne 0 ] && bu_warn "the self-test log has errors"

	bu_section "Identity"
	model=$(field "Device Model")
	[ -n "$model" ] || model=$(field "Model Number")
	fw=$(field "Firmware Version")
	cap=$(field "User Capacity")
	[ -n "$cap" ] || cap=$(field "Total NVM Capacity")
	[ -n "$cap" ] || cap=$(field "Namespace 1 Size\/Capacity")
	check_spec "model" "$model" "$SSD_MODEL"
	check_spec "firmware" "$fw" "$SSD_FW"
	check_spec "capacity" "$cap" "$SSD_CAPACITY"
	check_link "${dev##*/}"

	bu_section "Health"
	health=$(sed -n 's/.*self-assessment test result:[[:space:]]*//p; s/^SMART Health Status:[[:space:]]*//p' "$BU_TMP/smart" | head -n 1)
	case $health in
	PASSED|OK) bu_pass "overall health $health" ;;
	'') bu_fail "no overall health assessment" ;;
	*) bu_fail "overall health $health" ;;
	esac

	if grep -q '^Critical Warning:' "$BU_TMP/smart"; then
		v=$(field "Critical Warning")
		if [ "$((v))" -eq 0 ] 2>/dev/null; then
			bu_pass "NVMe critical warning $v"
		else
			bu_fail "NVMe critical warning $v"
		fi
		v=$(field "Percentage Used" | tr -d '%')
		if [ -n "$v" ]; then
			if [ "$v" -le "$SSD_MAX_WEAR_PCT" ]; then
				bu_pass "wear $v% (limit $SSD_MAX_WEAR_PCT%)"
			else
				bu_fail "wear $v%, above $SSD_MAX_WEAR_PCT%"
			fi
		fi
		v=$(field "Media and Data Integrity Errors" | tr -d ',')
		if [ -n "$v" ] && [ "$v" != 0 ]; then
			bu_fail "$v media and data integrity errors"
		elif [ -n "$v" ]; then
			bu_pass "no media errors"
		fi
	else
		for v in Current_Pending_Sector Offline_Uncorrectable; do
			r=$(ata_raw "$v")
			[ -n "$r" ] || continue
			if [ "$r" = 0 ]; then
				bu_pass "$v 0"
			else
				bu_fail "$v $r"
			fi
		done
		r=$(ata_raw Reallocated_Sector_Ct)
		[ -n "$r" ] && [ "$r" != 0 ] && bu_warn "Reallocated_Sector_Ct $r"
		# Remaining life attributes, normalized value counts down from 100.
		# VALUE is zero padded, which busybox awk would read as octal.
		r=$(awk '$2 ~ /^(Percent_Lifetime_Remain|SSD_Life_Left|Wear_Leveling_Count|Media_Wearout_Indicator|Remaining_Lifetime_Perc)$/ {
			v = $4; sub(/^0+/, "", v); print $2, v + 0; exit }' "$BU_TMP/smart")
		if [ -n "$r" ]; then
			v=$((100 - ${r#* }))
			if [ "$v" -le "$SSD_MAX_WEAR_PCT" ]; then
				bu_pass "wear $v% (${r% *})"
			else
				bu_fail "wear $v% (${r% *}), above $SSD_MAX_WEAR_PCT%"
			fi
		fi
	fi
}
