#!/bin/bash
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only OR BSD-3-Clause
#
# Validate hw-management-bmc-bios-recovery-flash.sh: the REC SPI mux must
# be restored to 0 on exit even when GPIO setup fails part-way through
# (Redmine 5533935, BMC-3). Runs offline against a copy of the script using
# fake sysfs files and a stub flashrom; no hardware and no root privilege
# required. A write failure is injected by making the sysfs path a directory.
#
# Tests:
#   1. 2nd GPIO write (CS0) fails after REC mux set to 1: mux ends at 0
#   2. 3rd GPIO write (CS1) fails after REC mux set to 1: mux ends at 0
#   3. Success path (positive control): mux ends at 0, flashrom reached
#
# Environment (optional):
#   FLASH_SCRIPT - path to hw-management-bmc-bios-recovery-flash.sh
#
# Exit: 0 if all checks pass; 1 otherwise.

set -u
set +e

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_BMC=$(cd "$SCRIPT_DIR/.." && pwd)
FLASH_SCRIPT="${FLASH_SCRIPT:-$REPO_BMC/usr/usr/bin/hw-management-bmc-bios-recovery-flash.sh}"

failures=0

ok()   { echo "OK: $*"; }
fail() { echo "FAIL: $*" >&2; failures=$((failures + 1)); }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

if [[ ! -f "$FLASH_SCRIPT" ]]; then
    echo "FAIL: script not found: $FLASH_SCRIPT" >&2
    exit 1
fi

# Build a sandbox: copy of the script with HW_MGMT redirected to fake sysfs
# files (all 0), a stub flashrom that records its calls, and a dummy image.
setup_sandbox() {
    SB="$WORK/sb.$1"
    mkdir -p "$SB/sysfs" "$SB/bin"
    local f
    for f in pwr_down GP_BMC_REC_SPI_MUX1_SEL GP_PROD_CS_FLASH0_EN GP_PROD_CS_FLASH1_EN; do
        echo 0 > "$SB/sysfs/$f"
    done
    sed "s|^HW_MGMT=.*|HW_MGMT=\"$SB/sysfs\"|" "$FLASH_SCRIPT" > "$SB/flash.sh"
    printf '#!/bin/sh\necho "$@" >> "%s/flashrom.calls"\nexit 0\n' "$SB" > "$SB/bin/flashrom"
    chmod +x "$SB/bin/flashrom"
    head -c 1024 /dev/zero > "$SB/image.bin"
}

# run_flash <args...>: sets RC and OUT
run_flash() {
    OUT=$(PATH="$SB/bin:$PATH" NO_COLOR=1 bash "$SB/flash.sh" "$@" 2>&1)
    RC=$?
}

sysfs_val() { cat "$SB/sysfs/$1"; }

summary() {
    echo ""
    if [[ "$failures" -eq 0 ]]; then
        echo "Summary: all checks passed."
        exit 0
    fi
    echo "Summary: failures=$failures"
    exit 1
}

echo "hw-management-bmc bios-recovery-flash mux-restore validation"

for victim in GP_PROD_CS_FLASH0_EN GP_PROD_CS_FLASH1_EN; do
    echo ""
    echo "== write to $victim fails =="
    setup_sandbox "$victim"
    rm -f "$SB/sysfs/$victim"
    mkdir "$SB/sysfs/$victim"
    run_flash -d /dev/null -m 0 "$SB/image.bin"
    if [[ "$RC" -ne 0 ]]; then ok "$victim: non-zero exit ($RC)"; else fail "$victim: expected non-zero exit"; fi
    if [[ ! -e "$SB/flashrom.calls" ]]; then ok "$victim: flashrom not run"; else fail "$victim: flashrom was run"; fi
    if [[ "$(sysfs_val GP_BMC_REC_SPI_MUX1_SEL)" = "0" ]]; then ok "$victim: REC mux restored to 0"; else fail "$victim: REC mux left at $(sysfs_val GP_BMC_REC_SPI_MUX1_SEL)"; fi
done

echo ""
echo "== success path (positive control) =="
setup_sandbox ok
run_flash -d /dev/null -m 0 "$SB/image.bin"
if [[ "$RC" -eq 0 ]]; then ok "exit 0"; else fail "exit $RC: $OUT"; fi
if [[ -s "$SB/flashrom.calls" ]]; then ok "flashrom reached"; else fail "flashrom not reached"; fi
if [[ "$(sysfs_val GP_BMC_REC_SPI_MUX1_SEL)" = "0" ]]; then ok "REC mux restored to 0"; else fail "REC mux left at $(sysfs_val GP_BMC_REC_SPI_MUX1_SEL)"; fi

summary
