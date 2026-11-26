#!/bin/bash
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# Validate hw-management-bmc-get-reset-cause.sh logic offline.
# Uses a tmpdir as OUT_DIR and a mock fw_printenv shim to inject SCU register
# values without hardware.  No devmem access, no root required.
#
# Tests:
#   1. normalize_hex: hex string → integer with 0x/no-prefix variants
#   2. set_reset_file routing: domain names go under domains/, others under OUT_DIR
#   3. Full script run with known SCU values: verify output files exist and have
#      expected 0/1 content for power_on, watchdog, software, external, others
#   4. reset-cause-logger: verify it exits 0 and writes a log file (mocked paths)
#
# Environment (optional):
#   GET_RESET_CAUSE_SCRIPT — path to hw-management-bmc-get-reset-cause.sh
#   LOGGER_SCRIPT          — path to hw-management-bmc-reset-cause-logger.sh
#
# Exit: 0 if all checks pass; 1 otherwise.

set -u
set +e

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_BMC=$(cd "$SCRIPT_DIR/.." && pwd)
BIN_DIR="$REPO_BMC/usr/usr/bin"

GET_RESET_CAUSE_SCRIPT="${GET_RESET_CAUSE_SCRIPT:-$BIN_DIR/hw-management-bmc-get-reset-cause.sh}"
LOGGER_SCRIPT="${LOGGER_SCRIPT:-$BIN_DIR/hw-management-bmc-reset-cause-logger.sh}"

failures=0
warns=0

ok()   { echo "OK: $*"; }
fail() { echo "FAIL: $*" >&2; failures=$((failures + 1)); }
warn() { echo "WARN: $*" >&2; warns=$((warns + 1)); }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# ── helpers ───────────────────────────────────────────────────────────────────

check_file_exists() {
    local f="$1" label="$2"
    if [[ -f "$f" ]]; then
        ok "$label: file exists ($f)"
    else
        fail "$label: missing file ($f)"
    fi
}

check_file_value() {
    local f="$1" expected="$2" label="$3"
    if [[ ! -f "$f" ]]; then
        fail "$label: file missing ($f)"
        return
    fi
    local actual
    actual=$(tr -d '[:space:]' <"$f" 2>/dev/null)
    if [[ "$actual" == "$expected" ]]; then
        ok "$label: value='$actual'"
    else
        fail "$label: expected='$expected' actual='$actual' ($f)"
    fi
}

# ── script presence ───────────────────────────────────────────────────────────

echo "hw-management-bmc reset-cause validation ($(date -Iseconds 2>/dev/null || date))"
echo ""
echo "== script presence =="

if [[ ! -f "$GET_RESET_CAUSE_SCRIPT" ]]; then
    fail "get-reset-cause script not found: $GET_RESET_CAUSE_SCRIPT"
else
    ok "found: $GET_RESET_CAUSE_SCRIPT"
fi

if [[ ! -f "$LOGGER_SCRIPT" ]]; then
    fail "reset-cause-logger not found: $LOGGER_SCRIPT"
else
    ok "found: $LOGGER_SCRIPT"
fi

# ── normalize_hex unit tests (sourced inline) ─────────────────────────────────

echo ""
echo "== normalize_hex (inline unit test) =="

# Reproduce normalize_hex from the script for offline testing.
normalize_hex() {
    local in="$1"
    case "${in}" in
    0x* | 0X*) hex="${in}" ;;
    *) hex="0x${in}" ;;
    esac
    local digits="${hex#0x}"
    digits="${digits#0X}"
    case "${digits}" in
    '' | *[!0-9A-Fa-f]*)
        return 1
        ;;
    esac
    val=$(( hex ))
    return 0
}

run_normalize_hex_test() {
    local input="$1" expected_val="$2" expect_pass="$3" label="$4"
    local val
    if normalize_hex "$input"; then
        if [[ "$expect_pass" == "1" ]]; then
            if [[ "$val" -eq "$expected_val" ]]; then
                ok "normalize_hex($input): val=$val ✓"
            else
                fail "normalize_hex($input): expected $expected_val, got $val"
            fi
        else
            fail "normalize_hex($input): expected failure but passed (val=$val)"
        fi
    else
        if [[ "$expect_pass" == "0" ]]; then
            ok "normalize_hex($input): correctly rejected ($label)"
        else
            fail "normalize_hex($input): expected success but failed"
        fi
    fi
}

run_normalize_hex_test "0x00000800" 2048       1 "0x prefix power_on bit"
run_normalize_hex_test "0x00000001" 1          1 "0x prefix external bit"
run_normalize_hex_test "00000000"   0          1 "no prefix zero"
run_normalize_hex_test "DEADBEEF"   3735928559 1 "no prefix uppercase hex"
run_normalize_hex_test "0xGGGG"     0          0 "invalid hex digits"
run_normalize_hex_test ""           0          0 "empty string"

# ── set_reset_file routing (offline) ─────────────────────────────────────────

echo ""
echo "== set_reset_file routing (offline) =="

OUT_DIR_TEST="$WORK/bmc"
DOMAINS_DIR_TEST="$OUT_DIR_TEST/domains"
mkdir -p "$OUT_DIR_TEST" "$DOMAINS_DIR_TEST"

# Hardware detail → domains/; SONiC primaries → OUT_DIR root (v3).
set_reset_file_test() {
    local name="$1" value="$2"
    case "${name}" in
    pwr_cycle|soft_reboot|unknown)
        echo "${value}" >"${OUT_DIR_TEST}/reset_${name}"
        ;;
    *)
        echo "${value}" >"${DOMAINS_DIR_TEST}/reset_${name}"
        ;;
    esac
}

for domain_name in ahb caliptra emmc espi external msi soc spi usb \
    power_on watchdog software cpu security_watchdog2 abr others; do
    set_reset_file_test "$domain_name" "1"
    if [[ -f "${DOMAINS_DIR_TEST}/reset_${domain_name}" ]]; then
        ok "domain '$domain_name' → domains/reset_${domain_name}"
    else
        fail "domain '$domain_name' should go under domains/"
    fi
    if [[ -f "${OUT_DIR_TEST}/reset_${domain_name}" ]]; then
        fail "domain '$domain_name' should NOT be in OUT_DIR root"
    fi
done

for top_name in pwr_cycle soft_reboot unknown; do
    set_reset_file_test "$top_name" "0"
    if [[ -f "${OUT_DIR_TEST}/reset_${top_name}" ]]; then
        ok "primary '$top_name' → OUT_DIR/reset_${top_name}"
    else
        fail "primary '$top_name' should be in OUT_DIR root"
    fi
    if [[ -f "${DOMAINS_DIR_TEST}/reset_${top_name}" ]]; then
        fail "primary '$top_name' should NOT be under domains/"
    fi
done

# ── full script run with mocked fw_printenv ───────────────────────────────────

echo ""
echo "== full get-reset-cause script run (mocked hw) =="

if [[ ! -f "$GET_RESET_CAUSE_SCRIPT" ]]; then
    warn "skipping full-run test (script missing)"
else
    MOCK_BIN="$WORK/mock_bin"
    mkdir -p "$MOCK_BIN"
    # Do not read the real last_restart when the tests run on a BMC.
    export WDT_LAST_RESTART="$WORK/no_last_restart"

    # Case A: PWRST only (bit 11) - no SRST/EXTRST, no WDT/ABR -> reset_unknown
    # Domain power_on=1 from PWRST.
    cat >"$MOCK_BIN/fw_printenv" <<'SHIM'
#!/bin/sh
case "$2" in
reset_cause_scu0_0) echo "0x00000800" ;;
reset_cause_scu0_1) echo "0x00000000" ;;
reset_cause_scu0_2) echo "0x00000000" ;;
reset_cause_scu1_0) echo "0x00000800" ;;
reset_cause_scu1_3) echo "0x00000000" ;;
*) exit 1 ;;
esac
SHIM
    chmod +x "$MOCK_BIN/fw_printenv"

    # Disable devmem - should not be called when fw_printenv succeeds
    # (CLEAR_SCU_RESET_LOG=0 skips W1C writes).
    cat >"$MOCK_BIN/devmem" <<'SHIM'
#!/bin/sh
echo "MOCK-devmem-should-not-run: $*" >&2
exit 1
SHIM
    chmod +x "$MOCK_BIN/devmem"

    RUN_OUT="$WORK/run_out"
    RUN_DOMAINS="$RUN_OUT/domains"

    PATH="$MOCK_BIN:$PATH" \
    OUT_DIR="$RUN_OUT" \
    DOMAINS_DIR="$RUN_DOMAINS" \
    CLEAR_SCU_RESET_LOG=0 \
    sh "$GET_RESET_CAUSE_SCRIPT" >/dev/null 2>&1
    rc=$?

    if [[ "$rc" -eq 0 ]]; then
        ok "get-reset-cause script exited 0"
    else
        fail "get-reset-cause script exited $rc"
    fi

    for raw_f in raw_scu0_reset_event_log0 raw_scu0_reset_event_log1 \
                 raw_scu0_reset_event_log2 raw_scu1_reset_event_log0 \
                 raw_scu1_reset_event_log3; do
        check_file_exists "$RUN_OUT/$raw_f" "$raw_f"
    done

    check_file_value "$RUN_OUT/reset_pwr_cycle"   "0" "primary reset_pwr_cycle"
    check_file_value "$RUN_OUT/reset_soft_reboot"  "0" "primary reset_soft_reboot"
    check_file_value "$RUN_OUT/reset_unknown"      "1" "primary reset_unknown (PWRST only)"
    check_file_value "$RUN_DOMAINS/reset_power_on" "1" "domains/reset_power_on"
    check_file_value "$RUN_DOMAINS/reset_watchdog" "0" "domains/reset_watchdog"
    check_file_value "$RUN_DOMAINS/reset_abr"      "0" "domains/reset_abr"
    check_file_value "$RUN_DOMAINS/reset_software" "0" "domains/reset_software"
    check_file_value "$RUN_DOMAINS/reset_cpu"      "0" "domains/reset_cpu"
    check_file_value "$RUN_DOMAINS/reset_security_watchdog2" "0" "domains/reset_security_watchdog2"
    check_file_value "$RUN_DOMAINS/reset_others"   "0" "domains/reset_others"
    check_file_value "$RUN_DOMAINS/reset_external" "0" "domains/reset_external"
    check_file_value "$RUN_DOMAINS/reset_ahb"      "0" "domains/reset_ahb"
    check_file_value "$RUN_DOMAINS/reset_soc"      "0" "domains/reset_soc"

    for raw_f in raw_scu0_reset_event_log0 raw_scu0_reset_event_log1 \
                 raw_scu0_reset_event_log2 raw_scu1_reset_event_log0 \
                 raw_scu1_reset_event_log3; do
        v=$(tr -d '[:space:]' <"$RUN_OUT/$raw_f" 2>/dev/null)
        if [[ "$v" =~ ^0x[0-9a-fA-F]{8}$ ]]; then
            ok "$raw_f format: '$v' matches 0x????????"
        else
            fail "$raw_f format: '$v' does not match 0x????????"
        fi
    done

    # Case B: WDT-only (SCU1 0x080 = 0x4) - soft_reboot; domains watchdog=1
    cat >"$MOCK_BIN/fw_printenv" <<'SHIM'
#!/bin/sh
case "$2" in
reset_cause_scu0_0) echo "0x00000000" ;;
reset_cause_scu0_1) echo "0x00000000" ;;
reset_cause_scu0_2) echo "0x00000000" ;;
reset_cause_scu1_0) echo "0x00000000" ;;
reset_cause_scu1_3) echo "0x00000004" ;;
*) exit 1 ;;
esac
SHIM
    RUN_OUT2="$WORK/run_out2"
    PATH="$MOCK_BIN:$PATH" OUT_DIR="$RUN_OUT2" CLEAR_SCU_RESET_LOG=0 \
        sh "$GET_RESET_CAUSE_SCRIPT" >/dev/null 2>&1
    check_file_value "$RUN_OUT2/reset_soft_reboot" "1" "WDT: reset_soft_reboot=1"
    check_file_value "$RUN_OUT2/reset_pwr_cycle"    "0" "WDT: reset_pwr_cycle=0"
    check_file_value "$RUN_OUT2/reset_unknown"       "0" "WDT: reset_unknown=0"
    check_file_value "$RUN_OUT2/domains/reset_watchdog" "1" "WDT: domains/reset_watchdog=1"
    check_file_value "$RUN_OUT2/domains/reset_power_on" "0" "WDT: domains/reset_power_on=0"

    # Case C: AC fingerprint (SRST, no WDT/ABR) - pwr_cycle
    cat >"$MOCK_BIN/fw_printenv" <<'SHIM'
#!/bin/sh
case "$2" in
reset_cause_scu0_0) echo "0xffffff31" ;;
reset_cause_scu0_1) echo "0x00000000" ;;
reset_cause_scu0_2) echo "0x00000000" ;;
reset_cause_scu1_0) echo "0xffffef70" ;;
reset_cause_scu1_3) echo "0x00000000" ;;
*) exit 1 ;;
esac
SHIM
    RUN_OUT3="$WORK/run_out3"
    PATH="$MOCK_BIN:$PATH" OUT_DIR="$RUN_OUT3" CLEAR_SCU_RESET_LOG=0 \
        sh "$GET_RESET_CAUSE_SCRIPT" >/dev/null 2>&1
    check_file_value "$RUN_OUT3/reset_pwr_cycle"   "1" "AC: reset_pwr_cycle=1"
    check_file_value "$RUN_OUT3/reset_soft_reboot"  "0" "AC: reset_soft_reboot=0"
    check_file_value "$RUN_OUT3/reset_unknown"      "0" "AC: reset_unknown=0"

    # Case D: u-boot reset fingerprint - soft_reboot
    cat >"$MOCK_BIN/fw_printenv" <<'SHIM'
#!/bin/sh
case "$2" in
reset_cause_scu0_0) echo "0xd1ff3030" ;;
reset_cause_scu0_1) echo "0x00000000" ;;
reset_cause_scu0_2) echo "0x00000001" ;;
reset_cause_scu1_0) echo "0xc3ef2040" ;;
reset_cause_scu1_3) echo "0x00000004" ;;
*) exit 1 ;;
esac
SHIM
    RUN_OUT4="$WORK/run_out4"
    PATH="$MOCK_BIN:$PATH" OUT_DIR="$RUN_OUT4" CLEAR_SCU_RESET_LOG=0 \
        sh "$GET_RESET_CAUSE_SCRIPT" >/dev/null 2>&1
    check_file_value "$RUN_OUT4/reset_soft_reboot" "1" "reset: reset_soft_reboot=1"
    check_file_value "$RUN_OUT4/reset_pwr_cycle"    "0" "reset: reset_pwr_cycle=0"
    check_file_value "$RUN_OUT4/reset_unknown"       "0" "reset: reset_unknown=0"

    # Case E: sticky SRST+WDT - unknown
    cat >"$MOCK_BIN/fw_printenv" <<'SHIM'
#!/bin/sh
case "$2" in
reset_cause_scu0_0) echo "0xffffff31" ;;
reset_cause_scu0_1) echo "0x00000000" ;;
reset_cause_scu0_2) echo "0x00000000" ;;
reset_cause_scu1_0) echo "0xffffef70" ;;
reset_cause_scu1_3) echo "0x00000004" ;;
*) exit 1 ;;
esac
SHIM
    RUN_OUT5="$WORK/run_out5"
    PATH="$MOCK_BIN:$PATH" OUT_DIR="$RUN_OUT5" CLEAR_SCU_RESET_LOG=0 \
        sh "$GET_RESET_CAUSE_SCRIPT" >/dev/null 2>&1
    check_file_value "$RUN_OUT5/reset_unknown"      "1" "sticky: reset_unknown=1"
    check_file_value "$RUN_OUT5/reset_pwr_cycle"    "0" "sticky: reset_pwr_cycle=0"
    check_file_value "$RUN_OUT5/reset_soft_reboot"  "0" "sticky: reset_soft_reboot=0"

    # Case E2: ABR alone (SCU0 0x060 bit31) - soft_reboot; domains abr=1
    cat >"$MOCK_BIN/fw_printenv" <<'SHIM'
#!/bin/sh
case "$2" in
reset_cause_scu0_0) echo "0x00000000" ;;
reset_cause_scu0_1) echo "0x80000000" ;;
reset_cause_scu0_2) echo "0x00000000" ;;
reset_cause_scu1_0) echo "0x00000000" ;;
reset_cause_scu1_3) echo "0x00000000" ;;
*) exit 1 ;;
esac
SHIM
    RUN_OUT5b="$WORK/run_out5b"
    PATH="$MOCK_BIN:$PATH" OUT_DIR="$RUN_OUT5b" CLEAR_SCU_RESET_LOG=0 \
        sh "$GET_RESET_CAUSE_SCRIPT" >/dev/null 2>&1
    check_file_value "$RUN_OUT5b/reset_soft_reboot" "1" "ABR: reset_soft_reboot=1"
    check_file_value "$RUN_OUT5b/reset_pwr_cycle"   "0" "ABR: reset_pwr_cycle=0"
    check_file_value "$RUN_OUT5b/domains/reset_abr"  "1" "ABR: domains/reset_abr=1"

    # Case E3: SRST+ABR sticky - unknown
    cat >"$MOCK_BIN/fw_printenv" <<'SHIM'
#!/bin/sh
case "$2" in
reset_cause_scu0_0) echo "0xffffff31" ;;
reset_cause_scu0_1) echo "0x80000000" ;;
reset_cause_scu0_2) echo "0x00000000" ;;
reset_cause_scu1_0) echo "0xffffef70" ;;
reset_cause_scu1_3) echo "0x00000000" ;;
*) exit 1 ;;
esac
SHIM
    RUN_OUT5c="$WORK/run_out5c"
    PATH="$MOCK_BIN:$PATH" OUT_DIR="$RUN_OUT5c" CLEAR_SCU_RESET_LOG=0 \
        sh "$GET_RESET_CAUSE_SCRIPT" >/dev/null 2>&1
    check_file_value "$RUN_OUT5c/reset_unknown" "1" "SRST+ABR: reset_unknown=1"

    # Case G: AC power cycle - SRST plus WDT7 SW on both words.
    # Kernel DDR workaround (patch 0013-watchdog-aspeed-Set-WDT_RESET_MASK1-bit-1-on-AST2700)
    # sets WDT_RESET_MASK1 bit 1 in the Linux restart path; it does not set WDT7 SW.
    # WDT7 SW is set by the BootMCU, which resets the DRAM controller through WDT7.
    # WDT7 SW must not count as warm evidence: pwr_cycle, not unknown.
    cat >"$MOCK_BIN/fw_printenv" <<'SHIM'
#!/bin/sh
case "$2" in
reset_cause_scu0_0) echo "0xffffff31" ;;
reset_cause_scu0_1) echo "0x00000000" ;;
reset_cause_scu0_2) echo "0x80000000" ;;
reset_cause_scu1_0) echo "0xffffef70" ;;
reset_cause_scu1_3) echo "0x80000000" ;;
*) exit 1 ;;
esac
SHIM
    RUN_OUTG="$WORK/run_outG"
    PATH="$MOCK_BIN:$PATH" OUT_DIR="$RUN_OUTG" CLEAR_SCU_RESET_LOG=0 \
        sh "$GET_RESET_CAUSE_SCRIPT" >/dev/null 2>&1
    check_file_value "$RUN_OUTG/reset_pwr_cycle"   "1" "AC+WDT7: reset_pwr_cycle=1"
    check_file_value "$RUN_OUTG/reset_soft_reboot"  "0" "AC+WDT7: reset_soft_reboot=0"
    check_file_value "$RUN_OUTG/reset_unknown"      "0" "AC+WDT7: reset_unknown=0"
    check_file_value "$RUN_OUTG/domains/reset_wdt7_sw" "1" "AC+WDT7: domains/reset_wdt7_sw=1"
    check_file_value "$RUN_OUTG/domains/reset_watchdog" "1" "AC+WDT7: domains/reset_watchdog stays raw (1)"

    # Case H: reboot -f - SRST clear, WDT0 SOC plus WDT7 SW - soft_reboot.
    cat >"$MOCK_BIN/fw_printenv" <<'SHIM'
#!/bin/sh
case "$2" in
reset_cause_scu0_0) echo "0xffffff30" ;;
reset_cause_scu0_1) echo "0x00000000" ;;
reset_cause_scu0_2) echo "0x80000001" ;;
reset_cause_scu1_0) echo "0xffffef70" ;;
reset_cause_scu1_3) echo "0x80000004" ;;
*) exit 1 ;;
esac
SHIM
    RUN_OUTH="$WORK/run_outH"
    PATH="$MOCK_BIN:$PATH" OUT_DIR="$RUN_OUTH" CLEAR_SCU_RESET_LOG=0 \
        sh "$GET_RESET_CAUSE_SCRIPT" >/dev/null 2>&1
    check_file_value "$RUN_OUTH/reset_soft_reboot" "1" "reboot -f: reset_soft_reboot=1"
    check_file_value "$RUN_OUTH/reset_pwr_cycle"   "0" "reboot -f: reset_pwr_cycle=0"
    check_file_value "$RUN_OUTH/reset_unknown"      "0" "reboot -f: reset_unknown=0"
    check_file_value "$RUN_OUTH/domains/reset_wdt7_sw" "1" "reboot -f: domains/reset_wdt7_sw=1"

    # Case I: WDT7 SW alone, no SRST/EXTRST - unknown (not soft_reboot, not pwr_cycle).
    # A real WDT7 SW reset would also land here; documented risk of the exclusion.
    cat >"$MOCK_BIN/fw_printenv" <<'SHIM'
#!/bin/sh
case "$2" in
reset_cause_scu0_0) echo "0x00000000" ;;
reset_cause_scu0_1) echo "0x00000000" ;;
reset_cause_scu0_2) echo "0x80000000" ;;
reset_cause_scu1_0) echo "0x00000000" ;;
reset_cause_scu1_3) echo "0x80000000" ;;
*) exit 1 ;;
esac
SHIM
    RUN_OUTI="$WORK/run_outI"
    PATH="$MOCK_BIN:$PATH" OUT_DIR="$RUN_OUTI" CLEAR_SCU_RESET_LOG=0 \
        sh "$GET_RESET_CAUSE_SCRIPT" >/dev/null 2>&1
    check_file_value "$RUN_OUTI/reset_unknown"      "1" "WDT7-only: reset_unknown=1"
    check_file_value "$RUN_OUTI/reset_pwr_cycle"    "0" "WDT7-only: reset_pwr_cycle=0"
    check_file_value "$RUN_OUTI/reset_soft_reboot"  "0" "WDT7-only: reset_soft_reboot=0"

    # Case F: CLEAR_SCU_RESET_LOG=1 issues W1C writes via devmem
    CLEAR_LOG="$WORK/devmem_writes.log"
    : >"$CLEAR_LOG"
    cat >"$MOCK_BIN/devmem" <<SHIM
#!/bin/sh
echo "\$*" >>"$CLEAR_LOG"
exit 0
SHIM
    chmod +x "$MOCK_BIN/devmem"
    cat >"$MOCK_BIN/fw_printenv" <<'SHIM'
#!/bin/sh
case "$2" in
reset_cause_scu0_0) echo "0xffffff31" ;;
reset_cause_scu0_1) echo "0x80000000" ;;
reset_cause_scu0_2) echo "0x00000000" ;;
reset_cause_scu1_0) echo "0xffffef70" ;;
reset_cause_scu1_3) echo "0x00000000" ;;
*) exit 1 ;;
esac
SHIM
    RUN_OUT6="$WORK/run_out6"
    PATH="$MOCK_BIN:$PATH" OUT_DIR="$RUN_OUT6" CLEAR_SCU_RESET_LOG=1 \
        sh "$GET_RESET_CAUSE_SCRIPT" >/dev/null 2>&1
    if grep -q "0x12c02050 32 0x00000001" "$CLEAR_LOG" \
        && grep -q "0x12c02060 32 0x80000000" "$CLEAR_LOG" \
        && grep -q "0x12c02070 32 0x00000000" "$CLEAR_LOG" \
        && grep -q "0x14c02080 32 0x00000000" "$CLEAR_LOG"; then
        if grep -q "0x14c02050" "$CLEAR_LOG"; then
            fail "CLEAR_SCU_RESET_LOG=1 must not clear SCU1 0x050 (log=$(cat "$CLEAR_LOG"))"
        else
            ok "CLEAR_SCU_RESET_LOG=1 wrote snapshot W1C masks (not blanket ffffffff)"
        fi
    else
        fail "CLEAR_SCU_RESET_LOG=1 missing snapshot W1C writes (log=$(cat "$CLEAR_LOG"))"
    fi
fi

# ── kernel restart reason (watchdogN/last_restart) ───────────────────────────

echo ""
echo "== kernel restart reason export (mocked last_restart) =="

if [[ ! -f "$GET_RESET_CAUSE_SCRIPT" ]]; then
    warn "skipping last_restart test (script missing)"
else
    LR_BIN="$WORK/lr_bin"
    mkdir -p "$LR_BIN"
    # Warm WDT fingerprint: all four reasons look the same in the SCU logs.
    cat >"$LR_BIN/fw_printenv" <<'SHIM'
#!/bin/sh
case "$2" in
reset_cause_scu0_0) echo "0x00000000" ;;
reset_cause_scu0_1) echo "0x00000000" ;;
reset_cause_scu0_2) echo "0x00000000" ;;
reset_cause_scu1_0) echo "0x00000000" ;;
reset_cause_scu1_3) echo "0x00000004" ;;
*) exit 1 ;;
esac
SHIM
    chmod +x "$LR_BIN/fw_printenv"
    LR_FILE="$WORK/last_restart"

    # value -> the one domain flag expected to be 1 ("-" = none)
    for lr_case in reboot:kernel_reboot panic:kernel_panic \
                   emergency:kernel_emergency watchdog:wdt_expired \
                   none:- unknown:-; do
        lr_val="${lr_case%%:*}"
        lr_flag="${lr_case##*:}"
        LR_OUT="$WORK/lr_out_${lr_val}"
        echo "$lr_val" >"$LR_FILE"
        PATH="$LR_BIN:$PATH" OUT_DIR="$LR_OUT" CLEAR_SCU_RESET_LOG=0 \
            WDT_LAST_RESTART="$LR_FILE" \
            sh "$GET_RESET_CAUSE_SCRIPT" >/dev/null 2>&1
        for d in kernel_reboot kernel_panic kernel_emergency wdt_expired; do
            want=0
            [[ "$d" == "$lr_flag" ]] && want=1
            check_file_value "$LR_OUT/domains/reset_$d" "$want" \
                "last_restart=$lr_val: domains/reset_$d=$want"
        done
        check_file_value "$LR_OUT/raw_wdt_last_restart" "$lr_val" \
            "last_restart=$lr_val: raw_wdt_last_restart"
        # Primary: only "watchdog" moves the 1 from soft_reboot to watchdog.
        lr_wd=0
        [[ "$lr_val" == "watchdog" ]] && lr_wd=1
        check_file_value "$LR_OUT/reset_watchdog" "$lr_wd" \
            "last_restart=$lr_val: primary reset_watchdog=$lr_wd"
        check_file_value "$LR_OUT/reset_soft_reboot" "$((1 - lr_wd))" \
            "last_restart=$lr_val: primary reset_soft_reboot=$((1 - lr_wd))"
    done

    # Power cycle (SRST only): last_restart never changes the primary.
    cat >"$LR_BIN/fw_printenv" <<'SHIM'
#!/bin/sh
case "$2" in
reset_cause_scu0_0) echo "0xffffff31" ;;
reset_cause_scu0_1) echo "0x00000000" ;;
reset_cause_scu0_2) echo "0x00000000" ;;
reset_cause_scu1_0) echo "0xffffef70" ;;
reset_cause_scu1_3) echo "0x00000000" ;;
*) exit 1 ;;
esac
SHIM
    for lr_val in none watchdog; do
        LR_OUT="$WORK/lr_out_srst_${lr_val}"
        echo "$lr_val" >"$LR_FILE"
        PATH="$LR_BIN:$PATH" OUT_DIR="$LR_OUT" CLEAR_SCU_RESET_LOG=0 \
            WDT_LAST_RESTART="$LR_FILE" \
            sh "$GET_RESET_CAUSE_SCRIPT" >/dev/null 2>&1
        check_file_value "$LR_OUT/reset_pwr_cycle" "1" "SRST only, last_restart=$lr_val: reset_pwr_cycle=1"
        check_file_value "$LR_OUT/reset_watchdog" "0" "SRST only, last_restart=$lr_val: reset_watchdog=0"
        check_file_value "$LR_OUT/reset_soft_reboot" "0" "SRST only, last_restart=$lr_val: reset_soft_reboot=0"
    done
    for d in kernel_reboot kernel_panic kernel_emergency wdt_expired; do
        check_file_value "$WORK/lr_out_srst_none/domains/reset_$d" "0" \
            "SRST only, last_restart=none: domains/reset_$d=0"
    done

    # Back to the warm WDT fingerprint.
    cat >"$LR_BIN/fw_printenv" <<'SHIM'
#!/bin/sh
case "$2" in
reset_cause_scu0_0) echo "0x00000000" ;;
reset_cause_scu0_1) echo "0x00000000" ;;
reset_cause_scu0_2) echo "0x00000000" ;;
reset_cause_scu1_0) echo "0x00000000" ;;
reset_cause_scu1_3) echo "0x00000004" ;;
*) exit 1 ;;
esac
SHIM

    # Attribute missing (no aspeed,restart-reason-tag): flags 0, no raw file.
    LR_OUT="$WORK/lr_out_missing"
    PATH="$LR_BIN:$PATH" OUT_DIR="$LR_OUT" CLEAR_SCU_RESET_LOG=0 \
        WDT_LAST_RESTART="$WORK/no_such_last_restart" \
        sh "$GET_RESET_CAUSE_SCRIPT" >/dev/null 2>&1
    for d in kernel_reboot kernel_panic kernel_emergency wdt_expired; do
        check_file_value "$LR_OUT/domains/reset_$d" "0" \
            "last_restart missing: domains/reset_$d=0"
    done
    if [[ -e "$LR_OUT/raw_wdt_last_restart" ]]; then
        fail "last_restart missing: raw_wdt_last_restart must not exist"
    else
        ok "last_restart missing: no raw_wdt_last_restart"
    fi
fi

# ── reset-cause-logger smoke test ─────────────────────────────────────────────

echo ""
echo "== reset-cause-logger smoke test =="

if [[ ! -f "$LOGGER_SCRIPT" ]]; then
    warn "skipping logger test (script missing)"
else
    MOCK_LOG="$WORK/bmc-reset-cause.log"
    MOCK_CRASH="$WORK/bmc-crashes"

    # The script hardcodes /var/log paths; patch them in a temp copy for offline testing.
    PATCHED_LOGGER="$WORK/logger_patched.sh"
    sed \
        "s|/var/log/bmc-reset-cause.log|$MOCK_LOG|g; \
         s|/var/log/bmc-crashes|$MOCK_CRASH|g" \
        "$LOGGER_SCRIPT" >"$PATCHED_LOGGER"
    chmod +x "$PATCHED_LOGGER"

    bash "$PATCHED_LOGGER" >/dev/null 2>&1
    rc=$?
    if [[ "$rc" -eq 0 ]]; then
        ok "reset-cause-logger exited 0"
    else
        fail "reset-cause-logger exited $rc"
    fi

    if [[ -f "$MOCK_LOG" ]]; then
        ok "reset-cause-logger created log file: $MOCK_LOG"
    else
        fail "reset-cause-logger did not create log file: $MOCK_LOG"
    fi

    if grep -q "BMC Boot at" "$MOCK_LOG" 2>/dev/null; then
        ok "reset-cause-logger: log contains 'BMC Boot at' header"
    else
        fail "reset-cause-logger: 'BMC Boot at' missing from log"
    fi

    if grep -q "End of boot analysis" "$MOCK_LOG" 2>/dev/null; then
        ok "reset-cause-logger: log contains 'End of boot analysis' footer"
    else
        fail "reset-cause-logger: 'End of boot analysis' missing from log"
    fi
fi

# ── summary ───────────────────────────────────────────────────────────────────

echo ""
echo "-------------------------------------------------------------------"
if [[ "$failures" -eq 0 ]]; then
    echo "Summary: all checks passed (warnings=$warns)."
    exit 0
fi
echo "Summary: failures=$failures warnings=$warns"
exit 1
