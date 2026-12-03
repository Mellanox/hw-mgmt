# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# DESC: hw-management services state and hw-management init results
#
# Config: SERVICES, SERVICES_ALLOW_RESTARTS, HWMGMT_FILES

prop()
{
	sed -n "s/^$1=//p" "$BU_TMP/show"
}

check_unit()
{
	local unit="$1" want="$2" load active sub result restarts ok=0 state

	systemctl show "$unit" -p LoadState -p ActiveState -p SubState -p Result \
		-p NRestarts > "$BU_TMP/show" 2>&1
	load=$(prop LoadState)
	active=$(prop ActiveState)
	sub=$(prop SubState)
	result=$(prop Result)
	restarts=$(prop NRestarts)
	state="$active/$sub, result ${result:-n/a}"

	if [ "$load" != loaded ]; then
		if [ "$want" = inactive ]; then
			bu_pass "$unit not installed"
		else
			bu_fail "$unit not found (LoadState ${load:-unknown})"
		fi
		return
	fi
	case $want in
	running) [ "$active" = active ] && [ "$sub" = running ] && ok=1 ;;
	active) [ "$active" = active ] && ok=1 ;;
	success) [ "$active" != failed ] && [ "$result" = success ] && ok=1 ;;
	nofail) [ "$active" != failed ] && ok=1 ;;
	inactive) [ "$active" = inactive ] && ok=1 ;;
	*) bu_fail "$unit: unknown expected state '$want'"; return ;;
	esac
	if [ "$ok" = 1 ]; then
		bu_pass "$unit $state"
	else
		bu_fail "$unit $state, expected $want"
		systemctl status --no-pager -l "$unit" 2>&1 | head -n 20 | bu_detail
	fi
	if [ -n "$restarts" ] && [ "$restarts" != 0 ]; then
		if [ "$SERVICES_ALLOW_RESTARTS" = 1 ]; then
			bu_info "$unit restarted $restarts times"
		else
			bu_warn "$unit restarted $restarts times"
		fi
	fi
}

check_services()
{
	local unit want

	bu_section "Services"
	bu_rows "$SERVICES" > "$BU_TMP/units"
	[ -s "$BU_TMP/units" ] || { bu_skip "no SERVICES configured"; return; }
	if ! bu_have systemctl; then
		bu_skip "no systemd"
		return
	fi
	while IFS='|' read -r unit want; do
		check_unit "$unit" "$want"
	done < "$BU_TMP/units"

	# A failed hw-management unit that the config does not list still fails.
	systemctl list-units --all --failed --no-legend --plain 'hw-management*' 2>/dev/null |
		awk '{ print $1 }' | sed 's/\.service$//' > "$BU_TMP/failed"
	while IFS= read -r unit; do
		[ -n "$unit" ] || continue
		grep -q "^$unit|" "$BU_TMP/units" && continue
		bu_fail "$unit failed"
	done < "$BU_TMP/failed"
}

check_files()
{
	local path spec val

	bu_section "hw-management init results in $BU_HWM"
	if [ ! -d "$BU_HWM" ]; then
		bu_fail "$BU_HWM does not exist"
		return
	fi
	bu_rows "$HWMGMT_FILES" > "$BU_TMP/files"
	while IFS='|' read -r path spec; do
		if [ ! -e "$BU_HWM/$path" ]; then
			bu_fail "$path missing"
		elif [ -d "$BU_HWM/$path" ]; then
			bu_pass "$path/ present"
		elif ! val=$(bu_read "$BU_HWM/$path"); then
			bu_fail "$path unreadable"
		elif bu_match "$val" "$spec"; then
			bu_pass "$path = '$val'"
		else
			bu_fail "$path = '$val', expected $(bu_spec_desc "$spec")"
		fi
	done < "$BU_TMP/files"
}

check_inventory()
{
	local row var attr want got

	bu_section "Inventory"
	for row in PSU_NUM:hotplug_psus FAN_NUM:hotplug_fans LEAKAGE_NUM:leakage_counter; do
		var=${row%%:*}
		attr=${row#*:}
		eval "want=\$$var"
		[ -n "$want" ] || continue
		if ! got=$(bu_read "$BU_HWM/config/$attr"); then
			bu_fail "config/$attr missing, expected $want"
		elif [ "$got" = "$want" ]; then
			bu_pass "config/$attr is $got"
		else
			bu_fail "config/$attr is $got, expected $want ($var)"
		fi
	done
}

run_test()
{
	check_services
	check_files
	check_inventory
}
