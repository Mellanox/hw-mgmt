#!/usr/bin/env python3
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only OR BSD-3-Clause
#
# Unit tests for the systemd units hw-management installs on the host.
#
# SONiC's system health monitor watches every service that multi-user.target or
# sonic.target wants, and counts one as down when it is inactive, unless it is a
# oneshot - whatever the result its program exited with. SYSTEM_READY waits for
# every watched service to be up, and services such as hsflowd wait for
# SYSTEM_READY. Verifies: every hw-management unit that is watched once enabled
# is a oneshot, remains active once its program has exited, or runs a daemon
# that only exits when it is stopped or has failed.

import ast
import importlib.util
import json
import shlex
import signal
import subprocess
import sys
import time
from pathlib import Path
from unittest.mock import MagicMock, patch

import pytest

pytestmark = pytest.mark.offline

ROOT = Path(__file__).resolve().parents[2]
BIN = ROOT / "usr" / "usr" / "bin"
DEBIAN = ROOT / "debian"

# Targets whose wants SONiC's system health monitor watches.
WATCHED_TARGETS = {"multi-user.target", "sonic.target"}

# Simple services whose program keeps running until systemd stops it, so the
# unit is inactive only after a stop or a failure. The first program is the one
# ExecStart= runs; the others are what it hands over to.
DAEMONS = {
    "hw-management-tc.service": (
        "hw_management_tc_launcher.sh",
        "hw_management_thermal_control.py",
        "hw_management_thermal_control_2_5.py",
    ),
    "hw-management-peripheral-updater.service": ("hw_management_peripheral_updater.py",),
    "hw-management-thermal-updater.service": ("hw_management_thermal_updater.py",),
}

# Thermal control programs, run as they are, under a temporary root folder.
THERMAL_CONTROL = [p for p in DAEMONS["hw-management-tc.service"] if p.endswith(".py")]

# Updaters, whose main() runs with the functions it calls that touch the system
# stubbed out. The last one is what the main loop calls on every pass.
UPDATER_STUBS = {
    "hw_management_peripheral_updater.py": ("redirect_std_to_syslog", "write_module_counter", "init_attr",
                                            "update_peripheral_attr"),
    "hw_management_thermal_updater.py": ("redirect_std_to_syslog", "update_thermal_attr"),
}


def _parse_unit(path):
    """Settings of a unit file, as {section: {key: [values]}}, as systemd allows
    a key more than once."""
    sections, current = {}, None
    for line in path.read_text().splitlines():
        line = line.strip()
        if not line or line[0] in "#;":
            continue
        if line.startswith("[") and line.endswith("]"):
            current = sections.setdefault(line[1:-1], {})
            continue
        key, _, value = line.partition("=")
        current.setdefault(key.strip(), []).append(value.strip())
    return sections


def _unit_name(path):
    """Name the unit is installed as. dh_installinit takes the units of the
    hw-management package from debian/hw-management.<unit>."""
    return path.name[len("hw-management."):] if path.name.startswith("hw-management.") else path.name


def _host_units():
    return {_unit_name(p): _parse_unit(p) for p in sorted(DEBIAN.glob("*.service"))}


def _setting(unit, section, key, default=None):
    values = unit.get(section, {}).get(key)
    return values[-1] if values else default


def _service_type(unit):
    return _setting(unit, "Service", "Type", "simple")


def _remains_after_exit(unit):
    return _setting(unit, "Service", "RemainAfterExit", "no").lower() in ("yes", "true", "on", "1")


def _exec_start_program(unit):
    """Name of the program ExecStart= runs, looking through a /bin/sh -c."""
    words = shlex.split(_setting(unit, "Service", "ExecStart"))
    words[0] = words[0].lstrip("-@+!:")
    if Path(words[0]).name in ("sh", "bash") and words[1:2] == ["-c"]:
        words = shlex.split(words[2])
    return Path(words[0]).name


def _watched_units():
    watched = {}
    for name, unit in _host_units().items():
        install = unit.get("Install", {})
        targets = {t for key in ("WantedBy", "RequiredBy") for v in install.get(key, []) for t in v.split()}
        if targets & WATCHED_TARGETS:
            watched[name] = unit
    return watched


def test_the_units_sonic_watches_are_found():
    watched = _watched_units()

    assert "hw-management.service" in watched
    assert "hw-management-bmc-login.service" in watched
    assert set(DAEMONS) <= set(watched)


@pytest.mark.parametrize("name", sorted(_watched_units()))
def test_unit_stays_up_once_its_program_is_done(name):
    """A simple service whose program exits successfully goes inactive, which
    SONiC counts as down. Either the unit is a oneshot, which SONiC accepts
    inactive, or it remains active after its program has exited, or its program
    is a daemon listed in DAEMONS, which exits only when stopped or failed."""
    unit = _watched_units()[name]

    assert (_service_type(unit) == "oneshot" or _remains_after_exit(unit) or name in DAEMONS), \
        f"{name}: inactive once its program exits; make it RemainAfterExit=yes"


def _daemon_programs():
    return sorted({p for programs in DAEMONS.values() for p in programs if p.endswith(".py")})


@pytest.mark.parametrize("name", sorted(DAEMONS))
def test_daemon_unit_runs_the_daemon(name):
    """systemd has to track the daemon itself, so that the unit is active for as
    long as the daemon runs."""
    unit = _host_units()[name]
    programs = DAEMONS[name]

    assert _service_type(unit) == "simple"
    assert not _remains_after_exit(unit)
    assert _exec_start_program(unit) == programs[0]
    for program in programs:
        assert (BIN / program).is_file(), program
    if programs[0].endswith(".sh"):
        code = [line.strip() for line in (BIN / programs[0]).read_text().splitlines()
                if line.strip() and not line.lstrip().startswith("#")]
        assert code[-1].startswith("exec "), programs[0]


def test_every_daemon_is_run_by_a_test():
    assert set(_daemon_programs()) == set(THERMAL_CONTROL) | set(UPDATER_STUBS)


def _successful_exits(tree):
    """sys.exit(), exit() and os._exit() calls that exit with status 0."""
    exits = []
    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        func = node.func
        name = func.attr if isinstance(func, ast.Attribute) else getattr(func, "id", None)
        if name not in ("exit", "_exit"):
            continue
        if not node.args or (isinstance(node.args[0], ast.Constant) and node.args[0].value in (0, None, False)):
            exits.append(node)
    return exits


def _main_block(tree):
    for node in tree.body:
        if (isinstance(node, ast.If) and isinstance(node.test, ast.Compare) and
                isinstance(node.test.left, ast.Name) and node.test.left.id == "__name__"):
            return node
    return None


@pytest.mark.parametrize("program", _daemon_programs())
def test_daemon_exits_successfully_only_at_the_end(program):
    """A daemon may end with a successful exit once its main loop has returned,
    which only a stop makes it do. A successful exit anywhere else would end it
    while it still had work to do, or none on this platform, and leave its unit
    inactive."""
    tree = ast.parse((BIN / program).read_text())
    main = _main_block(tree)
    assert main is not None, program
    end = main.body[-1]
    allowed = end.value if isinstance(end, ast.Expr) else None

    early = [node.lineno for node in _successful_exits(tree) if node is not allowed]
    assert not early, f"{program} exits successfully on line(s) {early}"


def _log_tail(log):
    return "\n".join(log.read_text().splitlines()[-5:]) if log.exists() else "(no log)"


@pytest.mark.parametrize("config, waits_with", [
    (None, "Set TC to idle."),
    ({"name": "offline test", "asic_config": {"1": {"pwm_control": True}}}, "Waiting for ASIC init"),
], ids=["unsupported-platform", "no-pwm-control"])
@pytest.mark.parametrize("program", THERMAL_CONTROL)
def test_thermal_control_runs_until_it_is_stopped(program, config, waits_with, tmp_path):
    """Thermal control has nothing to do on a platform without a configuration,
    and nothing yet until the ASIC driver provides PWM control. Either way it
    has to keep running until it is stopped, and then exit successfully."""
    (tmp_path / "config").mkdir()
    if config is not None:
        (tmp_path / "config" / "tc_config.json").write_text(json.dumps(config))
    log = tmp_path / "tc_log"
    proc = subprocess.Popen([sys.executable, str(BIN / program), "-r", str(tmp_path), "-l", str(log), "-s", "0"],
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        deadline = time.monotonic() + 30
        while (proc.poll() is None and time.monotonic() < deadline and
               not (log.exists() and waits_with in log.read_text())):
            time.sleep(0.1)
        assert log.exists() and waits_with in log.read_text(), _log_tail(log)
        time.sleep(1)
        assert proc.poll() is None, f"{program} exited with {proc.returncode}:\n{_log_tail(log)}"

        proc.send_signal(signal.SIGTERM)
        assert proc.wait(timeout=10) == 0, _log_tail(log)
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()


class _StillRunning(BaseException):
    """Raised from the main loop's sleep. Not an Exception, so that the loop's
    safety net lets it through."""


@pytest.mark.parametrize("program", sorted(UPDATER_STUBS))
def test_updater_runs_until_it_is_stopped(program, tmp_path, monkeypatch):
    """An updater has to keep going over its attributes until it is stopped,
    whatever it finds or fails to find on this system."""
    monkeypatch.syspath_prepend(str(BIN))
    mocks = {name: MagicMock() for name in ("hw_management_lib", "hw_management_redfish_client",
                                            "hw_management_feature", "psutil")}
    mocks["hw_management_feature"].feature_request.return_value = (0, "False")
    with patch.dict(sys.modules, mocks):
        spec = importlib.util.spec_from_file_location("offline_" + Path(program).stem, BIN / program)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)

        calls = []
        for name in UPDATER_STUBS[program]:
            monkeypatch.setattr(module, name, lambda *_args, _name=name, **_kwargs: calls.append(_name))
        sleeps = []

        def sleep(seconds):
            sleeps.append(seconds)
            if len(sleeps) == 3:
                raise _StillRunning()

        monkeypatch.setattr(module.time, "sleep", sleep)
        monkeypatch.setattr(sys, "argv", [program, "-l", str(tmp_path / "log"), "-s", "HI180"])
        try:
            module.main()
        except _StillRunning:
            pass
        except SystemExit as e:
            pytest.fail(f"{program} exited with {e.code}")
        else:
            pytest.fail(f"{program}: main() returned")

    assert calls.count(UPDATER_STUBS[program][-1]) >= 3
