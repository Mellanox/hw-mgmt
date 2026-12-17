#!/usr/bin/python3
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only OR BSD-3-Clause

"""
Offline tests for hw-management-bmc-nvme-ready.sh

The helper runs against a temporary sysfs tree (HW_MGMT_NVME_SYSFS_DIR) and
run dir (HW_MGMT_NVME_RUN_DIR). A fake `sync` on PATH controls flush outcome
and can simulate a BMC re-arm (cpu_shutdown_req 1->0->1) during the flush.
"""

import os
import shutil
import subprocess
import tempfile
import time
import unittest

HELPER = os.path.abspath(os.path.join(
    os.path.dirname(os.path.abspath(__file__)),
    '..', '..', 'usr', 'usr', 'bin', 'hw-management-bmc-nvme-ready.sh'))

FAKE_SYNC = """#!/bin/bash
# Test double for sync(1). SYNC_RC sets the exit code.
# REARM=1 simulates a BMC re-arm during the flush: request 1->0->1.
if [ "${REARM:-0}" = "1" ]; then
    echo 0 >"$REQ_PATH"
    echo 1 >"$REQ_PATH"
fi
# SYNC_SLEEP simulates a stuck flush. exec so timeout(1) kills sleep itself.
if [ -n "${SYNC_SLEEP:-}" ]; then
    exec sleep "$SYNC_SLEEP"
fi
exit "${SYNC_RC:-0}"
"""


class TestBmcNvmeReady(unittest.TestCase):

    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix='nvme-ready-test-')
        self.sysdir = os.path.join(self.tmp, 'system')
        self.rundir = os.path.join(self.tmp, 'run')
        self.bindir = os.path.join(self.tmp, 'bin')
        for d in (self.sysdir, self.rundir, self.bindir):
            os.makedirs(d)

        self.ready = os.path.join(self.sysdir, 'cpu_power_off_ready')
        self.req = os.path.join(self.sysdir, 'cpu_shutdown_req')
        self._write(self.ready, '0')
        self._write(self.req, '1')
        # Older than the helper start so a re-arm rewrite shows as an mtime change.
        old = time.time() - 100
        os.utime(self.req, (old, old))

        sync_path = os.path.join(self.bindir, 'sync')
        with open(sync_path, 'w') as f:
            f.write(FAKE_SYNC)
        os.chmod(sync_path, 0o755)

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    @staticmethod
    def _write(path, text):
        with open(path, 'w') as f:
            f.write(text + '\n')

    @staticmethod
    def _read(path):
        with open(path) as f:
            return f.read().strip()

    def _run(self, **extra):
        env = dict(os.environ)
        env['HW_MGMT_NVME_SYSFS_DIR'] = self.sysdir
        env['HW_MGMT_NVME_RUN_DIR'] = self.rundir
        env['PATH'] = self.bindir + os.pathsep + env.get('PATH', '')
        env['REQ_PATH'] = self.req
        # No real NVMe nodes: flush must not touch the host's devices.
        env['HW_MGMT_NVME_DEV_GLOB'] = os.path.join(self.tmp, 'no-such-dev*')
        env.update({k: str(v) for k, v in extra.items()})
        return subprocess.run(['bash', HELPER], env=env,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                              timeout=30)

    def test_no_ready_node_is_noop(self):
        os.remove(self.ready)
        result = self._run()
        self.assertEqual(result.returncode, 0)
        self.assertFalse(os.path.exists(self.ready))

    def test_flush_then_assert_ready(self):
        result = self._run()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self._read(self.ready), '1')

    def test_flush_failure_does_not_assert_ready(self):
        result = self._run(SYNC_RC=1)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self._read(self.ready), '0')

    def test_no_bmc_request_no_flush_no_ready(self):
        # Grace (cpu_shutdown_req) never 1: helper must not ack.
        self._write(self.req, '0')
        result = self._run()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self._read(self.ready), '0')

    def test_already_ready_is_skipped(self):
        self._write(self.ready, '1')
        result = self._run(SYNC_RC=1)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self._read(self.ready), '1')
        self.assertFalse(os.path.exists(os.path.join(self.rundir,
                                                     'hw-management-bmc-nvme-ready.seq')))

    def test_rearm_during_flush_does_not_ack_new_request(self):
        # Request is re-armed (rewritten) while the flush runs. The old flush
        # must not ack the new transaction.
        result = self._run(REARM=1)
        self.assertEqual(self._read(self.req), '1')
        self.assertEqual(self._read(self.ready), '0', result.stderr)

    def test_flush_timeout_does_not_assert_ready(self):
        # sync hangs past FLUSH_TIMEOUT_SECS: budget exhausted, no ack.
        result = self._run(SYNC_SLEEP=60, HW_MGMT_BMC_NVME_FLUSH_TIMEOUT_SECS=2)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self._read(self.ready), '0')

    def test_duplicate_start_while_lock_held_skips(self):
        # Another owner holds the lock: this helper must give up without an ack.
        import fcntl
        lock_path = os.path.join(self.rundir, 'hw-management-bmc-nvme-ready.lock')
        with open(lock_path, 'w') as holder:
            fcntl.flock(holder, fcntl.LOCK_EX)
            result = self._run()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self._read(self.ready), '0')


if __name__ == '__main__':
    unittest.main()
