#!/bin/bash
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only OR BSD-3-Clause
#
# Offline checks for the safety behaviour of the VR DPC flashing tool:
#   - signals stop a Renesas flash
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
BIN="$SCRIPT_DIR/../../usr/usr/bin"
ENTRY="$BIN/hw-management-dpc-update.sh"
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

# Top-level function bodies of a script (the scripts run main when sourced).
extract_fn() {
	local script="$1" f
	shift
	for f in "$@"; do
		awk -v n="$f" '$0 ~ "^"n"\\(\\)" {p=1} p {print} p && /^}/ {exit}' "$script"
	done
}

# ── Renesas: signals ─────────────────────────────────────────────────────────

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
	extract_fn "$ENTRY" renesas_hex_expected_user_data
	echo 'renesas_hex_expected_user_data "$@"'
} >"$WORK/hexfn.sh"
# record: 00 <addr 2 bytes> <cmd> <lo> <hi> <checksum>
printf '000000b2580500\n' >"$WORK/hex_58_05"
printf '000000b2650500\n' >"$WORK/hex_65_05"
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
for pg in "0x01+a[\$(touch $WORK/injected)]" "1+a[\$(touch $WORK/injected)]"; do
	rm -f "$WORK/injected"
	got=$(bash "$WORK/pagefn.sh" "$WORK/pages.csv" "$pg" 0xBA)
	[[ -z "$got" && ! -e "$WORK/injected" ]] && ok "csv page '${pg%%+*}+...' with a command in it is rejected, nothing runs" \
		|| fail "csv page injection: got '$got', injected=$([[ -e "$WORK/injected" ]] && echo yes || echo no)"
done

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

# The upload loop keeps the CRC decision of the space check.
{
	echo 'log_info() { :; }; log_error() { :; }; log_warn() { :; }'
	echo 'I2C_BUS=1; DEVICE_ADDR=0x40'
	echo 'get_otp_partition_size_remaining() { echo 1000; }'
	echo '_read_section_crc_expected_from_params() { sed -n "s/^crc=//p" "$1"; }'
	echo '_od_hex_n() { echo 0b; }'
	echo 'get_crc() { echo "$DEV_CRC"; }'
	echo '_normalize_crc32_hex() { echo "${1,,}"; }'
	extract_fn "$INF" _section_otp_bytes _section_needs_upload _section_counted_for_upload check_otp_fits_sections
	echo 'check_otp_fits_sections "$1"; _section_counted_for_upload "$1"; echo "counted=$?"'
} >"$WORK/countfn.sh"
printf 'size=120\ncrc=0xAABBCCDD\n' >"$WORK/sec.params"
check "section with a matching CRC is not uploaded" "counted=1" "$(DEV_CRC=0xaabbccdd bash "$WORK/countfn.sh" "$WORK/sec.bin")"
check "section with a different CRC is uploaded" "counted=0" "$(DEV_CRC=0x11111111 bash "$WORK/countfn.sh" "$WORK/sec.bin")"
check "section with an unreadable CRC is uploaded" "counted=0" "$(DEV_CRC= bash "$WORK/countfn.sh" "$WORK/sec.bin")"
loop_crc_reads=$(sed -n '/^        for i in "${!section_bins\[@\]}"; do$/,/^        done$/p' "$INF" | grep -c 'get_crc ')
check "Infineon upload loop does not read the section CRC again" "0" "$loop_crc_reads"

# ── MPS updater: write protect and unsaved updates ───────────────────────────

mkdir -p "$WORK/bin" "$WORK/cfg" "$WORK/unsaved" "$WORK/sys/i2c-28"
cat >"$WORK/bin/i2cset" <<'EOF'
#!/bin/bash
# i2cset [-y] [-f] BUS ADDR REG [VAL [mode]]; logs every call, keeps registers per page.
args=()
for a in "$@"; do [[ "$a" == -* ]] || args+=("$a"); done
reg=${args[2]}; val=${args[3]-}
st="$STATE"; mkdir -p "$st"
echo "$reg ${val:-STORE}" >> "$st/calls"
if (( reg == 0 )); then echo "$val" > "$st/page"; exit 0; fi
[[ -n "${FAIL_WP_RESTORE:-}" ]] && (( reg == 0x10 )) && [[ "$val" != 0x00 ]] && exit 1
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
# The updater takes hw-management-helpers.sh from the current directory first. An empty one
# there keeps an installed copy from replacing config_path with the real one.
: >"$WORK/hw-management-helpers.sh"
printf '#!/bin/sh\nexit 0\n' >"$WORK/bin/logger"
printf '#!/bin/sh\nexit 0\n' >"$WORK/bin/sleep"
chmod +x "$WORK/bin/"*
printf 'Device Address,Command code,W/R,Page0.Command name,Page0.Byte,Page0.Value,Page1.Command name,Page1.Byte,Page1.Value,Page2.Command name,Page2.Byte,Page2.Value\n' >"$WORK/pkg.csv"
printf '0x66,0x05,RW,MFR_A,2,0x640a,MFR_A,2,0x7714,,,\n0x66,0x1D,RW,,,,,,,MFR_B,2,0xb816\n' >>"$WORK/pkg.csv"
printf 'crc normal 96CA\ncrc multi 1234\n' >"$WORK/pkg.crc"
printf 'WP_VAL=0x00\n' >"$WORK/mps.conf"

# run_mps [crc_file]: without a CRC file the updater goes straight to the register compare.
run_mps() {
	(cd "$WORK" && PATH="$WORK/bin:$PATH" STATE="$WORK/state" FAIL_STORE="${FAIL_STORE:-}" FAIL_WP_READ="${FAIL_WP_READ:-}" FAIL_WP_RESTORE="${FAIL_WP_RESTORE:-}" \
		config_path="$WORK/cfg" DPC_I2C_DEV_DIR="$WORK/sys" DPC_UNSAVED_DIR="${UNSAVED_OVERRIDE:-$WORK/unsaved}" \
		bash "$MPS" 28 mp2975 0 "$WORK/pkg.csv" "${1-}" "$WORK/mps.conf" >"$WORK/mps.out" 2>&1)
	echo $?
}
reg_write_filter='$1 != "0x00" && $1 != "0x10" && $1 != "0x03" && $2 != "STORE"'
new_state() {
	rm -rf "$WORK/state" "$WORK/unsaved"; mkdir -p "$WORK/state" "$WORK/unsaved"; echo 0 >"$WORK/state/page"
}

# Device registers differ from the CSV and WRITE_PROTECT is set (0x20).
for crc in "" "$WORK/pkg.crc"; do
	mode="no CRC file"; [[ -n "$crc" ]] && mode="CRC file"
	new_state; echo 0x20 >"$WORK/state/p0_16"
	check "MPS flash with WRITE_PROTECT set ($mode): rc" "0" "$(run_mps "$crc")"
	first_write=$(awk "$reg_write_filter {print NR; exit}" "$WORK/state/calls")
	last_write=$(awk "$reg_write_filter {n=NR} END {print n}" "$WORK/state/calls")
	unlock=$(awk '$1 == "0x10" {print NR; exit}' "$WORK/state/calls")
	store=$(awk '$2 == "STORE" {n=NR} END {print n}' "$WORK/state/calls")
	last_wp=$(awk '$1 == "0x10" {v=$2} END {print v}' "$WORK/state/calls")
	if [[ -n "$unlock" && -n "$first_write" && "$unlock" -lt "$first_write" ]]; then
		ok "MPS ($mode): WRITE_PROTECT removed before the first register write"
	else
		fail "MPS ($mode): unlock at call $unlock, first register write at call $first_write"
	fi
	[[ -n "$store" && "$store" -gt "$last_write" ]] && ok "MPS ($mode): STORE_USER after the register writes" || fail "MPS ($mode): STORE at $store, last write at $last_write"
	check "MPS ($mode): previous WRITE_PROTECT restored" "0x20" "${last_wp,,}"
	[[ ! -e "$WORK/unsaved/28-0x66" ]] && ok "MPS ($mode): no unsaved marker after a stored update" || fail "MPS ($mode): marker left after a successful store"
done

# STORE_USER fails: the marker stays, and a retry stores although every register now matches.
new_state
check "MPS flash with a failing STORE_USER: rc" "1" "$(FAIL_STORE=1 run_mps)"
[[ -e "$WORK/unsaved/28-0x66" ]] && ok "MPS: failed store leaves the unsaved marker" || fail "MPS: no marker after a failed store"
cp -r "$WORK/state" "$WORK/state.failed"; cp -r "$WORK/unsaved" "$WORK/unsaved.failed"
rm -f "$WORK/state/calls"
check "MPS retry: rc" "0" "$(run_mps)"
store=$(awk '$2 == "STORE" {print NR; exit}' "$WORK/state/calls")
[[ -n "$store" ]] && ok "MPS retry stores registers that were written earlier" || fail "MPS retry did not store"
[[ ! -e "$WORK/unsaved/28-0x66" ]] && ok "MPS: marker cleared by the retry" || fail "MPS: marker left after the retry"
rm -f "$WORK/state/calls"
check "MPS rerun with nothing pending: rc" "0" "$(run_mps)"
store=$(awk '$2 == "STORE" {print NR; exit}' "$WORK/state/calls")
[[ -z "$store" ]] && ok "MPS: no store when nothing is pending" || fail "MPS: stored with nothing to store"

# Retry with a CRC file: the store that precedes the CRC read covers the pending registers.
rm -rf "$WORK/state" "$WORK/unsaved"; mv "$WORK/state.failed" "$WORK/state"; mv "$WORK/unsaved.failed" "$WORK/unsaved"
rm -f "$WORK/state/calls"
check "MPS retry with a CRC file: rc" "0" "$(run_mps "$WORK/pkg.crc")"
store=$(awk '$2 == "STORE" {print NR; exit}' "$WORK/state/calls")
[[ -n "$store" && ! -e "$WORK/unsaved/28-0x66" ]] && ok "MPS retry with a CRC file stores and clears the marker" \
	|| fail "MPS retry with a CRC file: STORE at '$store', marker $([[ -e "$WORK/unsaved/28-0x66" ]] && echo left || echo cleared)"

# The old WRITE_PROTECT value cannot be read: do not unlock, write nothing, leave no marker.
for crc in "" "$WORK/pkg.crc"; do
	mode="no CRC file"; [[ -n "$crc" ]] && mode="CRC file"
	new_state; echo 0x20 >"$WORK/state/p0_16"
	check "MPS with an unreadable WRITE_PROTECT ($mode): rc" "1" "$(FAIL_WP_READ=1 run_mps "$crc")"
	wp_writes=$(awk '$1 == "0x10" {n++} END {print n+0}' "$WORK/state/calls")
	reg_writes=$(awk "$reg_write_filter {n++} END {print n+0}" "$WORK/state/calls")
	stores=$(awk '$2 == "STORE" {n++} END {print n+0}' "$WORK/state/calls")
	check "MPS with an unreadable WRITE_PROTECT ($mode): nothing written or stored" "0 0 0" "$wp_writes $reg_writes $stores"
	[[ ! -e "$WORK/unsaved/28-0x66" ]] && ok "MPS ($mode): no marker when nothing was written" || fail "MPS ($mode): marker left although nothing was written"
done

# WRITE_PROTECT cannot be put back: the registers are stored, but the run must not exit 0.
new_state; echo 0x20 >"$WORK/state/p0_16"
check "MPS with a failing WRITE_PROTECT restore: rc" "1" "$(FAIL_WP_RESTORE=1 run_mps)"
store=$(awk '$2 == "STORE" {print NR; exit}' "$WORK/state/calls")
[[ -n "$store" ]] && ok "MPS: registers stored before the failed restore" || fail "MPS: no store before the failed restore"

# The mocked flashes count in the test directory only.
[[ -s "$WORK/cfg/vr_updated_counter" ]] && ok "MPS: update counter written under the test directory" \
	|| fail "MPS: no update counter in $WORK/cfg"

# The restore trap is set before the unlock.
trap_line=$(grep -n '^	trap restore_write_protect EXIT$' "$MPS" | cut -d: -f1)
unlock_line=$(grep -n '^	unlock_write_protect || ' "$MPS" | cut -d: -f1)
[[ -n "$trap_line" && -n "$unlock_line" && "$trap_line" -lt "$unlock_line" ]] && ok "MPS: restore trap set before the unlock" \
	|| fail "MPS: trap at line '$trap_line', unlock at line '$unlock_line'"

# No marker, no write: a failed store could not be recovered.
new_state
: >"$WORK/notadir"
check "MPS with an unwritable marker directory: rc" "1" "$(UNSAVED_OVERRIDE="$WORK/notadir/x" run_mps)"
reg_writes=$(awk "$reg_write_filter {n++} END {print n+0}" "$WORK/state/calls" 2>/dev/null)
check "MPS with an unwritable marker directory: nothing written" "0" "$reg_writes"

# ── Entry script: a device with an unsaved update is not skipped ─────────────

{
	echo 'info() { echo "$*" >&2; }'
	echo 'dpc_lookup_at_bus_addr() { printf "mp2975\t0x0100\t0x0002\n"; }'
	echo 'dpc_devtype_match() { return 0; }'
	echo "DPC_UNSAVED_DIR=$WORK/unsaved"
	extract_fn "$ENTRY" dpc_eval_target_entry
	echo 'dpc_eval_target_entry "[]" 28 mp2975 "$1" 0x0100 0x0002; echo "$DPC_ENTRY_STATUS"'
} >"$WORK/entryfn.sh"
new_state
check "entry: matching model and revision is up to date" "UP_TO_DATE" "$(bash "$WORK/entryfn.sh" 0x66 2>/dev/null)"
: >"$WORK/unsaved/28-0x66"
check "entry: unsaved marker forces the update" "NEEDS_UPDATE" "$(bash "$WORK/entryfn.sh" 0x66 2>/dev/null)"
check "entry: marker is found for an upper-case address" "NEEDS_UPDATE" "$(bash "$WORK/entryfn.sh" 0X66 2>/dev/null)"

echo
if [[ $failures -eq 0 ]]; then
	echo "RESULT: all checks passed"
	exit 0
fi
echo "RESULT: $failures check(s) failed" >&2
exit 1
