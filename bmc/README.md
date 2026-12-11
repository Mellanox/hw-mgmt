<!-- SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES -->
<!-- Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved. -->
<!-- SPDX-License-Identifier: GPL-2.0-only OR BSD-3-Clause -->

# hw-management BMC (SONiC BMC / Microsoft Sonic BMC OS)

This directory contains the BMC-side components for building the **hw-management-bmc** Debian package for systems using **AST2700** with **Microsoft Sonic BMC OS** (instead of OpenBMC).

The layout mirrors the main `hw-mgmt` tree so the same packaging approach (e.g. `debian/rules` copying from `bmc/usr/`) can be used when building the BMC variant of the package.

**Adding a new platform (`HINNN`):** see **`bmc/DEVELOPER_GUIDE.md`** (mandatory vs optional files under **`bmc/usr/etc/HINNN/`**, kernel baseline, **`debian/rules`**).

**SPDX / JSON (future):** Shell scripts and comment-friendly configs under `bmc/usr/etc/<HID>/` (e.g. `*.conf`, `*.rules`) use `# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES` where appropriate. JSON in those directories (GPIO, A2D, early I2C, etc.) does not carry SPDX metadata yet—JSON has no `#` comments; if needed later, add a policy-approved SPDX field (e.g. top-level string or SPDX JSON) in those files.

## Building the `hw-management-bmc` Debian package

Build from the **hw-management source root** — the directory that contains **`debian/`**, **`usr/`** (host payload), and **`bmc/`** (BMC payload). **`debian/control`** defines two binary packages; **`debian/rules`** selects which ones are produced using **Debian build profiles** (see the comment block at the top of **`debian/rules`** and **`.github/workflows/build-release.yml`** when present).

| `DEB_BUILD_PROFILES` / `dpkg-buildpackage -P` | Binary package(s) built |
|-------------------------------------------------|-------------------------|
| *(unset — default)* | **`hw-management`** (host) **and** **`hw-management-bmc`** (BMC) |
| **`pkg.hw-mgmt.bmc-only`** | **`hw-management-bmc`** only |
| **`pkg.hw-mgmt.cpu-only`** | **`hw-management`** only |

**Control-file wiring:** **`hw-management`** uses **`Build-Profiles: <!pkg.hw-mgmt.bmc-only>`** (dropped when the **`bmc-only`** profile is active). **`hw-management-bmc`** uses **`Build-Profiles: <!pkg.hw-mgmt.cpu-only>`** (dropped when **`cpu-only`** is active).

**Prerequisites (typical):** `build-essential`, **`debhelper` (≥ 10)**, **`fakeroot`**.

**Example — BMC package only:**

```bash
cd /path/to/hw-mgmt    # repository root; must contain debian/ and bmc/

# Either pass the profile to dpkg-buildpackage:
dpkg-buildpackage -us -uc -b -Ppkg.hw-mgmt.bmc-only

# Or set the environment variable (also honored by debuild / some wrappers):
DEB_BUILD_PROFILES=pkg.hw-mgmt.bmc-only dpkg-buildpackage -us -uc -b
```

Built **`*.deb`** files appear in the **parent** of the build directory (e.g. **`../hw-management-bmc_<version>_<arch>.deb`**).

**What `debian/rules` installs into `hw-management-bmc` today** (under **`override_dh_auto_install`**, when **`with_bmc=1`**): **`bmc/usr/lib/systemd/system/*.service`** → **`/lib/systemd/system/`**; **`bmc/usr/lib/udev/rules.d/*`** → **`/lib/udev/rules.d/`**; **`bmc/usr/usr/bin/*`** → **`/usr/bin/`**; **`bmc/usr/etc/HI189/*`** → **`/etc/HI189/`** (source tree keeps **`bmc/usr/etc/<HID>/`**; on the image that becomes **`/etc/<HID>/`**). Extend **`debian/rules`** when new trees under **`bmc/usr/`** must be shipped (e.g. additional **`etc/<HID>/`** or **`usr/etc/systemd/network/`**).

### Debian maintainer scripts (`debian/hw-management-bmc.postinst`, `debian/hw-management-bmc.prerm`)

SONiC BMC first-boot installs **`hw-management-bmc`** from **`rc.local`** while **`serial-getty@ttyS12`** waits for **`rc-local.service`**. Issue **#4992267** replaces debhelper’s blocking **`postinst` start** and the **`9×9` `dh_systemd_enable`** trap with custom maintainer scripts (see **`debian/rules`** BMC block: one positional **`dh_systemd_enable`** / **`dh_systemd_start --no-start --no-restart-after-upgrade`** per package).

| Script | Role |
|--------|------|
| **`debian/hw-management-bmc.postinst`** | After **`#DEBHELPER#`**: **`systemctl daemon-reload`** on configure (fresh + upgrade); on **fresh install** only, **`systemctl start --no-block`** for **`boot-complete`**, **`health-monitor`**, **`i2c-slave-setup`**, **`recovery-handler`**, **`reset-cause-logger`**. **Upgrade** does not start/restart (operator **`systemctl restart hw-management-bmc-init.service`** or reboot). **`DPKG_ROOT`** guard skips systemd when configuring a staging rootfs. **`abort-*`** cases are explicit no-ops. |
| **`debian/hw-management-bmc.prerm`** | On **`remove`**: one **`systemctl stop`** for all BMC units (parallel). On **upgrade** / **deconfigure** / **failed-upgrade**: no-op. Needed because **`--no-start --no-restart-after-upgrade`** suppresses debhelper’s **`prerm`** stop snippets. |

**Operator note:** **`apt install hw-management-bmc=NEW`** on a running BMC installs files and re-enables units but does **not** auto-restart the init chain.

**Verify built `.deb`:** `dpkg-deb --ctrl-tarfile hw-management-bmc_*.deb | tar -xO ./postinst` → **9** `deb-systemd-helper unmask`, **0** `deb-systemd-invoke start` lines.

## Deployment of BMC kernel patches

Vendor kernel patches for the BMC live under **`recipes-kernel/linux/linux-<kver>/`** in the **hw-mgmt** repository (same tree as **`debian/`**). Integration uses **`recipes-kernel/linux/deploy_kernel_patches.py`**, which copies patches into the customer’s kernel tree and can append to a **`series`** file.

| Argument | Meaning |
|----------|---------|
| *(omit)* **`--patch_table`** | Load **`recipes-kernel/linux/Patch_Status_Table.txt`** (resolved under **`--src_folder`**, which defaults to the script directory). |
| **`--patch_table Patch_BMC_Status_Table.txt`** | Load that table instead (same path rules; use for a second deploy pass). |

Patch order follows the **rows in the active table**, not the numeric prefix in the filename.

**SONiC BMC (Linux 6.12 and similar):** some NVIDIA patches depend on SONiC’s common Aspeed/JTAG baseline already applied in the kernel tree. Use two steps:

1. Run **`deploy_kernel_patches.py`** with the default table (**`Patch_Status_Table.txt`**) and your usual **`--kernel_version`**, destination, and **`--series_file`** arguments.
2. Apply SONiC’s Aspeed (and related) patches in that tree.
3. Run **`deploy_kernel_patches.py`** again with **`--patch_table Patch_BMC_Status_Table.txt`** (same kernel version and destinations) so entries listed only there—e.g. JTAG header/mux and BMC DTS—are copied **after** the baseline.

See the comment block at the top of **`recipes-kernel/linux/Patch_BMC_Status_Table.txt`** for the same flow in brief.

### SPC6 AST2700-A2: SONiC vs OpenBMC device tree (`0009`)

Patches **`0008`** and **`0009`** in **`Patch_BMC_Status_Table.txt`** maintain the SPC6 BMC DTS.
**`0009`** is **`take[sonic]`** only — it is deployed into the SONiC kernel tree, not OpenBMC.
SONiC and OpenBMC boot differently on the same board:

| Role | File in **`0009`** | Built DTB (SONiC kernel) | Boot model |
|------|-------------------|--------------------------|------------|
| SONiC runtime | **`aspeed-nvidia-spc6-bmc.dts`** | **`aspeed-nvidia-spc6-bmc.dtb`** (Aspeed baseline Makefile) | eMMC rootfs; **`nvidia-ast27xx-sunda-sonic.dtsi`** (IRoT without **`ramrofs@403920000`**) |
| OpenBMC reference mirror | **`aspeed-nvidia-spc6-bmc-openbmc.dts`** | *not built* | Reference copy only — see below |

**OpenBMC reference copy (not built here):** **`aspeed-nvidia-spc6-bmc-openbmc.dts`** in
**`0009`** is a byte-for-byte mirror of the OpenBMC meta-layer source for diff and resync; it is
**not** compiled in the SONiC kernel flow and **`0009`** is not applied to OpenBMC builds.
OpenBMC continues to ship and build **`aspeed-nvidia-spc6-bmc.dts`** from its own layer
(**`meta-spc6-ast2700/recipes-kernel/linux/linux-aspeed/`** → **`aspeed-nvidia-spc6-bmc.dtb`**).

Mirror source path:

`meta-nvidia/meta-switch/meta-ast2700/meta-spc6-ast2700/recipes-kernel/linux/linux-aspeed/aspeed-nvidia-spc6-bmc.dts`

**When to resync:** after any change to that OpenBMC file (phram-env, TPM GPIO, expander reset,
I3C pull-ups, or other board DTS fixes), replace the **`openbmc.dts`** hunk in **`0009`** and
verify with **`diff`** against the OpenBMC tree. SONiC-only deltas stay in
**`aspeed-nvidia-spc6-bmc.dts`** and the **`nvidia-ast27xx-*-sonic.dtsi`** fragments; do not edit
**`openbmc.dts`** for SONiC-specific work.

**Makefile:** **`0009`** intentionally does not touch **`arch/arm64/boot/dts/aspeed/Makefile`**.
Only **`aspeed-nvidia-spc6-bmc.dtb`** is registered and built (Aspeed baseline). Do not add a
Makefile entry for **`aspeed-nvidia-spc6-bmc-openbmc.dts`** unless a future build path actually
compiles it.

**Known upstream quirk (mirror only):** the OpenBMC source has a **`#if 0`** **`&pinctrl0`**
block with an unresolved comment **`pinctrl_salt0_default ????`**. The mirror keeps it as-is; it is
dead code today and does not affect DTB builds. If OpenBMC enables that block, fix the symbol in the
meta-layer source first, then resync **`openbmc.dts`** — do not patch it only in **`0009`**.

## Repository tree (`bmc/`)

Top-level files and everything under `usr/` as tracked in this branch:

```
bmc/
├── DEVELOPER_GUIDE.md            # New HINNN platform: files, kernel baseline, packaging
├── copy-from-openbmc.sh          # Helper: pull OpenBMC meta-nvidia files into bmc/ with naming rules
├── tests/                        # Standalone on-BMC test/validation scripts (not packaged)
│   └── hw-management-bmc-leakage-validate.sh   # Minimal leakage HW(I2C) vs SW(runtime) PASS/FAIL test + per-channel reading/status
├── examples/                     # Reference layouts / sample JSON (not installed as-is unless packaged)
│   ├── hw-management-bmc-a2d-leakage-config-example.json
│   ├── hw-management-bmc-bom-example.json
│   ├── hw-management-bmc-gpio-config-example.json
│   ├── hw-management-bmc-eeprom-sysfs.txt
│   ├── hw-management-bmc-eeprom-config.txt
│   ├── hw-management-bmc-system-sysfs.txt
│   ├── hw-management-bmc-leakage-sysfs.txt
│   ├── hw-management-bmc-platform-config.txt
│   ├── hw-management-bmc-thermal-sysfs.txt
│   ├── hw-management-bmc-boot-complete-config.txt
│   ├── hw-mgmt-bmc-copy-cartridge-data.json   # Cartridge → CPLD I2C config example (cartridge SKUs only)
│   └── README.md                 # Index of these files
├── FILE_MAPPING.md               # OpenBMC path → bmc/ checklist
├── README.md                     # This file
└── usr/
    ├── etc/
    │   ├── systemd/
    │   │   └── network/
    │   │       └── 00-hw-management-bmc-usb0.network   # template; Address=__USB0_ADDRESS__ filled at boot
    │   └── HI189/                # Reference platform (device-tree hid189 → /etc/HI189/ on target); add HI162, HI176, … as needed
    │       ├── 5-hw-management-bmc-events.rules
    │       ├── 99-hw-management-bmc-mctp.rules   # IRoT MCTP (mctpirot*); symlinked to /lib/udev/rules.d by plat-specific-preps
    │       ├── hw-management-bmc-a2d-leakage-config.json
    │       ├── hw-management-bmc-bom.json   # SMBIOS BOM alternates → /etc/hw-management-bmc-bom.json (hw-management-bmc-devtree.sh)
    │       ├── hw-management-bmc-boot-complete.conf   # → /etc/hw-management-bmc-boot-complete.conf (boot gate)
    │       ├── hw-management-bmc-wd-heartbeat.conf   # → /etc/hw-management-bmc-wd-heartbeat.conf (ABR watchdog heartbeat: EID/interval/payload)
    │       ├── hw-management-bmc-gpio-pins.json   # GPIO sysfs init → /etc/hw-management-bmc-gpio-pins.json
    │       ├── hw-management-bmc.conf
    │       ├── hw-management-bmc-early-i2c-devices.json
    │       ├── hw-management-bmc-events.sh
    │       ├── hw-management-bmc-network.conf   # USB0_ADDRESS=… → /etc/hw-management-bmc-usb0.conf + .network
    │       └── hw-management-bmc-platform.conf
    ├── lib/
    │   └── systemd/system/
    │       ├── hw-management-bmc-boot-complete.service
    │       ├── hw-management-bmc-early-config.service
    │       ├── hw-management-bmc-early-i2c-init.service
    │       ├── hw-management-bmc-health-monitor.service
    │       ├── hw-management-bmc-init.service
    │       ├── hw-management-bmc-i2c-slave-setup.service
    │       ├── hw-management-bmc-plat-specific-preps.service
    │       ├── hw-management-bmc-recovery-handler.service
    │       ├── hw-management-bmc-reset-cause-logger.service
    │       ├── hw-management-bmc-sync-ethaddr.service
    │       └── hw-management-bmc-wd-heartbeat.service   # ABR watchdog heartbeat to Bali/Caliptra over MCTP (starts after boot-complete)
    └── usr/bin/
        ├── hw-management-bmc-a2d-leakage-config.sh
        ├── hw-management-bmc-a2d-leakage-read.sh
        ├── hw-management-bmc-bios-recovery-flash.sh
        ├── hw-management-bmc-devtree-check.sh
        ├── hw-management-bmc-devtree.sh
        ├── hw-management-bmc-early-config.sh
        ├── hw-management-bmc-early-i2c-init.sh
        ├── hw-management-bmc-gpio-set.sh
        ├── hw-management-bmc-health-monitor.sh
        ├── hw-management-bmc-helpers-common.sh
        ├── hw-management-bmc-helpers.sh
        ├── hw-management-bmc-boot-complete.sh
        ├── hw-management-bmc-copy-cartridge-data.sh   # Cartridge EEPROM → SWB CPLD (cartridge SKUs; optional JSON)
        ├── hw-management-bmc-cpld-dump.sh
        ├── hw-management-bmc-generate-dump.sh
        ├── hw-management-bmc-i2c-slave-config.sh
        ├── hw-management-bmc-i2c-slave-setup.sh
        ├── hw-management-bmc-json-parser.sh
        ├── hw-management-bmc-leakage-handler.sh
        ├── hw-management-bmc-ads1015-force-alarm.sh
        ├── hw-management-bmc-ads1015-read-status.sh
        ├── hw-management-bmc-ads7924-force-alarm.sh
        ├── hw-management-bmc-ads7924-read-status.sh
        ├── hw-management-bmc-max1363-force-alarm.sh
        ├── hw-management-bmc-max1363-read-status.sh
        ├── hw-management-bmc-plat-specific-preps.sh
        ├── hw-management-bmc-powerctrl.sh
        ├── hw-management-bmc-ready.sh
        ├── hw-management-bmc-ready-common.sh
        ├── hw-management-bmc-sync-ethaddr.sh
        ├── hw-management-bmc-recovery-handler.sh
        ├── hw-management-bmc-get-reset-cause.sh
        ├── hw-management-bmc-show-reset-cause.sh
        ├── hw-management-bmc-reset-cause-logger.sh
        ├── hw-management-bmc-set-extra-params.sh
        ├── hw-management-bmc-wd-heartbeat.sh   # Periodic ABR watchdog heartbeat to Bali/Caliptra via mctp-client
        └── hw-management-bmc.sh
```

On the target system, **`bmc/usr/etc/<PLATFORM_ID>/`** from the package is installed as **`/etc/<PLATFORM_ID>/`** (alongside other **`/etc`** config). Additional platform directories (e.g. **HI162**, **HI176**) follow the same pattern as **HI189**.

Optional trees (kernel patches, U-Boot) may live under **`recipes-kernel/`** in other branches; they are not present in all checkouts.

### Examples (`bmc/examples/`)

Documentation and sample data only. Nothing here is required at runtime unless your image recipe explicitly installs a file (e.g. the JSON is a **reference** for building **`/etc/hw-management-bmc-a2d-leakage-config.json`**).

| File | Contents |
|------|----------|
| **`hw-management-bmc-a2d-leakage-config-example.json`** | Field reference, **`example_leak_detectors`**, and **`deployment_note`** for A2D leakage JSON consumed by **`hw-management-bmc-a2d-leakage-config.sh`**. |
| **`hw-management-bmc-bom-example.json`** | Shape-only reference for **`/etc/hw-management-bmc-bom.json`**: top-level arrays **`swb`**, **`platform`**, **`pwr`**, **`port`** of **`{"key","spec"}`** objects; each **`spec`** is four space-separated fields: driver name, hex I2C address, Linux I2C bus (BMC adapter #), and devtree label. Loaded by **`hw-management-bmc-devtree.sh`** (override with **`HW_MANAGEMENT_BMC_BOM_JSON`**). Shipped per platform as **`usr/etc/<HID>/hw-management-bmc-bom.json`** (e.g. HI189), copied to **`/etc/`** by plat-specific-preps; the **`examples/`** file matches the schema — bus numbers are board-specific. |
| **`hw-management-bmc-gpio-config-example.json`** | Field reference for **`/etc/hw-management-bmc-gpio-pins.json`**: **`bmc_stby_ready`**, **`pins[]`** (**`chip`**, **`offset`**, **`direction`**, **`value`**, **`symlink`**); deployable copy under **`example_platform`**. |
| **`hw-management-bmc-leakage-sysfs.txt`** | ASCII tree and notes for **`/var/run/hw-management/leakage/`** (per-detector dirs, per‑type thresholds via **`Types[]`**, channel **`type`** **`rop`/`flex`/`embedded`**, **`ChnlNames`**, non‑sequential **`Channels[].Id`** / per‑channel device‑map, handler **`last_sample`** / **`last_event`**). |
| **`hw-management-bmc-system-sysfs.txt`** | **`/var/run/hw-management/system/`**: reference lists for **mlxreg-io** / **mlxreg-hotplug** attrs (HI189 / **`nvsw_bmc_hid189_*`** in kernel patch for **`nvidia,hid189`**), udev rules, and GPIO **`symlink`** names from **`hw-management-bmc-gpio-pins.json`**. |
| **`hw-management-bmc-eeprom-config.txt`** | **`/etc/hw-management-bmc-eeprom.conf`**: VPD EEPROM shell variables (**`eeprom_file`**, HID/BOM sizes/offsets); packaged under **`usr/etc/<HID>/`**, sourced by **`hw-management-bmc-ready-common.sh`**. |
| **`hw-management-bmc-eeprom-sysfs.txt`** | Example layout for **`/var/run/hw-management/eeprom/`** (**`eeprom_system`**, **`eeprom_bmc`**) from udev **`hw-management-bmc-events.sh`** / **`5-hw-management-bmc-events.rules`**. |
| **`hw-management-bmc-thermal-sysfs.txt`** | Example layout for **`/var/run/hw-management/thermal/`** (CPU/BMC **`temp1_*`** symlinks). |
| **`hw-management-bmc-boot-complete-config.txt`** | Reference for **`/etc/hw-management-bmc-boot-complete.conf`**: **`SYSFS_SYSTEM_COUNTER`**, **`SYSFS_THERMAL_COUNTER`**, **`SYSFS_EEPROM_COUNTER`**, and optional timeout/poll for **`hw-management-bmc-boot-complete.sh`**. |
| **`hw-mgmt-bmc-copy-cartridge-data.json`** | Example JSON for **`/etc/hw-mgmt-bmc-copy-cartridge-data.json`**: I2C buses, FRU/CPLD offsets for **`hw-management-bmc-copy-cartridge-data.sh`**. Use only on **systems equipped with cartridges**; see **`README-hw-management-bmc-copy-cartridge-data.md`** in this directory. |
| **`hw-management-bmc-platform-config.txt`** | Reference for **`/etc/hw-management-bmc-platform.conf`** (from **`usr/etc/<HID>/hw-management-bmc-platform.conf`**): **`POWER_ON_POLICY`** (**`AlwaysOff`** / **`AlwaysOn`** / **`Restore`**), **`POWER_POLICY_DELAY`** (seconds → microseconds in **`get_power_restore_delay()`**), **`CPLD_I2C_BUS`**, **`MGMT_IF_NUM`**; consumed by **`hw-management-bmc-helpers.sh`** and **`hw-management-bmc-helpers-common.sh`**. |
| **`README.md`** | Short index of the **`examples/`** directory (this table in brief form). |

### Helper libraries (`usr/usr/bin/`)

| Script | Role |
|--------|------|
| **`hw-management-bmc-helpers-common.sh`** | From OpenBMC **`hw-management-helpers-common.sh`**: shared routines (**`log_event`**, **`log_cpld_dump`** — compact CPLD read for events), PHY **`mdio`** helpers, **`bmc_init_eth`**, **`get_mgmt_board_revision`**, etc.). **`hw-management-bmc-ready.sh`** sources it before **`hw-management-bmc-helpers.sh`**. Requires **bash** (uses **`[[ ]]`, `(( ))`, …). |
| **`hw-management-bmc-cpld-dump.sh`** | **Merged** from OpenBMC **`recipes-phosphor/dump/files/cpld_dump.sh`** and **`dump_utils.sh`** (**`take_cpld_dump_internal`**, **`take_cpld_dump`** only). Full **16×16** CPLD grid via **256× `i2ctransfer … r1`** (one byte per offset), then prints the grid; optional **`.tar.xz`** CLI (**`-p`**, **`-i`**). Uses **`log_message`** and **`${HW_MANAGEMENT_BMC_PLATFORM_CONF:-/etc/hw-management-bmc-platform.conf}`** (via **`hw-management-bmc-helpers-common.sh`**); no Phosphor **`add_copy_file`**. Requires **bash**. |
| **`hw-management-bmc-generate-dump.sh`** | SONiC BMC debug bundle (host analog **`hw-management-generate-dump.sh`**). **Parallel** collectors include the current boot journal under **`journal/`**; default **`/tmp/hw-mgmt-bmc-dump.tar.gz`**. **`-v` / `--verbose`** adds **`systemd-analyze/`** (~1 min). Without **`-v`**, writes **`systemd-analyze/skipped.txt`**. See **BMC debug bundle** below. Requires **bash**. |
| **`hw-management-bmc-json-parser.sh`** | From OpenBMC **`switch_json_parser.sh`**: **`json_validate`**, **`json_get_nested_array_element`**, etc. (awk/BusyBox). Sourced by **`hw-management-bmc-a2d-leakage-config.sh`**, **`hw-management-bmc-early-i2c-init.sh`**, **`hw-management-bmc-gpio-set.sh`** (**`bmc_init_sysfs_gpio`**). |
| **`hw-management-bmc-copy-cartridge-data.sh`** | **Cartridge SKUs:** sources **`/usr/bin/switch_json_parser.sh`** when **`/etc/hw-mgmt-bmc-copy-cartridge-data.json`** exists; reads cartridge FRU over I2C and programs SWB CPLD registers. See **`README-hw-management-bmc-copy-cartridge-data.md`**. |
| **`hw-management-bmc-helpers.sh`** | Platform / ASIC helpers; sources **`hw-management-bmc-helpers-common.sh`** by absolute path. |
| **`hw-management-bmc-a2d-leakage-read.sh`** | From OpenBMC **`a2d_leakage_read.sh`**: walks **`/var/run/hw-management/leakage/<idx>/<bus>-<addr>/`** (after **`hw-management-bmc-a2d-leakage-config.sh`**), reads **ADS1015** / **ADS7924** (IIO symlink or **`i2ctransfer`**) and writes per-channel **`value`** (volts); **MAX1363** path is still a placeholder. Requires **`bash`**, **`bc`** or **`busybox bc`**, **`i2ctransfer`**. |
| **`hw-management-bmc-ads1015-force-alarm.sh`** | Debug — per MUX channel **0–3**, programs tight or wide comparator thresholds (**`LoThresh`/`HiThresh`**) and config (**`i2ctransfer`**). **`#!/bin/sh`**. |
| **`hw-management-bmc-ads1015-read-status.sh`** | Debug — reads ADS1015 config (0x01) and conversion (0x00) via **`i2ctransfer`**; optional channel **1–4** uses the same MUX bytes as **`hw-management-bmc-a2d-leakage-read.sh`**. **`#!/bin/sh`**. |
| **`hw-management-bmc-ads7924-force-alarm.sh`** | Debug — programs per-channel **ULR/LLR**, enables **INTCNTRL** alarm bits, and starts auto-scan (same sequence as **`hw-management-bmc-a2d-leakage-config.sh`**). **`#!/bin/sh`**. |
| **`hw-management-bmc-ads7924-read-status.sh`** | Debug — reads ADS7924 **MODECNTRL**, **INTCNTRL** (alarm status/enable), and all four channel data registers (**`i2ctransfer`**, optional **scale**). **`#!/bin/sh`**. |
| **`hw-management-bmc-max1363-force-alarm.sh`** | From OpenBMC **`max1363_force_alarm.sh`**: debug — programs tight/safe per-channel thresholds so selected channels hit alarm (**`i2ctransfer`**). **`#!/bin/sh`**. |
| **`hw-management-bmc-max1363-read-status.sh`** | From OpenBMC **`max1363_read_status.sh`**: debug — prints first read bytes / decoded status flags (**`i2ctransfer`**, **`awk`**). **`#!/bin/sh`**. |
| **`hw-management-bmc-bios-recovery-flash.sh`** | From OpenBMC **meta-ast2700** **`bios-recovery-flash.sh`**: BMC-side host BIOS recovery — power off host if needed, GPIO bank select (**`GP_BMC_REC_SPI_MUX1_SEL`**, **`GP_PROD_CS_FLASH*_EN`**), then **`flashrom`** via **`linux_spi`** (default **`/dev/spidev0.0`**, chip **`MX25U25643G`**). Requires **`flashrom`**, hw-management GPIO/sysfs under **`/var/run/hw-management/system/`**. **`#!/bin/bash`**. |
| **`hw-management-bmc-get-reset-cause.sh`** | Reset-cause exporter. **Primary (SONiC):** exactly one of **`reset_pwr_cycle`**, **`reset_soft_reboot`**, **`reset_unknown`** at **`bmc/`** root (**v3**: SRST/EXTRST + WDT + ABR; W1C-clear primary bits). Hardware **`reset_*`** under **`bmc/domains/`** (incl. **`reset_abr`**). Source: U-Boot env → **`/proc/cmdline`** → **`devmem`**. |
| **`hw-management-bmc-show-reset-cause.sh`** | Operator view of reset causes: **`bmc`** (BMC root **`reset_*`** with value 1), **`host`** (**`/var/run/hw-management/system/reset_*`**, same idea as host **`hw-management.sh reset-cause`**), **`bmc-domain`** (**`.../bmc/domains/reset_*`**), **`bmc-raw`** (**`raw_scu*_reset_event_log*`** and **`raw_wdt_last_restart`** under the BMC dir). With no arguments, prints all four sections. Overrides: **`BMC_DIR`**, **`BMC_DOMAINS_DIR`**, **`HOST_SYSTEM_DIR`**. **`#!/bin/sh`**. |

### BIOS recovery flash (`hw-management-bmc-bios-recovery-flash.sh`)

Stand-alone operator tool — **no** **`systemd`** unit; invoke from the shell when you need to program the host BIOS from the BMC while the host CPU is powered off.

| Topic | Notes |
|-------|--------|
| **Purpose** | Select inactive host BIOS SPI bank via GPIO (**`GP_BMC_REC_SPI_MUX1_SEL`**, **`GP_PROD_CS_FLASH0_EN`**, **`GP_PROD_CS_FLASH1_EN`**), write/verify image with **`flashrom`** (`linux_spi`), then restore REC mux default. |
| **Prerequisites** | **`flashrom`** on **`PATH`**; GPIO/sysfs links under **`/var/run/hw-management/system/`** (incl. **`pwr_down`**); SPI device (default **`/dev/spidev0.0`**). |
| **Usage** | **`hw-management-bmc-bios-recovery-flash.sh [options] <bios_image>`** — options: **`-d`** spidev, **`-c`** chip name, **`-s`** SPI Hz, **`-m`** mux settle sec, **`-t`** host power-off timeout. **`-h`** for help. |
| **Safety** | Host must be off (script requests **`pwr_down=1`** if needed). Use a verified image and the correct **`spidev`** / chip for your SKU; flashing the wrong bank or a bad image can brick the host flash path. |

### Reset-cause policy (`hw-management-bmc-get-reset-cause.sh`)

Policy for collecting and exporting reset cause on SONiC BMC:

| Topic | Policy |
|-------|--------|
| **Source priority** | For each SCU log: **`fw_printenv -n`** on **`reset_cause_scu0_0`**, **`reset_cause_scu0_1`**, **`reset_cause_scu0_2`**, **`reset_cause_scu1_0`**, **`reset_cause_scu1_3`**; if missing, same names from **`/proc/cmdline`**; else **`devmem`** at **`0x12c02050`**, **`0x12c02060`**, **`0x12c02070`**, **`0x14c02050`**, **`0x14c02080`**. |
| **`devmem` fallback** | Run **`devmem <addr> 32 || busybox devmem <addr> 32`** (stderr discarded; same **`32`**-bit read). |
| **Normalization / validation** | Env, **`/proc/cmdline`**, and **`devmem`** values are normalized to `0x...` and validated as hex (`[0-9A-Fa-f]` digits only). |
| **Published raw values** | Store all SCU words as `0x%08x`: **`raw_scu0_reset_event_log0`**, **`raw_scu0_reset_event_log1`**, **`raw_scu0_reset_event_log2`**, **`raw_scu1_reset_event_log0`**, **`raw_scu1_reset_event_log3`**. |
| **Published semantic files** | **`/var/run/hw-management/bmc/`** (primary, exactly one **1**): **`reset_pwr_cycle`**, **`reset_soft_reboot`**, **`reset_watchdog`**, **`reset_unknown`**. **`/var/run/hw-management/bmc/domains/`**: **`reset_power_on`**, **`reset_watchdog`**, **`reset_software`**, **`reset_cpu`**, **`reset_security_watchdog2`**, **`reset_abr`**, **`reset_wdt7_sw`**, **`reset_others`**, **`reset_external`**, **`reset_soc`**, **`reset_ahb`**, **`reset_caliptra`**, **`reset_usb`**, **`reset_spi`**, **`reset_espi`**, **`reset_emmc`**, **`reset_msi`**, **`reset_kernel_reboot`**, **`reset_kernel_panic`**, **`reset_kernel_emergency`**, **`reset_wdt_expired`**. Raw SCU words: **`raw_scu*_reset_event_log*`** at bmc root; **`raw_wdt_last_restart`** when the kernel attribute exists. |
| **Failure behavior** | If any required SCU word cannot be obtained from env, **`/proc/cmdline`**, or **`devmem`**, exit non-zero and print an error to stderr. **`hw-management-bmc-ready.sh`** logs a warning and continues BMC_READY if this script fails. |
| **AST2700 event-log policy** | Primary logs are **SCU0 0x050**, **SCU0 0x060** (ABR), **SCU0 0x070**, **SCU1 0x050**, **SCU1 0x080**. |
| **AST2700 mapping policy** | Combine SCU0+SCU1 where applicable: **`power_on`** from PWRST (SCU0/SCU1), **`external`** from EXTRST/SRST (SCU0/SCU1), **`soc`** and **`ahb`** from both domains, **`usb`** from SCU1 USB2D/USB2C/UHCI plus SCU0 USB bus/VHUB/UHCI mask. **`watchdog`** uses SCU1 non-SW WDT bits plus SCU0 watchdog evidence; **`software`** uses SCU1 SW WDT bits; **`security_watchdog2`** is SCU1 WDT2 nibble; **`abr`** is SCU0 **0x060** bit 31 (ABR/WDTA). All of these live under **`bmc/domains/`**. |
| **Primary cause (SONiC v3)** | **`pwr_like`** = SCU0 **0x050** bit0 **SRST#** or bit1 **EXTRST#**; **`warm_evidence`** = WDT (**0x070/0x080** non-zero, **bit31 excluded**: WDT7 SW) **or** ABR (**0x060** bit31). **`reset_pwr_cycle`**: power-like and no warm evidence. **`reset_soft_reboot`**: warm evidence and **no SRST** (WDT and/or ABR; EXTRST alone does not force soft). **`reset_unknown`**: **SRST + warm** sticky/mixed, or neither power-like nor warm. **SRST** (not EXTRST) splits soft vs unknown when warm evidence is present. Requires firmware that does **not** clear SCU logs before Linux (see OpenBMC keep-reset-event-logs patch). |
| **Kernel restart reason** | **`/sys/class/watchdog/watchdogN/last_restart`** (kernel patch **`0015-watchdog-aspeed-tag-restart-reason-in-WDT-reload-val`**, only on a watchdog node with **`aspeed,restart-reason-tag`**). A WDT0 reset looks the same in the SCU logs for reboot, panic, emergency restart and expiry; this splits it: **`reboot`** → **`domains/reset_kernel_reboot`**, **`panic`** → **`reset_kernel_panic`**, **`emergency`** → **`reset_kernel_emergency`**, **`watchdog`** → **`reset_wdt_expired`**. **`none`** / **`unknown`** / attribute missing: all four **0**. The string is kept in **`raw_wdt_last_restart`** (no file when the attribute is missing). **`watchdog`** also moves the primary from **`reset_soft_reboot`** to **`reset_watchdog`**; the other values keep **`reset_soft_reboot`**. Override: **`WDT_LAST_RESTART`**. |
| **SCU clear after export** | Default **`CLEAR_SCU_RESET_LOG=1`**: W1C **only bits present in the exported snapshot** (not blanket masks) — SCU0 **0x050** ← `(log0 & 0x3)`, SCU0 **0x060** ← **`0x80000000`** only if ABR was set in the export, SCU0 **0x070** / SCU1 **0x080** ← exported WDT words. Avoids wiping newer live MMIO events when a re-run classifies from stale env/cmdline. Does **not** clear SCU1 **0x050**. Best-effort. Set **`CLEAR_SCU_RESET_LOG=0`** to skip. |
| **Export / cleanup** | Each boot rewrites all three v3 primaries (**temp** file + **`mv`** per flag). Writes run **before** **`remove_v1_primary_reset_files`** (drops pre-v2 root **`reset_power_on`**, **`reset_watchdog`**, … only). Fresh images ship v3 from first boot; primary files are always overwritten, not deleted. |
| **Operator tools** | **`hw-management-bmc-get-reset-cause.sh`** re-reads SCU and re-exports files. **`hw-management-bmc-show-reset-cause.sh bmc`** shows primary; **`bmc-domain`** / **`bmc-raw`** show detail. After boot, init runs **`get-reset-cause`** once — **`show`** alone is enough unless re-exporting manually. |

**Primary flag fingerprints (v3 — consumer / sysfs-style files under `/var/run/hw-management/bmc/`):**

| Fingerprint | SRST | EXTRST | WDT/ABR | Primary **1** |
|-------------|------|--------|---------|-----------------|
| AC / POR (e.g. `0xffffff31`) | 1 | 0/1 | 0 | **`reset_pwr_cycle`** |
| EXTRST only, no WDT/ABR (e.g. old `0xffffff32`) | 0 | 1 | 0 | **`reset_pwr_cycle`** |
| Warm WDT/ABR, no SRST (e.g. u-boot `reset`) | 0 | 0/1 | 1 | **`reset_soft_reboot`** |
| EXTRST + WDT/ABR, no SRST | 0 | 1 | 1 | **`reset_soft_reboot`** (not unknown) |
| SRST + WDT/ABR (sticky/mixed) | 1 | * | 1 | **`reset_unknown`** |
| No SRST/EXTRST, no WDT/ABR (e.g. clear `…30`) | 0 | 0 | 0 | **`reset_unknown`** |

Note: pre-v3 docs that keyed **`soft_reboot`** off “EXTRST clear” or **`unknown`** off “EXTRST+WDT” are obsolete.

### BMC debug bundle (`hw-management-bmc-generate-dump.sh`)

**Usage:** **`hw-management-bmc-generate-dump.sh [-v|--verbose] [output_tarball]`** (default tarball **`/tmp/hw-mgmt-bmc-dump.tar.gz`**).

| Mode | Behavior | Typical wall time (4-core BMC, order of magnitude) |
|------|----------|------------------------------------------------------|
| **default** | All sections below except full **`systemd-analyze`** (writes **`systemd-analyze/skipped.txt`**) | **~20s** |
| **`-v` / `--verbose`** | Also collects **`systemd-analyze/`** (time, blame, target critical-chains, per-unit critical-chains) | **~70s** ( **`systemd-analyze`** is usually the critical path) |

Collectors run **in parallel** (disjoint subdirs under **`/tmp/hw-mgmt-bmc-dump/`**). Each logs **`collect <name>: start` / `end (Ns)`** via **`log_message`** (syslog tag **`hw-management-bmc-generate-dump`**). After **`wait`**, **`pkill -P $$`** cleans stray child processes, then **`tar \| gzip -9`**.

**Environment (optional overrides):**

| Variable | Default | Used for |
|----------|---------|----------|
| **`MAX_PARALLEL`** | **`nproc + 1`** ( **`4`** if **`nproc`** missing) | Worker cap when section-specific vars unset |
| **`HW_MGMT_BMC_DUMP_WORKERS`** | **`$MAX_PARALLEL`** | **`var_run_hw-management`** value capture (stride workers) |
| **`HW_MGMT_CAPTURE_PARALLEL_MAX`** | fallback for **`HW_MGMT_BMC_DUMP_WORKERS`** | same |
| **`SYSTEMD_ANALYZE_PARALLEL_MAX`** | **`$MAX_PARALLEL`** | Per-unit **`systemd-analyze critical-chain`** pool (verbose only) |

Archive top-level: **`dmesg.txt`**, **`uname.txt`**, **`journal/`**, **`proc/`**,
**`network/`**, **`i2c/`**, **`systemctl/`**, **`cpld/`** (**`cpld_dump.log`** via
**`take_cpld_dump`**), and **`var_run_hw-management/`** (**`tree/`**, **`values/`**).

**`journal/`** — **`journalctl-b0.txt.gz`** is `journalctl -b0 --no-pager`
streamed through **`gzip -5`** (full current boot, no line cap). Mid-level
compression keeps **`/tmp`** usage low on small tmpfs BMCs without the CPU
cost of **`-9`** on plain text; nested **`.gz`** inside the outer **`.tar.gz`**
is expected. Collection has a 60-second timeout. If **`journalctl`** or
**`gzip`** is unavailable, **`skipped.txt`** records that the section was
skipped. On non-zero **`PIPESTATUS`** from the **`journalctl | gzip`** pipe
(timeout, kill, or other failure), **`failed.txt`** is written (**.gz** may
still exist but be truncated). Exit codes come from bash **`PIPESTATUS`**, so a
truncated capture is not silent even without **`pipefail`**.

**`var_run_hw-management/`** — single **`find`** over **`/var/run/hw-management`**, then parallel capture of file/symlink values (EEPROM: **`hexdump -C`**). **`hw-management-bmc-show-reset-cause.sh`** runs first into live **`bmc/show-reset-cause`** (archive **`values/bmc_show-reset-cause.txt`**). For **mlxreg-io** sysfs nodes that are **write-only** (**`--w-------`**), **`[ -r file ]`** may still succeed as root; the dump runs **`cat`** and records **`cat`** errors plus **`(cat returned non-zero; likely write-only or EIO)`** when read fails.

**`systemd-analyze/`** (only with **`-v`**): if **`systemd-analyze`** is missing, **`skipped.txt`**. Otherwise parallel **`time`**, **`blame`**, **`critical-chain`** for **`default.target`** / **`sysinit.target`**, then per-unit chains for **`hw-management-bmc*.service`** (cap **16** units). Sub-steps log **`systemd-analyze <label>: start/end`**.

| File / directory | Contents |
|------------------|----------|
| **`time.txt`** | **`systemd-analyze time`**. |
| **`blame.txt`** | **`systemd-analyze blame`**. |
| **`blame_hw-management-bmc_only.txt`** | **`grep hw-management-bmc`** on **`blame.txt`**. |
| **`critical-chain_default.target.txt`** | **`systemd-analyze critical-chain default.target`**. |
| **`critical-chain_sysinit.target.txt`** | **`systemd-analyze critical-chain sysinit.target`**. |
| **`critical-chain_per_unit/`** | Per **`hw-management-bmc*.service`**; **`README_cap.txt`** if capped. |
| **`skipped.txt`** | Written when **`-v`** was **not** used (routine fast dump). |

### CPLD grid dump (`hw-management-bmc-cpld-dump.sh`)

**`take_cpld_dump_internal`** — reads offsets **0x00–0xFF** with **`i2ctransfer -f -y $CPLD_I2C_BUS w2@0x31 0x25 0x<off> r1`**, stores each byte in a bash array, then prints a **16×16** hex grid (header row **0x00–0x0f**, data rows **0x00**–**0xf0**). **`take_cpld_dump <dir>`** writes **`cpld_dump.log`** (or a file path); **`hw-management-bmc-generate-dump.sh`** calls it for **`cpld/`**. Stand-alone CLI: **`hw-management-bmc-cpld-dump.sh -p <dest> -i <id>`** → **`.tar.xz`**. I2C time is ~**3s** for 256 reads on a quiet bus; total collector time includes shell/format overhead (~**10s** in parallel dumps).

### Shell portability (BusyBox `ash` vs bash)

SONiC BMC images often ship **BusyBox** (`/bin/sh` → **ash**) and may also include **bash**. Scripts were checked with **`busybox ash -n`** (syntax parse):

| Script | BusyBox `ash` | Notes |
|--------|---------------|--------|
| **`hw-management-bmc-a2d-leakage-config.sh`** | Yes | **`#!/bin/sh`** — POSIX-style, no bash arrays / `[[ ]]`. |
| **`hw-management-bmc-a2d-leakage-read.sh`** | **bash** | Associative arrays, **`[[`**, **`declare -A`**; requires **`bc`** or **`busybox bc`** for voltage math (via **`hw_mgmt_bc`** in helpers-common). |
| **`hw-management-bmc-ads1015-force-alarm.sh`**, **`hw-management-bmc-ads1015-read-status.sh`**, **`hw-management-bmc-ads7924-force-alarm.sh`**, **`hw-management-bmc-ads7924-read-status.sh`**, **`hw-management-bmc-max1363-force-alarm.sh`**, **`hw-management-bmc-max1363-read-status.sh`** | Yes | **`#!/bin/sh`** — POSIX **`[`** and **`i2ctransfer`**. |
| **`hw-management-bmc-leakage-handler.sh`** | Yes | Uses `[`, `awk`; **`shopt -s nullglob`** is supported by BusyBox ash. |
| **`hw-management-bmc-early-config.sh`**, **`hw-management-bmc-plat-specific-preps.sh`**, **`hw-management-bmc-early-i2c-init.sh`**, **`hw-management-bmc-recovery-handler.sh`**, and most other **`usr/usr/bin/*.sh`** helpers | Parse OK under ash | Shebang may still say **`#!/bin/bash`**; runtime is fine on ash-heavy systems if invoked via **`sh`** or **`ash`**. |
| **`hw-management-bmc-devtree.sh`**, **`hw-management-bmc-devtree-check.sh`**, **`hw-management-bmc.sh`** | **bash** | Associative arrays / bash-only syntax; require **`bash`**. |
| **`hw-management-bmc-powerctrl.sh`** | **bash** | **`#!/bin/bash`**, **`set -euo pipefail`**, **`logger`** for journal messages; requires **`bash`**. |
| **`hw-management-bmc-sync-ethaddr.sh`** | **bash** | **`#!/bin/bash`**: validates U-Boot **`ethaddr`**, uses a validated BMC FRU MAC as fallback, updates env with **`fw_setenv`**, applies the selected MAC to running **`eth0`**, and renews DHCP best-effort. Uses **`[[ ]]`** regex matching. |
| **`hw-management-bmc-boot-complete.sh`** | Yes | **`#!/bin/sh`**: waits on **`/var/run/hw-management/`** entry counts vs **`/etc/hw-management-bmc-boot-complete.conf`**. |
| **`hw-management-bmc-cpld-dump.sh`** | **bash** | **`#!/bin/bash`**: **`[[`**, **`BASH_SOURCE`**, **`take_cpld_dump_internal`** (256× **`r1`**, array + grid print), sourced **`return`** guard; **`take_cpld_dump`** uses **`timeout bash -c '. …; take_cpld_dump_internal'`**. |
| **`hw-management-bmc-generate-dump.sh`** | **bash** | **`#!/bin/bash`**: parallel **`run_collect_bg`** collectors, **`MAX_PARALLEL`**, **`-v`** for **`systemd-analyze`**, **`source`** **`hw-management-bmc-cpld-dump.sh`**, single-pass **`find`** + stride workers for **`/var/run/hw-management`**. **`tar cf - \| gzip -9`**; BusyBox-friendly **`find`** / **`readlink_canonical`**. Needs **`gzip`**, **`bash`**. |
| **`hw-management-bmc-show-reset-cause.sh`** | Yes | **`#!/bin/sh`**: lists active **`reset_*`** (value 1) or raw SCU lines; no bashisms. |
| **`hw-management-bmc-get-reset-cause.sh`** | Yes | **`#!/bin/sh`**: SCU read / semantic export. |
| **`hw-management-bmc-bios-recovery-flash.sh`** | **bash** | **`#!/bin/bash`**, **`set -euo pipefail`**: **`flashrom`** (**`linux_spi`**), GPIO bank select under **`/var/run/hw-management/system/`**. |

If **`/usr/bin/hw-management-bmc-helpers.sh`** is sourced, it is written for bash but parses under BusyBox ash; some code paths use bash-style arithmetic — prefer **`bash`** where the full helper API is used.

## systemd units: scripts, dependencies, and boot order

Units are installed to **`/lib/systemd/system/`**. Below: **`ExecStart`** / **`ExecStartPre`**, ordering keywords, and **`WantedBy`** (when enabled).

### Boot timeline (summary)

1. **Before / at sysinit:** reset-cause logger runs very early (`Before=sysinit.target`).
2. **Sysinit chain (`WantedBy=sysinit.target`):** plat-specific deploy → early-config → early I2C init (strict order via **`After=`** / **`Before=`**).
3. **Multi-user:** validate U-Boot **`ethaddr`** and use BMC FRU fallback if needed → BMC init (ready script) → boot-complete (ready-common + sysfs entry-count gate), plus health monitor; optional I2C recovery stack if **`/etc/hw-management-bmc-recovery.conf`** exists.

```mermaid
flowchart TB
  subgraph sysinit["sysinit.target"]
    PS[plat-specific-preps]
    EC[early-config]
    EI[early-i2c-init]
    PS --> EC --> EI
  end
  subgraph multi["multi-user.target"]
    SE[sync-ethaddr]
    INIT[bmc-init]
    BC[boot-complete]
    HM[health-monitor]
    EI --> SE --> INIT --> BC
  end
  subgraph recovery["optional: hw-management-bmc-recovery.conf"]
    SS[i2c-slave-setup]
    RH[recovery-handler]
    SS --> RH
  end
```

### Unit reference

| Unit | Type | Main script(s) | Install target | Ordering / dependencies |
|------|------|----------------|----------------|-------------------------|
| **hw-management-bmc-reset-cause-logger** | oneshot | `/usr/bin/hw-management-bmc-reset-cause-logger.sh` | `WantedBy=sysinit.target` | **`After=local-fs.target`**, **`Before=sysinit.target`**. **`ConditionPathExists=`** the script. |
| **hw-management-bmc-plat-specific-preps** | oneshot | `/usr/bin/hw-management-bmc-plat-specific-preps.sh` | `WantedBy=sysinit.target` | **`After=local-fs.target systemd-udevd.service`** (avoids sysinit ordering cycles with **`local-fs` / NVMe-FC helpers / udev**). **`Before=`** `hw-management-bmc-early-config`, **`systemd-networkd`**. Script runs **`udevadm control --reload-rules`** and targeted **`udevadm trigger`** after installing udev rules. Deploys **`/etc/<HID>/`** (fallback **`/usr/etc/<HID>/`** on older images): **symlinks** **`*.sh`** → **`/usr/bin/`**, **`*.rules`** → **`/lib/udev/rules.d/`**, **`hw-management-bmc.conf`** → **`/etc/modprobe.d/hw-management-bmc.conf`**; **copies** **`*.json`**, **`hw-management-bmc-platform.conf`**, eeprom/boot-complete conf into **`/etc/`** (see **Platform deploy**). Also copies or generates **`hw-management-bmc-network.conf`** / **`/etc/hw-management-bmc-usb0.conf`** and renders **`/etc/systemd/network/00-hw-management-bmc-usb0.network`** (see **USB0 / systemd-networkd** below). |
| **hw-management-bmc-early-config** | oneshot | `/usr/bin/hw-management-bmc-early-config.sh` | `WantedBy=sysinit.target` | **`After=`** `local-fs` **and** `hw-management-bmc-plat-specific-preps`. **`Before=`** `systemd-modules-load`, **`hw-management-bmc-early-i2c-init`**. **Copies** A2D leakage JSON; optional files under **`/etc/hw-management-bmc/`**; early I2C JSON to **`/etc/`**; **symlinks** **`/etc/<HID>/*.sh`** → **`/usr/bin/`** (same targets as plat-specific-preps). Platform **`hw-management-bmc-platform.conf`** is deployed to **`/etc/`** by plat-specific-preps only. |
| **hw-management-bmc-early-i2c-init** | oneshot | `/usr/bin/hw-management-bmc-early-i2c-init.sh` | `WantedBy=sysinit.target` | **`After=`** `hw-management-bmc-early-config`. **`Before=`** `hw-management-bmc-sync-ethaddr`. Creates early I2C devices from **`/etc/hw-management-bmc-early-i2c-devices.json`**. |
| **hw-management-bmc-sync-ethaddr** | oneshot | `/bin/bash /usr/bin/hw-management-bmc-sync-ethaddr.sh` | `WantedBy=multi-user.target` | **`After=`** and **`Requires=`** `hw-management-bmc-early-i2c-init`. **`Before=`** `hw-management-bmc-init`, **`hw-management-bmc-boot-complete`**. Validates U-Boot **`ethaddr`** as the primary BMC MAC; if empty/invalid/random-like, reads and validates BMC FRU MAC from **`eeprom_bmc`** (fallback **`4-0050/eeprom`**) and writes **`ethaddr`** with **`fw_setenv`**. Best-effort short wait/warning if valid **`ethaddr`** differs from FRU. Applies the selected MAC to running **`eth0`** and renews DHCP best-effort, so current boot is corrected without reboot. If **`fw_printenv`** or **`fw_setenv`** is missing, logs a warning and exits successfully. |
| **hw-management-bmc-init** | oneshot | `/bin/bash /usr/bin/hw-management-bmc-ready.sh` | `WantedBy=multi-user.target` | **`After=`** `local-fs`, **`hw-management-bmc-early-i2c-init`**, **`hw-management-bmc-sync-ethaddr`**. **`Requires=`** early-i2c-init and sync-ethaddr. **`Before=`** `hw-management-bmc-boot-complete`. **`ConditionPathExists=`** `/usr/bin/hw-management-bmc-ready.sh`. |
| **hw-management-bmc-boot-complete** | simple | **`ExecStartPre=`** `/usr/bin/env hw-management-bmc-ready-common.sh`; **`ExecStart=`** `/usr/bin/env hw-management-bmc-boot-complete.sh` | `WantedBy=multi-user.target` | **`After=`** `hw-management-bmc-early-i2c-init`, **`hw-management-bmc-init`**. **`Requires=`** early-i2c-init and bmc-init. When **`hw-management-bmc-boot-complete.service`** exits successfully, SONiC BMC may treat hw-management runtime as ready for dependent services. |
| **hw-management-bmc-health-monitor** | simple | `/usr/bin/hw-management-bmc-health-monitor.sh` | `WantedBy=multi-user.target` | **`After=multi-user.target`**, **`Wants=syslog.target`**. **`Restart=always`**. |
| **hw-management-bmc-i2c-slave-setup** | oneshot | `/usr/bin/hw-management-bmc-i2c-slave-setup.sh` | `WantedBy=multi-user.target` | **`After=multi-user.target`**. **`Before=`** `hw-management-bmc-recovery-handler`. **`ConditionPathExists=/etc/hw-management-bmc-recovery.conf`**. |
| **hw-management-bmc-recovery-handler** | simple | `/usr/bin/hw-management-bmc-recovery-handler.sh` | `WantedBy=multi-user.target` | **`After=`** `multi-user.target`, **`hw-management-bmc-i2c-slave-setup`**. **`Requires=`** i2c-slave-setup. **`EnvironmentFile=/etc/hw-management-bmc-recovery.conf`**. **`ConditionPathExists=/etc/hw-management-bmc-recovery.conf`**. **`Restart=always`**. |
| **hw-management-bmc-wd-heartbeat** | simple | `/usr/bin/hw-management-bmc-wd-heartbeat.sh` | `WantedBy=multi-user.target` | **`After=multi-user.target`**, **`hw-management-bmc-boot-complete.service`** and **`Wants=`** it (heartbeat only after the BMC has booted). **`EnvironmentFile=-/etc/hw-management-bmc-wd-heartbeat.conf`**. **`Restart=on-failure`**. Stop-gap ABR watchdog servicing — see **ABR watchdog heartbeat** below. |

Scripts **`hw-management-bmc-powerctrl.sh`**, **`hw-management-bmc-devtree.sh`**, **`hw-management-bmc-gpio-set.sh`**, **`hw-management-bmc-leakage-handler.sh`**, **`hw-management-bmc-get-reset-cause.sh`**, **`hw-management-bmc-show-reset-cause.sh`**, etc., are invoked by other scripts, **udev**, or operators; they are not tied 1:1 to a dedicated systemd unit in this package. The logger unit uses **`hw-management-bmc-reset-cause-logger.sh`** for boot diagnostics, while **`hw-management-bmc-get-reset-cause.sh`** exports reset-cause sysfs-style files: primary **`reset_pwr_cycle`** / **`reset_soft_reboot`** / **`reset_unknown`** at **`/var/run/hw-management/bmc/`** (exactly one **1**), hardware **`reset_*`** under **`/var/run/hw-management/bmc/domains/`** (see reset-cause policy table), raw SCU words at the bmc runtime root.

### Platform deploy (what plat-specific-preps does)

Early in boot, **`hw-management-bmc-plat-specific-preps.sh`** installs packaged files from **`/etc/<HID>/`** (e.g. **HI189** from device-tree **hid189**; fallback **`/usr/etc/<HID>/`** on older installs) as follows:

- **`/etc/`** — **copy** all **`*.json`**, **`hw-management-bmc-platform.conf`** (allows local edits without touching the package tree on read-only **`/usr`**)
- **`/etc/modprobe.d/hw-management-bmc.conf`** — **symlink** to **`hw-management-bmc.conf`** under **`/etc/<HID>/`**
- **`/usr/bin/`** — **symlinks** to each **`*.sh`** under **`/etc/<HID>/`** except **`hw-management-bmc-ready.sh`** (that script is common and ships only as **`/usr/bin/hw-management-bmc-ready.sh`** in the package)
- **`/lib/udev/rules.d/`** — **symlinks** for each **`*.rules`** (e.g. **`5-hw-management-bmc-events.rules`**, **`99-hw-management-bmc-mctp.rules`** when present)

**Why not symlink everything?** Writable **`/etc`** is often used for operator overrides and for files this script rewrites (e.g. default **`USB0_ADDRESS`**). Packaged content lives under **`/etc/<HID>/`** so it is on the writable config path; copies to **`/etc/*.json`** etc. allow operator overrides without fighting symlinks into read-only **`/usr`**. **RAM / OOM:** symlinks avoid duplicating file *content* in the overlay and reduce boot-time **writes** to writable storage; they do not materially change peak **RAM** use (short `cp` buffers are tiny compared to system RAM).
- **`/etc/hw-management-bmc-usb0.conf`** — populated by plat-specific-preps from **`hw-management-bmc-network.conf`** when packaged, or created with a default / preserved from **`/etc`** (see **BMC usb0 / systemd-networkd** below)
- **`/etc/systemd/network/00-hw-management-bmc-usb0.network`** — generated at boot (see below)
- **`/etc/hw-management-bmc-boot-complete.conf`** — from **`hw-management-bmc-boot-complete.conf`** under **`/etc/<HID>/`** when present; consumed by **`hw-management-bmc-boot-complete.sh`** (minimum entry counts under **`/var/run/hw-management/system`**, **`…/thermal`**, **`…/eeprom`** before **`hw-management-bmc-boot-complete.service`** completes)

Add more platform trees as **`/etc/HIxxx/`** on the target (built from **`bmc/usr/etc/HIxxx/`** in this tree) as needed.

#### Plat-specific-preps: HID detection and troubleshooting

- **Detection:** **`hw-management-bmc-plat-specific-preps.sh`** finds the hardware ID by walking **`/proc/device-tree`** and **`/sys/firmware/devicetree/base`** for directories named **`nvsw*`** (e.g. **`nvsw_bmc_hid189@31`** on SPC6 AST2700 BMC), then extracts **`hidNNN`** from the directory name → uses **`/etc/HINNN/`** (or **`/usr/etc/HINNN/`** on older images). The old **`find | xargs basename | grep`** pipeline was fragile (no matches, or multiple nodes); use **`systemctl status hw-management-bmc-plat-specific-preps.service`** and **`journalctl -b -u hw-management-bmc-plat-specific-preps`** to see the resolved **`sku`** line or errors.
- **Why `systemctl | grep` may omit it:** The unit is **Type=oneshot** with **`RemainAfterExit=yes`**. It often shows as **`loaded active exited`**. Query it explicitly: **`systemctl status hw-management-bmc-plat-specific-preps.service`**.
- **Missing udev rules under `/lib/udev/rules.d/`:** Usually means either HID was not detected (**`sku` empty**) or **`/etc/HINNN/`** (or legacy **`/usr/etc/HINNN/`**) was missing so the script logged **`no packaged platform dir … skip deploy`**. Install the matching **`hw-management-bmc`** package or platform directory. **Override (debug):** set **`HW_MANAGEMENT_BMC_HID_OVERRIDE=hid189`** in the unit’s **`Environment=`** or a drop-in if device-tree walk fails on your image.
- **`/var/run/hw-management/system` (and thermal/eeprom) stay empty; boot-complete counts stay at 0:** The **`5-hw-management-bmc-events.rules`** symlink must exist under **`/lib/udev/rules.d/`** after plat-specific-preps. If devices probed before rules were installed, run **`udevadm control --reload-rules && udevadm trigger`** (or reboot). Ensure the packaged **`hw-management-bmc-ready.sh`** matches this repository (SONiC BMC does not use OpenBMC **`check_rw_filesystems`** / **`check_rofs`**).
- **`hw-management-bmc-boot-complete` waits forever but eeprom/thermal already show met in the journal:** The line **`waiting system=A/B thermal=C/D eeprom=E/F`** requires **all three** **`A≥B`**, **`C≥D`**, **`E≥F`**. Example: **`eeprom=2/2`** and **`thermal=5/4`** are satisfied; if **`system=145/180`**, the gate is **`SYSFS_SYSTEM_COUNTER`** vs **`/var/run/hw-management/system/`** entry count — not the eeprom folder. After a stable boot, run **`ls -A /var/run/hw-management/system | wc -l`** and set **`SYSFS_SYSTEM_COUNTER`** in **`/etc/hw-management-bmc-boot-complete.conf`** to a minimum your platform **reliably** reaches, or fix missing **`add regio` / `add hotplug`** / GPIO links so the count increases.

### BMC usb0 / systemd-networkd (internal CPU link)

Static addressing for the BMC↔host **`usb0`** gadget interface (out-of-band link, typically link-local). **`systemd-networkd`** applies the generated **`.network`** unit; the image must ship **`systemd-networkd`** enabled if this path is used.

| Artifact | Location | Role |
|----------|----------|------|
| Template | **`usr/etc/systemd/network/00-hw-management-bmc-usb0.network`** | Shipped on the image as **`/usr/etc/systemd/network/…`**; contains **`Address=__USB0_ADDRESS__`**. Not read by networkd until rendered into **`/etc/systemd/network/`**. |
| Platform params (optional) | **`usr/etc/<HID>/hw-management-bmc-network.conf`** | Non-SONiC: **`USB0_ADDRESS=…`**. SONiC/NOS: install **`/etc/bmc-network-sonic.conf`** (see **`SONIC_USB0_INTEGRATION.md`**). Copied to **`/etc/hw-management-bmc-usb0.conf`** at boot. |
| Runtime params | **`/etc/hw-management-bmc-usb0.conf`** | Effective source for substitution; may be written by plat-specific-preps (packaged copy, default fallback, or left as an operator-maintained file). |
| Generated unit | **`/etc/systemd/network/00-hw-management-bmc-usb0.network`** | Written by **`hw-management-bmc-plat-specific-preps.sh`** before **`systemd-networkd`** starts when **`USB0_MANAGED_BY_NOS`** is not set. |
| SONiC **`dhclient`** guard | **`/usr/lib/systemd/system/sonic-usb-network-init.service.d/10-hw-management-bmc.conf`** | When the generated **`.network`** file exists, **`sonic-usb-network-init`** is skipped so it does not run **`dhclient`** on **`usb0`**. That avoids fighting **`systemd-networkd`** (our unit sets **`DHCP=no`** and a static **`Address=`**) and avoids AppArmor denials on **`dhclient`**. If **`.network`** generation is skipped (**`USB0_MANAGED_BY_NOS=1`**, invalid **`USB0_ADDRESS`**, etc.), SONiC’s service can run. |

**Boot order:** **`hw-management-bmc-plat-specific-preps.service`** has **`Before=systemd-networkd.service`**, so the **`/etc/systemd/network/`** file exists before networkd loads configuration. No race on first boot for this unit.

**Still no `usb0` address:** Confirm **`systemd-networkd`** is **enabled** and running (**`networkctl status usb0`**). This path does not use **`dhclient`**; masking **`sonic-usb-network-init`** alone is not enough if networkd is off.

**`00-` prefix:** Lexicographic ordering under **`/etc/systemd/network/`** only affects which **`.network`** file wins when several match the same interface; it does not control systemd start order. Ordering vs networkd is entirely the unit **`Before=`** dependency above.

**Defaults and overrides**

- **`USB0_MANAGED_BY_NOS=1`** (values **`1`**, **`yes`**, **`true`**, case-insensitive): hw-management-bmc does **not** write **`00-hw-management-bmc-usb0.network`**, does **not** apply a static **`ip addr`**, and **`usb_net_config`** only loads **`g_ether`** and sets the link up. On **SONiC BMC** images, SONiC installs **`/etc/bmc-network-sonic.conf`** (or **`/etc/bmc-usb-network.conf`**) so **`sonic-usb-network-init`** can configure **`usb0`**. See **`bmc/SONIC_USB0_INTEGRATION.md`**.
- If **`hw-management-bmc-network.conf`** is **packaged** under **`/etc/<HID>/`** without **`USB0_MANAGED_BY_NOS`**, it is copied to **`/etc/hw-management-bmc-usb0.conf`** and **`USB0_ADDRESS`** is read from there. If **`USB0_ADDRESS`** is missing or fails validation (conservative **`grep -E`** CIDR pattern, BusyBox-safe), **`.network`** generation is **skipped** for that boot (fix the platform file).
- If the packaged **`hw-management-bmc-network.conf`** is **absent**: use a valid **`USB0_ADDRESS`** from existing **`/etc/hw-management-bmc-usb0.conf`** if present; otherwise apply default **`169.254.100.1/16`** and write **`/etc/hw-management-bmc-usb0.conf`** with a comment so the active value is visible.

**Host CPU (hw-management package):** On SONiC hosts (**`/etc/sonic/sonic_version.yml`**), **`hw-management-ifupdown.sh`** skips **`ifup usb0`** so the host NOS owns addressing (same pattern as BMC Redfish sync).

**Changing address after install:** Edit **`/etc/hw-management-bmc-usb0.conf`** (when no packaged file overrides it each boot), or add **`hw-management-bmc-network.conf`** under the correct **`/etc/<HID>/`**. Then **`networkctl reload`** or restart **`systemd-networkd`** as usual for **`.network`** edits.

**OpenBMC sync:** **`bmc/copy-from-openbmc.sh`** can refresh the template from **`nvidia-internal-network-config`** **`00-bmc-usb0.network`**, rewriting **`Address=`** to **`Address=__USB0_ADDRESS__`**. See **Source mapping** at the end of this file.

### Early config service (`hw-management-bmc-early-config.service`)

Runs **before** kernel modules load. It reads **`/etc/<HID>/`** (fallback **`/usr/etc/<HID>/`**) and copies into hw-management runtime paths:

| Source under `/etc/<HID>/` | Runtime location |
|--------------------------------|------------------|
| hw-management-bmc-a2d-leakage-config.json | /etc/hw-management-bmc-a2d-leakage-config.json |
| hw-management-bmc-platform.conf | /etc/hw-management-bmc-platform.conf |
| hw-management-bmc-early-i2c-devices.json (or legacy path under hw-management-spc6-ast2700-a1-bmc/) | /etc/hw-management-bmc-early-i2c-devices.json |
| Any **`*.sh`** in the platform dir | /usr/bin/ (basename preserved) |

Optional long-name OpenBMC platform scripts (**`hw-management-spc6-ast2700-a1-*.sh`**) are also copied when present.

**HID** defaults to **HI189** in **`hw-management-bmc-early-config.sh`**; override with env **`HID=<id>`**. Later: detect HID from BMC EEPROM.

### Cartridge identity → switch-board CPLD (`hw-management-bmc-copy-cartridge-data.sh`)

**Scope:** **Cartridge-equipped** switch platforms only. The script reads identity bytes from the **primary cartridge FRU EEPROM** over I2C and writes **rack ID**, **topology ID**, **switch tray ID**, and **slot index** into the **switch-board CPLD** so the switch side sees consistent topology after boot.

**Triggering:** There is no dedicated **`systemd`** unit for this helper in the default package layout. Platform integration should **source** **`/usr/bin/hw-management-bmc-copy-cartridge-data.sh`** and call **`hw_mgmt_bmc_copy_cartridge_data`** from **`hw-management-bmc-ready.sh`** (or an equivalent post–I2C-init hook) **only on SKUs that ship cartridges**. If **`/etc/hw-mgmt-bmc-copy-cartridge-data.json`** is absent, the entry point returns success immediately so shared ready scripts can stay common across cartridge and non-cartridge images.

**Documentation:** Field reference, integration snippet, prerequisites (**`switch_json_parser.sh`**, **`i2ctransfer`**), and notes on **reserved JSON keys** for future topology paths — **`README-hw-management-bmc-copy-cartridge-data.md`** in this **`bmc/`** directory. Example JSON: **`bmc/examples/hw-mgmt-bmc-copy-cartridge-data.json`**.

### A2D leakage configuration (`hw-management-bmc-a2d-leakage-config.sh`)

Platform JSON **`hw-management-bmc-a2d-leakage-config.json`** is installed as **`/etc/hw-management-bmc-a2d-leakage-config.json`**. The script reads that file, probes each leak-detector’s **`Device`** alternatives (I2C bus/address), configures registers via **`i2ctransfer`**, and publishes a small runtime tree under **`/var/run/hw-management/`** (requires **`hw-management-bmc-json-parser.sh`** on the image, installed as **`/usr/bin/hw-management-bmc-json-parser.sh`**).

**Invocation:** called from **`hw-management-bmc-ready.sh`** after I2C adapters exist — not a dedicated systemd unit by itself.

**Runtime layout** (detector index **`N`** is the 1-based position of the object in the top-level JSON array; there is **no** I2C address folder under **`leakage/`**):

| Path | Meaning |
|------|---------|
| `/var/run/hw-management/leakage/N/device_type` | Selected **`DeviceType`** string |
| `/var/run/hw-management/leakage/N/device_name` | **`Name`** from JSON (human-readable detector id) |
| `/var/run/hw-management/leakage/N/<j>/` | Per-channel directory. **`j`** is the mapped **hardware A2D input** from **`Channels[].Id`**, so it can be **non‑contiguous** (e.g. **`Channels: [{Id:1},{Id:4}]`** → dirs **`1/`** and **`4/`**). Legacy: `1` … **`NumChnl`** for a scalar/absent **`ChannelId`**, or the 1‑based **`Device[]`** index in per‑channel device‑map mode — see *Channel selection modes* below |
| `/var/run/hw-management/leakage/N/<j>/input` | If **`Probe`** is true: symlink to the kernel IIO raw attribute for the **wired hardware channel** — **`in_voltage<Id-1>_raw`** (legacy **`in_voltage<ChannelId-1>_raw`**, or **`in_voltage<j-1>_raw`** when absent). **Unscaled** sample |
| `/var/run/hw-management/leakage/N/<j>/min` | Low threshold from **`LoThreshRegVal`** (bytes → unsigned, big-endian) × **`Scale`**; fallback to the channel type's **`Types[].NormalMin`**, then **`Types[].WarningMin`** (legacy: device‑level) |
| `/var/run/hw-management/leakage/N/<j>/max` | High threshold from **`HiThreshRegVal`** × **`Scale`**; fallback to the channel type's **`Types[].NormalMax`**, then **`Types[].WarningMax`** (legacy: device‑level) |
| `/var/run/hw-management/leakage/N/<j>/warn` | Channel type's **`Types[].WarningMax`** (legacy: device‑level **`WarningMax`**) |
| `/var/run/hw-management/leakage/N/<j>/crit` | Channel type's **`Types[].CriticalMax`** (legacy: device‑level **`CriticalMax`**) |
| `/var/run/hw-management/leakage/N/<j>/lwarn` | Channel type's **`Types[].WarningMin`** (optional low-side warning bound; legacy: device‑level **`WarningMin`**) |
| `/var/run/hw-management/leakage/N/<j>/lcrit` | Channel type's **`Types[].CriticalMin`** (optional low-side critical bound; legacy: device‑level **`CriticalMin`**) |
| `/var/run/hw-management/leakage/N/<j>/type` | **`Channels[].Type`** for this channel (sensor kind label, e.g. **`rop`**, **`flex`**, **`embedded`**; legacy: device‑level **`Type`**) |
| `/var/run/hw-management/leakage/N/<j>/scale` | **`Scale`** from JSON (device‑level; one ADC scale for all channels) |
| `/var/run/hw-management/leakage/N/<j>/channel_name` | **`ChnlNames`** entry in **logical** order (**`ChnlNames[k-1]`** for logical channel *k*; note **`j`** may differ from *k* when **`Channels[].Id`** maps to a non‑sequential input) |

**Per-`Device` JSON (optional):** By default (**BOM‑alternative mode**) **`Device`** is an ordered list of alternatives — the first entry whose presence probe and **`configure_device`** step succeed is used (remaining entries are skipped). Put the BOM you want to win first (e.g. **`MAX1363`** before **`ADS1015`** when both can bind at the same address). Optional **`HW_MANAGEMENT_BMC_A2D_USE_ADS_HEURISTIC=1`** restores legacy behavior: skip **`MAX1363`** when the bus looks like **ADS1015** by register read. **`Probe`** — when **`true`**, the kernel driver is bound via **`/sys/bus/i2c/devices/i2c-<bus>/new_device`** *before* **`CfgReg`** / threshold **`i2ctransfer`** writes so the driver does not overwrite programmed values afterward. Thresholds are **per channel type**: each **`Device`** carries a **`Types[]`** array (one entry per kind — **`rop`** / **`flex`** / **`embedded`** — with **`WarningMax`**, **`CriticalMax`**, **`WarningMin`**, **`CriticalMin`**, and for ADS1015/ADS7924 **`NormalMin`** / **`NormalMax`**) and a **`Channels[]`** array (one **`{Id, Type}`** per logical channel). A channel's runtime files come from the **`Types[]`** entry whose **`Type`** matches that channel's **`Channels[].Type`**, so two channels of different types on one device get different bounds. **`Scale`**, **`LoThreshRegVal`**, **`HiThreshRegVal`** stay at the device level (register/scale are chip‑wide). Threshold values from registers are scaled by **`Scale`**; user limits **`Warning*`** / **`Critical*`** are stored as given in configuration units. (Legacy device‑level **`Type`** + **`Warning*`** / **`Critical*`** / **`Normal*`** + **`ChannelId`** are still honored when no **`Types[]`** / **`Channels[]`** are present.) Driver names: **`MAX1363`** → `max1363`, **`ADS1015`** → `ads1015` (adjust for your kernel). **`input`** symlinks are created only after configuration; if sysfs names differ on your board, extend **`find_iio_channel_raw`** in the script.

Example JSON with field notes: **`bmc/examples/hw-management-bmc-a2d-leakage-config-example.json`** (includes **`field_reference`** and **`example_leak_detectors`**; deploy the bare array to **`/etc/hw-management-bmc-a2d-leakage-config.json`** — see **`deployment_note`** in that file).

**Channel selection modes:** the script auto-detects how to treat **`Device[]`**:

- **BOM‑alternative (default):** entries are mutually‑exclusive populations (e.g. **`MAX1363`** *or* **`ADS1015`**, often at the same address). The first present/working entry wins and drives all **`NumChnl`** channels. Use a **`Channels[]`** array here to map each logical channel to its wired hardware input and type (see below).
- **Per‑channel device‑map:** triggered when the number of **`Device[]`** entries equals **`NumChnl`**, every **`Bus`**/**`Address`** pair is distinct, *and* no entry uses a **`Channels[]`** (or array **`ChannelId`**). Then each entry is a separate sensor for one logical channel — entry *k* → channel **`k`** — and each is configured and linked independently.

**Channel mapping (`Channels[]`):** the preferred schema is a **`Channels[]`** array of **`{Id, Type}`** objects, one per logical channel:

- **`Id`** (1‑based) is the **hardware A2D input** the channel is wired to (AINx = `Id-1`), allowing non‑sequential inputs (holes).
- **`Type`** selects the threshold set from the device **`Types[]`** array (**`rop`** / **`flex`** / **`embedded`**).

A multi‑entry **`Channels[]`** means a single present chip serves all **`NumChnl`** channels — it **forces BOM‑alternative mode**, and each runtime **channel directory is named by its mapped `Id`** (e.g. **`Channels: [{Id:1},{Id:4}]`** → dirs **`1/`** and **`4/`**). **`Channels[].Id`** controls, per channel:

- the **`input`** symlink target — **`in_voltage<Id-1>_raw`** (e.g. input **`4`** → **`in_voltage3_raw`**);
- the **ADS1015** MUX programmed for the mapped channel(s) — config high byte **`0xc2/0xd2/0xe2/0xf2`** for inputs 1–4 (the first **`CfgRegVal`** byte is a placeholder; the script programs each mapped input);
- the **MAX1363** scan/monitor bytes in **`CfgRegVal`** — scan‑to‑CS **`0x01/0x03/0x05/0x07`** and monitor tag **`0x11/0x13/0x15/0x1f`** for inputs 1–4, patched from the mapped inputs (first mapped input for the monitor tag).

**Legacy `ChannelId`:** still supported when **`Channels[]`** is absent — a **scalar** (e.g. **`"ChannelId": 4`**, per‑channel device‑map mode) or an **array** (e.g. **`"ChannelId": [1, 4]`**, forces BOM‑alternative mode). When both are absent **`Id`** defaults to the logical channel index, and the channel type comes from the device‑level **`Type`**.

Note: in **per‑channel device‑map** mode a missing **`Device[0]`** leaves a hole at channel **`1`** (the next present device lands on its own **`Device[]`** index). When one chip provides several channels, prefer a **`Channels[]`** array on a single BOM‑alternative entry so the channel directories carry the wired input numbers.

**Validation tool:** **`bmc/tests/hw-management-bmc-leakage-validate.sh`** (copy to the BMC and run) is a minimal HW‑vs‑SW test: for every configured **`Bus`**/**`Address`** it prints the **I2C presence probe** result next to what the SW runtime (**`/var/run/hw-management/leakage/`**) actually represents, with a **PASS/FAIL** verdict (e.g. HW present but no SW channel, or stale SW link with HW gone), then the live reading / volts / threshold status per configured channel and a summary line. Exit code is non‑zero if any row fails — handy for spotting unpopulated devices / channel holes.

### Per-leakage hotplug handler (`hw-management-bmc-leakage-handler.sh`)

Installed to **`/usr/bin/hw-management-bmc-leakage-handler.sh`**. HID-agnostic: the number of leak detectors (A2Ds) and per-detector channels is defined only by the runtime tree under **`/var/run/hw-management/leakage/`** (from **`hw-management-bmc-a2d-leakage-config.sh`**) and by platform udev rules — not by this script.

**Invocation:** **`hw-management-bmc-events.sh`** (deployed from **`/etc/<HID>/` → `/usr/bin/`** via plat-specific-preps) runs the handler in the background when udev delivers a **`hotplug-event`** whose name matches **`LEAKAGE<n>`** (digits only, e.g. **`LEAKAGE1`**, **`LEAKAGE2`**, …). **`LEAKAGE_AGGR`** and other non-numeric names are handled elsewhere.

**Arguments:**

| Arg | Meaning |
|-----|---------|
| `1` | Leak-detector index **`n`** — same **`n`** as **`/var/run/hw-management/leakage/n/`** |
| `2` | Monotonic time in milliseconds (caller uses boot-based ms from **`/proc/uptime`**) for debounce metadata |

**Behavior:** For each numeric channel subdirectory **`j`** under **`leakage/n/`**, read **`input`**, **`min`**, and **`max`**. If the raw sample is below **`min`** or above **`max`**, write **`last_sample`** (12-bit aligned code from **`input`**) and **`last_event`** (the passed-in timestamp) into that channel directory. Channels without **`input`** / thresholds are skipped.

Platform differences are limited to which **`LEAKAGE<n>`** lines appear in **`5-hw-management-bmc-events.rules`** (or equivalent) and how many detectors/channels the JSON configures; keep the generic **`LEAKAGE<n>`** branch in each HID’s **`hw-management-bmc-events.sh`** in sync when adding platforms.

### ABR watchdog heartbeat (`hw-management-bmc-wd-heartbeat.sh`)

Stop-gap for the **AST2700 ABR (Alternate Boot Recovery) watchdog** on the SONiC BMC. The ABR watchdog is intended for systems that boot from **redundant SPI flashes**: on expiry the **BootMCU** performs Alternate Boot Recovery and switches the boot source to the backup SPI image. On the SONiC BMC the BMC boots from **eMMC** while the SPI flash holds the **OpenBMC** image, so an ABR expiry would switch to the undesired OpenBMC image. The ABR watchdog is armed **only once the OTP fuse is programmed** — not an issue during development, but relevant on production (fused) systems.

Until SONiC selects a final approach (disable in U-Boot, disable from Linux by writing the WDTA control register, or handle it in Bali/Caliptra firmware), this service **services the ABR watchdog over MCTP** so it never expires. On start it: (1) starts the MCTP daemon (**`systemctl start mctpd`**), (2) brings the IRoT link up (**`mctp link set mctpirot0 up`**), (3) discovers the Bali (Caliptra) endpoint EID from the MCTP **bus owner** (**`busctl … SetupEndpoint ay 0`**, EID taken from the reply; falls back to a configured EID, default **8**), then (4) loops sending the service-watchdog request to that EID via **`mctp-client`**.

**Unit:** **`hw-management-bmc-wd-heartbeat.service`** (`Type=simple`, `Restart=on-failure`). It is ordered **`After=hw-management-bmc-boot-complete.service`** (and **`Wants=`** it), so the heartbeat starts only once the BMC has successfully booted.

**Config:** **`/etc/hw-management-bmc-wd-heartbeat.conf`** (deployed from **`/etc/<HID>/hw-management-bmc-wd-heartbeat.conf`** by plat-specific-preps; override the path with **`HW_MANAGEMENT_BMC_WD_HEARTBEAT_CONF`**):

| Variable | Default | Meaning |
|----------|---------|---------|
| **`WD_HEARTBEAT_ENABLE`** | **`1`** | Master enable. **`0`** = script exits cleanly (no heartbeat, no restart). |
| **`WD_HEARTBEAT_INTERFACE`** | **`mctpirot0`** | MCTP-over-IRoT link brought up and used for **`SetupEndpoint`**. |
| **`WD_HEARTBEAT_MCTPD_SERVICE`** | **`mctpd`** | systemd service started (best-effort) before the link is brought up. Empty = skip. |
| **`WD_HEARTBEAT_SETUP_ENDPOINT`** | **`1`** | **`1`** = discover the EID via the MCTP bus owner **`SetupEndpoint`**; **`0`** = skip and use **`WD_HEARTBEAT_EID`**. |
| **`WD_HEARTBEAT_EID`** | **`8`** | Fallback EID of the Bali (Caliptra) target, used when discovery is disabled or returns no usable EID. |
| **`WD_HEARTBEAT_MSG_TYPE`** | **`control`** | MCTP message type keyword passed to **`mctp-client`**. |
| **`WD_HEARTBEAT_DATA`** | **`80 03`** | Request payload bytes (hex, space separated). |
| **`WD_HEARTBEAT_INTERVAL`** | **`30`** | Seconds to sleep after each heartbeat attempt. Not the full period alone — see timing bound below. |
| **`WD_HEARTBEAT_CMD_TIMEOUT`** | **`10`** | Per-call **`timeout(1)`** bound (s) for each **`mctp-client`** / **`busctl`** call; auto-clamped below **`WD_HEARTBEAT_INTERVAL`**. Counts toward the worst-case heartbeat period together with **`WD_HEARTBEAT_INTERVAL`**. Ignored if **`timeout(1)`** is absent (warned). |
| **`WD_HEARTBEAT_MCTP_CLIENT`** | *(PATH lookup)* | Optional explicit path to the **`mctp-client`** binary. |

**Endpoint discovery:** **`busctl call au.com.codeconstruct.MCTP1 /au/com/codeconstruct/mctp1/interfaces/<IFACE> au.com.codeconstruct.MCTP.BusOwner1 SetupEndpoint ay 0`**; the EID is the second field of the reply (e.g. reply `yisb 8 …` → EID `8`). If **`busctl`** is unavailable, discovery fails, or the parsed EID is non-numeric, the service falls back to **`WD_HEARTBEAT_EID`**.

**Effective command each interval:** **`mctp-client eid <EID> type <WD_HEARTBEAT_MSG_TYPE> data <WD_HEARTBEAT_DATA>`** (e.g. `mctp-client eid 8 type control data 80 03`).

**Timing bound:** each loop iteration runs one bounded **`mctp-client`** call (up to **`WD_HEARTBEAT_CMD_TIMEOUT`** seconds) then sleeps **`WD_HEARTBEAT_INTERVAL`** seconds. The worst-case gap between consecutive heartbeats is **`WD_HEARTBEAT_CMD_TIMEOUT + WD_HEARTBEAT_INTERVAL`** (with defaults **40 s**; after clamping, at most **`2 × WD_HEARTBEAT_INTERVAL − 1`**). That sum must be **shorter than the ABR watchdog timeout** on fused production systems — configuring **`WD_HEARTBEAT_INTERVAL`** alone against the watchdog period is not sufficient.

**No-op / safety behavior:** the script **exits 0** (so systemd does not restart-loop) when disabled via config or when **`mctp-client`** is not present on the image — safe to list in the package on images without MCTP tooling. The **`mctpd`** start and **`mctp link set … up`** steps are best-effort (logged, non-fatal, since they may already be done). It **exits non-zero** only when the resolved EID is invalid. Success/failure of the request is logged only on state change to avoid flooding the journal every interval. Requires **bash**, **`mctp-client`**, and (for discovery) **`busctl`** / **`mctp`**.

**Timeout guard:** every external call (heartbeat **`mctp-client`** and discovery **`busctl`**) is wrapped in **`timeout WD_HEARTBEAT_CMD_TIMEOUT`** so a hung or unresponsive MCTP transport cannot block the loop indefinitely — an unbounded stall would stop heartbeats, let the ABR watchdog expire, and switch the boot source to OpenBMC (the exact failure this service prevents). A timed-out call is treated as a normal failure: the loop logs it and retries on the next interval. If **`timeout(1)`** is not on the image the script logs a warning and runs the calls unguarded.

### Power control (`hw-management-bmc-powerctrl.sh`)

CLI tool for host and board power transitions on SONiC BMC. It drives **mlxreg-io** sysfs attributes under the platform **hwmon** instance (resolved at runtime under **`…/i2c-14/14-0031/mlxreg-io/hwmon/hwmon*`**). Operational messages go to the system journal via **`logger -t hw-management-bmc-powerctrl`**. There is no dedicated systemd unit; call **`/usr/bin/hw-management-bmc-powerctrl.sh`** from automation, **Redfish** handlers, or operators. OpenBMC-style host-state **D-Bus** updates are not used (stub hooks **`set_host_powerstate_*`** / **`set_requested_host_transition`** are reserved for future integration).

**Invocation**

```text
/usr/bin/hw-management-bmc-powerctrl.sh <power_on|power_off|reset|reset_board|grace_off|grace_reset>
```

| Command | Effect |
|---------|--------|
| **`power_on`** | Clears **`pwr_down`**, optional **`pwr_button_halt`**, clears **`bmc_to_cpu_ctrl`**; intended host on path. |
| **`power_off`** | **`wait_for_cpu_shutdown`** with **`REBOOT_TO`** (default **5**; **`HW_MGMT_BMC_REBOOT_TO=0`** skips), then sets **`pwr_down`**, clears **`uart_sel`**, sets **`bmc_to_cpu_ctrl`**. |
| **`reset`** | Same **`REBOOT_TO`** wait, then sets **`pwr_cycle`**. |
| **`reset_board`** | Runs **`wait_for_cpu_shutdown`** (see below), then sets **`aux_pwr_cycle`** (board-level cycle after host shutdown handshake). If **`/var/reset_bypass`** exists, logs “Power Cycle Bypass Board” semantics; otherwise “Power Cycle Board”. |
| **`grace_off`** | If **`/var/grace_reset_bypass`** exists, removes it and skips graceful off (calls **`set_requested_host_transition`** stub). Otherwise **`wait_for_cpu_shutdown`**, then **`pwr_down`**, **`uart_sel`** clear, host off. |
| **`grace_reset`** | **`wait_for_cpu_shutdown`**, then **`pwr_cycle`**. |

**Shared behavior**

- **`wait_for_cpu_shutdown`**: pulses **`graceful_power_off`** (clear, 1 s, assert) so the host 1 Hz **`cpu_shutdown_req`** poll sees a new 0->1 edge, clears **`cpu_power_off_ready`**, then polls ready once per second. After ready or timeout, clears request and ready again. Graceful commands use **`RETRIES`** (20); forced **`power_off`/`reset`** use **`REBOOT_TO`** (default 5). Proceeds when the attribute reads **`1`** or the retry limit is hit.
- **Host handshake**: the host package runs **`hw-management-bmc-nvme-ready.sh`** on **`cpu_shutdown_req`** (peripheral-updater / chassis-events). Peripheral-updater polls that node when **`hw_management_platform_config.py`** lists it (including HI180, HI181, HI182, HI187/HI188, HI193/HI183). It flushes NVMe namespaces and then asserts **`cpu_power_off_ready`**. Duplicate helpers wait at most **1 s** for **`flock`**. The host grace signal is **`cpu_shutdown_req`** (the host has no `graceful_power_off` node). The helper must observe **`1`** before flush; any later **`0`** is sticky fail-closed (BMC 1 s re-arm). **`sync`** / **`blockdev --flushbufs`** run in **1 s** slices under a flush window (default **3** seconds, **`HW_MGMT_BMC_NVME_FLUSH_TIMEOUT_SECS`**) and **`HW_MGMT_BMC_NVME_ACK_CAP_SECS`** (default **3**) from process start so 1 Hz detect (up to 1s) plus the cap stay under BMC **`REBOOT_TO`** (5s). After writing ready, the helper re-validates and retracts to **`0`** if re-arm raced the write. Flush or timeout failure does **not** assert ready; this BMC wait then expires and power proceeds. Generation is bumped only by the lock owner. Chassis-events does not start the helper when **`cpu_shutdown_req`** is already 1. Peripheral-updater runs the helper on `graceful_pwr_off` val=1 before it calls chassis-events. chassis-events skips the helper while **`cpu_shutdown_req`** is 1, so there is no second start. udev `POWER_BUTTON` starts the helper with `systemd-run --no-block --collect`.
- **Sysfs paths** are always under the resolved **`hwmon`** directory; attribute names include **`pwr_down`**, **`pwr_button_halt`**, **`bmc_to_cpu_ctrl`**, **`uart_sel`**, **`pwr_cycle`**, **`aux_pwr_cycle`**, **`graceful_power_off`**, **`cpu_power_off_ready`**.

## Source mapping (OpenBMC → bmc/)

| OpenBMC path | bmc/ destination |
|--------------|------------------|
| meta-nvidia/meta-switch/recipes-nvidia/**health-monitor**/files/*.service | usr/lib/systemd/system/ |
| meta-nvidia/meta-switch/recipes-nvidia/**bmc-post-boot-cfg**/files/*.service | usr/lib/systemd/system/ |
| meta-nvidia/meta-switch/meta-ast2700/recipes-nvidia/**nvidia-internal-network-config**/files/00-bmc-usb0.network | usr/etc/systemd/network/**00-hw-management-bmc-usb0.network** (via **`copy-from-openbmc.sh`**: **`Address=`** replaced by **`Address=__USB0_ADDRESS__`**) |
| meta-nvidia/meta-switch/meta-ast2700/meta-**spc6-ast2700-a1**/.../71-hw-management-events.rules | **`bmc/usr/etc/HI189/5-hw-management-bmc-events.rules`** in tree; package **`/etc/HI189/5-…`** (→ `/lib/udev/rules.d/` via plat-specific-preps at boot) |
| meta-nvidia/meta-switch/meta-ast2700/meta-**spc6-ast2700-a1**/.../a2d_leakage_config.json (as **hw-management-bmc-a2d-leakage-config.json**), platform_config (as **hw-management-bmc-platform.conf**), spc6-bmc.conf (as **hw-management-bmc.conf**), spc6-ast2700-a1-bmc/ | **`bmc/usr/etc/HI189/`** in tree → **`/etc/HI189/`** on target |
| meta-nvidia/.../bmc-post-boot-cfg/files/**switch_json_parser.sh** | usr/usr/bin/**hw-management-bmc-json-parser.sh** |
| meta-nvidia/.../bmc-post-boot-cfg/files/**hw-management-helpers-common.sh** | usr/usr/bin/**hw-management-bmc-helpers-common.sh** |
| meta-nvidia/.../bmc-post-boot-cfg/files/**a2d_leakage_read.sh** | usr/usr/bin/**hw-management-bmc-a2d-leakage-read.sh** |
| meta-nvidia/.../bmc-post-boot-cfg/files/**max1363_force_alarm.sh** | usr/usr/bin/**hw-management-bmc-max1363-force-alarm.sh** |
| meta-nvidia/.../bmc-post-boot-cfg/files/**max1363_read_status.sh** | usr/usr/bin/**hw-management-bmc-max1363-read-status.sh** |
| meta-nvidia/.../meta-ast2700/.../bmc-post-boot-cfg/files/**bios-recovery-flash.sh** (GPIO + **flashrom**) | usr/usr/bin/**hw-management-bmc-bios-recovery-flash.sh** |
| meta-nvidia/.../bmc-post-boot-cfg/files/*.sh, spc6-ast2700-a1/.../*.sh, hw-management*.sh, etc. | usr/usr/bin/ |
| meta-nvidia/meta-switch/recipes-phosphor/**dump**/files/**cpld_dump.sh** + **dump_utils.sh** (partial; see **FILE_MAPPING.md**) | usr/usr/bin/**hw-management-bmc-cpld-dump.sh** |
| *(SONiC BMC; see **FILE_MAPPING.md** — host analog **`hw-management-generate-dump.sh`**)* | usr/usr/bin/**hw-management-bmc-generate-dump.sh** |

See **FILE_MAPPING.md** in this directory for the full list and copy/update steps.

## Related deliverables (for Microsoft SONiC BMC)

- Platform-specific kernel patches (when present under **`recipes-kernel/`**)
- DTS (device tree)
- Low-level Debian package (this tree)
- Leakage detection service
- Power control
- Networking: USB host–BMC interface
- MCTP (optional): MCTP over I3C to Spectrum-6 ASICs and MCTP over IRoT for BMC are only in scope when the customer requires PLDM-over-MCTP support; packaging, udev, and services may be omitted otherwise.
