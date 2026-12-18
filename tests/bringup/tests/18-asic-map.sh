# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# DESC: ASIC numbering: geographical address reported by flint against the hw-management ASIC PCI addresses
#
# Config: ASIC_NUM, ASIC_PCI_IDS, ASIC_PCI_ORDER, MST_CMD, FLINT_CMDS, FLINT_TIMEOUT
#
# An ASIC reads its geographical address (GA, 0 based) from the board, ASIC
# number N (1 based) is GA N-1. "mst status" maps the /dev/mst devices to
# PCI addresses, "flint -d <mst device> q full" reports the GA.

# PCI address with its domain.
full_bdf()
{
	case $1 in
	*:*:*) printf '%s\n' "$1" | tr 'A-F' 'a-f' ;;
	*) printf '0000:%s\n' "$1" | tr 'A-F' 'a-f' ;;
	esac
}

# "bdf device" for each PCI function of "mst status", the first device
# listed for it (pciconf).
mst_devices()
{
	awk '
		$1 ~ /^\/dev\/mst\// { dev = $1; next }
		dev != "" && match($0, /domain:bus:dev\.fn=[0-9a-fA-F:.]+/) {
			bdf = tolower(substr($0, RSTART + 18, RLENGTH - 18))
			if (!(bdf in seen))
				print bdf, dev
			seen[bdf] = 1
			dev = ""
		}' "$1"
}

asic_list()
{
	local d vid did

	for d in "$BU_SYS"/bus/pci/devices/*; do
		[ -e "$d/vendor" ] || continue
		vid=$(bu_read "$d/vendor")
		did=$(bu_read "$d/device")
		bu_in_list "$ASIC_PCI_IDS" "${vid#0x}:${did#0x}" && echo "${d##*/}"
	done | sort
}

query_ga()
{
	local flint="$1" bdf="$2" dev="$3" out="$4" ga num

	printf '        $ %s -d %s q full\n' "$flint" "$dev"
	if ! bu_timeout "$FLINT_TIMEOUT" "$flint" -d "$dev" q full < /dev/null > "$out" 2>&1; then
		bu_detail < "$out"
		bu_fail "$bdf: $flint query of $dev failed"
		return
	fi
	bu_detail < "$out"
	ga=$(sed -n 's/^Geographical Address:[[:space:]]*//p' "$out" | head -n 1 | sed 's/[[:space:]]*$//')
	num=$(printf '%s\n' "$ga" | sed -n 's/^ASIC[[:space:]]*0*\([0-9][0-9]*\)$/\1/p')
	if [ -z "$num" ]; then
		bu_fail "$bdf: no geographical address in the $flint output ('${ga:-missing}')"
	elif [ "$num" -ge "$ASIC_NUM" ]; then
		bu_fail "$bdf: geographical address $num, expected 0..$((ASIC_NUM - 1))"
	else
		bu_pass "$bdf ($dev): geographical address $num, ASIC$((num + 1))"
		echo "$((num + 1)) $bdf" >> "$BU_TMP/map"
	fi
}

run_test()
{
	local flint='' c bdf dev n=0 i got want dup order='' strip=1 expect

	[ -n "$ASIC_NUM" ] || { bu_skip "ASIC_NUM not configured"; return; }
	[ -n "$ASIC_PCI_IDS" ] || { bu_skip "ASIC_PCI_IDS not configured"; return; }
	for c in $FLINT_CMDS; do
		bu_have "$c" && { flint=$c; break; }
	done
	[ -n "$flint" ] || { bu_fail "none of $FLINT_CMDS installed"; return; }
	bu_need_root "flint" || return

	asic_list > "$BU_TMP/asics"
	[ -s "$BU_TMP/asics" ] || { bu_fail "no ASIC on PCIe ($ASIC_PCI_IDS)"; return; }
	expect=$ASIC_PCI_ORDER
	[ "$expect" = lspci ] && expect=$(cat "$BU_TMP/asics")

	bu_section "MST devices"
	: > "$BU_TMP/mst"
	if [ -n "$MST_CMD" ] && bu_have "$MST_CMD"; then
		bu_cmd_log "$MST_CMD" start || { bu_fail "$MST_CMD start failed"; return; }
		bu_cmd_log "$MST_CMD" status
		cp "$BU_TMP/.cmd_out" "$BU_TMP/status"
		mst_devices "$BU_TMP/status" > "$BU_TMP/mst"
		bu_info "$(wc -l < "$BU_TMP/mst") PCI functions with an MST device"
	else
		bu_info "${MST_CMD:-mst} not installed, $flint queries the PCI address"
	fi

	bu_section "Geographical addresses"
	: > "$BU_TMP/map"
	while read -r bdf; do
		n=$((n + 1))
		if [ -n "$MST_CMD" ] && bu_have "$MST_CMD"; then
			dev=$(awk -v b="$(full_bdf "$bdf")" '$1 == b { print $2; exit }' "$BU_TMP/mst")
			if [ -z "$dev" ]; then
				bu_fail "$bdf: no MST device in '$MST_CMD status'"
				continue
			fi
		else
			dev=$bdf
		fi
		query_ga "$flint" "$bdf" "$dev" "$BU_TMP/q.$n"
	done < "$BU_TMP/asics"

	bu_section "ASIC numbering"
	dup=$(awk '{ n[$1]++; b[$1] = b[$1] " " $2 } END { for (k in n) if (n[k] > 1) print "ASIC" k ":" b[k] }' "$BU_TMP/map")
	[ -z "$dup" ] || bu_fail "same geographical address on several ASICs: $dup"
	i=1
	while [ "$i" -le "$ASIC_NUM" ]; do
		bdf=$(awk -v i="$i" '$1 == i { print $2; exit }' "$BU_TMP/map")
		if [ -z "$bdf" ]; then
			bu_fail "no ASIC reports geographical address $((i - 1)) (ASIC$i)"
			order="$order ?"
			i=$((i + 1))
			continue
		fi
		case $bdf in 0000:*) ;; *) strip=0 ;; esac
		order="$order $bdf"
		got=$(bu_read "$BU_HWM/config/asic${i}_pci_bus_id")
		if [ -z "$got" ]; then
			bu_fail "ASIC$i at $bdf, config/asic${i}_pci_bus_id missing"
		elif [ "$(full_bdf "$got")" = "$bdf" ]; then
			bu_pass "ASIC$i at $bdf, as config/asic${i}_pci_bus_id"
		else
			bu_fail "ASIC$i at $bdf, config/asic${i}_pci_bus_id says $got"
		fi
		want=$(printf '%s\n' $expect | sed -n "${i}p")
		if [ -n "$want" ] && [ "$(full_bdf "$want")" != "$bdf" ]; then
			bu_fail "ASIC$i at $bdf, ASIC_PCI_ORDER=$ASIC_PCI_ORDER expects $want"
		fi
		i=$((i + 1))
	done
	if [ "${order# }" = "$(tr '\n' ' ' < "$BU_TMP/asics" | sed 's/ $//')" ]; then
		bu_info "ASICs numbered in lspci order"
	fi
	[ "$strip" = 1 ] && order=$(printf '%s' "$order" | sed 's/ 0000:/ /g')
	bu_info "measured ASIC_PCI_ORDER=\"${order# }\""
}
