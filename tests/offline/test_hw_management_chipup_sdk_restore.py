#!/usr/bin/env python3
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only OR BSD-3-Clause
#
# Unit tests for the SPC1/SPC2 chipup restore after a service restart
# (Bug 5434341): the saved chipup state is restored on start only if the SDK
# is up, and the sxcore add event re-probes an already present mlxsw_minimal
# client instead of skipping chipup.

import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HELPERS = ROOT / "usr" / "usr" / "bin" / "hw-management-helpers.sh"
HW_MGMT_SH = ROOT / "usr" / "usr" / "bin" / "hw-management.sh"

I2C_BUS = "2"
I2C_ADDR = "0x48"
I2C_ADDR_NAME = "0048"
PCI_PATH = "/sys/devices/pci0000:00/0000:03:00.0"


def _extract_function(path, name):
    """Return the text of a top-level shell function from a script."""
    text = path.read_text()
    match = re.search(r"^{}\(\)\n\{{\n.*?^\}}\n".format(re.escape(name)), text, re.S | re.M)
    assert match, "function {} not found in {}".format(name, path)
    return match.group(0)


def _run_bash(script, tmp_path):
    return subprocess.run(
        ["bash", "-c", script],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        universal_newlines=True,
        timeout=20,
        cwd=str(tmp_path),
    )


# check_sdk_asic_started()

def _run_check_sdk_asic_started(tmp_path, asic_idx=None, labels=()):
    tmp_path.mkdir(exist_ok=True)
    sx_core = tmp_path / "sx_core"
    for idx in labels:
        label = sx_core / "asic{}".format(idx) / "temperature" / "label"
        label.parent.mkdir(parents=True)
        label.write_text("asic\n")
    func = _extract_function(HELPERS, "check_sdk_asic_started")
    func = func.replace("/sys/module/sx_core", str(sx_core))
    arg = "" if asic_idx is None else " {}".format(asic_idx)
    script = (
        'print_function_call() {{ :; }}\n'
        '{func}\n'
        'check_sdk_asic_started{arg}\n'
        'echo RC:$?\n'
    ).format(func=func, arg=arg)
    result = _run_bash(script, tmp_path)
    assert result.returncode == 0, result.stderr
    return result.stdout.strip()


def test_sdk_not_started_without_label(tmp_path):
    assert _run_check_sdk_asic_started(tmp_path) == "RC:1"


def test_sdk_started_when_asic0_label_exists(tmp_path):
    assert _run_check_sdk_asic_started(tmp_path, labels=(0,)) == "RC:0"


def test_sdk_check_defaults_to_asic0(tmp_path):
    assert _run_check_sdk_asic_started(tmp_path, labels=(1,)) == "RC:1"


def test_sdk_check_uses_requested_asic_index(tmp_path):
    assert _run_check_sdk_asic_started(tmp_path / "a", asic_idx=1, labels=(1,)) == "RC:0"
    assert _run_check_sdk_asic_started(tmp_path / "b", asic_idx=1, labels=(0,)) == "RC:1"


# check_asic_chipup_restore_allowed()

def _run_check_restore_allowed(tmp_path, autochipup, sdk_started):
    sx_core = tmp_path / "sx_core"
    if sdk_started:
        label = sx_core / "asic0" / "temperature" / "label"
        label.parent.mkdir(parents=True)
        label.write_text("asic\n")
    autochipup_file = tmp_path / "autochipup"
    if autochipup:
        autochipup_file.write_text("1\n")
    func = _extract_function(HELPERS, "check_sdk_asic_started")
    func += _extract_function(HELPERS, "check_asic_chipup_restore_allowed")
    func = func.replace("/sys/module/sx_core", str(sx_core))
    func = func.replace("/etc/autochipup", str(autochipup_file))
    script = (
        'print_function_call() {{ :; }}\n'
        '{func}\n'
        'check_asic_chipup_restore_allowed\n'
        'echo RC:$?\n'
    ).format(func=func)
    result = _run_bash(script, tmp_path)
    assert result.returncode == 0, result.stderr
    return result.stdout.strip()


def test_restore_allowed_when_sdk_started(tmp_path):
    assert _run_check_restore_allowed(tmp_path, autochipup=False, sdk_started=True) == "RC:0"


def test_restore_denied_without_sdk_and_autochipup(tmp_path):
    assert _run_check_restore_allowed(tmp_path, autochipup=False, sdk_started=False) == "RC:1"


def test_restore_allowed_on_autochipup_without_sdk(tmp_path):
    """CI/verification OS: manual chipup without the SDK survives a restart."""
    assert _run_check_restore_allowed(tmp_path, autochipup=True, sdk_started=False) == "RC:0"


# do_chip_up_down 1 (chipup)

def _run_chipup(tmp_path, pci_path, device_present, completed="0", minimal_unsupported=None,
                delete_fails=False, expect_rc=0):
    """Run the real do_chip_up_down action 1 against a fake I2C sysfs tree.

    The ``events.log`` file lists the I2C device operations in order. With
    ``delete_fails`` the fake I2C core refuses to delete the device.
    """
    config = tmp_path / "config"
    i2c = tmp_path / "i2c"
    bus_dir = i2c / "i2c-{}".format(I2C_BUS)
    config.mkdir()
    bus_dir.mkdir(parents=True)
    (bus_dir / "delete_device").write_text("")
    (bus_dir / "new_device").write_text("")
    if device_present:
        (i2c / "{}-{}".format(I2C_BUS, I2C_ADDR_NAME)).mkdir()
    (config / "asic_bus").write_text("{}\n".format(I2C_BUS))
    (config / "asic_num").write_text("1\n")
    (config / "chipup_delay").write_text("0\n")
    (config / "asic_chipup_completed").write_text("{}\n".format(completed))
    (config / "asics_init_done").write_text("0\n")
    if minimal_unsupported is not None:
        (config / "minimal_unsupported").write_text("{}\n".format(minimal_unsupported))
    board = tmp_path / "board_name"
    board.write_text("test board\n")
    events = tmp_path / "events.log"

    func = _extract_function(HW_MGMT_SH, "map_asic_pci_to_i2c_bus")
    func += _extract_function(HW_MGMT_SH, "do_chip_up_down")
    func = func.replace("/sys/bus/i2c/devices", str(i2c))
    func = func.replace("/sys/devices/virtual/dmi/id/board_name", str(board))

    # The fake I2C core: restore_i2c_bus_frequency_default() runs after each
    # write to delete_device/new_device, so it applies the pending operation.
    script = """
source "{helpers}"
LOCKFILE="{lock}"
config_path="{config}"
asic_control=1
i2c_asic_addr={addr}
i2c_asic_addr_name={addr_name}
chipup_retry_count=1
print_function_call() {{ :; }}
log_info() {{ :; }}
log_err() {{ :; }}
set_asic_i2c_bus() {{ :; }}
set_asic_pwm_speed_safe() {{ :; }}
set_i2c_bus_frequency_400KHz() {{ :; }}
retry_helper() {{ return 0; }}
restore_i2c_bus_frequency_default() {{
    if [ -s "{bus}/delete_device" ]; then
        echo "delete $(cat {bus}/delete_device)" >> "{events}"
        {delete_cmd}
        : > "{bus}/delete_device"
    fi
    if [ -s "{bus}/new_device" ]; then
        echo "new $(cat {bus}/new_device)" >> "{events}"
        mkdir -p "{i2c}/{bus_id}-{addr_name}"
        : > "{bus}/new_device"
    fi
    return 0
}}
{func}
do_chip_up_down 1 0 "{pci}"
echo RC:$?
""".format(
        helpers=HELPERS,
        lock=tmp_path / "lock",
        config=config,
        addr=I2C_ADDR,
        addr_name=I2C_ADDR_NAME,
        bus=bus_dir,
        bus_id=I2C_BUS,
        i2c=i2c,
        events=events,
        func=func,
        pci=pci_path,
        delete_cmd=":" if delete_fails else 'rm -rf "{}/{}-{}"'.format(i2c, I2C_BUS, I2C_ADDR_NAME),
    )
    result = _run_bash(script, tmp_path)
    assert result.returncode == 0, result.stderr
    assert "RC:{}".format(expect_rc) in result.stdout
    ops = events.read_text().splitlines() if events.exists() else []
    completed_after = (config / "asic_chipup_completed").read_text().strip()
    return ops, completed_after, (i2c / "{}-{}".format(I2C_BUS, I2C_ADDR_NAME)).is_dir()


def test_chipup_with_pci_path_reprobes_existing_device(tmp_path):
    """sxcore add: a client created before the SDK reset must be re-created."""
    ops, completed, present = _run_chipup(tmp_path, PCI_PATH, device_present=True, completed="1")
    assert ops == [
        "delete {}".format(I2C_ADDR),
        "new mlxsw_minimal {}".format(I2C_ADDR),
    ]
    assert present
    # The re-probe must not count the ASIC twice.
    assert completed == "1"


def test_chipup_without_pci_path_skips_existing_device(tmp_path):
    """Callers that do not pass the PCI path keep the old skip behavior."""
    ops, completed, present = _run_chipup(tmp_path, "", device_present=True, completed="1")
    assert ops == []
    assert present
    assert completed == "1"


def test_chipup_with_pci_path_creates_missing_device(tmp_path):
    """First chipup after boot: nothing to drop, only create the client."""
    ops, completed, present = _run_chipup(tmp_path, PCI_PATH, device_present=False, completed="0")
    assert ops == ["new mlxsw_minimal {}".format(I2C_ADDR)]
    assert present
    assert completed == "1"


def test_chipup_reprobe_delete_failure_reports_failure(tmp_path):
    """A client that cannot be deleted must fail chipup so the caller retries."""
    ops, completed, present = _run_chipup(
        tmp_path, PCI_PATH, device_present=True, completed="1", delete_fails=True, expect_rc=1
    )
    # No new client is created over the stale one.
    assert ops == ["delete {}".format(I2C_ADDR)]
    assert present
    # The count is kept for chipdown to drop.
    assert completed == "1"
    assert (tmp_path / "config" / "asics_init_done").read_text().strip() == "0"


def test_chipup_with_pci_path_skips_reprobe_when_minimal_unsupported(tmp_path):
    ops, completed, present = _run_chipup(
        tmp_path, PCI_PATH, device_present=True, completed="1", minimal_unsupported=1
    )
    assert ops == []
    assert present
    assert completed == "1"


def test_chipup_reprobe_marks_asics_init_done(tmp_path):
    """After the re-probe all ASICs are chipped up again."""
    _run_chipup(tmp_path, PCI_PATH, device_present=True, completed="1")
    assert (tmp_path / "config" / "asics_init_done").read_text().strip() == "1"


# start / restart restore gating

def test_start_and_restart_restore_chipup_only_when_allowed():
    text = HW_MGMT_SH.read_text()
    gated = "check_asic_chipup_status && check_asic_chipup_restore_allowed && do_chip_up_down 1 1"
    # One in start) and one in restart|force-reload).
    assert text.count(gated) == 2
    # The restore must never run without the SDK check.
    ungated = re.findall(r"^\s*check_asic_chipup_status && do_chip_up_down 1 1\s*$", text, re.M)
    assert ungated == []


def test_stop_still_saves_chipup_state():
    text = HW_MGMT_SH.read_text()
    stop_case = text[text.index("\tstop)"): text.index("\tchipup)")]
    assert 'cp "$config_path/asic_chipup_completed" $asic_chipup_status' in stop_case
