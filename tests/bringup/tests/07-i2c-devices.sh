# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# DESC: I2C devices instantiated at the expected bus and address with their drivers bound
#
# Config: I2C_DEVICES, I2C_DEVICES_EXTRA, I2C_DEVICES_EXCLUDE, I2C_PROBE,
#         BOARDS_ABSENT

same_driver()
{
	[ "$(printf '%s' "$1" | tr '-' '_')" = "$(printf '%s' "$2" | tr '-' '_')" ]
}

# Return 0 if the address acknowledges, 1 if not, 2 if it cannot be probed
# (I2C_PROBE off, no i2cget or not root), 3 if i2cget cannot address it (bus
# missing, address busy), with the i2cget error in $BU_TMP/probe.err.
# i2cget exits 1 when it cannot open the bus or set the address, 2 when the
# read fails, as it does when nothing acknowledges.
probe()
{
	local rc

	: > "$BU_TMP/probe.err"
	[ "$I2C_PROBE" = 1 ] || return 2
	bu_have i2cget && bu_is_root || return 2
	printf '        $ i2cget -y %s %s\n' "$1" "$2"
	i2cget -y "$1" "$2" > /dev/null 2> "$BU_TMP/probe.err"
	rc=$?
	bu_detail < "$BU_TMP/probe.err"
	case $rc in
	0) return 0 ;;
	2) return 1 ;;
	*) return 3 ;;
	esac
}

probe_err()
{
	tr '\n' ' ' < "$BU_TMP/probe.err" | sed 's/ *$//'
}

explain_missing()
{
	probe "$1" "$2"
	case $? in
	0) bu_info "$3: address responds on the bus, the kernel device was not created" ;;
	1) bu_info "$3: no answer on the bus" ;;
	3) bu_info "$3: i2cget cannot address it ($(probe_err))" ;;
	esac
}

# Devices without a kernel driver, e.g. CPLDs and MCUs, only answer probes.
check_noclient()
{
	local bus="$1" addr="$2" flags="$3" what="$4"

	if ! bu_in_list "$flags" probe; then
		bu_info "$what: no kernel device, not probed"
		return
	fi
	probe "$bus" "$addr"
	case $? in
	0) bu_pass "$what: responds" ;;
	1)
		if bu_in_list "$flags" optional; then
			bu_info "$what: no answer (optional)"
		else
			bu_fail "$what: no answer on the bus ($(probe_err))"
		fi
		;;
	3) bu_warn "$what: i2cget cannot address it ($(probe_err))" ;;
	*) bu_info "$what: not probed (I2C_PROBE=$I2C_PROBE, needs i2cget and root)" ;;
	esac
}

check_eeprom()
{
	local dir="$1" what="$2" bytes

	if [ ! -e "$dir/eeprom" ]; then
		bu_fail "$what: no eeprom attribute"
		return
	fi
	if [ ! -r "$dir/eeprom" ] && ! bu_is_root; then
		bu_skip "$what: reading the EEPROM requires root"
		return
	fi
	bytes=$(bu_peek "$dir/eeprom" 0 16)
	if [ -z "$bytes" ]; then
		bu_fail "$what: EEPROM read failed"
	elif ! printf '%s\n' $bytes | grep -vqx 255; then
		bu_warn "$what: EEPROM looks blank (0xff)"
	else
		bu_pass "$what: EEPROM readable"
	fi
}

check_device()
{
	local client="$1" bus="$2" addr="$3" types="$4" label="$5" flags="$6"
	local dir="$BU_SYS/bus/i2c/devices/$client" what name t want='' names='' drv hw

	what="$client"
	[ "$label" != - ] && what="$what $label"
	if bu_in_list "$flags" noclient; then
		check_noclient "$bus" "$addr" "$flags" "$what"
		return
	fi
	if [ ! -e "$dir" ]; then
		if bu_in_list "$flags" optional; then
			bu_info "$what: not present (optional)"
			explain_missing "$bus" "$addr" "$what"
		else
			bu_fail "$what: not instantiated (${types})"
			explain_missing "$bus" "$addr" "$what"
		fi
		return
	fi

	name=$(bu_read "$dir/name")
	if [ "$types" = "*" ]; then
		bu_pass "$what: $name, driver $(bu_driver_of "$dir")"
		return 0
	fi
	for t in $types; do
		names="$names ${t%%=*}"
		if [ "${t%%=*}" = "$name" ]; then
			want=${t#*=}
			[ "$want" = "$t" ] && want="*"
			break
		fi
	done
	if [ -z "$want" ]; then
		bu_fail "$what: device is '$name', expected one of:$names"
		return
	fi

	drv=$(bu_driver_of "$dir")
	case $want in
	-)
		if [ -z "$drv" ]; then
			bu_pass "$what: $name, no driver as expected"
		else
			bu_fail "$what: $name bound to $drv, expected no driver"
		fi
		;;
	'*')
		if [ -n "$drv" ]; then
			bu_pass "$what: $name bound to $drv"
		else
			bu_fail "$what: $name has no driver bound"
		fi
		;;
	*)
		if [ -z "$drv" ]; then
			bu_fail "$what: $name has no driver bound, expected $want"
		elif same_driver "$drv" "$want"; then
			bu_pass "$what: $name bound to $drv"
		else
			bu_fail "$what: $name bound to $drv, expected $want"
		fi
		;;
	esac

	if bu_in_list "$flags" hwmon && [ -n "$drv" ]; then
		hw=
		for t in "$dir"/hwmon/hwmon*; do
			[ -e "$t" ] && hw=$t
		done
		if [ -n "$hw" ]; then
			bu_pass "$what: ${hw##*/} '$(bu_read "$hw/name")' registered"
		else
			bu_fail "$what: no hwmon device registered"
		fi
	fi
	bu_in_list "$flags" eeprom && [ -n "$drv" ] && check_eeprom "$dir" "$what"
	return 0
}

# Devices hw-management instantiates from its devtree must all be in the config.
check_devtree()
{
	local f="$BU_HWM/config/devtree" type addr bus label client row

	bu_section "hw-management devtree"
	[ -s "$f" ] || { bu_info "no $f"; return; }
	tr -s ' \t' '\n\n' < "$f" | awk 'NF { w[n++] = $1 } END {
		for (i = 0; i + 3 < n; i += 4)
			print w[i], w[i + 1], w[i + 2], w[i + 3]
	}' > "$BU_TMP/devtree"
	while read -r type addr bus label; do
		client=$(bu_i2c_client "$bus" "$addr")
		grep -q "^$client|" "$BU_TMP/absent" && continue
		row=$(grep "^$client|" "$BU_TMP/devices")
		if [ -z "$row" ]; then
			bu_warn "devtree $type $label at $client is not in the config"
			continue
		fi
		case " $(printf '%s' "$row" | cut -d'|' -f4) " in
		*" $type="*|*" $type "*) ;;
		*) bu_warn "devtree $label at $client is $type, the config does not list it" ;;
		esac
		[ "$(printf '%s' "$row" | cut -d'|' -f5)" = "$label" ] ||
			bu_warn "devtree label of $client is $label, config says $(printf '%s' "$row" | cut -d'|' -f5)"
	done < "$BU_TMP/devtree"
	bu_pass "$(wc -l < "$BU_TMP/devtree") devtree entries cross-checked"
}

check_unexpected()
{
	local dir client n=0

	bu_section "Unexpected devices"
	for dir in "$BU_SYS"/bus/i2c/devices/[0-9]*-*; do
		[ -e "$dir" ] || continue
		client=${dir##*/}
		grep -q "^$client|" "$BU_TMP/devices" && continue
		if grep -q "^$client|" "$BU_TMP/absent"; then
			# hw-management creates the clients of its devtree anyway.
			[ -z "$(bu_driver_of "$dir")" ] && continue
			bu_warn "$client '$(bu_read "$dir/name")' bound to $(bu_driver_of "$dir"), but its board is absent"
			continue
		fi
		n=$((n + 1))
		bu_warn "$client '$(bu_read "$dir/name")' (driver $(bu_driver_of "$dir")) not in the config"
	done
	[ "$n" -eq 0 ] && bu_pass "no device besides the configured ones"
	return 0
}

run_test()
{
	local client bus addr types label flags

	bu_i2c_devices > "$BU_TMP/devices"
	bu_i2c_absent > "$BU_TMP/absent"
	if [ ! -s "$BU_TMP/devices" ]; then
		bu_skip "no I2C_DEVICES configured"
		return
	fi
	bu_section "Configured devices"
	[ -s "$BU_TMP/absent" ] &&
		bu_info "$(wc -l < "$BU_TMP/absent") devices of the absent boards ($BOARDS_ABSENT) not checked"
	while IFS='|' read -r client bus addr types label flags; do
		check_device "$client" "$bus" "$addr" "$types" "$label" "$flags"
	done < "$BU_TMP/devices"
	check_devtree
	check_unexpected
}
