# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# DESC: BMC connectivity over USB: usb0 gadget, link, IPv4 address, ping and Redfish service root
#
# Config: BMC_PRESENT, BMC_USB_IFACE, BMC_USB_DRIVER, BMC_USB_ID, BMC_IP, BMC_PING_COUNT,
#         BMC_REDFISH, BMC_USB_WAIT
#
# Without BMC_IP the BMC is X.X.X.1 of the usb0 address, as for the
# hw-management Redfish login.

check_device()
{
	local d="$BU_SYS/class/net/$1" usb drv id

	drv=$(bu_driver_of "$d/device")
	if bu_match "$drv" "$BMC_USB_DRIVER"; then
		bu_pass "$1: driver ${drv:-none}"
	else
		bu_fail "$1: driver '${drv:-none}', expected $(bu_spec_desc "$BMC_USB_DRIVER")"
	fi
	usb=$d/device/..
	if [ ! -r "$usb/idVendor" ]; then
		bu_info "$1: not a USB device, no USB id"
		return
	fi
	id=$(bu_read "$usb/idVendor"):$(bu_read "$usb/idProduct")
	if bu_match "$id" "$BMC_USB_ID"; then
		bu_pass "$1: USB device $id '$(bu_read "$usb/manufacturer" 2>/dev/null) $(bu_read "$usb/product" 2>/dev/null)'"
	else
		bu_fail "$1: USB device $id, expected $(bu_spec_desc "$BMC_USB_ID")"
	fi
	bu_info "$1: USB speed $(bu_read "$usb/speed" 2>/dev/null) Mb/s"
}

configured()
{
	bu_net_up "$1" && [ -n "$(bu_net_ipv4 "$1")" ]
}

# hw-management-ifupdown@<interface> configures the interface after
# networking.service, which can take a minute or more after boot (DHCP
# timeouts on ports without link). Wait for it unless it has already run.
wait_ifupdown()
{
	local i=$1 unit="hw-management-ifupdown@$1.service" n=0 load='' state=''

	configured "$i" && return 0
	bu_info "$i: not configured yet, waiting up to ${BMC_USB_WAIT}s for $unit"
	while [ "$n" -lt "$BMC_USB_WAIT" ]; do
		if bu_have systemctl; then
			load=$(systemctl show -p LoadState --value "$unit" 2>/dev/null)
			state=$(systemctl show -p ActiveState --value "$unit" 2>/dev/null)
			[ "$load" = loaded ] || break
			case $state in active|failed) break ;; esac
		fi
		sleep 1
		n=$((n + 1))
		configured "$i" && break
	done
	bu_info "$i: after ${n}s${state:+, $unit $state}"
}

check_link()
{
	if ! bu_net_up "$1"; then
		bu_fail "$1: administratively down"
		return 1
	fi
	if ! bu_net_carrier "$1"; then
		bu_fail "$1: up, no carrier"
		return 1
	fi
	bu_pass "$1: up, carrier (operstate $(bu_read "$BU_SYS/class/net/$1/operstate"))"
}

# Probe the Redfish service root at $2 like hw-management-bmc-login.sh: it
# needs no login, any answer short of a server error counts.
check_redfish()
{
	local scheme code

	[ "$BMC_REDFISH" = 1 ] || return 0
	if ! bu_have curl; then
		bu_skip "curl not installed, Redfish not probed"
		return
	fi
	for scheme in http https; do
		code=$(curl -k -s -o /dev/null -w '%{http_code}' --max-time 10 \
			"$scheme://$2/redfish/v1" 2>/dev/null)
		case $code in
		[234]??)
			bu_pass "$1: Redfish service root $scheme://$2/redfish/v1 answered $code"
			return
			;;
		esac
	done
	bu_fail "$1: Redfish service root of $2 does not answer over http or https"
}

run_test()
{
	local i="$BMC_USB_IFACE" before addr bmc

	bu_section "BMC over USB"
	if [ "$BMC_PRESENT" != 1 ]; then
		bu_skip "no BMC (BMC_PRESENT=$BMC_PRESENT)"
		return
	fi
	if [ -z "$i" ]; then
		bu_skip "BMC_USB_IFACE not configured"
		return
	fi
	if [ ! -e "$BU_SYS/class/net/$i" ]; then
		bu_fail "no network interface $i towards the BMC"
		return
	fi
	check_device "$i"
	wait_ifupdown "$i"
	before=$(bu_net_errors "$i")
	check_link "$i" || return

	bu_section "BMC address"
	addr=$(bu_net_ipv4 "$i" | head -n 1)
	if [ -z "$addr" ]; then
		bu_fail "$i: no IPv4 address (hw-management-ifupdown@$i configures it)"
		return
	fi
	bu_pass "$i: IPv4 $addr"
	addr=${addr%/*}
	if [ -n "$BMC_IP" ]; then
		bmc=$BMC_IP
	else
		bmc=${addr%.*}.1
		if [ "$bmc" = "$addr" ]; then
			bu_fail "$i: host address $addr is the X.X.X.1 hw-management takes for the BMC"
			return
		fi
	fi
	bu_info "BMC address $bmc"
	bu_ping_check "$i" "$bmc" "$BMC_PING_COUNT" BMC
	check_redfish "$i" "$bmc"
	bu_net_check_errors "$i" "$before" "$(bu_net_errors "$i")"
}
