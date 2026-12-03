# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# Common helpers of the bring-up test suite. Sourced by bringup.sh and, through
# it, by every test. Written for POSIX sh: it must run under bash, dash and
# busybox ash, so no arrays, no [[ ]], no ${var//} and no process substitution.

# Root of the inspected system. Overridable to run the suite against a
# captured tree instead of the live system.
: "${BU_SYS:=/sys}"
: "${BU_PROC:=/proc}"
: "${BU_DEV:=/dev}"
: "${BU_VARLOG:=/var/log}"
: "${BU_HWM:=/var/run/hw-management}"
BU_DMI=$BU_SYS/devices/virtual/dmi/id

#-----------------------------------------------------------------------------
# Result reporting. A test reports every check through these helpers. The
# message goes to the test log (stdout of the test), the verdict is appended
# to $BU_RESULT, which the runner reads once the test is over. The file keeps
# working when a check runs in a subshell, e.g. at the end of a pipeline.
#-----------------------------------------------------------------------------
bu_record()
{
	[ -n "${BU_RESULT:-}" ] && printf '%s %s\n' "$1" "$2" >> "$BU_RESULT"
	return 0
}

bu_pass() { printf '  PASS  %s\n' "$*"; bu_record PASS "$*"; }
bu_fail() { printf '  FAIL  %s\n' "$*"; bu_record FAIL "$*"; }
bu_warn() { printf '  WARN  %s\n' "$*"; bu_record WARN "$*"; }
bu_skip() { printf '  SKIP  %s\n' "$*"; bu_record SKIP "$*"; }
bu_info() { printf '  INFO  %s\n' "$*"; }
bu_section() { printf '\n== %s\n' "$*"; }

# Indented free text, e.g. command output kept for the failure analysis.
bu_detail()
{
	sed 's/^/        | /'
}

# Run a command and copy its output to the log, return its exit status.
bu_cmd_log()
{
	local rc

	printf '        $ %s\n' "$*"
	"$@" > "$BU_TMP/.cmd_out" 2>&1
	rc=$?
	bu_detail < "$BU_TMP/.cmd_out"
	return $rc
}

#-----------------------------------------------------------------------------
# Config helpers.
#-----------------------------------------------------------------------------

# Print the rows of a multi-line config variable. Blank lines and lines
# starting with '#' are dropped, blanks around the '|' separators are removed.
bu_rows()
{
	printf '%s\n' "$1" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' \
				  -e '/^#/d' -e '/^$/d' \
				  -e 's/[[:space:]]*|[[:space:]]*/|/g'
}

# Same for a list of patterns, where '|' is not a separator.
bu_lines()
{
	printf '%s\n' "$1" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' \
				  -e '/^#/d' -e '/^$/d'
}

# Match a value against a config spec:
#   =text   exact match (also the meaning of a spec without prefix)
#   ~ERE    full match of an extended regular expression
#   *       any non-empty value
#   ?       anything, including empty (field is only reported)
bu_match()
{
	case $2 in
	'~'*) printf '%s\n' "$1" | grep -Eq -- "^(${2#?})\$" ;;
	'*') [ -n "$1" ] ;;
	'?') return 0 ;;
	'='*) [ "$1" = "${2#?}" ] ;;
	*) [ "$1" = "$2" ] ;;
	esac
}

# Human readable form of a spec for messages.
bu_spec_desc()
{
	case $1 in
	'~'*) printf 'matching /%s/' "${1#?}" ;;
	'*') printf 'non-empty' ;;
	'?') printf 'any value' ;;
	'='*) printf "'%s'" "${1#?}" ;;
	*) printf "'%s'" "$1" ;;
	esac
}

# Return 0 if the space separated list $1 contains word $2.
bu_in_list()
{
	case " $(printf '%s' "$1" | tr ',\n\t' '   ') " in
	*" $2 "*) return 0 ;;
	esac
	return 1
}

#-----------------------------------------------------------------------------
# System helpers.
#-----------------------------------------------------------------------------
bu_have()
{
	command -v "$1" > /dev/null 2>&1
}

# Read a sysfs style file, trailing blanks removed. Fails if unreadable.
bu_read()
{
	local v

	[ -r "$1" ] || return 1
	v=$(cat "$1" 2>/dev/null) || return 1
	printf '%s' "$v" | sed -e 's/[[:space:]]*$//'
}

bu_is_root()
{
	[ "$(id -u 2>/dev/null)" = "0" ] || [ -n "${BU_ASSUME_ROOT:-}" ]
}

# Skip the current check (return 1) unless running as root.
bu_need_root()
{
	bu_is_root && return 0
	bu_skip "$1 requires root"
	return 1
}

# Run an external command with a time limit, if the system provides one.
# Busybox up to 1.30 only accepts "timeout -t SECS".
bu_timeout()
{
	local secs="$1"

	shift
	if [ -z "${BU_TIMEOUT_STYLE:-}" ]; then
		if timeout 2 true > /dev/null 2>&1; then
			BU_TIMEOUT_STYLE=plain
		elif timeout -t 2 true > /dev/null 2>&1; then
			BU_TIMEOUT_STYLE=t
		else
			BU_TIMEOUT_STYLE=none
		fi
	fi
	case $BU_TIMEOUT_STYLE in
	plain) timeout "$secs" "$@" ;;
	t) timeout -t "$secs" "$@" ;;
	*) "$@" ;;
	esac
}

# Floating point comparison: bu_fcmp A OP B, OP one of < <= > >= == !=.
bu_fcmp()
{
	awk -v a="$1" -v b="$3" -v op="$2" 'BEGIN {
		a += 0; b += 0
		if (op == "<")  r = (a <  b)
		if (op == "<=") r = (a <= b)
		if (op == ">")  r = (a >  b)
		if (op == ">=") r = (a >= b)
		if (op == "==") r = (a == b)
		if (op == "!=") r = (a != b)
		exit !r
	}'
}

bu_is_number()
{
	printf '%s\n' "$1" | grep -Eq '^-?[0-9]+(\.[0-9]+)?$'
}

# Lower case MAC address without separators, for comparisons.
bu_norm_mac()
{
	printf '%s' "$1" | tr 'A-F' 'a-f' | tr -d ':.-'
}

# Network helpers. Interface state comes from $BU_SYS, addresses, routes
# and replies from ip and ping.

# Network interfaces whose device is bound to driver $1, one per line.
bu_net_ifaces()
{
	local dev

	for dev in "$BU_SYS"/class/net/*; do
		[ -e "$dev/device" ] || continue
		[ "$(bu_driver_of "$dev/device")" = "$1" ] && basename "$dev"
	done
	return 0
}

# True if interface $1 is administratively up (IFF_UP).
bu_net_up()
{
	local f

	f=$(bu_read "$BU_SYS/class/net/$1/flags" 2>/dev/null) || return 1
	[ $((f & 1)) -ne 0 ]
}

# True if interface $1 has carrier, which is only readable while it is up.
bu_net_carrier()
{
	[ "$(bu_read "$BU_SYS/class/net/$1/carrier" 2>/dev/null)" = 1 ]
}

# IPv4 addresses "a.b.c.d/len" of interface $1, one per line.
bu_net_ipv4()
{
	ip -o -4 addr show dev "$1" 2>/dev/null |
		awk '{ for (i = 1; i < NF; i++) if ($i == "inet") print $(i + 1) }'
}

# Gateway of the IPv4 default route through interface $1, if any.
bu_net_gateway()
{
	ip -4 route show dev "$1" 2>/dev/null |
		awk '$1 == "default" { for (i = 2; i < NF; i++) if ($i == "via") { print $(i + 1); exit } }'
}

# Error counters of interface $1 since boot, "name=value" words.
bu_net_errors()
{
	local c v out=''

	for c in rx_errors rx_crc_errors tx_errors tx_carrier_errors; do
		v=$(bu_read "$BU_SYS/class/net/$1/statistics/$c" 2>/dev/null) || continue
		out="$out $c=$v"
	done
	printf '%s\n' "${out# }"
}

# Report the error counters of interface $1: FAIL for one that grew from
# $2 (bu_net_errors at the start of the test) to $3, WARN if not zero.
bu_net_check_errors()
{
	local w c v before

	for w in $3; do
		c=${w%%=*} v=${w#*=} before=''
		case " $2 " in
		*" $c="*) before=${2#*"$c="}; before=${before%% *} ;;
		esac
		if [ -n "$before" ] && [ "$v" -gt "$before" ]; then
			bu_fail "$1: $c grew from $before to $v during the test"
		elif [ "$v" -gt 0 ]; then
			bu_warn "$1: $c is $v since boot"
		fi
	done
	[ -n "$3" ] || bu_info "$1: no error counters"
}

# Ping host $2 through interface $1 with $3 echo requests. Prints "sent
# received", the ping output is left in $BU_TMP/ping.out. Fails if ping
# printed no statistics.
bu_ping()
{
	ping -c "$3" -w "$(($3 + 2))" -I "$1" "$2" > "$BU_TMP/ping.out" 2>&1
	awk '/packets transmitted/ {
			for (i = 2; i <= NF; i++)
				if ($i ~ /^received/)
					rx = $(i - 1) == "packets" ? $(i - 2) : $(i - 1)
			print $1, rx + 0
			found = 1
			exit
		}
		END { exit !found }' "$BU_TMP/ping.out"
}

# Report bu_ping of host $2 ($4 describes it) through interface $1, $3
# requests: PASS if all are answered, WARN if some, FAIL if none.
bu_ping_check()
{
	local res sent got

	if ! bu_have ping; then
		bu_skip "ping not installed, $4 not pinged"
		return
	fi
	if ! res=$(bu_ping "$1" "$2" "$3"); then
		bu_fail "$1: cannot ping $4 $2"
		bu_detail < "$BU_TMP/ping.out"
		return
	fi
	sent=${res% *} got=${res#* }
	if [ "$got" -ge "$sent" ]; then
		bu_pass "$1: $4 $2 answered $got of $sent pings"
	elif [ "$got" -gt 0 ]; then
		bu_warn "$1: $4 $2 answered $got of $sent pings"
	else
		bu_fail "$1: $4 $2 answered none of $sent pings"
		bu_detail < "$BU_TMP/ping.out"
	fi
}

# Bus number of I2C adapter $1: a number, or an ERE matched against the
# sysfs path of the adapters, e.g. "AMDI0010:05/i2c-[0-9]+$".
bu_i2c_bus()
{
	local d

	case $1 in
	''|*[!0-9]*) ;;
	*) echo "$1"; return 0 ;;
	esac
	for d in "$BU_SYS"/bus/i2c/devices/i2c-*; do
		[ -e "$d" ] || continue
		readlink -f "$d" | grep -Eq -- "$1" || continue
		echo "${d##*/i2c-}"
		return 0
	done
	return 1
}

# MAC address stored as 6 bytes at offset $4 of the EEPROM at address $2
# of I2C bus $1 with $3 offset bytes (1, or 2 above 2 KB), as 12 lower case
# hex digits. Read through the at24 sysfs file when a driver is bound, else
# with i2ctransfer, which only writes the offset. Needs root.
bu_i2c_eeprom_mac()
{
	local f o

	f=$BU_SYS/bus/i2c/devices/$(bu_i2c_client "$1" "$2")/eeprom
	if [ -e "$f" ]; then
		bu_peek "$f" "$4" 6 | awk 'NF == 6 { for (i = 1; i <= 6; i++) printf "%02x", $i; print "" }' | grep .
		return
	fi
	if [ "$3" = 2 ]; then
		o="$(($4 >> 8)) $(($4 & 255))"
	else
		o=$4
	fi
	# shellcheck disable=SC2086
	i2ctransfer -y "$1" "w$3@$2" $o r6 2>/dev/null |
		awk 'NF == 6 { for (i = 1; i <= 6; i++) { sub(/^0[xX]/, "", $i); printf "%s", tolower($i) } print "" }' | grep .
}

# sysfs name of an I2C client, e.g. "5-0069".
bu_i2c_client()
{
	printf '%d-%04x' "$1" "$2"
}

# Effective I2C device list, rows "client|bus|addr|types|label|flags": the
# I2C_DEVICES rows, I2C_DEVICES_EXTRA rows replacing or adding entries,
# I2C_DEVICES_EXCLUDE rows dropped, rows of the BOARDS_ABSENT boards dropped.
bu_i2c_devices()
{
	bu_i2c_merged | bu_board_filter present
}

# The rows of the device list on the BOARDS_ABSENT boards.
bu_i2c_absent()
{
	bu_i2c_merged | bu_board_filter absent
}

# True if board NAME is one of BOARDS_ABSENT, case insensitive.
bu_board_absent()
{
	[ -n "$1" ] && bu_in_list "$(printf '%s' "$BOARDS_ABSENT" | tr 'a-z' 'A-Z')" \
		"$(printf '%s' "$1" | tr 'a-z' 'A-Z')"
}

# Keep the "present" or the "absent" rows, by their board=NAME flag.
bu_board_filter()
{
	awk -F'|' -v absent=" $(printf '%s' "$BOARDS_ABSENT" | tr ',\n\t' '   ') " -v want="$1" '
		BEGIN { absent = toupper(absent) }
		{
			gone = 0
			n = split($6, f, ",")
			for (i = 1; i <= n; i++)
				if (f[i] ~ /^board=/ && index(absent, " " toupper(substr(f[i], 7)) " "))
					gone = 1
			if (gone == (want == "absent"))
				print
		}'
}

bu_i2c_merged()
{
	{
		bu_rows "$I2C_DEVICES" | sed 's/^/D|/'
		bu_rows "$I2C_DEVICES_EXTRA" | sed 's/^/X|/'
		bu_rows "$I2C_DEVICES_EXCLUDE" | sed 's/^/R|/'
	} | while IFS='|' read -r src bus addr rest; do
		printf '%s|%s|%d|0x%02x|%s\n' "$src" "$(bu_i2c_client "$bus" "$addr")" \
			"$bus" "$addr" "$rest"
	done | awk -F'|' '
		{
			k = $2
			row = substr($0, 3)
			if ($1 == "R")
				drop[k] = 1
			else if ($1 == "X") {
				if (!(k in x))
					xo[nx++] = k
				x[k] = row
			} else if (!(k in d)) {
				o[n++] = k
				d[k] = row
			}
		}
		END {
			for (i = 0; i < n; i++) {
				k = o[i]
				if (k in drop)
					continue
				print ((k in x) ? x[k] : d[k])
			}
			for (i = 0; i < nx; i++)
				if (!(xo[i] in d) && !(xo[i] in drop))
					print x[xo[i]]
		}'
}

# Anchored ERE equivalent of a shell glob.
bu_glob_re()
{
	printf '^%s$\n' "$(printf '%s' "$1" | sed -e 's/[].+^$(){}|[\\]/\\&/g' \
		-e 's/\*/.*/g' -e 's/?/./g')"
}

# Driver bound to a sysfs device directory, empty if none.
bu_driver_of()
{
	[ -e "$1/driver" ] || return 0
	basename "$(readlink "$1/driver")"
}

# Product SKU (HID) of the running system.
bu_sku()
{
	bu_read "$BU_DMI/product_sku" 2>/dev/null ||
		bu_read "$BU_HWM/config/hid" 2>/dev/null
}

# Product name of the system: DMI, else the ONIE EEPROM decoded by hw-management.
bu_product()
{
	bu_read "$BU_DMI/product_name" 2>/dev/null && return
	sed -n 's/^Product Name:[[:space:]]*//p' "$BU_HWM/eeprom/vpd_data" 2>/dev/null | head -n 1 | grep .
}

# Decode an ONIE TLV EEPROM image. One tab separated line per record:
#   TLV <code> <name> <value>, CRC ok|bad <stored> <computed>, END <offset>,
#   ERR <message>.
bu_tlv_decode()
{
	od -An -v -tu1 "$1" 2>/dev/null | awk -f "$BU_DIR/lib/onie_tlv.awk"
}

# Value of field $2 in file $1 made of "Field: value" lines.
bu_field_of()
{
	awk -v f="$2" '
		{
			i = index($0, ":")
			if (!i)
				next
			k = substr($0, 1, i - 1)
			sub(/^[ \t]+/, "", k); sub(/[ \t]+$/, "", k)
			if (k != f)
				next
			v = substr($0, i + 1)
			sub(/^[ \t]+/, "", v); sub(/[ \t\r]+$/, "", v)
			print v
			found = 1
			exit
		}
		END { exit !found }' "$1"
}

bu_is_mac()
{
	printf '%s\n' "$1" | grep -Eq '^([0-9A-Fa-f]{2}[:-]?){5}[0-9A-Fa-f]{2}$'
}

# True if $1 and $2 are the same value, MAC addresses in any notation.
bu_same_value()
{
	if bu_is_mac "$1" && bu_is_mac "$2"; then
		[ "$(bu_norm_mac "$1")" = "$(bu_norm_mac "$2")" ]
	else
		[ "$1" = "$2" ]
	fi
}

# Name of the parsed EEPROM file $1 in messages, e.g. "SWB FRU EEPROM
# swb_data": hw-management parses the EEPROM labelled X_info into X_data,
# the board is the board= flag of that I2C device.
bu_eeprom_name()
{
	local board

	board=$(bu_i2c_merged | awk -F'|' -v l="${1%_data}_info" '
		$5 == l {
			n = split($6, f, ",")
			for (i = 1; i <= n; i++)
				if (f[i] ~ /^board=/) {
					print substr(f[i], 7)
					exit
				}
		}')
	if [ -n "$board" ]; then
		printf '%s FRU EEPROM %s\n' "$board" "$1"
	else
		printf 'FRU EEPROM %s\n' "$1"
	fi
}

# Check the EEPROM_FIELDS and EEPROM_EQUAL rows of the ONIE EEPROM
# (ONIE_EEPROM_DATA) with "onie", of the other FRU EEPROMs with "fru", one
# section per file. Returns 1 if there is no row to check.
bu_check_eeprom_fields()
{
	local dir="$BU_HWM/eeprom" onie files absent f name x field spec val a b va vb

	onie=$(basename "$ONIE_EEPROM_DATA")
	bu_rows "$EEPROM_FIELDS" | awk -F'|' -v o="$onie" -v m="$1" '($1 == o) == (m == "onie")' \
		> "$BU_TMP/eeprom.fields"
	bu_rows "$EEPROM_EQUAL" | awk -F'|' -v o="$onie" -v m="$1" '($1 == o) == (m == "onie")' \
		> "$BU_TMP/eeprom.equal"
	files=$(cut -d'|' -f1 "$BU_TMP/eeprom.fields" "$BU_TMP/eeprom.equal" | awk '!seen[$0]++')
	[ -n "$files" ] || return 1
	absent=$(bu_i2c_absent | awk -F'|' '$5 != "-" { print $5; sub(/_info$/, "_data", $5); print $5 }')
	for f in $files; do
		if [ "$1" = onie ]; then
			name="ONIE EEPROM $f"
		else
			name=$(bu_eeprom_name "$f")
		fi
		bu_section "$name ($dir/$f)"
		if bu_in_list "$absent" "$f"; then
			bu_skip "$name: board absent, not checked"
			continue
		fi
		if [ ! -s "$dir/$f" ]; then
			bu_fail "$name: missing or empty ($dir/$f)"
			continue
		fi
		awk -F'|' -v f="$f" '$1 == f' "$BU_TMP/eeprom.fields" > "$BU_TMP/eeprom.f"
		while IFS='|' read -r x field spec; do
			if ! val=$(bu_field_of "$dir/$f" "$field"); then
				if [ "$spec" = "?" ]; then
					bu_info "$name: no field '$field'"
				else
					bu_fail "$name: no field '$field'"
				fi
			elif bu_match "$val" "$spec"; then
				bu_pass "$name: $field = '$val'"
			else
				bu_fail "$name: $field = '$val', expected $(bu_spec_desc "$spec")"
			fi
		done < "$BU_TMP/eeprom.f"
		awk -F'|' -v f="$f" '$1 == f' "$BU_TMP/eeprom.equal" > "$BU_TMP/eeprom.f"
		while IFS='|' read -r x a b; do
			if ! va=$(bu_field_of "$dir/$f" "$a"); then
				bu_fail "$name: no field '$a'"
			elif ! vb=$(bu_field_of "$dir/$f" "$b"); then
				bu_fail "$name: no field '$b'"
			elif bu_same_value "$va" "$vb"; then
				bu_pass "$name: '$a' and '$b' agree ($va)"
			else
				bu_fail "$name: '$a' is '$va' but '$b' is '$vb'"
			fi
		done < "$BU_TMP/eeprom.f"
	done
}

# Flatten a JSON file into "path<TAB>value" lines, one per scalar leaf.
bu_json_flat()
{
	awk -f "$BU_DIR/lib/json_flat.awk" "$1"
}

# Hex dump of COUNT bytes of FILE at OFFSET, as one line of decimal values.
bu_peek()
{
	dd if="$1" bs=1 skip="$2" count="$3" 2>/dev/null | od -An -v -tu1 | tr -s ' \n' '  ' |
		sed -e 's/^ //' -e 's/ $//'
}

# Ask the operator a yes/no question, only in interactive mode.
# Returns 0 for yes, 1 for no, 2 if not interactive.
bu_ask()
{
	local answer

	[ "${BU_INTERACTIVE:-0}" = "1" ] || return 2
	[ -r /dev/tty ] || return 2
	printf '%s [y/n] ' "$1" > /dev/tty
	read -r answer < /dev/tty
	case $answer in
	y|Y|yes|YES) return 0 ;;
	esac
	return 1
}
