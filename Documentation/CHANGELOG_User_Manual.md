# User Manual Changelog

**Document:** Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md  
**Last Updated:** December 29, 2026

---

## Change History

Section links in Rev. 3.2.6 and later point to the manual heading. Entries from Rev. 3.2.5 and earlier keep the section numbers that the manual used when they were written. The manual no longer numbers its headings.

### Rev. 3.2.18 - December 29, 2026

#### Added: CPU power cycle, new platforms, BMC reset cause and part number, PSU firmware models

**Affected platforms:** N7200_LD (HI194), SN6200_LD (HI195), SN6600 (HI186), N6100_LD (HI180), the N51XX_LD family, HI159 and HI179 (`cpu_pwr_cycle`), and HI189 (BMC nodes).

**User manual updates:**

| Area | Change |
|------|--------|
| [CPU Power Cycle](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#cpu-power-cycle) | New `system/cpu_pwr_cycle` entry |
| [Watchdog (mlx-wdt)](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#watchdog-mlx-wdt) | The main watchdog uses the CPU power cycle action on the N51XX_LD family, HI159, N6100_LD (HI180) and N7200_LD (HI194). XDR systems keep the reset action |
| [CPU Power off Ready](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#cpu-power-off-ready), [Shutdown Unlock](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#shutdown-unlock) | The host driver sets `cpu_power_off_ready` itself on a power off on the SPC6 and NVL6 systems, N7200_LD (HI194) and SN6200_LD (HI195). `shutdown_unlock` does not exist on the nvsw-host-spc6 systems or on N7200_LD |
| [Graceful Power Off Event](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#graceful-power-off-event), [CPU Shut Down Request](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#cpu-shut-down-request), [Get ASIC Health](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#get-asic-health) | N7200_LD (HI194) added to all three; SN6200_LD (HI195) added to CPU Shut Down Request. HI194 is initialized on hardware, so it is removed from the SimX-only list in the introduction, and HI201 (N8100_LD) is added to that list |
| [Number of Cable Cartridges](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#number-of-cable-cartridges), [Leakage Sensor](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#leakage-sensor), PDB hot-swap scale | SN6200_LD (HI195) added. Cable cartridge parsed data file is `cable_cartridge<index>_data` on SN6200_LD. N51XX_LD leakage sensors added |
| [ASIC PG Failure](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#asic-pg-failure) | Corrects Rev. 3.2.17: SN6200_LD (HI195) is an SPC6 system and creates `system/asic_pg_fail`. The attribute does not exist on SN6600, SN6600_LD, SN6800_LD and SN6810_LD |
| [Primary BMC reset cause](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#primary-bmc-reset-cause) | New `bmc/reset_watchdog`. Row descriptions follow the v3 exporter |
| [BMC reset domain detail](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#bmc-reset-domain-detail), [Raw SCU reset event logs](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#raw-scu-reset-event-logs) | Added `reset_abr`, `reset_kernel_reboot`, `reset_kernel_panic`, `reset_kernel_emergency`, `reset_wdt_expired`, `raw_scu0_reset_event_log1` and `raw_wdt_last_restart` |
| [System part number (BMC)](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#system-part-number-bmc) | New `config/pn` entry |
| [Host Feature Get and Set Command](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#host-feature-get-and-set-command) | New entry for `hw_management_feature.py` |
| SB-TSI | The BMC binds `sbtsi` only while the host is powered on (introduction table, host CPU temperature entries, Drivers) |
| [Get Secondary FW version of PSU](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#get-secondary-fw-version-of-psu), [Get Primary FW version of PSU](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#get-primary-fw-version-of-psu) | Murata 1500/2000/2500, Delta 550/2000/2700/3000 and Acbel 460/1100/2000 report a version |
| [TC v2.5](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#tc-v25) | SN6600 (HI186) added to the platform table |
| Management PHY Reset, Management PHY Recovery Helper | Release version filled in (V.7.0070.2930) |
| [mp2975](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#mp2975) | Fault limit behavior |

**Validation source:** `mlx-platform` and `nvsw-host-nvl6` register tables (`cpu_pwr_cycle`), `nvsw_core` power off handler, `nvsw_host_spc6_regs_io_data`, `n7xxxld_specific()` and `sn62xxld_specific()` in `usr/usr/bin/hw-management.sh`, `PLATFORM_CONFIG` in `usr/usr/bin/hw_management_platform_config.py`, `usr/usr/bin/hw-management-chassis-events.sh`, `usr/usr/bin/hw-management-thermal-events.sh`, `usr/usr/bin/hw_management_feature.py`, `usr/etc/hw-management-thermal/tc_config_sn6600.json`, `bmc/usr/usr/bin/hw-management-bmc-get-reset-cause.sh`, `bmc/usr/usr/bin/hw-management-bmc-ready-common.sh`, `bmc/usr/usr/bin/hw-management-bmc-host-i2c-devices.sh`, and the `mp2975` hwmon patch.

---

### Rev. 3.2.17 - December 21, 2026

#### Removed: `system/asic_pg_fail` on SN6600

**Affected platforms:** SN6600 (HI186). The nvsw-host-spc6 driver no longer creates `system/asic_pg_fail` on SN6600. The other systems this driver supports, SN6600_LD (HI193), SN6800_LD (HI187/HI188) and SN6810_LD (HI183), never had it, so the attribute does not exist on any SPC6 system.

**User manual updates:**

| Area | Change |
|------|--------|
| [ASIC PG Failure](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#asic-pg-failure) | **`system/asic_pg_fail`**: the exception now covers all SPC6 systems, SN6600 added |

**Validation source:** `nvsw_host_spc6_regs_io_data` and `nvsw_host_spc6_hid186_regs_io_data` in the nvsw-host-spc6 driver.

---

### Rev. 3.2.16 - November 18, 2026

#### Removed: N6300_LD (HI185) support

**Affected platforms:** N6300_LD (HI185). It was an experimental NVL6 system that never went to production, and hw-mgmt no longer supports it. Entries for this SKU in earlier revisions below are kept as history.

**User manual updates:**

| Area | Change |
|------|--------|
| [Graceful Power Off Event](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#graceful-power-off-event), [CPU Shut Down Request](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#cpu-shut-down-request), [Management PHY Reset](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#management-phy-reset) | HI185 removed from the platform lists |
| N61XX_LD notes | `hotplug_pdbs`, `cartridge_counter`, cable cartridge EEPROM, cable cartridge FRU validity, cartridge status and leakage notes now cover N6100_LD only |

**Validation source:** `nvsw_host_dmi_table` in the nvsw-host-nvl6 driver, `n61xxld_specific()` in `usr/usr/bin/hw-management.sh`, `PLATFORM_CONFIG` in `usr/usr/bin/hw_management_platform_config.py`, `usr/etc/hw-management-sensors/n61xxld_sensors_labels.json`.

---

### Rev. 3.2.15 - November 9, 2026

#### Changed: graceful power off is the only event raised from `cpu_shutdown_req`

**Affected platforms:** SN6600_LD (HI193), SN6600 (HI186), SN6810_LD (HI183) and SN6800_LD (HI187, HI188) gain `events/graceful_pwr_off`, which N5100_LD, N5110_LD, N5112_LD (HI162, HI166, HI167, HI169, HI170, HI176, HI177), N6100_LD (HI180) and N6300_LD (HI185) already had. Those same platforms no longer create `events/power_button`. HI152 and HI159, whose front panel button is an mlxreg-hotplug interrupt, keep `events/power_button` unchanged.

**User manual updates:**

| Area | Change |
|------|--------|
| [Graceful Power Off Event](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#graceful-power-off-event) | Describes the full flow: the BMC sets `system/cpu_shutdown_req`, either from its front panel power button interrupt handler or on a `GracefulPwrOff` Redfish command, hw-mgmt polls the node and raises this event, and the NOS answers through `system/cpu_power_off_ready`. New Platforms row |
| [Power Button Event (events)](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#power-button-event-events) | New Platforms row: the node exists only where the front panel button raises an interrupt towards the host (HI152, HI159). Where that interrupt is handled by the BMC, which then sets `cpu_shutdown_req`, a press is reported as `graceful_pwr_off` and this node is not created |
| [CPU Shut Down Request](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#cpu-shut-down-request) | Direction corrected: the BMC raises the request towards the CPU, it is not a CPU initiated request. Access is read only on the host (`.mode = 0444` in every host driver), read/write on the BMC side, so the `echo 1 >` example is replaced by a `cat`. Handler renamed from `run_power_button_event` to `run_graceful_pwr_off_event`, and the platform list is complete instead of ending in "and others" |

**Validation source:** `cpu_shutdown_req` and `graceful_pwr_off` in `nvsw_host_spc6_regs_io_data`, `nvsw_host_spc5_regs_io_data`, `nvsw_host_nvl6_regs_io_data` and the SN6600 driver, `mlxplat_mlxcpld_l1_switch_pwr_events_items_data` in the mlx-platform driver, `PLATFORM_CONFIG` in `usr/usr/bin/hw_management_platform_config.py`, `run_graceful_pwr_off_event` in `usr/usr/bin/hw_management_peripheral_updater.py`, `cpld_power_events` in `usr/usr/bin/hw-management-helpers.sh`.

---

### Rev. 3.2.14 - October 21, 2026

#### Added: Management PHY reset nodes and recovery helper (#5190348, #5248970)

**Affected platforms:** N51XX_LD platform family, N6100_LD (HI180), N6300_LD (HI185), SN6600 (HI186), SN6600_LD (HI193), SN6800_LD (HI187) and SN6810_LD (HI183): both nodes. SN5640 (HI171) and SN5610 (HI172): `sgmii_phy2_reset` only.

**User manual updates:**

| Area | Change |
|------|--------|
| [Management PHY Reset](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#management-phy-reset) | New section: `sgmii_phy2_reset` (eth0) and `sgmii_phy_reset` (eth1) reset the PHY of one CPU management port |
| [Management PHY Recovery Helper](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#management-phy-recovery-helper) | New section: `hw-management-phy-recover.sh [-d] [-t <seconds>] <eth0|eth1>`, exit codes 0 to 4, `-d` snapshot lines in `/var/log/hw-mgmt.trace.log`, collected by `hw-management-generate-dump.sh` |

**Validation source:** `mlxplat_mlxcpld_l1_scale_out_regs_io_data` and `mlxplat_mlxcpld_ng800_hi171_regs_io_data` in the mlx-platform driver, `nvsw_host_nvl6_regs_io_data` in the nvsw-host-nvl6 driver, `nvsw_host_spc6_regs_io_data` and `nvsw_host_spc6_hid186_regs_io_data` in the nvsw-host-spc6 driver, `usr/usr/bin/hw-management-phy-recover.sh`.

---

### Rev. 3.2.13 - October 13, 2026

#### Fixed: section references, missing driver sections, example

**User manual updates:**

| Area | Change |
|------|--------|
| Section references | Every `§3.x` reference in the manual is a link to the named heading. The `#tc-v2.5` anchor is now `#tc-v25` |
| [Drivers](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#drivers) | Added `lm25066`, `tps53679`, `xdpe12284` (with `xdpe15284`, `xdpe1a2g7`), `xdpe1a2g7b`, `mp2845`, `mp2869`, `mp29502`, the temperature sensors (`lm75`, `tmp102`, `tmp421`, `tmp401`, `lm90`, `emc1403`, `stts751`, `spd5118`, `coretemp`), `max1363`, `ti-ads1015`, `at24`, `gpio-pca953x`, `i2c-mux-pca954x`, `i2c-mux-reg`, `i2c-i801`, `i2c_designware_platform`, `i2c-asf`, `mlxbf-ptm`, `icp201xx`, and the BMC helper modules |
| `config/hotplug_pwrs` | Added the missing example |
| Rendering | Raw markdown tables and `####` headings inside table cells now render as text. This covers Get Reset Cause (platform-family notes moved out of the table, which was too tall for one page and ran off it), Read Fan Direction, and Get LED Control Owner |
| Layout | Section headings keep with their first entry (no heading alone at the bottom of a page). Example and Values cells are ragged-right, which removes the wide word gaps. Figures have one caption. The Host and BMC table has a wider label column. The two `Power Button Event` headings are told apart (`events`, `system`). Alarm headings have no trailing period |
| Figures | Figure 1 is a single redrawn "System architecture and sysfs layout" diagram. It names the NOS generically (no OPT-OS or DVS-OS) and lists the kernel drivers hw-management uses. The old Mellanox-era Figure 1 and Figure 2 images are removed, and the thermal flow chart is now Figure 2 |
| Typos | `attribue` in the module counter description, and a duplicated `MODULE_DESCRIPTION` sentence in the `isl68137` section |

---

### Rev. 3.2.12 - October 5, 2026

#### Added: mlxsw sysfs ready, driver chapter, read-only attribute cleanup

**User manual updates:**

| Area | Change |
|------|--------|
| What changed | The manual keeps only this revision. Older revision rows moved to the table at the end of this file |
| mlxsw sysfs ready | `$bsp_path/sysfs_mlxsw_rdy`, uptime in milliseconds, hwmon name `mlxsw`. Helper comment: SPC1. Commit `8775d0d3`, bug 5207348, release notes V.7.0070.1932 |
| Attribute sections | Arguments table removed where Access is read only. Value meaning moved to a Values line. Empty examples filled with `cat` of the node |
| Host and BMC | Role line is "Switch CPU / NOS" and "Dedicated BMC SoC" |
| How to use | Five-step reading order |
| Drivers | Kernel module sections for the platform, mlxsw, I2C, LED, PMBus, and hwmon drivers. Watchdog type 3 maximum is 65535 seconds. Wording is from the driver sources |
| TC v2.5 | Selected when `tc_version` is `2.5` or `2.5.*`. Platforms: SN5600 (HI144), SN2201 SKU HI168, MSN4700 DGX (HI184), Q3401 (HI179), SN5610 (HI172), SN5640 (HI171) and the other SKUs on that board |

**Sources:** `usr/usr/bin/hw-management.sh`, `usr/usr/bin/hw-management-start-post.sh`,
`usr/etc/hw-management-thermal/tc_config_*.json`, `usr/usr/bin/hw-management-thermal-events.sh`,
`usr/usr/bin/hw-management-helpers.sh`, and the kernel drivers named in each section.
`mp2855` is added by the hw-mgmt Linux 6.12 patch `mp2855.c`.

---

### Rev. 3.2.11 - September 7, 2026

#### Clarified: `reset_reload_bios` cannot be triggered on SN5610 / SN5640 (#5235440)

**Affected platforms:** SN5610 (HI172) and SN5640 (HI171).

**User manual updates:**

| Area | Change |
|------|--------|
| [Get Reset Cause](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#get-reset-cause) | **SN5610 / SN5640**: `reset_reload_bios` is a read-only status attribute and cannot be triggered; the CPLD does not implement the trigger that would set it |

**Validation source:** `mlxplat_mlxcpld_default_ng_regs_io_data` in the mlx-platform driver (`.mode = 0444`).

#### Clarified: `reset_system` is not triggerable on SN6810_LD / SN6800_LD (#5235448)

**Affected platforms:** SN6810_LD (HI183) and SN6800_LD (HI187).

**User manual updates:**

| Area | Change |
|------|--------|
| [Get Reset Cause](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#get-reset-cause) | **SN6810_LD / SN6800_LD**: `reset_system` is not supported as a triggerable reset cause |

---

### Rev. 3.2.10 - September 1, 2026

#### Clarified: N51XX_LD unsupported reset causes (#5231641)

**Affected platforms:** N51XX_LD platform family, including N5500_LD (GB300).

**User manual updates:**

| Area | Change |
|------|--------|
| [Get Reset Cause](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#get-reset-cause) | **N51XX_LD platform family**: added `reset_comex_wd` and `reset_from_comex` to the unsupported reset causes |

---

### Rev. 3.2.9 - August 26, 2026

#### Added: Cable cartridge FRU validity

**Affected platforms:** N51XX_LD and N61XX_LD (VMOD0021, VMOD0023). Other platforms with cable cartridge EEPROMs parse them through a different path and are unaffected.

**User manual updates:**

| Area | Change |
|------|--------|
| [Cable Cartridge FRU Validity](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#cable-cartridge-fru-validity) | **`config/cable_cartridge<n>_valid`**: `1` FRU valid, `0` FRU invalid, absent when the check did not run or the cartridge was removed |

**Validation source:** `usr/usr/bin/hw-management-chassis-events.sh`
(`validate_cartridge_fru()`).

---

### Rev. 3.2.8 - August 25, 2026

#### Added: LED software/hardware control owner

**Affected platforms:** All host platforms (default `led_hw_sw`).

**User manual updates:**

| Area | Change |
|------|--------|
| [Read LED Control Type Map](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#read-led-control-type-map) | **`config/led_control_type`**: optional space-separated `name type` pairs from platform `*_specific()`; exact name or `led_<name>`; glob masks `*` / `?` |
| [Get LED Control Owner](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#get-led-control-owner) | **`led/led_<name>_control`**: `led_sw`, `led_hw`, or `led_hw_sw` (default if map missing or name unmatched). `fan` and `fan1` are distinct names |

**Validation source:** `usr/usr/bin/hw-management.sh` (`set_config_data()`),
`usr/usr/bin/hw-management-chassis-events.sh` (`get_led_control_type()`),
`usr/usr/bin/hw-management-helpers.sh` (`LED_CONTROL_*`).

---

### Rev. 3.2.7 - August 17, 2026

#### Clarified: `system/asic_pg_fail` platform exception

**Affected platforms:** SN6600_LD (HI193), SN6800_LD (HI187/HI188), SN6810_LD (HI183).

**User manual updates:**

| Area | Change |
|------|--------|
| [ASIC PG Failure](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#asic-pg-failure) | **`system/asic_pg_fail`**: noted that this API does not exist on SN6600_LD, SN6800_LD, and SN6810_LD; removed SN66XX_LD from the applicability note |

---

### Rev. 3.2.6 - June 30, 2026

#### Added: V.7.0070.1000 sysfs and platform documentation

**Affected platforms:** SN6600_LD (HI193); N6300_LD (HI185); AST2700 BMC stack (HI189); N7200_LD virtual (HI194, SimX only); N7300_LD virtual (HI199, SimX only); N7400_LD virtual (HI200, SimX only).

**User manual updates:**

| Area | Change |
|------|--------|
| [Host and BMC software stacks](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#host-and-bmc-software-stacks) | BMC peripheral table: `leakage/<N>/<j>/…` tree, `$bsp_path/bmc/` reset-cause subtree; example `hw-management-bmc-leakage-sysfs.txt` |
| [Read PDB Hotswap Scale Factor](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#read-pdb-hotswap-scale-factor) | **`config/pdb_hotswap_scale`** (SN6600_LD, value 5.333) |
| [Environment Control](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#environment-control) | **`environment/pdb_hotswap<N>_power1_scale`** and **`_curr1_scale`** (lm5066i only) |
| [CPU Shut Down Request](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#cpu-shut-down-request) | **`cpu_shutdown_req`**: hw-mgmt polls this node via `hw_management_platform_config.py` (HI176–HI185, …) |
| [BMC reset cause](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#bmc-reset-cause) | **BMC reset cause** (AST2700): primary `reset_pwr_cycle` / `reset_soft_reboot` / `reset_unknown`; `bmc/domains/reset_*`; raw SCU logs |
| [BMC leakage A2D tree](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#bmc-leakage-a2d-tree) | **BMC leakage A2D tree** under `$bsp_path/leakage/` (ADS1015, ADS7924, MAX1363 per JSON) |
| N61XX_LD notes | Extended cartridge / PDB / leakage applicability to **N6300_LD** (HI185): `cartridge_counter`=4, `hotplug_pdbs`=2, `cpld_num`=3 |

**Validation source:** `bmc/usr/usr/bin/hw-management-bmc-get-reset-cause.sh`,
`bmc/examples/hw-management-bmc-leakage-sysfs.txt`, `usr/usr/bin/hw-management.sh` (HI185, HI193),
`usr/usr/bin/hw-management-chassis-events.sh`, `usr/etc/hw-management-sensors/sn66xxld_sensors.conf`,
`usr/usr/bin/hw_management_platform_config.py`.

---

### Rev. 3.2.5 - June 3, 2026

#### Added: BMC EEPROM, BMC status, and stack alignment

**User manual updates:**

| Area | Change |
|------|--------|
| [Host and BMC software stacks](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#host-and-bmc-software-stacks) | HI189 BMC peripheral table (thermal, eeprom, system/regio, leakage); host-side BMC-related nodes |
| [EEPROM Control](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#eeprom-control) | **Read system EEPROM** and **Read BMC board EEPROM** (BMC stack, HI189 I2C evidence) |
| [Thermal](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#thermal) | **Stack: BMC** tags on BMC ambient/crit/min; host CPU thermal on BMC stack cross-refs |
| [BMC status](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#bmc-status) | BMC status section bodies: `bmc_present`, `bmc_to_cpu_ctrl`, MCTP config/ready |

**Validation source:** `bmc/usr/etc/HI189/5-hw-management-bmc-events.rules`, `bmc/examples/hw-management-bmc-system-sysfs.txt`.

---

### Rev. 3.2.4 - June 3, 2026

#### Added: Host vs BMC stack reference

**User manual updates:**

| Area | Change |
|------|--------|
| [Host and BMC software stacks](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#host-and-bmc-software-stacks) | New section: host (`usr/`, `hw-management`) vs BMC (`bmc/usr/`, `hw-management-bmc`) — packages, install paths, handlers, examples |
| [Sysfs Initialization and Driver Registration](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#sysfs-initialization-and-driver-registration) | Clarified host-only init file list; pointer to BMC README |
| [Virtual SysFS Hierarchy](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#virtual-sysfs-hierarchy) intro | Stack applicability note for the nodes in that chapter |
| [Thermal](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#thermal) | Thermal reference line for host vs BMC event scripts and example paths |

**Cross-references:** `README.md`, `bmc/README.md`, `bmc/DEVELOPER_GUIDE.md`, `bmc/examples/`.

---

### Rev. 3.2.3 - June 3, 2026

#### Fixed: Thermal TOC/body alignment and BMC per-HID examples

**Affected platforms:** All (user manual); BMC thermal stack HI189 / SN6600 (`lm75`).

**User manual updates ([Thermal](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#thermal)):**

| Area | Change |
|------|--------|
| [Ambient sensors](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#ambient-sensors), [MNG Temperature](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#mng-temperature) | Added **Ambient sensors** and **MNG Temperature** bodies |
| [Read BMC Temperature](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#read-bmc-temperature) to [Read BMC Minimal Temperature](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#read-bmc-minimal-temperature) | BMC temperature: `bmc_temp_input`, `bmc_temp`; [Read BMC Critical Temperature](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#read-bmc-critical-temperature) and [Read BMC Minimal Temperature](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#read-bmc-minimal-temperature) document crit/min as N/A on `lm75` |
| [Thermal](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#thermal) | TOC titles aligned with PDB hotswap/converter section bodies |
| [Cooling Name](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#cooling-name) | **Cooling Name** body added |
| [Set Fan Speed](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#set-fan-speed), [Fan Speed Tolerance (per fan)](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#fan-speed-tolerance-per-fan) | **Set Fan Speed** and thermal **Fan Speed Tolerance** bodies added |
| [Comex Voltmon Temperature](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#comex-voltmon-temperature) | **Comex Voltmon** temperature bodies added |
| [SODIMM Temperature Input](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#sodimm-temperature-input) | SODIMM TOC titles aligned with existing section bodies |
| [SWB ASIC Temperature](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#swb-asic-temperature) | **SWB ASIC** and **Drive** temperature bodies added |

**BMC examples layout:**

| Path | Purpose |
|------|---------|
| `bmc/examples/hw-management-bmc-thermal-sysfs.txt` | Delivered BMC thermal sysfs example (HI189) |
| `bmc/examples/HIxxx/examples/` | Template for per-HID example layout on new platforms |
| `bmc/examples/HIxxx/examples/` | Template for next HID |

**Validation source:** `bmc/usr/etc/HI189/hw-management-bmc-events.sh`, `bmc/examples/hw-management-bmc-thermal-sysfs.txt`.

---

### Rev. 3.2.2 - June 3, 2026

#### Fixed: BMC thermal sysfs documentation (HI189 / lm75)

**Affected platforms:** Systems with hw-mgmt BMC thermal stack (for example HI189 /
SN6600 BMC ambient sensor on I2C `4-0048`, `lm75` driver).

**User manual updates:**

| Area | Change |
|------|--------|
| [Read BMC Temperature](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#read-bmc-temperature) | Document `thermal/bmc_temp_input` (was missing; rev 2.8 used obsolete `thermal/bmc`) |
| [Read BMC Max Temperature](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#read-bmc-max-temperature) | Document `thermal/bmc_temp` as BMC max/limit (replaces obsolete `bmc_crit` / `bmc_max` names) |
| BMC example | Aligned with `bmc/examples/hw-management-bmc-thermal-sysfs.txt` |

**Validation source:** `bmc/usr/etc/HI189/hw-management-bmc-events.sh`, mainline
`drivers/hwmon/lm75.c` (`HWMON_T_MIN` not registered).

---

### Rev. 3.2.1 - May 31, 2026

#### Fixed: N51XX_LD reset-cause documentation (#5014001)

**Affected platforms:** N51XX_LD platform family, including GB200 systems such as N5110_LD and N5500_LD.

**Overview:**  
Aligned the user manual with N51XX_LD CPLD-supported reset causes. The following are not supported by the N51XX_LD CPLD and must not be documented as available sysfs attributes: `reset_ac_pwr_fail`, `reset_aux_pwr_or_ref`, `reset_from_asic`, `reset_reload_bios`.

**User manual updates:**

| Area | Change |
|------|--------|
| Get Reset Cause (3.18.39) | Added N51XX_LD platform family table with 22 supported reset causes |
| Get Reset Cause (3.18.39) | Documented unsupported legacy causes for N51XX_LD |
| Config | Referenced `reset_attr_num` = 22 for N51XX_LD |

**Validation source:**

- `recipes-kernel/linux/linux-6.12/9007-platform-mellanox-Downstream-Introduce-support-of-Nv.patch`
- `usr/usr/bin/hw-management.sh` (`n51xx_reset_attr_num`)

---

### Rev. 3.2 (SN66XX_LD) - March 22, 2026

#### Added: SN6600_LD platform documentation

**Affected platforms:** SN66XX_LD family (SN6600_LD)  
**Platform SKU:** HI193 (`hw-management.sh` `sn66xxld_specific`)  
**ASIC:** 1 (single ASIC, `config/asic_num` = 1 on validated tree)  
**CPU type:** AMD

**Overview:**  
Documented the SN6600_LD liquid-cooled switch: dual hot-plug PDBs
(`pdb_hotswap1/2`, `pdb_pwr_conv1/2`), 19 ASIC `voltmon` sysfs indexes on the
captured tree (`voltmon1`-`14`, `voltmon16`-`20`; no `voltmon15` symlink),
SODIMM JC42 sensors at **0x52** and **0x53** on I2C bus **10**, PDB events
`pdb1`/`pdb2`, watchdog layout under `watchdog/main/` and `watchdog/aux/`, and
how `config/leakage_counter` (**2**) relates to optional extra `system/leakage*`
symlinks in the validated tree.

**User manual updates (cross-cutting):**

| Area | Change |
|------|--------|
| Liquid-cooled applicability | Extended notes to include SN66XX_LD / SN6600_LD |
| `config/hotplug_pdbs` | Documented SN6600_LD = 2 and `events/pdb1` / `pdb2` |
| PDB power converter sections | SN6600_LD examples using `pdb_pwr_conv1` and `pdb_pwr_conv2` |
| SODIMM thermal | SN6600_LD I2C bus 10, addresses 0x52 / 0x53 |
| ASIC health | Note single-ASIC SN6600_LD (no `asic2_health`..`asic4_health`) |
| Watchdog | Note `watchdog/main` and `watchdog/aux` paths for SN6600_LD |

**Validation source:**

- `usr/etc/hw-management-sensors/sn66xxld_sensors.conf`
- `usr/usr/bin/hw-management.sh` (`sn66xxld_specific`)

---

### Rev. 3.1 (V.7.0060.1000) - January 14, 2026

#### Added: N6100_LD Platform Documentation for Liquid-Cooled Multi-ASIC Systems

**Affected Platforms:** N61XX_LD family (N6100_LD)  
**Platform SKU:** HI180  
**ASIC:** 4x Spectrum-X (Multi-ASIC configuration)  
**CPU Type:** AMD

**Overview:**  
Added comprehensive documentation for the N6100_LD liquid-cooled multi-ASIC platform. This system features 4 ASICs with 16 ASIC Power Management ICs (4 per ASIC), PDB power distribution, cable cartridge EEPROMs, eRoT support, and SODIMM temperature monitoring.

**New Sections Added to User Manual:**

| Section | Node | Description |
|---------|------|-------------|
| 3.1.27 | `config/cartridge_counter` | Number of cable cartridges |
| 3.3.6 | `eeprom/cable_cartridge<N>_eeprom` | Cable cartridge EEPROM data |
| 3.5.7-8 | `events/erot<N>_*` | eRoT events (updated with N6100_LD) |
| 3.18.53 | `system/cartridge<N>` | Cartridge status |
| 3.18.54 | `system/asic_pg_fail` | ASIC PG failure |
| 3.18 | `system/asic_health` | Get ASIC Health (updated for multi-ASIC) |
| 3.18 | `system/mcu<N>_reset` | MCU reset control |
| 3.19.1 | `system/leakage<N>` | Leakage sensors |
| 3.20.60-68 | `thermal/sodimm<N>_temp_*` | SODIMM temperature sensors (updated to include both platforms) |

**Updated Sections:**

| Section | Change |
|---------|--------|
| 3.4 | Power converters: Added `pwr_conv` naming for N6100_LD (vs `pdb_pwr_conv` for SN58XX_LD) |
| 3.6 | Updated all liquid-cooled references to include N61XX_LD family |
| Multiple | Extended voltmon support documentation for 16 PMICs (voltmon1-16) |

**Key Differences from SN58XX_LD:**

| Feature | N6100_LD | SN5810_LD |
|---------|----------|-----------|
| ASICs | 4 | 1 |
| ASIC Voltage Monitors | 16 | 11 |
| Cable Cartridges | 4 | 0 |
| Hot-plug PDBs | 0 (non-hotplug) | 1 |
| Power Converters | `pwr_conv1/2` | `pdb_pwr_conv1` |
| eRoT | 1 | 0 |
| SODIMM Sensors | 2 | 2 |
| CPU Type | AMD | AMD |

---

### Rev. 3.0 (V.7.0050.3000) - December 31, 2025

#### Added: PDB Sensor Documentation for Liquid-Cooled Systems

**Affected Platforms:** SN58XX_LD family (SN5810_LD, SN5800_LD)  
**Platform SKUs:** HI181, HI182

**Overview:**  
Added comprehensive documentation for Power Distribution Board (PDB) sensors specific to liquid-cooled systems where traditional PSUs and fans are not present.

**New Sections Added to User Manual:**

| Section | Node Category | Description |
|---------|---------------|-------------|
| 3.4 | `environment/pdb_hotswap<N>_*` | PDB hotswap current/voltage/power |
| 3.4 | `environment/pdb_pwr_conv<N>_*` | PDB power converter measurements |
| 3.6 | `alarm/pdb_hotswap<N>_*` | PDB hotswap alarms |
| 3.6 | `alarm/pdb_pwr_conv<N>_*` | PDB power converter alarms |
| 3.20 | `thermal/pdb_hotswap<N>_temp*` | PDB hotswap temperature |
| 3.20 | `thermal/pdb_pwr_conv<N>_temp*` | PDB power converter temperature |
| 3.5 | `events/pdb<N>` | PDB hot-plug events |

**Updated Sections:**

| Section | Change |
|---------|--------|
| 3.1.11 | Enhanced description for `hotplug_pdbs` attribute |

---

## Previous Revisions

| Revision | Date | Description |
|----------|------|-------------|
| 2.8 | April 2024 | Added temperature, BMC and power related attributes |
| 2.6 | July 2024 | Added DPU related attributes |
| 2.4 | Aug 2023 | Adding asics_init_done and asic_chipup_completed |
| 2.3 | July 2023 | Update LEDs colors for FAN LED, PSU LED and status LED |
| 2.2 | Feb 2022 | Add SN4800 related attributes, PSU FW version |
| 2.1 | Sept 2021 | Add PSU MIN/MAX fan speed, PSU sensor sections |
| 2.0 | May 2021 | Edit reset causes, Add Spectrum-3 |
| 1.9 | Dec 2020 | Added updates for Fan Direction JTAG |
| 1.8 | July 2020 | Added PSU VPD, hot-plug numbers, events, fan speeds |
| 1.7 | Apr 2020 | Added SFP/module counters, CPLD versions |
| 1.6-1.0 | 2015-2020 | Initial releases and updates |

---

## Instructions for Future Updates

When updating the User Manual:

1. Add a new revision section at the top with version and date
2. List all new sections added (with section numbers and node paths)
3. List sections that were updated
4. Note platform applicability
5. Reference the system tree file used for validation

---

**End of Changelog**

---

## Revision table through 3.2.11

Moved out of the user manual in rev 3.2.12. The narrative sections above use the
changelog's own revision numbers. This table is the manual's table. It has no 3.2.9 row.
The changelog section titled Rev. 3.2.9 is the cable-cartridge note, which this table
calls 3.2.8.

| Revision | Date | Description |
|----------|------|-------------|
| 3.2.11 | September 2026 | [Get Reset Cause](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#get-reset-cause) SN5610 / SN5640: `reset_reload_bios` cannot be triggered, the CPLD BIOS-reload trigger is not implemented (#5235440). SN6810_LD / SN6800_LD: `reset_system` is not supported as a triggerable reset cause (#5235448) |
| 3.2.10 | September 2026 | [Get Reset Cause](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#get-reset-cause) N51XX_LD unsupported reset causes: added `reset_comex_wd` and `reset_from_comex` |
| 3.2.8 | August 2026 | [Cable Cartridge FRU Validity](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#cable-cartridge-fru-validity) `config/cable_cartridge<n>_valid`: IPMI FRU check result per cable cartridge (N51XX_LD / N61XX_LD) |
| 3.2.7 | August 2026 | [Read LED Control Type Map](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#read-led-control-type-map) `config/led_control_type` platform LED owner map; [Get LED Control Owner](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#get-led-control-owner) `led/led_<name>_control` (`led_sw` / `led_hw` / `led_hw_sw`); glob masks `*` and `?` |
| 3.2.6 | June 2026 | [Read PDB Hotswap Scale Factor](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#read-pdb-hotswap-scale-factor) and [Environment Control](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#environment-control) PDB hotswap scale (SN6600_LD / lm5066i); [BMC reset cause](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#bmc-reset-cause) AST2700 BMC reset cause tree; [BMC leakage A2D tree](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#bmc-leakage-a2d-tree) runtime layout; N6300_LD (HI185) platform notes; [CPU Shut Down Request](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#cpu-shut-down-request) `cpu_shutdown_req` hw-mgmt polling note |
| 3.2.5 | June 2026 | [Host and BMC software stacks](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#host-and-bmc-software-stacks) HI189 BMC peripheral table; [EEPROM Control](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#eeprom-control) BMC EEPROM bodies; [Thermal](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#thermal) BMC stack tags and CPU-on-BMC thermal cross-refs; [BMC status](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#bmc-status) BMC status bodies (present, bmc_to_cpu_ctrl, MCTP) |
| 3.2.4 | June 2026 | Added [Host and BMC software stacks](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#host-and-bmc-software-stacks): separate repo paths (`usr/` vs `bmc/usr/`), packages, handlers, and examples; stack notes in the [Virtual SysFS Hierarchy](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#virtual-sysfs-hierarchy) intro and [Thermal](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#thermal) |
| 3.2.3 | June 2026 | [Thermal](Chassis_Management_for_NVIDIA_Switch_Systems_with_Sysfs_rev.3.2.md#thermal): filled missing section bodies; TOC aligned; per-HID BMC examples under `bmc/examples/<HID>/examples/` |
| 3.2.2 | June 2026 | BMC thermal sysfs (HI189 / `lm75`): documented `bmc_temp_input` and `bmc_temp`; removed obsolete TOC entries for `bmc_crit` / `bmc_min` (not created on BMC stack) |
| 3.2.1 | May 2026 | Corrected N51XX_LD platform family reset-cause list in **Get Reset Cause** (#5014001)<br>• Documented 22 CPLD-supported reset causes for N51XX_LD/GB200 systems<br>• Removed unsupported causes: `reset_ac_pwr_fail`, `reset_aux_pwr_or_ref`, `reset_from_asic`, `reset_reload_bios` |
| 3.2 | March 2026 | Added SN6600_LD (SN66XX_LD family, SKU HI193) liquid-cooled platform support<br>• Validation: `usr/etc/hw-management-sensors/sn66xxld_sensors.conf`, `hw-management.sh` / event scripts<br>**Platform notes:**<br>• Single ASIC (`asic_num`=1), 4 CPLDs, `hotplug_pdbs`=2, `pdb_hotswap1/2` and `pdb_pwr_conv1/2`<br>• ASIC voltmons: 19 sysfs indexes (`voltmon1`-`14`, `voltmon16`-`20` on captured tree)<br>• SODIMM temp: JC42 at 0x52/0x53 on I2C bus 10<br>• Watchdog: `watchdog/main/` and `watchdog/aux/` hierarchy<br>• PDB hot-plug events: `events/pdb1`, `events/pdb2`<br>**Updated Sections:**<br>• Liquid-cooled applicability notes extended to SN66XX_LD across environment, alarms, thermal, and leakage-related text<br>• Config: documented optional `psu<X>_i2c_bus` (hw-management internal; OS must not require it) |
| 3.1 | January 2026 | Added N6100_LD (N61XX_LD family) liquid-cooled multi-ASIC platform support<br>**New Sections for N6100_LD:**<br>• Multi-ASIC Health (asic_health, asic2_health, asic3_health, asic4_health)<br>• MCU Reset Control (mcu1_reset, mcu2_reset)<br>• Cable Cartridge EEPROM (cable_cartridge1-4_eeprom)<br>• Cartridge Counter (config/cartridge_counter)<br>• Cartridge Status (cartridge1-4)<br>• eRoT Events (erot1_ap, erot1_error)<br>• Config: asic_num=4, erot_count=1<br>**Updated Sections:**<br>• Power Converters: Added pwr_conv naming (vs pdb_pwr_conv for SN58XX_LD)<br>• Updated all liquid-cooled references to include N61XX_LD family<br>• Extended voltmon support for 16 PMICs (voltmon1-16)<br>• SODIMM Temperature Sensors: Updated to include both SN58XX_LD and N61XX_LD |
| 3.0 | September 2025 | Complete document alignment with Word document source<br>• Updated title and branding to NVIDIA<br>• Complete sysfs hierarchy coverage with 300+ attributes<br>• Professional markdown formatting throughout<br>• Added comprehensive examples for all attributes<br>• Updated all 22 major sections (3.1-3.22)<br>• Added Watchdog, JTAG, and BMC sections<br>• Complete thermal monitoring documentation<br>• Enterprise-grade documentation ready for production |
| 2.8 | April 1st 2024 | Added temperature, BMC and power related attributes |
| 2.6 | July 1st 2024 | Added DPU related attributes |
| 2.4 | Aug 31, 2023 | Adding 'asics_init_done' and 'asic_chipup_completed' |
| 2.3 | July 11, 2023 | Update LEDs colors to be either red or amber for FAN LED, PSU LED and status LED |
| 2.2 | Feb 15, 2022 | Add many SN4800 related attributes Add PSU FW version related attributes |
| 2.1 | Sept 15, 2021 | Add PSU MIN/MAX fan speed. Added the following sections:<br>• Get psu sensors value.<br>• Get psu sensors thresholds.<br>• Get psu sensors capability. |
| 2.0 | May 25, 2021 | Edit reset causes - page 31-32 Add spectrum 3<br>Remove comex_wd reason which is disabled. |
| 1.9 | Dec 30, 2020 | Added updates for Fan Direction JTAG |
| 1.8 | July 01, 2020 | Added the following sections:<br>• Read PSU VPD Info<br>• Get Hot-plug Fan Number<br>• Get Hot-plug PSU Number<br>• Get Hot-plug PWR Number<br>• Get FAN hot-plug event status<br>• Get PSU hot-plug event status<br>• PWR hot-plug event status<br>• Read PSU min/max Fan Speed<br>• Read/write Time Window for Thermal Control Periodic Log Report |
| 1.7 | Apr 13, 2020 | Added the following sections:<br>• 2.2.3 Read SFP Counter<br>• 2.2.4 Read Module Counter<br>• 2.2.5 Read Max System Fans (rotors)<br>• 2.2.6 Read Fan Drawer Number<br>• 2.6.3 Get CPLD Part Number<br>• 2.6.4 Get CPLD Minor Version<br>• 2.6.5 Get CPLD Full Version<br>Modified the following sections:<br>• 2.3.2 Read Fan Module EEPROM Data<br>• 2.6.2 Get CPLD Major Version<br>• 2.7.19 Read PSU Temperature<br>• 2.7.26 Read Temperature Critical Module<br>• 2.7.27 Read Temperature Emergency Module<br>• 2.7.28 Read Temperature Fault Module<br>• 2.7.29 Read Temperature Input Module |
| 1.6 | Apr 12, 2020 | Modified "2.6.8 Get Reset Cause" |
| 1.5 | Nov 27, 2019 | Modified "2.6.8 Get Reset Cause" |
| 1.4 | Sept 23, 2019 | Added "2.6.3 Fan_Dir"<br>Modified "2.6.8 Get Reset Cause" |
| 1.3 | June 13, 2019 | Added:<br>• Thermal<br>• Watchdog |
| 1.2 | April 12, 2019 | Updated Sysfs |
| 1.1 | December 18, 2018 | Added support for new systems |
| 1.0 | September 8, 2015 | First release |
