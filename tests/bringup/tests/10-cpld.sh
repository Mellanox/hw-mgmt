# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# DESC: CPLD count and versions: config/cpld_num, system/cpld and per CPLD attributes
#
# Config: CPLD_NUM, CPLD_BOARDS, CPLD_EXPECT, BOARDS_ABSENT

# Board of CPLD $1 if it is absent.
absent_board()
{
	local b

	# shellcheck disable=SC2086
	set -- "$1" $CPLD_BOARDS
	[ "$#" -gt "$1" ] || return 1
	shift "$1"
	b=$1
	bu_board_absent "$b" && echo "$b"
}

run_test()
{
	local sys="$BU_HWM/system" v n i pn ver min tok want idx spec_pn spec_ver spec_min what val spec board

	[ -n "$CPLD_NUM" ] || { bu_skip "CPLD_NUM not configured"; return; }

	bu_section "CPLD count"
	v=$(bu_read "$BU_HWM/config/cpld_num")
	if [ "$v" = "$CPLD_NUM" ]; then
		bu_pass "config/cpld_num is $v"
	else
		bu_fail "config/cpld_num is '${v:-missing}', expected $CPLD_NUM"
	fi

	if ! v=$(bu_read "$sys/cpld"); then
		bu_fail "no system/cpld"
		v=
	fi
	bu_info "system/cpld: $v"
	# Busybox awk reads numbers with a leading 0 as octal.
	printf '%s\n' "$v" | tr '_' '\n' | awk '
		function dec(s) { sub(/^0+/, "", s); return s + 0 }
		/^CPLD[0-9]+$/ { pn = dec(substr($0, 5)); next }
		/^REV[0-9][0-9][0-9][0-9]$/ { print pn, dec(substr($0, 4, 2)), dec(substr($0, 6, 2)) }
	' > "$BU_TMP/tokens"
	n=$(wc -l < "$BU_TMP/tokens")
	if [ "$n" -eq "$CPLD_NUM" ]; then
		bu_pass "system/cpld lists $n CPLDs"
	else
		bu_fail "system/cpld lists $n CPLDs, expected $CPLD_NUM"
	fi

	bu_section "Per CPLD attributes"
	i=1
	while [ "$i" -le "$CPLD_NUM" ]; do
		pn=$(bu_read "$sys/cpld${i}_pn")
		ver=$(bu_read "$sys/cpld${i}_version")
		min=$(bu_read "$sys/cpld${i}_version_min")
		if [ -z "$pn" ] || [ -z "$ver" ]; then
			bu_fail "CPLD$i: cpld${i}_pn '${pn}' or cpld${i}_version '${ver}' missing"
			i=$((i + 1))
			continue
		fi
		if board=$(absent_board "$i"); then
			bu_info "CPLD$i: board $board absent, PN $pn, version $ver, minor ${min:-n/a}"
		else
			bu_pass "CPLD$i: PN $pn, version $ver, minor ${min:-n/a}"
		fi
		tok=$(sed -n "${i}p" "$BU_TMP/tokens")
		want=$(echo "$pn $ver ${min:-0}" | awk '
			function dec(s) { sub(/^0+/, "", s); return s + 0 }
			{ print dec($1), dec($2), dec($3) }')
		[ "$tok" = "$want" ] ||
			bu_fail "CPLD$i: system/cpld has '$tok' (pn ver min), attributes say '$want'"
		i=$((i + 1))
	done
	if [ -e "$sys/cpld${i}_version" ]; then
		bu_fail "cpld${i}_version exists, more CPLDs than the $CPLD_NUM expected"
	fi

	bu_rows "$CPLD_EXPECT" > "$BU_TMP/expect"
	[ -s "$BU_TMP/expect" ] || return 0
	bu_section "Expected versions"
	while IFS='|' read -r idx spec_pn spec_ver spec_min; do
		if board=$(absent_board "$idx"); then
			bu_info "CPLD$idx: board $board absent, not checked"
			continue
		fi
		pn=$(bu_read "$sys/cpld${idx}_pn")
		ver=$(bu_read "$sys/cpld${idx}_version")
		min=$(bu_read "$sys/cpld${idx}_version_min")
		for v in "pn|$pn|$spec_pn" "version|$ver|$spec_ver" "minor version|$min|$spec_min"; do
			IFS='|' read -r what val spec <<EOF
$v
EOF
			[ -n "$spec" ] || continue
			if bu_match "$val" "$spec"; then
				bu_pass "CPLD$idx $what $val"
			else
				bu_fail "CPLD$idx $what '$val', expected $(bu_spec_desc "$spec")"
			fi
		done
	done < "$BU_TMP/expect"
}
