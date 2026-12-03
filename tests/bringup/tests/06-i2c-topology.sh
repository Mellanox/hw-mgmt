# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# DESC: I2C bus topology: native controllers and mux channels at the expected bus numbers
#
# Config: I2C_NATIVE_BUSES, I2C_MUXES, I2C_BUS_COUNT_EXACT

adapter_dir()
{
	printf '%s/bus/i2c/devices/i2c-%s' "$BU_SYS" "$1"
}

check_native()
{
	local bus spec path_re dir name path

	bu_section "Native buses"
	bu_rows "$I2C_NATIVE_BUSES" > "$BU_TMP/native"
	[ -s "$BU_TMP/native" ] || { bu_skip "no I2C_NATIVE_BUSES configured"; return; }
	while IFS='|' read -r bus spec path_re; do
		echo "$bus" >> "$BU_TMP/expected"
		dir=$(adapter_dir "$bus")
		if [ ! -e "$dir" ]; then
			bu_fail "i2c-$bus missing"
			continue
		fi
		name=$(bu_read "$dir/name")
		path=$(readlink -f "$dir")
		if ! bu_match "$name" "$spec"; then
			bu_fail "i2c-$bus is '$name', expected $(bu_spec_desc "$spec")"
		elif [ -n "$path_re" ] && ! printf '%s\n' "$path" | grep -Eq -- "$path_re"; then
			bu_fail "i2c-$bus '$name' at $path, expected under /$path_re/"
		else
			bu_pass "i2c-$bus '$name' (${path#"$BU_SYS"/devices/})"
		fi
	done < "$BU_TMP/native"
}

check_muxes()
{
	local parent addr first chan0 count client i bus chan dir name path up md mux n bad

	bu_section "Mux channels"
	bu_rows "$I2C_MUXES" > "$BU_TMP/muxes"
	[ -s "$BU_TMP/muxes" ] || { bu_skip "no I2C_MUXES configured"; return; }
	# A mux channel adapter is a child of the parent adapter, its mux_device
	# link points to the mux: an I2C client, or a platform device as
	# i2c-mux-mlxcpld or i2c-mux-reg (address "-", no client to check).
	while IFS='|' read -r parent addr first chan0 count; do
		mux=
		if [ "$addr" = "-" ]; then
			client="of i2c-$parent"
		else
			client=$(bu_i2c_client "$parent" "$addr")
			if [ ! -e "$BU_SYS/bus/i2c/devices/$client" ]; then
				bu_fail "mux $client missing, $count channels from i2c-$first unavailable"
				i=0
				while [ "$i" -lt "$count" ]; do
					echo $((first + i)) >> "$BU_TMP/expected"
					i=$((i + 1))
				done
				continue
			fi
			bu_pass "mux $client ($(bu_read "$BU_SYS/bus/i2c/devices/$client/name")) present"
		fi
		i=0
		bad=0
		while [ "$i" -lt "$count" ]; do
			bus=$((first + i))
			chan=$((chan0 + i))
			i=$((i + 1))
			echo "$bus" >> "$BU_TMP/expected"
			dir=$(adapter_dir "$bus")
			if [ ! -e "$dir" ]; then
				bu_fail "i2c-$bus (mux $client channel $chan) missing"
				bad=$((bad + 1))
				continue
			fi
			name=$(bu_read "$dir/name")
			path=$(readlink -f "$dir")
			up=${path%/*}
			if [ "${up##*/}" != "i2c-$parent" ]; then
				bu_fail "i2c-$bus is not a channel of i2c-$parent ($path)"
				bad=$((bad + 1))
				continue
			fi
			md=
			[ -e "$dir/mux_device" ] && md=$(readlink -f "$dir/mux_device")
			if [ -z "$md" ]; then
				bu_fail "i2c-$bus has no mux_device link"
				bad=$((bad + 1))
				continue
			fi
			if [ -z "$mux" ]; then
				mux=$md
			elif [ "$md" != "$mux" ]; then
				bu_fail "i2c-$bus is a channel of ${md##*/}, i2c-$first of ${mux##*/}"
				bad=$((bad + 1))
				continue
			fi
			if [ "$name" != "i2c-$parent-mux (chan_id $chan)" ]; then
				bu_fail "i2c-$bus is '$name', expected 'i2c-$parent-mux (chan_id $chan)'"
				bad=$((bad + 1))
			fi
		done
		[ "$bad" -eq 0 ] &&
			bu_pass "mux $client (${mux##*/}): channels $chan0..$((chan0 + count - 1)) at i2c-$first..i2c-$((first + count - 1))"
		[ -n "$mux" ] || continue

		# Channels the config does not know about.
		n=0
		for dir in "$BU_SYS"/bus/i2c/devices/i2c-*; do
			[ -e "$dir/mux_device" ] || continue
			[ "$(readlink -f "$dir/mux_device")" = "$mux" ] && n=$((n + 1))
		done
		[ "$n" -eq "$count" ] ||
			bu_fail "mux $client (${mux##*/}) has $n channels, expected $count"
	done < "$BU_TMP/muxes"
}

check_extra()
{
	local dir bus path extra=''

	bu_section "Other buses"
	for dir in "$BU_SYS"/bus/i2c/devices/i2c-*; do
		[ -e "$dir" ] || continue
		bus=${dir##*/i2c-}
		grep -qx "$bus" "$BU_TMP/expected" 2>/dev/null && continue
		extra="$extra i2c-$bus"
		path=$(readlink -f "$dir")
		bu_info "i2c-$bus '$(bu_read "$dir/name")' (${path#"$BU_SYS"/devices/}) not in the config"
	done
	if [ -z "$extra" ]; then
		bu_pass "no bus besides the configured ones"
	elif [ "$I2C_BUS_COUNT_EXACT" = 1 ]; then
		bu_fail "unexpected buses:$extra"
	fi
}

run_test()
{
	: > "$BU_TMP/expected"
	if [ ! -d "$BU_SYS/bus/i2c/devices" ]; then
		bu_fail "no I2C subsystem in $BU_SYS"
		return
	fi
	check_native
	check_muxes
	check_extra
}
