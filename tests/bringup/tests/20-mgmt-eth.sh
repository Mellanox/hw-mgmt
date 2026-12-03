# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# DESC: Management ethernet ports: MAC address, link, speed, driver info, IPv4 address, ping, error counters
#
# Config: ETH_MGMT_DRIVER, ETH_MGMT_MAC, ETH_MGMT_MAC_EEPROM, ETH_MGMT_LINK_MIN,
#         ETH_MGMT_SPEED, ETH_MGMT_DUPLEX, ETH_MGMT_PING, ETH_MGMT_PING_COUNT,
#         ONIE_EEPROM_DATA
#
# The port count is checked by drivers. Nothing is reconfigured: a port that
# is down or has no address is reported, not brought up.

MACS=''
LINKED=''
MAC_EE=''

# "aa:bb:..." form of 12 hex digits.
mac_colon()
{
	printf '%s\n' "$1" | sed -e 's/../&:/g' -e 's/:$//'
}

# Read the MACs of the MAC EEPROM of ETH_MGMT_MAC_EEPROM into $MAC_EE,
# words "MACk@offset=mac", left empty if none can be read.
read_mac_eeprom()
{
	local spec addr abytes offs bus off m k=0

	bu_section "MAC EEPROM"
	IFS='|' read -r spec addr abytes offs <<-EOF
	$ETH_MGMT_MAC_EEPROM
	EOF
	if [ -z "$addr" ] || [ -z "$offs" ]; then
		bu_fail "ETH_MGMT_MAC_EEPROM '$ETH_MGMT_MAC_EEPROM' is not \"bus|address|offset bytes|MAC offsets\""
		return
	fi
	bu_need_root "reading the MAC EEPROM" || return
	if ! bus=$(bu_i2c_bus "$spec"); then
		bu_fail "no I2C adapter matching '$spec' for the MAC EEPROM"
		return
	fi
	if [ -e "$BU_SYS/bus/i2c/devices/$(bu_i2c_client "$bus" "$addr")/eeprom" ]; then
		bu_info "MAC EEPROM at i2c-$bus $addr, read through its at24 driver"
	elif bu_have i2ctransfer; then
		bu_info "MAC EEPROM at i2c-$bus $addr, no driver bound, read with i2ctransfer"
	else
		bu_skip "MAC EEPROM at i2c-$bus $addr has no driver and i2ctransfer is not installed"
		return
	fi
	for off in $offs; do
		k=$((k + 1))
		if ! m=$(bu_i2c_eeprom_mac "$bus" "$addr" "$abytes" "$off"); then
			bu_fail "MAC$k at offset $off of the MAC EEPROM unreadable"
			continue
		fi
		case $m in
		000000000000|ffffffffffff)
			bu_fail "MAC$k at offset $off of the MAC EEPROM is not programmed ($(mac_colon "$m"))"
			continue
			;;
		esac
		bu_pass "MAC$k at offset $off of the MAC EEPROM: $(mac_colon "$m")"
		MAC_EE="$MAC_EE MAC$k@$off=$m"
	done
}

check_mac()
{
	local mac n o base count v b w where list

	mac=$(bu_read "$BU_SYS/class/net/$1/address")
	if ! bu_is_mac "$mac"; then
		bu_fail "$1: MAC address '$mac' unreadable"
		return
	fi
	n=$(bu_norm_mac "$mac")
	o=$((0x$(printf '%s' "$n" | cut -c1-2)))
	if [ "$n" = 000000000000 ] || [ "$n" = ffffffffffff ] || [ $((o & 1)) -ne 0 ]; then
		bu_fail "$1: MAC $mac is not a unicast address"
		return
	fi
	if bu_in_list "$MACS" "$n"; then
		bu_fail "$1: MAC $mac is used by another management port"
	elif [ $((o & 2)) -ne 0 ]; then
		bu_warn "$1: MAC $mac is locally administered, not a burned-in address"
	else
		bu_pass "$1: MAC $mac"
	fi
	MACS="$MACS $n"
	if [ "$ETH_MGMT_MAC" = eeprom ]; then
		where=''
		for w in $MAC_EE; do
			[ "${w#*=}" = "$n" ] && where=${w%=*}
		done
		if [ -n "$where" ]; then
			bu_pass "$1: MAC is ${where%@*} of the MAC EEPROM (offset ${where#*@})"
		elif [ -z "$MAC_EE" ]; then
			bu_info "$1: no MAC read from the MAC EEPROM, MAC not checked against it"
		else
			list=''
			for w in $MAC_EE; do
				list="$list, ${w%@*} $(mac_colon "${w#*=}")"
			done
			bu_fail "$1: MAC $mac is none of the MAC EEPROM (${list#, })"
		fi
		return
	fi
	[ "$ETH_MGMT_MAC" = onie ] || return 0
	base=$(bu_field_of "$ONIE_EEPROM_DATA" "Base MAC Address" 2>/dev/null)
	count=$(bu_field_of "$ONIE_EEPROM_DATA" "MAC Addresses" 2>/dev/null)
	if ! bu_is_mac "$base" || ! bu_is_number "$count"; then
		bu_fail "$1: no ONIE base MAC and MAC count in $ONIE_EEPROM_DATA"
		return
	fi
	v=$((0x$n)) b=$((0x$(bu_norm_mac "$base")))
	if [ "$v" -ge "$b" ] && [ "$v" -lt $((b + count)) ]; then
		bu_pass "$1: MAC is ONIE base MAC $base + $((v - b))"
	else
		bu_fail "$1: MAC $mac outside the $count ONIE MAC addresses from $base"
	fi
}

check_link()
{
	local d="$BU_SYS/class/net/$1" speed duplex

	if ! bu_net_up "$1"; then
		bu_info "$1: administratively down, link not checked"
		return
	fi
	if ! bu_net_carrier "$1"; then
		bu_info "$1: up, no link (operstate $(bu_read "$d/operstate"))"
		return
	fi
	LINKED="$LINKED $1"
	speed=$(bu_read "$d/speed" 2>/dev/null)
	duplex=$(bu_read "$d/duplex" 2>/dev/null)
	if bu_match "$speed" "$ETH_MGMT_SPEED"; then
		bu_pass "$1: link up, $speed Mb/s"
	else
		bu_fail "$1: link up at '$speed' Mb/s, expected $(bu_spec_desc "$ETH_MGMT_SPEED")"
	fi
	if bu_match "$duplex" "$ETH_MGMT_DUPLEX"; then
		bu_pass "$1: duplex $duplex"
	else
		bu_fail "$1: duplex '$duplex', expected $(bu_spec_desc "$ETH_MGMT_DUPLEX")"
	fi
}

check_ip()
{
	local addrs gw h

	addrs=$(bu_net_ipv4 "$1" | tr '\n' ' ')
	if [ -z "$addrs" ]; then
		bu_info "$1: no IPv4 address, not pinged"
		return
	fi
	bu_pass "$1: IPv4 ${addrs% }"
	for h in $ETH_MGMT_PING; do
		if [ "$h" = gateway ]; then
			gw=$(bu_net_gateway "$1")
			if [ -n "$gw" ]; then
				bu_ping_check "$1" "$gw" "$ETH_MGMT_PING_COUNT" gateway
			else
				bu_info "$1: no default route through it, gateway not pinged"
			fi
		else
			bu_ping_check "$1" "$h" "$ETH_MGMT_PING_COUNT" host
		fi
	done
}

check_port()
{
	local d="$BU_SYS/class/net/$1" before

	before=$(bu_net_errors "$1")
	bu_section "$1 ($ETH_MGMT_DRIVER, $(basename "$(readlink -f "$d/device")"))"
	check_mac "$1"
	check_link "$1"
	if bu_have ethtool && ethtool -i "$1" > "$BU_TMP/ethtool" 2>&1; then
		bu_detail < "$BU_TMP/ethtool"
	fi
	check_ip "$1"
	bu_net_check_errors "$1" "$before" "$(bu_net_errors "$1")"
}

run_test()
{
	local ifaces i n

	if [ -z "$ETH_MGMT_DRIVER" ]; then
		bu_section "Management ethernet"
		bu_skip "ETH_MGMT_DRIVER not configured"
		return
	fi
	ifaces=$(bu_net_ifaces "$ETH_MGMT_DRIVER")
	if [ -z "$ifaces" ]; then
		bu_section "Management ethernet"
		bu_fail "no network interface bound to $ETH_MGMT_DRIVER"
		return
	fi
	[ "$ETH_MGMT_MAC" = eeprom ] && read_mac_eeprom
	for i in $ifaces; do
		check_port "$i"
	done

	bu_section "Links"
	set -- $LINKED
	n=$#
	if [ "$n" -ge "$ETH_MGMT_LINK_MIN" ]; then
		bu_pass "$n management ports with link${LINKED:+ (${LINKED# })}, at least $ETH_MGMT_LINK_MIN expected"
	else
		bu_fail "$n management ports with link${LINKED:+ (${LINKED# })}, at least $ETH_MGMT_LINK_MIN expected"
	fi
}
