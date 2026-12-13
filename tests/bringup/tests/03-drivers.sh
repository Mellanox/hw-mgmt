# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# DESC: Kernel drivers loaded and bound: modules, platform devices, network ports, BMC link
#
# Config: DRIVERS, I2C_DRIVERS, PLATFORM_DRIVERS, ETH_MGMT_NUM, ETH_MGMT_DRIVER,
#         BMC_PRESENT, BMC_PRESENT_ATTR, BMC_USB_IFACE, BMC_USB_DRIVER
#
# The I2C device drivers are checked per device by i2c_devices.

check_modules()
{
	local builtin m name

	bu_section "Kernel modules"
	[ -n "$DRIVERS$I2C_DRIVERS" ] || { bu_skip "no DRIVERS configured"; return; }
	awk '{ print $1 }' "$BU_PROC/modules" 2>/dev/null > "$BU_TMP/loaded"
	builtin=/lib/modules/$(uname -r)/modules.builtin
	if [ -r "$builtin" ]; then
		sed -e 's|.*/||' -e 's/\.ko$//' -e 's/-/_/g' "$builtin" > "$BU_TMP/builtin"
	else
		: > "$BU_TMP/builtin"
	fi
	for m in $I2C_DRIVERS $DRIVERS; do
		name=$(printf '%s' "$m" | tr '-' '_')
		if grep -qx "$name" "$BU_TMP/loaded"; then
			bu_pass "$m loaded"
		elif grep -qx "$name" "$BU_TMP/builtin"; then
			bu_pass "$m built in"
		elif [ -d "$BU_SYS/module/$name" ]; then
			bu_pass "$m present in $BU_SYS/module"
		else
			bu_fail "$m not loaded"
		fi
	done
}

check_platform_devices()
{
	local glob spec d drv mod found

	bu_section "Platform devices"
	bu_rows "$PLATFORM_DRIVERS" > "$BU_TMP/pdev"
	[ -s "$BU_TMP/pdev" ] || { bu_skip "no PLATFORM_DRIVERS configured"; return; }
	while IFS='|' read -r glob spec; do
		found=0
		for d in "$BU_SYS"/bus/platform/devices/$glob; do
			[ -e "$d" ] || continue
			found=1
			drv=$(bu_driver_of "$d")
			mod=''
			[ -e "$d/driver/module" ] && mod=" (module $(basename "$(readlink "$d/driver/module")"))"
			if bu_match "$drv" "$spec"; then
				bu_pass "$(basename "$d") bound to ${drv:-no driver}$mod"
			else
				bu_fail "$(basename "$d") bound to '${drv:-no driver}', expected $(bu_spec_desc "$spec")"
			fi
		done
		[ "$found" = 1 ] || bu_fail "no platform device matching '$glob'"
	done < "$BU_TMP/pdev"
}

check_eth()
{
	local n=0 names='' dev drv name

	bu_section "Management ethernet"
	[ -n "$ETH_MGMT_NUM" ] || { bu_skip "ETH_MGMT_NUM not configured"; return; }
	for dev in "$BU_SYS"/class/net/*; do
		[ -e "$dev/device" ] || continue
		name=$(basename "$dev")
		drv=$(bu_driver_of "$dev/device")
		bu_info "$name: driver ${drv:-none}, state $(bu_read "$dev/operstate"), MAC $(bu_read "$dev/address")"
		[ "$drv" = "$ETH_MGMT_DRIVER" ] || continue
		n=$((n + 1))
		names="$names $name"
	done
	if [ "$n" -eq "$ETH_MGMT_NUM" ]; then
		bu_pass "$n management ports on $ETH_MGMT_DRIVER:$names"
	else
		bu_fail "$n management ports on $ETH_MGMT_DRIVER (${names# }), expected $ETH_MGMT_NUM"
	fi
}

check_bmc()
{
	local attr="$BU_HWM/system/bmc_present" v dev drv want what

	bu_section "BMC"
	# bmc_present is the raw level of the present signal.
	if [ "$BMC_PRESENT" = 1 ]; then
		want=$BMC_PRESENT_ATTR what="BMC present"
	else
		want=$((1 - BMC_PRESENT_ATTR)) what="no BMC"
	fi
	if [ -r "$attr" ]; then
		v=$(bu_read "$attr")
		if [ "$v" = "$want" ]; then
			bu_pass "bmc_present is $v, $what"
		else
			bu_fail "bmc_present is '$v', expected $want ($what, active level $BMC_PRESENT_ATTR)"
		fi
	else
		bu_info "no $attr"
	fi
	[ "$BMC_PRESENT" = 1 ] && [ -n "$BMC_USB_IFACE" ] || return 0
	dev=$BU_SYS/class/net/$BMC_USB_IFACE
	if [ ! -e "$dev" ]; then
		bu_fail "no network interface $BMC_USB_IFACE towards the BMC"
		return
	fi
	drv=$(bu_driver_of "$dev/device")
	if bu_match "$drv" "$BMC_USB_DRIVER"; then
		bu_pass "$BMC_USB_IFACE present, driver ${drv:-none}, state $(bu_read "$dev/operstate")"
	else
		bu_fail "$BMC_USB_IFACE driver '$drv', expected $(bu_spec_desc "$BMC_USB_DRIVER")"
	fi
}

run_test()
{
	check_modules
	check_platform_devices
	check_eth
	check_bmc
}
