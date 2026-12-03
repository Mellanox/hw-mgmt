#!/bin/sh
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# Bring-up test runner for NVIDIA switch systems.
#
# Runs the tests of tests/ on the live system and checks it against the
# platform configuration of platforms/<platform>/. Every test ends with a
# PASS, FAIL or SKIP verdict; the logs of all tests, a summary and the list
# of failures are written to the output directory.
#
# POSIX sh, runs under bash, dash and busybox ash.

BU_DIR=$(cd "$(dirname "$0")" && pwd)
LC_ALL=C
export BU_DIR LC_ALL
. "$BU_DIR/lib/bringup-lib.sh"

# "name  description" of the stages/*.conf files, in bring-up order.
stage_list()
{
	local f

	for f in "$BU_DIR"/stages/*.conf; do
		[ -f "$f" ] || continue
		printf '                  %-10s %s\n' "$(basename "$f" .conf)" "$(sed -n 's/^# STAGE: *//p' "$f" | head -n 1)"
	done | sort -k2n
}

usage()
{
	cat <<EOF
Usage: $(basename "$0") [options]

  -p PLATFORM   platform directory under platforms/ (default: selected by
                the DMI product SKU, then by the product name)
  -S STAGE      bring-up stage (default: full):
$(stage_list)
  -c FILE       extra config file, sourced after the platform and stage
                config (repeatable)
  -D VAR=VALUE  override a config variable (repeatable)
  -t LIST       run only these tests (comma separated ids, numbers or
                ranges like 1-5), even if disabled in the config
  -x LIST       do not run these tests
  -w            allow tests that write to the hardware (EEPROM programming)
  -i            interactive: ask the operator to confirm what only a human
                can see, e.g. LED colors
  -s            strict: a test with warnings fails
  -o DIR        output directory (default: /tmp/bringup-<platform>-<time>)
  -v            print the test logs on the console while running
  -l            list the tests and exit
  -h            show this help

Exit status: 0 if all the tests that ran passed, 1 if a test failed, 2 on a
usage or configuration error.
EOF
}

die()
{
	printf '%s: %s\n' "$(basename "$0")" "$*" >&2
	exit 2
}

opt_platform=
BU_STAGE=${BU_STAGE:-full}
opt_configs=
opt_defines=
opt_only=
opt_exclude=
opt_outdir=
opt_list=0
BU_VERBOSE=0
BU_ALLOW_WRITE=${BU_ALLOW_WRITE:-0}
BU_INTERACTIVE=${BU_INTERACTIVE:-0}
BU_STRICT=${BU_STRICT:-0}

nl='
'
while getopts "p:S:c:D:t:x:o:wisvlh" opt; do
	case $opt in
	p) opt_platform=$OPTARG ;;
	S) BU_STAGE=$OPTARG ;;
	c) opt_configs="$opt_configs$OPTARG$nl" ;;
	D) opt_defines="$opt_defines$OPTARG$nl" ;;
	t) opt_only="$opt_only,$OPTARG" ;;
	x) opt_exclude="$opt_exclude,$OPTARG" ;;
	o) opt_outdir=$OPTARG ;;
	w) BU_ALLOW_WRITE=1 ;;
	i) BU_INTERACTIVE=1 ;;
	s) BU_STRICT=1 ;;
	v) BU_VERBOSE=1 ;;
	l) opt_list=1 ;;
	h) usage; exit 0 ;;
	*) usage >&2; exit 2 ;;
	esac
done
shift $((OPTIND - 1))
[ $# -eq 0 ] || die "unexpected argument '$1'"
export BU_ALLOW_WRITE BU_INTERACTIVE BU_STRICT BU_VERBOSE

#-----------------------------------------------------------------------------
# Tests: tests/NN-name.sh, id "name" with '-' turned into '_'.
#-----------------------------------------------------------------------------
test_id()
{
	basename "$1" .sh | sed -e 's/^[0-9]*-//' -e 's/-/_/g'
}

test_num()
{
	basename "$1" | sed 's/-.*//'
}

test_header()
{
	sed -n "s/^# $2: *//p" "$1" | head -n 1
}

# Return 0 if test file $1 is named by the comma separated list $2.
test_listed()
{
	local id num tok

	id=$(test_id "$1")
	num=$(test_num "$1")
	for tok in $(printf '%s' "$2" | tr ',' ' '); do
		case $tok in
		"$id"|"$num"|"$num-"*|"$(printf '%s' "$id" | tr '_' '-')") return 0 ;;
		esac
		# Allow "1" for "01" and ranges like "1-5".
		[ "$tok" -eq "$num" ] 2>/dev/null && return 0
		case $tok in
		*[0-9]-[0-9]*)
			[ "${tok%-*}" -le "$num" ] 2>/dev/null &&
				[ "$num" -le "${tok#*-}" ] 2>/dev/null && return 0 ;;
		esac
	done
	return 1
}

#-----------------------------------------------------------------------------
# Platform selection and config loading.
#-----------------------------------------------------------------------------
# Platform directory of SKU $1; platforms sharing a SKU are told apart by
# the product name, which is the directory name.
find_platform()
{
	local sku="$1" d skus found="" n=0 product

	for d in "$BU_DIR"/platforms/*/; do
		[ -f "$d/platform.conf" ] || continue
		skus=$(sed -n 's/^PLATFORM_SKUS=["'\'']*\([^"'\'']*\).*/\1/p' "$d"*.conf)
		bu_in_list "$skus" "$sku" || continue
		found="$found $(basename "$d")"
		n=$((n + 1))
	done
	[ "$n" -gt 0 ] || die "no platform config for SKU '${sku:-unknown}', use -p (available: $(ls "$BU_DIR/platforms" | grep -v '\.conf$' | tr '\n' ' '))"
	if [ "$n" -eq 1 ]; then
		echo "${found# }"
		return 0
	fi
	product=$(bu_product)
	[ -n "$product" ] && bu_in_list "$found" "$product" ||
		die "SKU $sku is shared by$found and product name '${product:-unknown}' is none of them, use -p"
	echo "$product"
}

load_config()
{
	local f line name value

	. "$BU_DIR/platforms/common.conf" || die "cannot load platforms/common.conf"
	for f in "$BU_PLATFORM_DIR"/*.conf; do
		[ "$f" = "$BU_PLATFORM_DIR/platform.conf" ] && continue
		[ -f "$f" ] && { . "$f" || die "cannot load $f"; }
	done
	. "$BU_PLATFORM_DIR/platform.conf" || die "cannot load $BU_PLATFORM_DIR/platform.conf"
	. "$BU_DIR/stages/$BU_STAGE.conf" || die "cannot load stages/$BU_STAGE.conf"

	while IFS= read -r f; do
		[ -n "$f" ] || continue
		[ -r "$f" ] || die "config file $f not readable"
		. "$f" || die "cannot load $f"
	done <<EOF
$opt_configs
EOF

	while IFS= read -r line; do
		[ -n "$line" ] || continue
		name=${line%%=*}
		value=${line#*=}
		case $name in
		''|[0-9]*|*[!A-Za-z0-9_]*) die "invalid -D '$line'" ;;
		esac
		[ "$name" != "$line" ] || die "invalid -D '$line', expected VAR=VALUE"
		eval "$name=\$value"
	done <<EOF
$opt_defines
EOF
}

# Value of a plain VAR="value" assignment in the config files of a platform.
platform_var()
{
	sed -n "s/^$2=[\"']*\([^\"']*\).*/\1/p" "$1"/*.conf | tail -n 1
}

case $BU_STAGE in
''|*[!A-Za-z0-9_-]*) die "invalid stage '$BU_STAGE'" ;;
esac
[ -f "$BU_DIR/stages/$BU_STAGE.conf" ] ||
	die "unknown stage '$BU_STAGE', one of: $(stage_list | awk '{ printf "%s ", $1 }')"

sku=$(bu_sku)
if [ -n "$opt_platform" ]; then
	BU_PLATFORM=$opt_platform
else
	BU_PLATFORM=$(find_platform "$sku") || exit
fi
[ -f "$BU_DIR/platforms/$BU_PLATFORM/platform.conf" ] || die "no platforms/$BU_PLATFORM/platform.conf"
if [ "$BU_STAGE" = surrogate ]; then
	sur=$(platform_var "$BU_DIR/platforms/$BU_PLATFORM" PLATFORM_SURROGATE)
	if [ -n "$sur" ]; then
		[ -f "$BU_DIR/platforms/$sur/platform.conf" ] ||
			die "stage surrogate: no platforms/$sur/platform.conf, the surrogate of $BU_PLATFORM"
		BU_PLATFORM=$sur
	elif [ -z "$(platform_var "$BU_DIR/platforms/$BU_PLATFORM" PLATFORM_SURROGATE_FOR)" ]; then
		die "stage surrogate: $BU_PLATFORM has no PLATFORM_SURROGATE and is not a surrogate itself"
	fi
fi
BU_PLATFORM_DIR=$BU_DIR/platforms/$BU_PLATFORM
export BU_PLATFORM BU_PLATFORM_DIR BU_STAGE
load_config

for b in $(printf '%s' "$BOARDS_ABSENT" | tr ',' ' '); do
	[ -z "$BOARDS" ] || bu_in_list "$(printf '%s' "$BOARDS" | tr 'a-z' 'A-Z')" "$(printf '%s' "$b" | tr 'a-z' 'A-Z')" ||
		die "BOARDS_ABSENT: unknown board '$b', boards are $BOARDS"
done

#-----------------------------------------------------------------------------
# Selection.
#-----------------------------------------------------------------------------
# Prints "run" or the reason why the test does not run.
test_state()
{
	local f="$1" id var tags

	id=$(test_id "$f")
	tags=$(test_header "$f" TAGS)
	if [ -n "$opt_only" ]; then
		test_listed "$f" "$opt_only" || { echo "not selected"; return; }
	else
		var=TEST_$(printf '%s' "$id" | tr 'a-z' 'A-Z')
		eval "var=\${$var:-1}"
		[ "$var" = "0" ] && { echo "disabled in config"; return; }
		test_listed "$f" "${TESTS_DISABLED:-}" && { echo "disabled in config"; return; }
		test_listed "$f" "$STAGE_TESTS_DISABLED" && { echo "not for stage $BU_STAGE"; return; }
	fi
	test_listed "$f" "$opt_exclude" && { echo "excluded"; return; }
	if bu_in_list "$tags" write && [ "$BU_ALLOW_WRITE" != "1" ]; then
		echo "writes to the hardware, needs -w"
		return
	fi
	echo run
}

if [ "$opt_list" = "1" ]; then
	printf 'Platform %s, SKU %s, stage %s%s\n\n' "$BU_PLATFORM" "${sku:-unknown}" "$BU_STAGE" \
		"${BOARDS_ABSENT:+, boards absent: $BOARDS_ABSENT}"
	for f in "$BU_DIR"/tests/[0-9][0-9]-*.sh; do
		state=$(test_state "$f")
		[ "$state" = run ] && state=enabled
		printf '%s  %-18s %s\n' "$(test_num "$f")" "$(test_id "$f")" "$(test_header "$f" DESC)"
		[ "$state" = enabled ] || printf '%22s[%s]\n' '' "$state"
	done
	exit 0
fi

#-----------------------------------------------------------------------------
# Run.
#-----------------------------------------------------------------------------
stamp=$(date +%Y%m%d-%H%M%S)
BU_OUT=${opt_outdir:-/tmp/bringup-$BU_PLATFORM-$stamp}
mkdir -p "$BU_OUT/.tmp" || die "cannot create $BU_OUT"
BU_OUT=$(cd "$BU_OUT" && pwd)
export BU_OUT

if [ -t 1 ]; then
	c_pass=$(printf '\033[32m'); c_fail=$(printf '\033[31m')
	c_skip=$(printf '\033[33m'); c_off=$(printf '\033[0m')
else
	c_pass=; c_fail=; c_skip=; c_off=
fi

summary=$BU_OUT/summary.txt
failures=$BU_OUT/failures.log
: > "$failures"

{
	echo "Bring-up test report"
	echo "Platform:  $BU_PLATFORM (SKU ${sku:-unknown})"
	echo "Stage:     $BU_STAGE${BOARDS_ABSENT:+, boards absent: $BOARDS_ABSENT}"
	echo "Host:      $(uname -n 2>/dev/null)"
	echo "Kernel:    $(uname -r 2>/dev/null)"
	echo "Date:      $(date)"
	echo "Output:    $BU_OUT"
	bu_is_root || echo "Note:      not running as root, some checks are skipped"
	echo
	printf '%-3s %-18s %-7s %6s  %s\n' "#" "Test" "Result" "Time" "Notes"
} > "$summary"
cat "$summary"

n_pass=0; n_fail=0; n_skip=0
for f in "$BU_DIR"/tests/[0-9][0-9]-*.sh; do
	BU_TEST_ID=$(test_id "$f")
	num=$(test_num "$f")
	log=$BU_OUT/$num-$BU_TEST_ID.log
	BU_RESULT=$BU_OUT/.tmp/$num.result
	BU_TMP=$BU_OUT/.tmp/$num
	export BU_TEST_ID BU_RESULT BU_TMP
	mkdir -p "$BU_TMP"
	: > "$BU_RESULT"

	state=$(test_state "$f")
	t0=$(date +%s)
	rc=0
	if [ "$state" = run ]; then
		{
			echo "Test $num $BU_TEST_ID: $(test_header "$f" DESC)"
			echo "Started $(date)"
		} > "$log"
		if [ "$BU_VERBOSE" = "1" ]; then
			echo
			{ ( . "$f" && run_test ) 2>&1; echo $? > "$BU_TMP/.rc"; } | tee -a "$log"
			rc=$(cat "$BU_TMP/.rc" 2>/dev/null || echo 1)
		else
			( . "$f" && run_test ) >> "$log" 2>&1 < /dev/null
			rc=$?
		fi
	fi
	t1=$(date +%s)

	fails=$(grep -c '^FAIL' "$BU_RESULT")
	warns=$(grep -c '^WARN' "$BU_RESULT")
	passes=$(grep -c '^PASS' "$BU_RESULT")
	skips=$(grep -c '^SKIP' "$BU_RESULT")
	notes=
	if [ "$state" != run ]; then
		verdict=SKIP; notes=$state
	elif [ "$fails" -gt 0 ]; then
		verdict=FAIL; notes="$fails failed"
	elif [ "$rc" -ne 0 ]; then
		verdict=FAIL; notes="test aborted with status $rc"
		bu_record FAIL "test aborted with status $rc"
	elif [ "$BU_STRICT" = "1" ] && [ "$warns" -gt 0 ]; then
		verdict=FAIL; notes="strict mode"
	elif [ "$passes" -eq 0 ]; then
		verdict=SKIP; notes="nothing checked"
		[ "$skips" -gt 0 ] && notes=$(sed -n 's/^SKIP //p' "$BU_RESULT" | head -n 1)
	else
		verdict=PASS; notes="$passes checks"
	fi
	[ "$warns" -gt 0 ] && notes="$notes, $warns warnings"

	case $verdict in
	PASS) n_pass=$((n_pass + 1)); color=$c_pass ;;
	FAIL) n_fail=$((n_fail + 1)); color=$c_fail ;;
	*) n_skip=$((n_skip + 1)); color=$c_skip ;;
	esac

	if [ "$state" = run ]; then
		printf '\nResult: %s (%s)\n' "$verdict" "$notes" >> "$log"
		if grep -Eq '^(FAIL|WARN)' "$BU_RESULT"; then
			{
				printf '[%s %s] %s, log %s\n' "$num" "$BU_TEST_ID" "$verdict" "$log"
				sed -n -e 's/^FAIL /  FAIL  /p' -e 's/^WARN /  WARN  /p' "$BU_RESULT"
				echo
			} >> "$failures"
		fi
	elif [ "$state" = "not selected" ]; then
		n_skip=$((n_skip - 1))
		continue
	fi

	line=$(printf '%-3s %-18s %-7s %5ss  %s' "$num" "$BU_TEST_ID" "$verdict" "$((t1 - t0))" "$notes")
	printf '%s\n' "$line" >> "$summary"
	if [ "$BU_VERBOSE" = "1" ] && [ "$state" = run ]; then
		echo
	fi
	printf '%s%s%s\n' "$color" "$line" "$c_off"
done

{
	echo
	echo "Summary: $n_pass passed, $n_fail failed, $n_skip skipped"
	[ -s "$failures" ] && echo "Failures and warnings: $failures"
	echo "Logs: $BU_OUT"
} | tee -a "$summary"
rm -rf "$BU_OUT/.tmp"

[ "$n_fail" -eq 0 ]
