# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# DESC: BIOS sub-version, version and date: bios_version.sh, dmidecode and sysfs agree and match the config
#
# Config: BIOS_VERSION_CMD, BIOS_SUBVERSION, BIOS_VERSION, BIOS_VENDOR
#
# bios_version.sh prints "BIOS Version:", "BIOS Release Date:" and "BIOS
# SubVersion:" lines; the sub-version is only known from it. A bare version,
# or a single "label: version" line, is accepted as the version.

REF=''
SRC=''

# Set REF and SRC to the first non-empty value of the "value|source" words
# $2..., FAIL for each source disagreeing with it. $1 names the value.
agree()
{
	local what=$1 v

	shift
	REF='' SRC=''
	for v; do
		[ -n "${v%%|*}" ] || continue
		if [ -z "$REF" ]; then
			REF=${v%%|*}
			SRC=${v#*|}
		elif [ "${v%%|*}" != "$REF" ]; then
			bu_fail "${v#*|} reports $what '${v%%|*}', $SRC '$REF'"
		fi
	done
	[ -n "$REF" ]
}

run_test()
{
	local cmd="$BIOS_VERSION_CMD" out="$BU_TMP/bios" has_cmd=0
	local v_cmd='' d_cmd='' sub='' v_dmi='' d_dmi='' v_sys d_sys v

	bu_section "BIOS version sources"
	v_sys=$(bu_read "$BU_DMI/bios_version")
	d_sys=$(bu_read "$BU_DMI/bios_date")
	[ -n "$v_sys" ] && bu_info "sysfs: version $v_sys, date ${d_sys:-none}"
	if [ -n "$cmd" ] && bu_have "$cmd"; then
		has_cmd=1
		$cmd > "$out" 2> "$BU_TMP/err"
		bu_detail < "$out"
		if v_cmd=$(bu_field_of "$out" "BIOS Version"); then
			d_cmd=$(bu_field_of "$out" "BIOS Release Date")
			sub=$(bu_field_of "$out" "BIOS SubVersion")
		else
			v_cmd=$(sed -n '/[^[:space:]]/{s/^.*:[[:space:]]*//;s/[[:space:]]*$//;p;q;}' "$out")
		fi
		if [ -n "$v_cmd" ]; then
			bu_info "$cmd: version $v_cmd, date ${d_cmd:-none}, sub-version ${sub:-none}"
		else
			bu_fail "$cmd returned nothing"
			bu_detail < "$BU_TMP/err"
		fi
	else
		bu_info "${cmd:-bios version command} not available"
	fi
	if bu_have dmidecode && bu_is_root; then
		v_dmi=$(dmidecode -s bios-version 2>/dev/null | sed 's/[[:space:]]*$//')
		d_dmi=$(dmidecode -s bios-release-date 2>/dev/null | sed 's/[[:space:]]*$//')
		bu_info "dmidecode: version ${v_dmi:-none}, date ${d_dmi:-none}"
	fi

	bu_section "Expected"
	if [ "$has_cmd" = 0 ]; then
		if [ "$BIOS_SUBVERSION" = "?" ]; then
			bu_info "no BIOS sub-version, ${cmd:-BIOS_VERSION_CMD} not available"
		else
			bu_fail "no BIOS sub-version, ${cmd:-BIOS_VERSION_CMD} not available"
		fi
	elif bu_match "$sub" "$BIOS_SUBVERSION"; then
		[ -n "$sub" ] && bu_pass "BIOS sub-version $sub ($cmd)"
	elif [ -z "$sub" ]; then
		bu_fail "$cmd reports no BIOS SubVersion, expected $(bu_spec_desc "$BIOS_SUBVERSION")"
	else
		bu_fail "BIOS sub-version $sub ($cmd), expected $(bu_spec_desc "$BIOS_SUBVERSION")"
	fi

	if agree version "$v_cmd|$cmd" "$v_dmi|dmidecode" "$v_sys|sysfs"; then
		if bu_match "$REF" "$BIOS_VERSION"; then
			bu_pass "BIOS version $REF ($SRC)"
		else
			bu_fail "BIOS version $REF ($SRC), expected $(bu_spec_desc "$BIOS_VERSION")"
		fi
	else
		bu_fail "no BIOS version source"
	fi
	agree date "$d_cmd|$cmd" "$d_dmi|dmidecode" "$d_sys|sysfs" && bu_info "BIOS date $REF ($SRC)"
	v=$(bu_read "$BU_DMI/bios_vendor")
	if bu_match "$v" "$BIOS_VENDOR"; then
		[ -n "$v" ] && bu_pass "BIOS vendor $v"
	else
		bu_fail "BIOS vendor '$v', expected $(bu_spec_desc "$BIOS_VENDOR")"
	fi
	return 0
}
