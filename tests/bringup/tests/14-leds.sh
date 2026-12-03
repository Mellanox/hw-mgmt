# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# DESC: LEDs: capabilities, every color (and blinking with LED_BLINK=1), off; original state restored
#
# Config: LEDS, LED_DIR, LED_BLINK, LED_BLINK_MS, LED_HOLD
#
# hw-management exposes per LED: led_<led> (current state), led_<led>_<color>
# (brightness), led_<led>_<color>_{trigger,delay_on,delay_off},
# led_<led>_capability and led_<led>_state, which refreshes led_<led>.
# With -i the operator confirms each state.

trigger_of()
{
	sed -n 's/.*\[\([^]]*\)\].*/\1/p' "$1" 2>/dev/null
}

max_brightness()
{
	local m

	m=$(bu_read "$(dirname "$(readlink -f "$1")")/max_brightness" 2>/dev/null)
	echo "${m:-1}"
}

save_leds()
{
	local led colors c f

	: > "$BU_TMP/saved"
	while IFS='|' read -r led colors; do
		for c in $colors; do
			f=$LED_DIR/led_${led}_$c
			[ -e "$f" ] || continue
			printf '%s|%s|%s|%s|%s|%s\n' "$led" "$c" "$(bu_read "$f")" \
				"$(trigger_of "${f}_trigger")" "$(bu_read "${f}_delay_on" 2>/dev/null)" \
				"$(bu_read "${f}_delay_off" 2>/dev/null)" >> "$BU_TMP/saved"
		done
	done < "$BU_TMP/leds"
}

restore_leds()
{
	local led c b trig on off f

	[ -s "$BU_TMP/saved" ] || return 0
	# All colors off first, so that no two colors are lit in between.
	while IFS='|' read -r led c b trig on off; do
		echo 0 > "$LED_DIR/led_${led}_$c" 2>/dev/null
	done < "$BU_TMP/saved"
	while IFS='|' read -r led c b trig on off; do
		f=$LED_DIR/led_${led}_$c
		if [ "$trig" = timer ]; then
			echo timer > "${f}_trigger" 2>/dev/null
			echo "$on" > "${f}_delay_on" 2>/dev/null
			echo "$off" > "${f}_delay_off" 2>/dev/null
		elif [ -n "$trig" ] && [ "$trig" != none ]; then
			echo "$trig" > "${f}_trigger" 2>/dev/null
		fi
		[ "$trig" = timer ] || echo "$b" > "$f" 2>/dev/null
	done < "$BU_TMP/saved"
	while IFS='|' read -r led c b trig on off; do
		run_state "$led" > /dev/null
	done < "$BU_TMP/saved"
	: > "$BU_TMP/saved"
	echo "  INFO  LED state restored"
}

# Refresh led_<led> through the hw-management state script, print it.
run_state()
{
	local s="$LED_DIR/led_$1_state"

	[ -x "$s" ] && "$s" > /dev/null 2>&1
	bu_read "$LED_DIR/led_$1"
}

all_off()
{
	local c

	for c in $2; do
		echo 0 > "$LED_DIR/led_$1_$c" 2>/dev/null
	done
}

# Check and optionally confirm LED $1 shows state $2.
expect_state()
{
	local led="$1" want="$2" got

	sleep "$LED_HOLD"
	got=$(run_state "$led")
	if [ "$got" = "$want" ]; then
		bu_pass "$led: state $want"
	else
		bu_fail "$led: state '$got' after setting $want"
	fi
	bu_ask "Is the $led LED $(printf '%s' "$want" | sed 's/_blink/ blinking/')?"
	case $? in
	0) bu_pass "$led: operator confirmed $want" ;;
	1) bu_fail "$led: operator did not see $want" ;;
	esac
}

check_static()
{
	local led="$1" colors="$2" cap c f

	f=$LED_DIR/led_$led
	if [ ! -e "$f" ]; then
		bu_fail "$led: no $f"
		return 1
	fi
	bu_info "$led: state $(bu_read "$f")"
	cap=$(bu_read "${f}_capability")
	for c in $colors; do
		if [ ! -e "${f}_$c" ]; then
			bu_fail "$led: no ${f}_$c"
		elif [ ! -e "$(readlink -f "${f}_$c")" ]; then
			bu_fail "$led: ${f}_$c is a dangling link"
		else
			bu_pass "$led: $c control present"
		fi
		bu_in_list "$cap" "$c" || bu_fail "$led: capability '$cap' lacks $c"
	done
	for c in $cap; do
		case $c in none|*_blink) continue ;; esac
		bu_in_list "$colors" "$c" || bu_fail "$led: capability lists $c, not in the config"
	done
	return 0
}

exercise()
{
	local led="$1" colors="$2" c f d

	for c in $colors; do
		f=$LED_DIR/led_${led}_$c
		[ -e "$f" ] || continue
		all_off "$led" "$colors"
		echo none > "${f}_trigger" 2>/dev/null
		if ! echo "$(max_brightness "$f")" > "$f" 2>/dev/null; then
			bu_fail "$led: cannot set $c"
			continue
		fi
		if [ "$(bu_read "$f")" = 0 ]; then
			bu_fail "$led: $c brightness reads 0 after setting it"
		fi
		expect_state "$led" "$c"
		[ "$LED_BLINK" = 1 ] || continue

		# Blinking through the timer trigger.
		if ! echo timer > "${f}_trigger" 2>/dev/null; then
			bu_fail "$led: timer trigger not accepted for $c"
			continue
		fi
		echo "$LED_BLINK_MS" > "${f}_delay_on" 2>/dev/null
		echo "$LED_BLINK_MS" > "${f}_delay_off" 2>/dev/null
		for d in delay_on delay_off; do
			[ "$(bu_read "${f}_$d")" = "$LED_BLINK_MS" ] ||
				bu_fail "$led: $c $d reads '$(bu_read "${f}_$d")', set $LED_BLINK_MS"
		done
		expect_state "$led" "${c}_blink"
		echo none > "${f}_trigger" 2>/dev/null
		echo 0 > "$f" 2>/dev/null
	done
	all_off "$led" "$colors"
	expect_state "$led" none
}

run_test()
{
	local led colors n f

	bu_rows "$LEDS" > "$BU_TMP/leds"
	[ -s "$BU_TMP/leds" ] || { bu_skip "no LEDS configured"; return; }
	[ -d "$LED_DIR" ] || { bu_fail "no LED directory $LED_DIR"; return; }

	bu_section "LED inventory"
	: > "$BU_TMP/ok"
	while IFS='|' read -r led colors; do
		check_static "$led" "$colors" && echo "$led|$colors" >> "$BU_TMP/ok"
	done < "$BU_TMP/leds"
	n=0
	for f in "$LED_DIR"/led_*_capability; do
		[ -e "$f" ] && n=$((n + 1))
	done
	if [ "$n" -eq "$(wc -l < "$BU_TMP/leds")" ]; then
		bu_pass "$n LEDs"
	else
		bu_fail "$n LEDs in $LED_DIR, the config defines $(wc -l < "$BU_TMP/leds")"
	fi

	bu_need_root "changing LED states" || return
	[ "$LED_BLINK" = 1 ] || bu_info "blinking not checked, LED_BLINK=$LED_BLINK"
	save_leds
	trap restore_leds EXIT
	trap 'restore_leds; exit 1' INT TERM
	while IFS='|' read -r led colors; do
		bu_section "LED $led"
		exercise "$led" "$colors"
	done < "$BU_TMP/ok"
	restore_leds
	trap - EXIT INT TERM
}
