#!/bin/bash
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only OR BSD-3-Clause
#
# Offline checks for the safety behaviour of the BMC VR DPC flashing tool:
#   - I2C ownership is checked before any VR read
#   - DPC_IGNORE_POWERON from the environment reaches the updaters
#   - Renesas RESTORE_CFG is skipped with --ignore-poweron; signals stop the flash
#   - the Renesas .hex fallback decodes hex digits; hex CSV page numbers work
#   - Infineon refuses to invalidate a section whose replacement does not fit in OTP
#   - MPS: WRITE_PROTECT is removed before the first register write and restored,
#     and a retry stores registers that an earlier run wrote but did not store
# Runs the real code with fake i2cget/i2cset; no hardware required.
#
# Exit: 0 if all checks pass; 1 otherwise.

set -u
set +e

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
BIN="$SCRIPT_DIR/../usr/usr/bin"
ENTRY="$BIN/hw-management-dpc-update.sh"
READ_VR="$BIN/hw-management-read-vr-model-version.sh"
MPS="$BIN/hw-management-vr-dpc-update.sh"
INF="$BIN/hw-management-vr-dpc-infineon-update.sh"
REN="$BIN/hw-management-vr-dpc-renesas-update.sh"

failures=0
ok()   { echo "OK: $*"; }
fail() { echo "FAIL: $*" >&2; failures=$((failures + 1)); }
check() {
	local name="$1" want="$2" got="$3"
	if [[ "$got" == "$want" ]]; then ok "$name"; else fail "$name: want '$want', got '$got'"; fi
}

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
FIX="$WORK/fix"
mkdir "$FIX"
. "$SCRIPT_DIR/hw-management-bmc-dpc-test-lib.sh"
dpc_write_fixtures "$FIX"

# Top-level function bodies of a script (the scripts run main when sourced).
extract_fn() {
	local script="$1" f
	shift
	for f in "$@"; do
		awk -v n="$f" '$0 ~ "^"n"\\(\\)" {p=1} p {print} p && /^}/ {exit}' "$script"
	done
}

# ── ownership before VR reads ────────────────────────────────────────────────

echo 0 >"$WORK/ctrl"
got=$(DPC_BMC_TO_CPU_CTRL="$WORK/ctrl" DEVTREE_FILE=/dev/null bash "$READ_VR" --show 2>&1; echo "rc=$?")
if [[ "$got" == *"does not own"* && "$got" == *"rc=1" ]]; then
	ok "read-vr --show refuses while bmc_to_cpu_ctrl=0"
else
	fail "read-vr --show with bmc_to_cpu_ctrl=0: '$got'"
fi
got=$(DPC_BMC_TO_CPU_CTRL="$WORK/missing" DEVTREE_FILE=/dev/null bash "$READ_VR" --show 2>&1; echo "rc=$?")
[[ "$got" == *"missing"* && "$got" == *"rc=1" ]] && ok "read-vr --show refuses without bmc_to_cpu_ctrl" \
	|| fail "read-vr --show without the node: '$got'"
got=$(DPC_BMC_TO_CPU_CTRL="$WORK/ctrl" bash "$READ_VR" --help >/dev/null 2>&1; echo "rc=$?")
check "read-vr --help works without ownership" "rc=0" "$got"
echo 1 >"$WORK/ctrl"
# read-vr checks that the i2c tools exist before it reads anything.
mkdir "$WORK/stubbin"
for t in i2cget i2cset i2ctransfer; do printf '#!/bin/sh\nexit 0\n' >"$WORK/stubbin/$t"; chmod +x "$WORK/stubbin/$t"; done
printf 'lm75 0x48 4 amb\n' >"$WORK/devtree"
got=$(PATH="$WORK/stubbin:$PATH" DPC_BMC_TO_CPU_CTRL="$WORK/ctrl" DEVTREE_FILE="$WORK/devtree" bash "$READ_VR" --show >/dev/null 2>&1; echo "rc=$?")
check "read-vr --show runs with bmc_to_cpu_ctrl=1" "rc=0" "$got"

# Entry script: read_vr_json_or_die must check ownership before it runs the reader.
cat >"$WORK/fake_read_vr.sh" <<EOF
#!/bin/bash
touch "$WORK/reader_ran"
echo '[]'
EOF
{
	echo 'die() { echo "die: $*" >&2; exit 1; }'
	echo "BMC_TO_CPU_CTRL=$WORK/ctrl"
	extract_fn "$ENTRY" check_bmc_i2c_ownership read_vr_json_or_die |
		sed "s#/usr/bin/hw-management-read-vr-model-version.sh#$WORK/fake_read_vr.sh#"
	echo 'read_vr_json_or_die'
} >"$WORK/entry_read.sh"
# read_vr_json_or_die validates the reader output with `jq empty`; the CI image has no jq.
mkdir "$WORK/jqstub"
printf '#!/bin/sh\nexit 0\n' >"$WORK/jqstub/jq"; chmod +x "$WORK/jqstub/jq"
echo 0 >"$WORK/ctrl"; rm -f "$WORK/reader_ran"
PATH="$WORK/jqstub:$PATH" bash "$WORK/entry_read.sh" >/dev/null 2>&1; rc=$?
[[ $rc -ne 0 && ! -e "$WORK/reader_ran" ]] && ok "entry: reader not run while the CPU owns the bus" \
	|| fail "entry: reader ran or rc=0 with bmc_to_cpu_ctrl=0 (rc=$rc)"
echo 1 >"$WORK/ctrl"
PATH="$WORK/jqstub:$PATH" bash "$WORK/entry_read.sh" >/dev/null 2>&1; rc=$?
[[ $rc -eq 0 && -e "$WORK/reader_ran" ]] && ok "entry: reader runs with bmc_to_cpu_ctrl=1" \
	|| fail "entry: reader did not run with bmc_to_cpu_ctrl=1 (rc=$rc)"

# ── DPC_IGNORE_POWERON from the environment ──────────────────────────────────

{
	grep '^DPC_IGNORE_POWERON=' "$ENTRY"
	sed -n '/^apply_cmd() {/,/^  export DPC_IGNORE_POWERON$/p' "$ENTRY"
	echo '  echo "ignore=$DPC_IGNORE_POWERON"'
	echo '}'
	echo 'apply_cmd "$@"'
} >"$WORK/apply_env.sh"
check "DPC_IGNORE_POWERON default" "ignore=0" "$(env -u DPC_IGNORE_POWERON bash "$WORK/apply_env.sh" pkg)"
check "DPC_IGNORE_POWERON=1 from the environment" "ignore=1" "$(DPC_IGNORE_POWERON=1 bash "$WORK/apply_env.sh" pkg)"
check "--ignore-poweron" "ignore=1" "$(env -u DPC_IGNORE_POWERON bash "$WORK/apply_env.sh" --ignore-poweron pkg)"

# ── Renesas: RESTORE_CFG and signals ─────────────────────────────────────────

sed -n '/restore_args=(-S/,/^      fi$/p' "$ENTRY" >"$WORK/restore_block.sh"
for p in 0 1; do
	got=$(DPC_RENESAS_RESTORE_CFG_ID=14 DPC_IGNORE_POWERON=$p bash -c 'info() { :; }; source "$1"; echo "[${restore_args[*]}]"' _ "$WORK/restore_block.sh")
	want="[-S 14]"; [[ $p -eq 1 ]] && want="[]"
	check "Renesas -S with DPC_IGNORE_POWERON=$p" "$want" "$got"
done

# The signal traps must end the flash; the EXIT trap rebinds the driver.
trap_lines=$(grep -E "^[[:space:]]*trap " "$REN")
if grep -q "trap 'rebind_driver_if_unbound' EXIT$" <<<"$trap_lines" \
	&& grep -q "trap 'exit 130' INT" <<<"$trap_lines" \
	&& grep -q "trap 'exit 143' TERM" <<<"$trap_lines" \
	&& grep -q "trap 'exit 129' HUP" <<<"$trap_lines"; then
	ok "Renesas: INT/TERM/HUP exit, EXIT rebinds"
else
	fail "Renesas traps: $trap_lines"
fi

# ── Renesas .hex fallback and hex CSV pages ──────────────────────────────────

{
	extract_fn "$ENTRY" dpc_tolower renesas_hex_expected_user_data
	echo 'renesas_hex_expected_user_data "$@"'
} >"$WORK/hexfn.sh"
# record: 00 <addr 2 bytes> <cmd> <lo> <hi> <checksum>
printf '000000b258050 0\n' | tr -d ' ' >"$WORK/hex_58_05"
printf '000000b265050 0\n' | tr -d ' ' >"$WORK/hex_65_05"
printf '000000b2abcd00\n' >"$WORK/hex_ab_cd"
check "hex fallback: bytes 58 05 -> 0x0558" "0x0558" "$(bash "$WORK/hexfn.sh" "$WORK/hex_58_05" B2)"
check "hex fallback: bytes 65 05 -> 0x0565" "0x0565" "$(bash "$WORK/hexfn.sh" "$WORK/hex_65_05" B2)"
check "hex fallback: bytes ab cd -> 0xcdab" "0xcdab" "$(bash "$WORK/hexfn.sh" "$WORK/hex_ab_cd" B2)"

printf 'a,b,c\n0x60,0xBA,RW,n,2,0xAAAA,n,2,0x0100,n,2,0x0200\n' >"$WORK/pages.csv"
{
	extract_fn "$ENTRY" csv_expected_for_page_cmd
	echo 'csv_expected_for_page_cmd "$@"'
} >"$WORK/pagefn.sh"
for pg in 1 01 0x01 0X1; do
	check "csv page '$pg' selects the page 1 column" "0x0100" "$(bash "$WORK/pagefn.sh" "$WORK/pages.csv" "$pg" 0xBA)"
done
check "csv page 0x00 selects the page 0 column" "0xaaaa" "$(bash "$WORK/pagefn.sh" "$WORK/pages.csv" 0x00 0xBA)"
check "csv page 3 is rejected" "" "$(bash "$WORK/pagefn.sh" "$WORK/pages.csv" 3 0xBA)"
# The page comes from the package: text after a number must not be evaluated as arithmetic.
rm -f "$WORK/injected"
got=$(bash "$WORK/pagefn.sh" "$WORK/pages.csv" "0x01+a[\$(touch $WORK/injected)]" 0xBA)
[[ -z "$got" && ! -e "$WORK/injected" ]] && ok "csv page with a command in it is rejected, nothing runs" \
	|| fail "csv page injection: got '$got', injected=$([[ -e "$WORK/injected" ]] && echo yes || echo no)"
rm -f "$WORK/injected"
got=$(bash "$WORK/pagefn.sh" "$WORK/pages.csv" "1+a[\$(touch $WORK/injected)]" 0xBA)
[[ -z "$got" && ! -e "$WORK/injected" ]] && ok "decimal page with a command in it is rejected, nothing runs" \
	|| fail "decimal page injection: got '$got'"

# ── Infineon: OTP space before invalidation ──────────────────────────────────

{
	echo 'log_info() { :; }; log_error() { echo "error: $*"; }; log_warn() { echo "warn: $*"; }'
	echo 'I2C_BUS=1; DEVICE_ADDR=0x40'
	echo 'get_otp_partition_size_remaining() { echo "$REMAIN"; }'
	echo '_read_section_crc_expected_from_params() { sed -n "s/^crc=//p" "$1"; }'
	echo '_od_hex_n() { echo 0b; }'
	echo 'get_crc() { echo "$DEV_CRC"; }'
	echo '_normalize_crc32_hex() { echo "${1,,}"; }'
	extract_fn "$INF" _section_otp_bytes _section_needs_upload check_otp_fits_sections
	echo 'check_otp_fits_sections "$@"; echo "rc=$?"'
} >"$WORK/otpfn.sh"
head -c 100 /dev/zero >"$WORK/sec.bin"
printf 'size=120\n' >"$WORK/sec.params"
for rem in 0 119; do
	got=$(REMAIN=$rem DEV_CRC= bash "$WORK/otpfn.sh" "$WORK/sec.bin")
	[[ "$got" == *"insufficient"* && "$got" == *"rc=1" ]] && ok "OTP $rem bytes left, section needs 120: refused" \
		|| fail "OTP $rem bytes left, section needs 120: '$got'"
done
check "OTP 120 bytes left, section needs 120: allowed" "rc=0" "$(REMAIN=120 DEV_CRC= bash "$WORK/otpfn.sh" "$WORK/sec.bin" | tail -n1)"
printf 'size=120\ncrc=0xAABBCCDD\n' >"$WORK/sec.params"
check "section already current needs no OTP space" "rc=0" "$(REMAIN=0 DEV_CRC=0xaabbccdd bash "$WORK/otpfn.sh" "$WORK/sec.bin" | tail -n1)"
got=$(REMAIN=0 DEV_CRC=0x11111111 bash "$WORK/otpfn.sh" "$WORK/sec.bin")
[[ "$got" == *"insufficient"* ]] && ok "section with a different CRC is counted" || fail "section with a different CRC: '$got'"
# flash -n only uses the scratchpad: a shortage is reported, the preview goes on.
printf 'size=120\n' >"$WORK/sec.params"
got=$(DRY_RUN=1 REMAIN=0 DEV_CRC= bash "$WORK/otpfn.sh" "$WORK/sec.bin")
[[ "$got" == *"warn:"*"DRY_RUN"* && "$got" == *"rc=0" ]] && ok "flash -n: OTP shortage is a warning, not a stop" \
	|| fail "flash -n with a full OTP: '$got'"

# ── MPS updater: write protect and unsaved updates ───────────────────────────

mkdir -p "$WORK/bin" "$WORK/cfg" "$WORK/unsaved" "$WORK/sys/i2c-28"
cat >"$WORK/bin/i2cset" <<'EOF'
#!/bin/bash
# i2cset [-y] [-f] BUS ADDR REG [VAL [b|w]]; logs every call, keeps registers per page.
args=()
for a in "$@"; do [[ "$a" == -* ]] || args+=("$a"); done
reg=${args[2]}; val=${args[3]-}
st="$STATE"; mkdir -p "$st"
echo "$reg ${val:-STORE}" >> "$st/calls"
if (( reg == 0 )); then echo "$val" > "$st/page"; exit 0; fi
if [[ -z "$val" ]]; then
	[[ -n "${FAIL_STORE:-}" ]] && exit 1
	exit 0
fi
page=$(cat "$st/page" 2>/dev/null || echo 0)
(( reg == 0x10 )) && page=0
echo "$val" > "$st/p${page}_$((reg))"
EOF
cat >"$WORK/bin/i2cget" <<'EOF'
#!/bin/bash
args=(); w=0
for a in "$@"; do [[ "$a" == -* ]] || args+=("$a"); done
[[ "${args[3]-}" == w ]] && w=1
reg=${args[2]}; st="$STATE"
[[ -n "${FAIL_WP_READ:-}" ]] && (( reg == 0x10 )) && exit 1
page=$(cat "$st/page" 2>/dev/null || echo 0)
(( reg == 0x10 )) && page=0
v=$(cat "$st/p${page}_$((reg))" 2>/dev/null || echo 0)
if [[ $w -eq 1 ]]; then printf '0x%04x\n' "$v"; else printf '0x%02x\n' "$v"; fi
EOF
chmod +x "$WORK/bin/"*
printf 'WP_VAL=0x00\n' >"$WORK/mps.conf"
echo 1 >"$WORK/bus_ctrl"; echo 1 >"$WORK/pwr_down"

run_mps() {
	PATH="$WORK/bin:$PATH" STATE="$WORK/state" FAIL_STORE="${FAIL_STORE:-}" FAIL_WP_READ="${FAIL_WP_READ:-}" config_path="$WORK/cfg" DPC_I2C_DEV_DIR="$WORK/sys" \
		DPC_BMC_TO_CPU_CTRL="$WORK/bus_ctrl" DPC_PWR_DOWN_FILE="$WORK/pwr_down" DPC_UNSAVED_DIR="${UNSAVED_OVERRIDE:-$WORK/unsaved}" \
		bash "$MPS" 28 mp29816 0 "$FIX/pkg_15col.csv" "$FIX/crc_bare" "$WORK/mps.conf" >"$WORK/mps.out" 2>&1
	echo $?
}
# Device registers differ from the CSV and WRITE_PROTECT is set (0x20).
rm -rf "$WORK/state"; mkdir -p "$WORK/state"; echo 0 >"$WORK/state/page"; echo 0x20 >"$WORK/state/p0_16"
check "MPS flash with WRITE_PROTECT set: rc" "0" "$(run_mps)"
first_write=$(awk '$1 != "0x00" && $1 != "0x10" && $1 != "0x03" {print NR; exit}' "$WORK/state/calls")
unlock=$(awk '$1 == "0x10" {print NR; exit}' "$WORK/state/calls")
store=$(awk '$2 == "STORE" {print NR; exit}' "$WORK/state/calls")
last_wp=$(awk '$1 == "0x10" {v=$2} END {print v}' "$WORK/state/calls")
if [[ -n "$unlock" && -n "$first_write" && "$unlock" -lt "$first_write" ]]; then
	ok "MPS: WRITE_PROTECT removed before the first register write"
else
	fail "MPS: unlock at call $unlock, first register write at call $first_write"
fi
[[ -n "$store" && "$store" -gt "$first_write" ]] && ok "MPS: STORE_USER after the register writes" || fail "MPS: STORE at $store"
check "MPS: previous WRITE_PROTECT restored" "0x20" "${last_wp,,}"
[[ ! -e "$WORK/unsaved/28-0x66" ]] && ok "MPS: no unsaved marker after a stored update" || fail "MPS: marker left after a successful store"

# STORE_USER fails: the marker stays, and a retry stores although every register now matches.
rm -rf "$WORK/state" "$WORK/unsaved"/*; mkdir -p "$WORK/state"; echo 0 >"$WORK/state/page"
check "MPS flash with a failing STORE_USER: rc" "1" "$(FAIL_STORE=1 run_mps)"
[[ -e "$WORK/unsaved/28-0x66" ]] && ok "MPS: failed store leaves the unsaved marker" || fail "MPS: no marker after a failed store"
rm -f "$WORK/state/calls"
check "MPS retry: rc" "0" "$(run_mps)"
store=$(awk '$2 == "STORE" {print NR; exit}' "$WORK/state/calls")
[[ -n "$store" ]] && ok "MPS retry stores registers that were written earlier" || fail "MPS retry did not store"
[[ ! -e "$WORK/unsaved/28-0x66" ]] && ok "MPS: marker cleared by the retry" || fail "MPS: marker left after the retry"
rm -f "$WORK/state/calls"
check "MPS rerun with nothing pending: rc" "0" "$(run_mps)"
store=$(awk '$2 == "STORE" {print NR; exit}' "$WORK/state/calls")
[[ -z "$store" ]] && ok "MPS: no store when nothing is pending" || fail "MPS: stored with nothing to store"

# The old WRITE_PROTECT value cannot be read: do not unlock, write nothing, leave no marker.
rm -rf "$WORK/state" "$WORK/unsaved"/*; mkdir -p "$WORK/state"; echo 0 >"$WORK/state/page"; echo 0x20 >"$WORK/state/p0_16"
check "MPS with an unreadable WRITE_PROTECT: rc" "1" "$(FAIL_WP_READ=1 run_mps)"
wp_writes=$(awk '$1 == "0x10" {n++} END {print n+0}' "$WORK/state/calls")
reg_writes=$(awk '$1 != "0x00" && $1 != "0x10" && $1 != "0x03" {n++} END {print n+0}' "$WORK/state/calls")
check "MPS with an unreadable WRITE_PROTECT: nothing written" "0 0" "$wp_writes $reg_writes"
[[ ! -e "$WORK/unsaved/28-0x66" ]] && ok "MPS: no marker when nothing was written" || fail "MPS: marker left although nothing was written"

# No marker, no write: a failed store could not be recovered.
rm -rf "$WORK/state"; mkdir -p "$WORK/state"; echo 0 >"$WORK/state/page"
: >"$WORK/notadir"
check "MPS with an unwritable marker directory: rc" "1" "$(UNSAVED_OVERRIDE="$WORK/notadir/x" run_mps)"
reg_writes=$(awk '$1 != "0x00" && $1 != "0x10" && $1 != "0x03" {n++} END {print n+0}' "$WORK/state/calls" 2>/dev/null)
check "MPS with an unwritable marker directory: nothing written" "0" "$reg_writes"

echo
if [[ $failures -eq 0 ]]; then
	echo "RESULT: all checks passed"
	exit 0
fi
echo "RESULT: $failures check(s) failed" >&2
exit 1
