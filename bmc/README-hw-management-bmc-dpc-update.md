<!-- SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES -->
<!-- Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved. -->
<!-- SPDX-License-Identifier: GPL-2.0-only OR BSD-3-Clause -->

# VR DPC flashing from the BMC (`hw-management-dpc-update.sh`)

Flashes voltage-regulator DPC (Digital Power Controller) configurations from the BMC over I2C. Supported parts: MPS (`mp*`), Infineon (`xdpe*`), Renesas (`raa*`, `rrv*`). Operator tool: no `systemd` unit, run it from a shell.

## Scripts (`/usr/bin`)

| Script | Role |
|--------|------|
| `hw-management-dpc-update.sh` | Entry point. Takes a package or a JSON, picks the devices for this system, skips parts already at the target model/revision, calls the vendor updater, re-reads the state. |
| `hw-management-read-vr-model-version.sh` | Reads model and revision of every `*voltmon*` in the devtree (`--show [--json]`). |
| `hw-management-vr-dpc-update.sh` | MPS updater (CSV register image + CRC file). |
| `hw-management-vr-dpc-infineon-update.sh` | Infineon updater (AN001 OTP flow). |
| `hw-management-vr-dpc-renesas-update.sh` | Renesas updater (`.hex`, CONFIG_CRC). |

The entry point finds the helper and vendor scripts in `/usr/bin` first and then in `$DPC_TOOLS_PATHS`; the devtree reader is always `/usr/bin/hw-management-read-vr-model-version.sh`. A copy in `/tmp` therefore does not take effect until installed into `/usr/bin`.

## Usage

```
hw-management-dpc-update.sh --show [--json]
hw-management-dpc-update.sh --verify <pkg.tar.gz|config.json>
hw-management-dpc-update.sh [--force] [--ignore-poweron] <pkg.tar.gz|config.json>
```

| Option | Effect |
|--------|--------|
| `--show` | Print model and revision of the VRs in the devtree (`--json` for machine-readable output). Needs `bmc_to_cpu_ctrl=1`: the reader selects PMBus pages. |
| `--verify` | Check package layout, tools, I2C access and compare current against target model/revision. No configuration is written. |
| `--force` | Run the update even if model and revision already match. Renesas gets `-R`: reflash an identical configuration, file checks stay on. |
| `--ignore-poweron` | Do not require the main power domain to be down (`DPC_IGNORE_POWERON=1` does the same). BMC I2C ownership is still required. The Renesas `RESTORE_CFG` step and the Infineon reset (`OPERATION` off/on) are skipped, the rail may be regulating; power cycle to load the new configuration. |

Exit code: `0` success (including "all identical"), `1` failure. `DPC_DEBUG=1` adds debug lines on stderr only; `DPC_VERBOSE=1` prints the tar listing.

## Safety gates

The vendor updaters and the entry point read two nodes under `/var/run/hw-management/system/`:

| Node | Required | Why |
|------|----------|-----|
| `bmc_to_cpu_ctrl` | `1` | The BMC owns the VR I2C segment. Always required, also for `--show`, `--verify`, the reader and every device mode of the vendor updaters (`flash -n` included), since reading selects PMBus pages. |
| `pwr_down` | `1` | Main domain is powered down. Skipped with `--ignore-poweron`. |

MPS: write protect is removed before the first register write and the previous value is put back on exit. A run that wrote registers but did not reach `STORE_USER` leaves a marker in `/var/lib/hw-management-bmc/dpc-unsaved` (`DPC_UNSAVED_DIR`); the next run stores them even if every register already matches, and the entry script does not skip that device. If the marker cannot be written, the update stops before any register write; point `DPC_UNSAVED_DIR` at a writable, persistent directory. If the old write protect value cannot be read, nothing is unlocked. Infineon: before a section is invalidated, the sections that still need uploading must fit in the remaining OTP, otherwise nothing is invalidated. With `-n` a shortage is only a warning.

Some boards keep the VRs on the main domain, so they leave the bus when `pwr_down` is `1` (seen on HI193 Salamandra and HI195 Magnetar). On those, flash with the host on and `--ignore-poweron`. Writing `pwr_down=0` also resets `bmc_to_cpu_ctrl` to `0`; set it back to `1` after power-up.

## What the BMC must provide

| Item | Source |
|------|--------|
| `/var/run/hw-management/config/devtree` with `*voltmon*` rows | Built at boot from the SMBIOS BOM string and `/etc/hw-management-bmc-bom.json` (`usr/etc/<HID>/`). `hw-management-bmc-devtree-check.sh -S -p "<BOM string>"` with `DT_PATH` set shows what a BOM string produces without touching the live file. |
| `/var/run/hw-management/config/bom` | BOM string, matched against the package `bom` glob. |
| `/var/run/hw-management/config/rev_id` or `DPC_SYSTEM_REV_ID` | Only for packages that select devices by `RevId`. Falls back to `ipmitool fru print`. |
| `i2c-tools`, `jq` | Package dependencies. |
| `crc32` | Infineon HC 0x0B CRC pre-check. The updater uses `busybox crc32` when there is no standalone `crc32`. |

The updaters use the package `Bus` value as is, and `hw-management-read-vr-model-version.sh` adds `config/i2c_bus_offset` to devtree buses only if that file exists (nothing in `bmc/` creates it). Package `Bus` values must therefore be the Linux adapter numbers from `i2cdetect -l`. On the HI189 Salamandra AST2700 board the VRs are on adapters 24 (`0x61`-`0x6a`) and 25 (`0x60`-`0x69`).

## Package and JSON

A package is a `tar.gz` with one top-level directory holding a JSON and the files it names (CSV, CRC, `.hex`, `.txt`, config). Paths are resolved against that directory and may not escape it. A bare JSON is accepted too; its paths are relative to the JSON, absolute paths allowed.

```json
{
  "System HID": "HI193",
  "BomRecords": [
    {
      "bom": "V0-L*-S*RjRjRjRjRjRjRjRjRjRjRjRjRjRjRjRjRjRj*",
      "Devices": [
        {
          "DeviceType": "mp29816", "Bus": 24, "Addr": "0x61",
          "ConfigFile": "DPC000569_..._FU.csv",
          "CrcFile": "DPC000569_..._CRC.txt",
          "DeviceConfigFile": "config.conf"
        }
      ]
    }
  ]
}
```

- `BomRecords[].bom` is a shell glob matched against the runtime BOM. A record may carry `RevId[]`, each with its own `Devices[]`, selected by the system revision.
- A top-level `Devices[]` (legacy form) is still accepted.
- `Addr` is required for `xdpe*`, `raa*` and `rrv*`; `CrcFile` and `DeviceConfigFile` are MPS-only.
- MPS CSV: 15 columns (page 0, 1, 2 and 4 triplets). CRC file: a bare `0xNNNN` token, or the legacy `crc normal 96CA` form.

## Tests

| Test | Covers |
|------|--------|
| `tests/hw-management-bmc-dpc-validation.sh` | Syntax, SPDX header and `--help` of the five scripts; the BusyBox `crc32` fallback; consistency of `usr/etc/HI189/hw-management-bmc-bom.json` and the 20 MP29816 VR slots. Offline. |
| `tests/hw-management-bmc-dpc-safety-validation.sh` | Ownership before any bus access, `DPC_IGNORE_POWERON` from the environment, Renesas `RESTORE_CFG` skip, signal traps, `-R` and unreadable post-flash status, Infineon reset skip, `.hex` fallback decoding, hex CSV pages, Infineon OTP space check, MPS write protect and unsaved-update retry (fake `i2cget`/`i2cset`). Offline. |
| `tests/hw-management-bmc-dpc-csv-crc-validation.sh` | MPS updater reads the 15-column CSV (LF and CRLF) and the CRC file formats, with fake `i2cget`/`i2cset`. Offline. |

On a BMC, `--show` and `--verify` are the read-only checks: both read the VRs over I2C (the MPS reader selects PMBus pages) and write no configuration.
