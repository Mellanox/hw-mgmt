#!/bin/bash
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only OR BSD-3-Clause
#
# Validate the exit status of hw-management-bmc-a2d-leakage-config.sh offline.
#
# The real script is run with a JSON config from a tmpdir, a failing i2ctransfer
# stub (no leak detector hardware answers) and a stub helpers library.  No root
# privilege or hardware is needed.
#
# Tests:
#   1. detectors configured but none could be configured -> non-zero exit
#   2. empty detector list (platform without detectors)   -> exit 0
#   3. at least one detector configured                   -> exit 0
#
# Environment (optional):
#   A2D_SCRIPT — path to hw-management-bmc-a2d-leakage-config.sh
#
# Exit: 0 if all checks pass; 1 otherwise.

set -u
set +e

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_BMC=$(cd "$SCRIPT_DIR/.." && pwd)
BIN="$REPO_BMC/usr/usr/bin"
A2D_SCRIPT="${A2D_SCRIPT:-$BIN/hw-management-bmc-a2d-leakage-config.sh}"

failures=0
ok()   { echo "OK: $*"; }
fail() { echo "FAIL: $*" >&2; failures=$((failures + 1)); }

if [[ ! -f "$A2D_SCRIPT" ]]; then
    fail "script not found: $A2D_SCRIPT"
    echo "Summary: failures=$failures"
    exit 1
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "hw-management-bmc a2d-leakage-config exit status validation ($(date -Iseconds 2>/dev/null || date))"

mkdir -p "$WORK/bin"
# No A2D device ever answers.
printf '#!/bin/sh\nexit 1\n' >"$WORK/bin/i2ctransfer"
chmod +x "$WORK/bin/i2ctransfer"
echo 'log_message() { echo "[$1] $2"; }' >"$WORK/helpers.sh"

# Real script; the absolute library paths are redirected into the tmpdir/repo.
sed -e "s#/usr/bin/hw-management-bmc-json-parser.sh#$BIN/hw-management-bmc-json-parser.sh#" \
    -e "s#/usr/bin/hw-management-bmc-helpers.sh#$WORK/helpers.sh#" \
    "$A2D_SCRIPT" >"$WORK/a2d.sh"
# Variant for test 3: same script, but the device programming step succeeds.
sed -e '$d' "$WORK/a2d.sh" >"$WORK/a2d_ok.sh"
cat >>"$WORK/a2d_ok.sh" <<'STUBEOF'
resolve_leak_device_entry() { resolved_json="$2"; resolved_type=MAX1363; return 0; }
configure_device() { return 0; }
create_channel_infrastructure() { return 0; }
populate_single_leakage_channel() { return 0; }
main "$@"
STUBEOF

cat >"$WORK/detectors.json" <<'JSON'
[
  {
    "Name": "Det0",
    "NumChnl": 1,
    "ChnlNames": ["Ch1"],
    "Device": [
      { "DeviceType": "MAX1363", "Bus": 99, "Address": "0x34", "Probe": true, "Scale": 0.0008,
        "Types": [{ "Type": "flex", "NormalMin": 1.9, "NormalMax": 3.0, "WarningMin": 1.3,
                    "CriticalMin": 0.2, "WarningMax": 1.9, "CriticalMax": 1.3 }],
        "Channels": [{ "Id": 1, "Type": "flex" }] }
    ]
  }
]
JSON
echo '[]' >"$WORK/empty.json"

# The script prepends /usr/sbin to PATH when it is missing, which would put a
# real i2ctransfer installed there ahead of the stub. Keep /usr/sbin in PATH
# after the stub directory so the script leaves PATH alone and the stub wins.
run_a2d() {
    local script="$1" cfg="$2"
    PATH="$WORK/bin:/usr/sbin:/sbin:$PATH" HW_MANAGEMENT_BMC_A2D_LEAKAGE_CONFIG="$cfg" \
        bash "$script" >"$WORK/run.out" 2>&1
    return $?
}

echo ""
echo "== detectors expected, none configured =="
run_a2d "$WORK/a2d.sh" "$WORK/detectors.json"; rc=$?
grep -q "0 devices configured, 1 detectors skipped" "$WORK/run.out" \
    && ok "no detector could be configured (scenario reached)" || fail "scenario not reached: $(tail -3 "$WORK/run.out")"
[[ $rc -ne 0 ]] && ok "exit status non-zero ($rc)" || fail "exit status 0 although no detector was configured"

echo ""
echo "== no detectors in config (legitimately none) =="
run_a2d "$WORK/a2d.sh" "$WORK/empty.json"; rc=$?
[[ $rc -eq 0 ]] && ok "exit status 0" || fail "expected exit 0, got $rc"

echo ""
echo "== at least one detector configured =="
run_a2d "$WORK/a2d_ok.sh" "$WORK/detectors.json"; rc=$?
grep -q "1 devices configured, 0 detectors skipped" "$WORK/run.out" \
    && ok "detector configured (scenario reached)" || fail "scenario not reached: $(tail -3 "$WORK/run.out")"
[[ $rc -eq 0 ]] && ok "exit status 0" || fail "expected exit 0, got $rc"

echo ""
echo "-------------------------------------------------------------------"
if [[ "$failures" -eq 0 ]]; then
    echo "Summary: all checks passed."
    exit 0
fi
echo "Summary: failures=$failures"
exit 1
