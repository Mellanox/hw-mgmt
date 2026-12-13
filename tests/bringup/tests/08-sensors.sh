# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# DESC: lm-sensors integrity: expected chips, no alarms, readings within limits, P = V x I
#
# Config: SENSORS_TEMP_WARN, SENSORS_TEMP_FAIL, SENSORS_PVI_TOL_PCT,
#         SENSORS_PVI_MIN_W, SENSORS_SAMPLES, SENSORS_EXTRA_CHIPS,
#         SENSORS_BOUNDS, SENSORS_IGNORE, SENSORS_CONFIG, I2C_DEVICES (hwmon flag)

TAB=$(printf '\t')

sensors_awk()
{
	awk -f "$BU_DIR/lib/sensors.awk" "$@"
}

# Print the awk verdict lines through the reporting helpers.
report()
{
	local v m

	while IFS="$TAB" read -r v m; do
		case $v in
		PASS) bu_pass "$m" ;;
		FAIL) bu_fail "$m" ;;
		WARN) bu_warn "$m" ;;
		*) bu_info "$m" ;;
		esac
	done < "$1"
}

# Rows "chip glob|label ERE|rest" to "chip ERE|label ERE|rest".
glob_rows()
{
	local g rest

	bu_rows "$1" | while IFS='|' read -r g rest; do
		printf '%s|%s\n' "$(bu_glob_re "$g")" "$rest"
	done
}

# "-i2c-BUS-ADDR|", the end of the chip field of the parse rows, of the hwmon
# devices on the BOARDS_ABSENT boards.
absent_chips()
{
	local client bus addr types label flags

	bu_i2c_absent | while IFS='|' read -r client bus addr types label flags; do
		bu_in_list "$flags" hwmon && printf -- '-i2c-%d-%02x|\n' "$bus" "$addr"
	done
	return 0
}

collect()
{
	local k=1

	: > "$BU_TMP/all"
	while [ "$k" -le "$SENSORS_SAMPLES" ]; do
		[ "$k" -gt 1 ] && sleep 1
		if [ -n "$SENSORS_CONF" ]; then
			sensors -c "$SENSORS_CONF" -u > "$BU_TMP/raw.$k" 2> "$BU_TMP/err.$k"
		else
			sensors -u > "$BU_TMP/raw.$k" 2> "$BU_TMP/err.$k"
		fi
		sensors_awk -v mode=parse "$BU_TMP/raw.$k" > "$BU_TMP/parsed.$k"
		if [ -s "$BU_TMP/absent" ]; then
			grep -v -F -f "$BU_TMP/absent" "$BU_TMP/parsed.$k" > "$BU_TMP/rows.$k"
		else
			cp "$BU_TMP/parsed.$k" "$BU_TMP/rows.$k"
		fi
		sed "s/^/$k|/" "$BU_TMP/rows.$k" >> "$BU_TMP/all"
		k=$((k + 1))
	done
}

check_errors()
{
	bu_section "sensors errors"
	if [ ! -s "$BU_TMP/err.1" ]; then
		bu_pass "sensors reported no errors"
		return
	fi
	sort -u "$BU_TMP/err.1" > "$BU_TMP/err"
	while IFS= read -r m; do
		case $m in
		*ERROR*|*"Can't"*|*rror*) bu_fail "sensors: $m" ;;
		*) bu_warn "sensors: $m" ;;
		esac
	done < "$BU_TMP/err"
}

check_chips()
{
	local client bus addr types label flags re g n=0

	bu_section "Expected chips"
	cut -d'|' -f1 "$BU_TMP/rows.1" | sort -u > "$BU_TMP/chips"
	bu_info "$(wc -l < "$BU_TMP/chips") chips reported"
	bu_i2c_devices > "$BU_TMP/devices"
	while IFS='|' read -r client bus addr types label flags; do
		bu_in_list "$flags" hwmon || continue
		if [ ! -e "$BU_SYS/bus/i2c/devices/$client" ] && bu_in_list "$flags" optional; then
			continue
		fi
		n=$((n + 1))
		re=$(printf -- '-i2c-%d-%02x$' "$bus" "$addr")
		if grep -q -- "$re" "$BU_TMP/chips"; then
			bu_pass "$label: $(grep -- "$re" "$BU_TMP/chips" | head -n 1)"
		else
			bu_fail "$label: no chip *$(printf -- '-i2c-%d-%02x' "$bus" "$addr") in sensors"
		fi
	done < "$BU_TMP/devices"
	for g in $SENSORS_EXTRA_CHIPS; do
		n=$((n + 1))
		re=$(bu_glob_re "$g")
		if grep -Eq -- "$re" "$BU_TMP/chips"; then
			bu_pass "$g: $(grep -E -- "$re" "$BU_TMP/chips" | tr '\n' ' ' | sed 's/ $//')"
		else
			bu_fail "no chip matching $g in sensors"
		fi
	done
	[ "$n" -gt 0 ] || bu_info "no expected chip configured"
	[ -s "$BU_TMP/absent" ] || return 0
	cut -d'|' -f1 "$BU_TMP/parsed.1" | sort -u | sed 's/$/|/' |
		grep -F -f "$BU_TMP/absent" | sed 's/|$//' > "$BU_TMP/absent.found"
	while read -r g; do
		bu_info "$g: board absent, not checked"
	done < "$BU_TMP/absent.found"
}

run_test()
{
	if ! bu_have sensors; then
		bu_fail "sensors (lm-sensors) not installed"
		return
	fi
	glob_rows "$SENSORS_IGNORE" > "$BU_TMP/ignore"
	glob_rows "$SENSORS_BOUNDS" > "$BU_TMP/bounds"
	absent_chips > "$BU_TMP/absent"

	bu_section "sensors config"
	SENSORS_CONF=""
	if [ -z "$SENSORS_CONFIG" ]; then
		bu_info "default sensors config"
	elif [ -r "$SENSORS_CONFIG" ]; then
		SENSORS_CONF=$SENSORS_CONFIG
		bu_info "sensors -c $SENSORS_CONFIG ($(readlink -f "$SENSORS_CONFIG"))"
	else
		bu_warn "no $SENSORS_CONFIG, default sensors config"
	fi

	collect
	if [ ! -s "$BU_TMP/parsed.1" ]; then
		bu_fail "sensors -u reported nothing"
		bu_detail < "$BU_TMP/err.1"
		return
	fi
	check_errors
	check_chips

	bu_section "Alarms, limits and bounds"
	sensors_awk -v mode=check -v ign="$BU_TMP/ignore" -v bnd="$BU_TMP/bounds" \
		-v twarn="$SENSORS_TEMP_WARN" -v tfail="$SENSORS_TEMP_FAIL" \
		"$BU_TMP/rows.1" > "$BU_TMP/check"
	report "$BU_TMP/check"

	bu_section "P = V x I per rail (tolerance $SENSORS_PVI_TOL_PCT%, floor $SENSORS_PVI_MIN_W W, $SENSORS_SAMPLES samples)"
	sensors_awk -v mode=pvi -v ign="$BU_TMP/ignore" -v tol="$SENSORS_PVI_TOL_PCT" \
		-v minw="$SENSORS_PVI_MIN_W" "$BU_TMP/all" > "$BU_TMP/pvi"
	if [ -s "$BU_TMP/pvi" ]; then
		report "$BU_TMP/pvi"
	else
		bu_info "no rail reports voltage, current and power"
	fi
	bu_detail < "$BU_TMP/raw.1" > "$BU_TMP/raw.log"
	printf '\n== sensors -u (first sample)\n'
	cat "$BU_TMP/raw.log"
}
