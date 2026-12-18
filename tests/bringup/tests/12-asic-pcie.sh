# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# DESC: ASIC PCIe link: negotiated width and generation
#
# Config: ASIC_PCI_IDS, ASIC_PCIE_WIDTH, ASIC_PCIE_GEN, ASIC_PCIE_GEN_MAX

# PCIe generation of a sysfs link speed, "16.0 GT/s PCIe" -> 4.
speed_gen()
{
	case $1 in
	2.5*) echo 1 ;;
	5*) echo 2 ;;
	8*) echo 3 ;;
	16*) echo 4 ;;
	32*) echo 5 ;;
	64*) echo 6 ;;
	128*) echo 7 ;;
	*) echo "?" ;;
	esac
}

min_of()
{
	if [ "$2" -lt "$1" ] 2>/dev/null; then echo "$2"; else echo "$1"; fi
}

# Generation of an ASIC under bring-up: its firmware starts at Gen1 and is
# raised step by step up to ASIC_PCIE_GEN_MAX, which the device and its
# upstream port must support.
check_gen_bringup()
{
	local bdf="$1" cg="$2" dg="$3" ug="$4" max="$ASIC_PCIE_GEN_MAX"

	if [ "$dg" != "?" ] && [ "$dg" -gt "$max" ]; then
		bu_fail "$bdf: capable of Gen$dg, the ASIC supports Gen$max"
	fi
	if [ -n "$ug" ] && [ "$ug" != "?" ] && [ "$ug" -lt "$max" ]; then
		bu_fail "$bdf: upstream port capable of Gen$ug only, the ASIC supports Gen$max"
	fi
	if [ "$cg" = "?" ] || [ "$cg" -gt "$max" ]; then
		bu_fail "$bdf: Gen$cg, the ASIC supports Gen$max"
	elif [ "$cg" -eq "$max" ]; then
		bu_pass "$bdf: Gen$cg, the ASIC maximum"
	else
		bu_pass "$bdf: Gen$cg, below the ASIC maximum Gen$max during the firmware bring-up"
	fi
}

run_test()
{
	local d vid did n=0 bdf cw mw cs ms cg mg dg up uw ug

	[ -n "$ASIC_PCI_IDS" ] || { bu_skip "ASIC_PCI_IDS not configured"; return; }
	[ -n "$ASIC_PCIE_WIDTH" ] || bu_info "ASIC_PCIE_WIDTH not configured, checking against the maximum only"
	if [ -n "$ASIC_PCIE_GEN" ]; then
		:
	elif [ -n "$ASIC_PCIE_GEN_MAX" ]; then
		bu_info "ASIC_PCIE_GEN not configured, accepting Gen1 to Gen$ASIC_PCIE_GEN_MAX (ASIC_PCIE_GEN_MAX)"
	else
		bu_info "ASIC_PCIE_GEN not configured, checking against the maximum only"
	fi

	for d in "$BU_SYS"/bus/pci/devices/*; do
		[ -e "$d/vendor" ] || continue
		vid=$(bu_read "$d/vendor")
		did=$(bu_read "$d/device")
		bu_in_list "$ASIC_PCI_IDS" "${vid#0x}:${did#0x}" || continue
		n=$((n + 1))
		bdf=${d##*/}
		bu_section "ASIC $bdf"
		cw=$(bu_read "$d/current_link_width")
		mw=$(bu_read "$d/max_link_width")
		cs=$(bu_read "$d/current_link_speed")
		ms=$(bu_read "$d/max_link_speed")
		if [ -z "$cw" ] || [ -z "$cs" ]; then
			bu_fail "$bdf: no link attributes in sysfs"
			continue
		fi
		cg=$(speed_gen "$cs")
		mg=$(speed_gen "$ms")
		dg=$mg
		bu_info "$bdf: x$cw Gen$cg ($cs), capable x$mw Gen$mg ($ms)"
		# The link trains at the lower capability of its two ends.
		up=$(readlink -f "$d/..")
		ug=
		uw=$(bu_read "$up/max_link_width")
		ug=$(speed_gen "$(bu_read "$up/max_link_speed")")
		if [ -n "$uw" ] && [ "$ug" != "?" ]; then
			bu_info "upstream port ${up##*/}: capable x$uw Gen$ug"
			mw=$(min_of "$mw" "$uw")
			mg=$(min_of "$mg" "$ug")
		fi

		if [ -n "$ASIC_PCIE_WIDTH" ]; then
			if [ "$cw" = "$ASIC_PCIE_WIDTH" ]; then
				bu_pass "$bdf: width x$cw"
			else
				bu_fail "$bdf: width x$cw, expected x$ASIC_PCIE_WIDTH (capable x$mw)"
			fi
		elif [ "$cw" = "$mw" ]; then
			bu_pass "$bdf: width x$cw, the maximum"
		else
			bu_fail "$bdf: width x$cw, link capable of x$mw"
		fi

		if [ -n "$ASIC_PCIE_GEN" ]; then
			if [ "$cg" = "$ASIC_PCIE_GEN" ]; then
				bu_pass "$bdf: Gen$cg"
			else
				bu_fail "$bdf: Gen$cg, expected Gen$ASIC_PCIE_GEN (capable Gen$mg)"
			fi
		elif [ -n "$ASIC_PCIE_GEN_MAX" ]; then
			check_gen_bringup "$bdf" "$cg" "$dg" "$ug"
		elif [ "$cg" = "$mg" ]; then
			bu_pass "$bdf: Gen$cg, the maximum"
		else
			bu_fail "$bdf: Gen$cg, link capable of Gen$mg"
		fi
	done
	[ "$n" -gt 0 ] || bu_fail "no ASIC on PCIe ($ASIC_PCI_IDS)"
}
