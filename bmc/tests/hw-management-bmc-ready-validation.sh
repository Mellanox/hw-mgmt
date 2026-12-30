#!/bin/bash
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only OR BSD-3-Clause
#
# Validate the "init done" marker handling of hw-management-bmc-ready.sh offline.
#
# The real hw-management-bmc-ready.sh and hw-management-bmc-ready-common.sh are
# run from a temporary tree: every /usr/bin and /run/hw-management path is
# redirected into a tmpdir, all other helpers are stubbed, and the standby-ready
# GPIO value file is a plain file.  No root privilege or hardware is needed.
#
# Tests:
#   1. standby ready (value 1): marker is written, exit 0
#   2. marker present: init sequence is skipped
#   3. standby never ready (value 0): the rest of the init still runs and the
#      script exits 0 (boot-complete.service Requires= this unit), but the
#      "init done" marker is NOT written so the next run retries the init
#
# Environment (optional):
#   READY_SCRIPT / READY_COMMON_SCRIPT — paths to the scripts under test
#
# Exit: 0 if all checks pass; 1 otherwise.

set -u
set +e

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_BMC=$(cd "$SCRIPT_DIR/.." && pwd)
BIN="$REPO_BMC/usr/usr/bin"
READY_SCRIPT="${READY_SCRIPT:-$BIN/hw-management-bmc-ready.sh}"
READY_COMMON_SCRIPT="${READY_COMMON_SCRIPT:-$BIN/hw-management-bmc-ready-common.sh}"

failures=0
ok()   { echo "OK: $*"; }
fail() { echo "FAIL: $*" >&2; failures=$((failures + 1)); }

for f in "$READY_SCRIPT" "$READY_COMMON_SCRIPT"; do
    if [[ ! -f "$f" ]]; then
        fail "script not found: $f"
        echo "Summary: failures=$failures"
        exit 1
    fi
done

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "hw-management-bmc ready validation ($(date -Iseconds 2>/dev/null || date))"

STUB="$WORK/usr_bin"
RUNDIR="$WORK/run_hw_management"
STBY="$WORK/stby_value"
CALLS="$WORK/calls.log"
mkdir -p "$STUB" "$RUNDIR/system" "$RUNDIR/config"

# Real scripts under test, with absolute paths redirected into the tmpdir.
sed -e "s#/usr/bin/#$STUB/#g" -e "s#/run/hw-management#$RUNDIR#g" \
    "$READY_SCRIPT" >"$STUB/hw-management-bmc-ready.sh"
cp "$READY_COMMON_SCRIPT" "$STUB/hw-management-bmc-ready-common.sh"

# Stubbed helper libraries.
: >"$STUB/hw-management-bmc-set-extra-params.sh"
: >"$STUB/hw-management-bmc-helpers-common.sh"
cat >"$STUB/hw-management-bmc-gpio-set.sh" <<STUBEOF
bmc_init_sysfs_gpio() { BMC_STBY_READY="$STBY"; }
STUBEOF
echo 0 >"$WORK/cpu_off"
cat >"$STUB/hw-management-bmc-helpers.sh" <<STUBEOF
hw_management_path="$RUNDIR"
config_path="$RUNDIR/config"
system_path="$RUNDIR/system"
BMC_CPU_PWR_ON="$WORK/cpu_off"
BMC_CPU_PWR_ON_BUT="$WORK/cpu_off"
BMC_TO_CPU_CTRL="$WORK/to_cpu_ctrl"
check_power_restore_policy() { echo 0; }
bmc_init_eth() { :; }
bmc_init_bootargs() { :; }
usb_net_config() { :; }
get_cpu_type() { :; }
get_system_hw_id() { :; }
get_system_hw_pn() { :; }
get_system_hw_bom() { :; }
bmc_to_cpu() { :; }
bmc_to_cpu_tmp() { :; }
run_hook() { echo "run_hook \$1" >>"$CALLS"; }
# Keep the real wait_bmc_standby_ready() but shorten the 10 s timeout to 1 s.
eval "\$(declare -f wait_bmc_standby_ready | sed '1s/wait_bmc_standby_ready/real_wait_bmc_standby_ready/')"
wait_bmc_standby_ready() { real_wait_bmc_standby_ready 1 1; }
STUBEOF

# Stubbed external commands (found via PATH or the redirected /usr/bin path).
for c in hw-management-bmc-get-reset-cause.sh hw-management-bmc-a2d-leakage-config.sh \
         hw-management-bmc.sh hw-management-bmc-host-i2c-devices.sh logger; do
    printf '#!/bin/sh\nexit 0\n' >"$STUB/$c"
    chmod +x "$STUB/$c"
done
printf '#!/bin/sh\nexec /bin/sleep 0.2\n' >"$STUB/sleep"
chmod +x "$STUB/sleep"

MARKER="$RUNDIR/config/.hw-management-bmc-init-done"

run_ready() {
    : >"$CALLS"
    PATH="$STUB:$PATH" bash "$STUB/hw-management-bmc-ready.sh" >"$WORK/run.out" 2>&1
    return $?
}

echo ""
echo "== standby ready: marker written =="
echo 1 >"$STBY"
run_ready; rc=$?
[[ $rc -eq 0 ]] && ok "exit status 0" || fail "expected exit 0, got $rc"
[[ -f "$MARKER" ]] && ok "init-done marker written" || fail "init-done marker missing"

echo ""
echo "== marker present: init skipped =="
run_ready; rc=$?
if grep -q "skip init sequence" "$WORK/run.out" && ! grep -q "run_hook" "$CALLS"; then
    ok "init sequence skipped when marker exists"
else
    fail "init sequence was not skipped when marker exists"
fi

echo ""
echo "== standby never ready: init continues, marker NOT written =="
rm -f "$MARKER"
echo 0 >"$STBY"
run_ready; rc=$?
grep -q "BMC standby not ready" "$WORK/run.out" \
    && ok "standby timeout was hit" || fail "standby timeout was not exercised"
grep -q "run_hook post" "$CALLS" \
    && ok "rest of init sequence still ran (post hook)" || fail "post hook did not run"
[[ $rc -eq 0 ]] && ok "exit status 0 (does not fail the unit)" || fail "expected exit 0, got $rc"
if [[ -f "$MARKER" ]]; then
    fail "init-done marker written although standby wait timed out"
else
    ok "init-done marker not written"
fi

echo ""
echo "-------------------------------------------------------------------"
if [[ "$failures" -eq 0 ]]; then
    echo "Summary: all checks passed."
    exit 0
fi
echo "Summary: failures=$failures"
exit 1
