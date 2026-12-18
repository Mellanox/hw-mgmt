# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# DESC: Switch ASICs enumerated on PCIe and known to hw-management
#
# Config: ASIC_NUM, ASIC_PCI_IDS, ASIC_PCI_ORDER

# PCI devices matching ASIC_PCI_IDS, one "domain:bus:dev.fn vendor:device"
# line each, in bus order.
asic_list()
{
	local d vid did id

	for d in "$BU_SYS"/bus/pci/devices/*; do
		[ -e "$d/vendor" ] || continue
		vid=$(bu_read "$d/vendor")
		did=$(bu_read "$d/device")
		id="${vid#0x}:${did#0x}"
		bu_in_list "$ASIC_PCI_IDS" "$id" && echo "${d##*/} $id"
	done | sort
}

run_test()
{
	local n i want got bdf id lsp order

	[ -n "$ASIC_NUM" ] || { bu_skip "ASIC_NUM not configured"; return; }
	[ -n "$ASIC_PCI_IDS" ] || { bu_skip "ASIC_PCI_IDS not configured"; return; }

	bu_section "PCIe enumeration"
	asic_list > "$BU_TMP/asics"
	order=$ASIC_PCI_ORDER
	[ "$order" = lspci ] && order=$(awk '{ print $1 }' "$BU_TMP/asics")
	while read -r bdf id; do
		bu_info "$bdf $id driver $(bu_driver_of "$BU_SYS/bus/pci/devices/$bdf")"
	done < "$BU_TMP/asics"
	n=$(wc -l < "$BU_TMP/asics")
	if [ "$n" -eq "$ASIC_NUM" ]; then
		bu_pass "$n ASICs found ($ASIC_PCI_IDS)"
	else
		bu_fail "$n ASICs found ($ASIC_PCI_IDS), expected $ASIC_NUM"
	fi
	if bu_have lspci; then
		lsp=0
		for id in $ASIC_PCI_IDS; do
			lsp=$((lsp + $(lspci -n -d "$id" 2>/dev/null | wc -l)))
		done
		[ "$lsp" -eq "$n" ] || bu_warn "lspci reports $lsp ASICs, sysfs $n"
	fi

	bu_section "hw-management view"
	got=$(bu_read "$BU_HWM/config/asic_num")
	if [ "$got" = "$ASIC_NUM" ]; then
		bu_pass "config/asic_num is $got"
	else
		bu_fail "config/asic_num is '${got:-missing}', expected $ASIC_NUM"
	fi
	i=1
	while [ "$i" -le "$ASIC_NUM" ]; do
		got=$(bu_read "$BU_HWM/config/asic${i}_pci_bus_id")
		want=$(printf '%s\n' $order | sed -n "${i}p")
		if [ -z "$got" ]; then
			bu_fail "config/asic${i}_pci_bus_id missing"
		elif ! grep -q -e "^$got " -e "^0000:$got " "$BU_TMP/asics"; then
			bu_fail "ASIC$i at $got per hw-management, no ASIC there"
		elif [ -n "$want" ] && [ "$got" != "$want" ] && [ "0000:$got" != "$want" ]; then
			if [ "$ASIC_PCI_ORDER" = lspci ]; then
				bu_fail "ASIC$i at $got, expected $want (ASIC$i in lspci order)"
			else
				bu_fail "ASIC$i at $got, expected $want"
			fi
		else
			bu_pass "ASIC$i at $got"
		fi
		i=$((i + 1))
	done
}
