#!/bin/bash
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only OR BSD-3-Clause

Describe 'hw-management-cartridges-flash.sh signal handling'
  # SHELLSPEC_PROJECT_ROOT is tests/shell -> repo root is ../..
  repo_root="$(cd "${SHELLSPEC_PROJECT_ROOT}/../.." >/dev/null 2>&1 && pwd -P)"
  flash_script="${repo_root}/usr/usr/bin/hw-management-cartridges-flash.sh"

  setup_test_env() {
    TEST_TMPDIR="$(mktemp -d)"
  }

  teardown_test_env() {
    rm -rf "${TEST_TMPDIR:-}"
  }

  BeforeEach 'setup_test_env'
  AfterEach 'teardown_test_env'

  # Run the REAL script (temp dir creation + trap setup) with only the final
  # 'main "$@"' call removed, followed by a stand-in for the flash loop that
  # uses TEMP_DIR and takes a few seconds. Send signal $1 once the loop has
  # started and report how the script ended.
  run_with_signal() {
    local sig="$1" harness="${TEST_TMPDIR}/harness.sh" i
    grep -v '^main "\$@"$' "$flash_script" > "$harness"
    cat >> "$harness" <<'DRIVER'
echo "$TEMP_DIR" > "${MARKER_DIR}/temp_dir"
touch "$TEMP_DIR/pre-flash-dump.bin"
# Mimic flash_eeprom() having opened the device for writing: write protection
# cleared and EEPROM made world-writable, original state recorded in FLASH_*.
echo 1 > "${MARKER_DIR}/write_protect"
: > "${MARKER_DIR}/eeprom"
chmod 644 "${MARKER_DIR}/eeprom"
FLASH_WP_ATTR="${MARKER_DIR}/write_protect"; FLASH_WP_ORIG=1
FLASH_EEPROM_PATH="${MARKER_DIR}/eeprom"; FLASH_EEPROM_PERMS=644
echo 0 > "$FLASH_WP_ATTR"
chmod 666 "$FLASH_EEPROM_PATH"
for step in 1 2 3 4 5 6 7 8 9 10; do
    sleep 0.3
    echo "step$step" >> "${MARKER_DIR}/steps"
done
echo FINISHED > "${MARKER_DIR}/finished"
exit 0
DRIVER
    # Background jobs of a non-interactive shell start with SIGINT ignored (and
    # an ignored signal cannot be trapped), so restore the default first.
    MARKER_DIR="$TEST_TMPDIR" perl -e '$SIG{INT} = "DEFAULT"; exec @ARGV' bash "$harness" >/dev/null 2>&1 &
    local pid=$!
    for i in $(seq 1 100); do
      [ -s "${TEST_TMPDIR}/steps" ] && break
      sleep 0.05
    done
    kill -s "$sig" "$pid"
    wait "$pid"
    local rc=$?
    local temp_dir
    temp_dir="$(cat "${TEST_TMPDIR}/temp_dir")"
    echo "status=${rc}"
    [ -e "${TEST_TMPDIR}/finished" ] && echo "continued=yes" || echo "continued=no"
    [ -d "$temp_dir" ] && echo "tempdir=present" || echo "tempdir=removed"
    echo "write_protect=$(cat "${TEST_TMPDIR}/write_protect")"
    echo "eeprom_perms=$(stat -c %a "${TEST_TMPDIR}/eeprom")"
  }

  It 'stops with status 143 and restores device state and removes the temp dir on SIGTERM'
    When call run_with_signal TERM
    The output should include "status=143"
    The output should include "continued=no"
    The output should include "tempdir=removed"
    The output should include "write_protect=1"
    The output should include "eeprom_perms=644"
  End

  It 'stops with status 130 and restores device state and removes the temp dir on SIGINT'
    When call run_with_signal INT
    The output should include "status=130"
    The output should include "continued=no"
    The output should include "tempdir=removed"
    The output should include "write_protect=1"
    The output should include "eeprom_perms=644"
  End
End
