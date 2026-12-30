#!/bin/bash
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only OR BSD-3-Clause
#
# Validate hw-management-bmc-bios-recovery-flash.sh: the BIOS image must be
# validated before the host is powered off (Redmine 5533935, BMC-2).
# Runs offline against a copy of the script using fake sysfs files and a stub
# flashrom; no hardware and no root privilege required.
#
# Tests:
#   1. Missing image: exit non-zero, flashrom not run, and none of the GPIO
#      files (pwr_down, REC mux, CS0/CS1) written at all (checked with
#      their modification times, so a write followed by the cleanup trap
#      restoring the old value is still caught)
#   2. Valid image (positive control): flashrom reached, host powered off,
#      REC mux restored to 0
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
        touch -d '2000-01-01 00:00:00' "$SB/sysfs/$f"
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

# Prints the names of the fake GPIO files that were written since setup_sandbox.
written_gpio_files() {
    local f
    for f in "$SB"/sysfs/*; do
        [[ "$(stat -c %Y "$f")" -gt 946684800 ]] && basename "$f"
    done
}

summary() {
    echo ""
    if [[ "$failures" -eq 0 ]]; then
        echo "Summary: all checks passed."
        exit 0
    fi
    echo "Summary: failures=$failures"
    exit 1
}

echo "hw-management-bmc bios-recovery-flash image validation"

echo ""
echo "== missing image =="
setup_sandbox missing
run_flash -d /dev/null -m 0 "$SB/does-not-exist.bin"
if [[ "$RC" -ne 0 ]]; then ok "missing image: non-zero exit ($RC)"; else fail "missing image: expected non-zero exit"; fi
if [[ "$(sysfs_val pwr_down)" = "0" ]]; then ok "missing image: pwr_down untouched"; else fail "missing image: host was powered off (pwr_down=$(sysfs_val pwr_down)) before image check"; fi
if [[ "$(sysfs_val GP_BMC_REC_SPI_MUX1_SEL)" = "0" ]]; then ok "missing image: REC mux untouched"; else fail "missing image: REC mux changed"; fi
written=$(written_gpio_files | tr '\n' ' ')
if [[ -z "$written" ]]; then ok "missing image: no GPIO file written"; else fail "missing image: GPIO files written before the image check: $written"; fi
if [[ ! -e "$SB/flashrom.calls" ]]; then ok "missing image: flashrom not run"; else fail "missing image: flashrom was run"; fi

echo ""
echo "== valid image (positive control) =="
setup_sandbox valid
run_flash -d /dev/null -m 0 "$SB/image.bin"
if [[ "$RC" -eq 0 ]]; then ok "valid image: exit 0"; else fail "valid image: exit $RC: $OUT"; fi
if [[ -s "$SB/flashrom.calls" ]]; then ok "valid image: flashrom reached"; else fail "valid image: flashrom not reached"; fi
if [[ "$(sysfs_val pwr_down)" = "1" ]]; then ok "valid image: host powered off for flashing"; else fail "valid image: pwr_down not set"; fi
if [[ "$(sysfs_val GP_BMC_REC_SPI_MUX1_SEL)" = "0" ]]; then ok "valid image: REC mux restored to 0"; else fail "valid image: REC mux left at $(sysfs_val GP_BMC_REC_SPI_MUX1_SEL)"; fi

summary
