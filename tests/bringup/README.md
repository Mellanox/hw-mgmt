# Bring-up tests

A set of tests run on a freshly assembled system to check that the hardware
and hw-management match what the platform is supposed to be. Each test ends
with PASS, FAIL or SKIP; the failures are collected in one log.

The scripts are POSIX sh and run under bash, dash and busybox ash, so the same
suite can later run from ONIE. Nothing about a system is hard coded in the
tests: everything comes from the platform configuration in `platforms/`.

## Running

Copy the `tests/bringup` directory to the system and run as root:

```sh
./bringup.sh                 # platform chosen by the DMI SKU, then product name
./bringup.sh -p N7200_LD     # explicit platform
./bringup.sh -l              # list the tests
./bringup.sh -t 1-7,sensors  # only these tests
./bringup.sh -x asic_fw      # all but this one
./bringup.sh -w              # also run the tests that write to the hardware
./bringup.sh -i              # ask the operator to confirm the LED colors
./bringup.sh -D SENSORS_SAMPLES=5 -c my-overrides.conf
```

| Option | Meaning |
| --- | --- |
| `-p PLATFORM` | platform directory under `platforms/` |
| `-S STAGE` | bring-up stage: `mgmt`, `surrogate`, `chipless` or `full` (default), see below |
| `-c FILE` | extra config file, sourced last (repeatable) |
| `-D VAR=VALUE` | override one config variable (repeatable) |
| `-t LIST` | run only these tests: ids, numbers or ranges, comma separated |
| `-x LIST` | skip these tests |
| `-w` | allow tests tagged `write` (ONIE EEPROM programming) |
| `-i` | interactive confirmations |
| `-s` | strict: warnings fail the test |
| `-o DIR` | output directory, default `/tmp/bringup-<platform>-<time>` |
| `-v` | show the test logs on the console |

The exit status is 0 when every test that ran passed, 1 when a test failed and
2 on a usage or configuration error.

The output directory holds:

- `summary.txt`: the table printed at the end
- `failures.log`: every FAIL and WARN line, grouped by test
- `NN-<id>.log`: the full log of each test, with the raw data it looked at
- `onie-eeprom-backup.bin`: written by test 16 before touching the EEPROM

### Bring-up stages

`-S STAGE` adapts the run to what is assembled (`stages/<stage>.conf`):

| Stage | System | Changes |
| --- | --- | --- |
| `mgmt` | management board on its own, management ethernet ports wired | every board but `BOARD_MGMT` absent, ASIC tests 11-13 and 18 off |
| `surrogate` | complete system with ASICs of an older generation | runs the `PLATFORM_SURROGATE` platform |
| `chipless` | complete system without switch ASICs | ASIC tests 11-13 and 18 off |
| `full` | complete system (default) | none |

```sh
./bringup.sh -p N7200_LD -S mgmt        # stage 1
./bringup.sh -p N7200_LD -S surrogate   # stage 2, runs N7210_LD
./bringup.sh -p N7200_LD -S chipless    # stage 3
./bringup.sh -p N7200_LD                # stage 4
```

On a board that is absent, the I2C devices are not checked (tests 06 to 08),
nor the fields of its FRU EEPROM (test 01), its CPLD (test 10, `CPLD_BOARDS`)
or the log messages naming its devices (test 05, counted as INFO);
hw-management still creates their I2C clients, which must stay unbound and
which it reports as failed to connect. The boards are the `board=` flags of
`i2c.conf` (`BOARDS`); `-D BOARDS_ABSENT="SWB2"` describes other assemblies,
e.g. one switch board. Tests excluded by the stage still run when named with
`-t`. The stage file is sourced after `platform.conf`, which can test
`$BU_STAGE` for platform specific changes, and before `-c` and `-D`, which
override it.

The surrogate is the platform of the HW_MGT_ID sheet named like this one plus
"Surrogate", with the same HW_MGT_ID; its own config holds the product name
and the ASIC family. A surrogate system is also found without `-S` by its
DMI product name.

## Tests

| # | Id | Checks |
| --- | --- | --- |
| 01 | onie_eeprom | parsed `eeprom/vpd_data` fields; raw TLV image: CRC, end, required codes, raw versus parsed; every byte against the FRU template layout |
| 02 | smbios | `dmidecode` system/baseboard fields (SKU, product, VMOD, BOM), sysfs DMI agrees |
| 03 | drivers | modules loaded or built in, platform devices bound, mgmt ethernet count, BMC link |
| 04 | services | hw-management systemd units, restarts, files created by hw-management init, PSU/fan/leakage inventory |
| 05 | logs | errors and warnings of the current boot in dmesg, journal and syslog |
| 06 | i2c_topology | native controllers and mux channels at the expected bus numbers |
| 07 | i2c_devices | every I2C device at its bus and address with the right driver, hwmon, readable EEPROMs; devices without a kernel driver probed with `i2cget` (a failed read is no answer), as are optional devices hw-management did not create |
| 08 | sensors | `sensors` errors, expected chips, alarms, limits, bounds, temperatures, P = V x I, with the hw-management lm-sensors config |
| 09 | ui_tree | `ui/` label tree: no dangling links, every label of `lm_sensors_labels` present |
| 10 | cpld | CPLD count, versions from `system/cpld` and per CPLD attributes |
| 11 | asic_count | switch ASICs on PCIe, `config/asic_num`, `asicN_pci_bus_id` |
| 12 | asic_pcie | negotiated PCIe width and generation, against the config or the capability of both link ends; a new ASIC (`ASIC_PCIE_GEN_MAX`) may train at Gen1 up to its maximum during its firmware bring-up |
| 13 | asic_fw | firmware version and PSID from `flint` |
| 14 | leds | every color, then off (blinking too with `LED_BLINK=1`); original state restored |
| 15 | ssd | `smartctl` model, firmware, health, wear, media errors, NVMe PCIe width |
| 16 | onie_eeprom_write | write protection, write and verify with `dd`, restore (needs `-w`) |
| 17 | bios | BIOS SubVersion of `bios_version.sh` against `BIOS_SUBVERSION`; version and release date of `bios_version.sh`, `dmidecode` and sysfs agree, version and vendor match the config |
| 18 | asic_map | ASIC N is the one with geographical address N-1 (`flint -d /dev/mst/<dev> q full`, devices from `mst status`); it must be at `config/asicN_pci_bus_id` and `ASIC_PCI_ORDER` (addresses, or `lspci` for the PCI bus order) |
| 19 | fru_eeprom | parsed fields of the other board FRU EEPROMs (`eeprom/swb_data`, ...), named by their board; a serial number shared by two boards is a warning |
| 20 | mgmt_eth | per management port: unicast and unique MAC (optionally an ONIE one, or one of the MACs `amd_xgbe_config_mac.sh` programs in the MAC EEPROM), link, speed, duplex, `ethtool -i`, IPv4 address, ping of the gateway or hosts, error counters growing during the test |
| 21 | bmc_usb | with a BMC: `usb0` driver and USB gadget id, waits up to `BMC_USB_WAIT` s for `hw-management-ifupdown@usb0` after boot, up with carrier, IPv4 address, ping of the BMC (X.X.X.1 as hw-management, or `BMC_IP`), Redfish service root (`curl`), error counters |

A test is disabled in the config with `TEST_<ID>=0` (e.g. `TEST_ASIC_FW=0`) or
by listing it in `TESTS_DISABLED`. `-t` runs a test even when disabled.

Tests 14 and 16 change the hardware state and restore it on exit, including
on Ctrl-C. Test 16 backs the EEPROM up first and refuses to write if the
backup has no valid TLV data; by default it only writes a 16 byte scratch area
at the end of the EEPROM, beyond the ONIE TLV area. To program a full image
pass `-D ONIE_EEPROM_IMAGE=file`, add `-D ONIE_EEPROM_KEEP=1` to keep it.

## Configuration

Config files are shell fragments, sourced in this order:

1. `platforms/common.conf`: defaults and the documentation of every variable
2. `platforms/<platform>/*.conf` other than `platform.conf`: generated files
3. `platforms/<platform>/platform.conf`: hand written, overrides the above
4. `stages/<stage>.conf` of `-S` (default `full`)
5. files given with `-c`
6. `-D VAR=VALUE`

Lists of rows hold one row per line with `|` separated fields; blank lines and
`#` lines are ignored. Values are matched against a spec:

| Spec | Matches |
| --- | --- |
| `text` or `=text` | exactly `text` |
| `~ERE` | the whole value matches the extended regex |
| `*` | any non-empty value |
| `?` | anything, the value is only reported |

For example:

```sh
SMBIOS_FIELDS='
1 | SKU Number   | HI194
1 | Version      | ~V[0-9]+-.*
2 | Product Name | VMOD0026
'
I2C_DEVICES_EXTRA='
2 | 0x30 | - | - | noclient,probe,optional
'
```

See `platforms/common.conf` for the full list of variables and the format of
each one.

## Adding a platform

1. Create `platforms/<NAME>/` and generate the hardware description from the
   HW team sheets:

   ```sh
   tools/gen-platform-config.py \
       --i2c   <SMBIOS_I2C_Devices.xlsx> \
       --regmap <MGMT_SW_RegMap.xlsx> \
       --onie  <FRU-ONIE template.xlsx> \
       --hw-mgt-id <FruInfoEepromFormat.xlsx> \
       --schematic <MGMT board schematic.pdf> \
       --schematic <switch board schematic.pdf> \
       --devtree ../../usr/etc/hw-management-virtual/hwmgmt_<SKU>.tgz \
       --out platforms/<NAME>
   ```

   This writes `i2c.conf` (buses, mux, devices with their drivers and board,
   the driver modules, the boards, BOM string), `regmap.conf` (CPLD, ASIC, PSU, fan, leakage counts,
   the board of each CPLD from its version register remarks,
   LEDs, EEPROM write protection), `eeprom.conf` (ONIE EEPROM byte layout, TLV
   codes, expected `vpd_data` fields, DMI product name and manufacturers, which
   the BIOS copies from the EEPROM Product Name and Manufacturer TLVs, and the
   SKU `HI<HW_MGT_ID>` as `PLATFORM_SKUS` and DMI SKU Number, the DMI
   baseboard name `VMOD<nnnn>`) and `schematic.conf` (ASIC and SSD PCIe lanes,
   management ethernet ports, BMC and the polarity of its present signal,
   ASIC PCI device id).

   `--hw-mgt-id` looks the template Product Name up in the HW_MGT_ID sheet of
   the FRU EEPROM format workbook. Its row gives the VMOD and the switch ASIC
   family, and must agree with the template HW_MGT_ID and the SKU. The ASIC
   family of the sheet takes precedence over the ASIC part number of the
   schematics; a disagreement is reported as a warning and in
   `schematic.conf`.

   Devices the SMBIOS sheet of the I2C table (any sheet named `SMBIOS*`)
   notes as not connected to the CPU or not used by SW, rows struck through
   (description, or main device of a continuation row: removed from the
   board revision), rows noted "Not
   assembled" or whose main device is "NO STUFF", rows on several CPU buses (SPD, MAC EEPROM) and alternates
   at another address than the main device are left out of `i2c.conf`, and
   listed at its end, as are the rows whose notes match `--skip-notes
   REGEX`, for a sheet shared with another platform, and the rows whose
   description matches `--skip-desc REGEX`, e.g. rows left over from the
   sheet of another platform. Remarks in parentheses
   in the address cell are ignored. Without a Location column, `--board REGEX=NAME`
   (repeatable, first match on the description and MPN wins) sets the board
   of each row; the stages need the boards.

   The schematics are read with `pdftotext` (poppler-utils) and only their net
   names are used: `PCIE_SOC_ASIC<n>_<lane>` and `PCIE_SOC_NVME_<lane>` give
   the lane counts, `SOC_SGMII<n>` / `SGMII_CPU_*_L<n>` / `PCIE_SOC_XGBE<n>`
   the CPU management ports, `USB_BMC_CPU` / `USB_BMC_CEX` / `SGMII_BMC` /
   `PCIE_BMC_SGMII` the BMC, `GP_*SOC_BMC_PRESENT[_L]` or
   `GP_BMC_SOC_PRESENT_STRAP_L` the
   level of `system/bmc_present` (hw-management exports the raw GPIO, 0 for
   an active low signal, `BMC_PRESENT_ATTR`), and the ASIC part number (for
   example `QM05-...` for Quantum-5) the PCI device id defined in
   `hw-management.sh`. With several boards a link counts with the smallest
   number of lanes found and a management port only when every board routes
   it. Each value is written with the nets it was derived from; check them
   when a board uses other net names.

   In the FRU template, fields with a value are fixed and checked byte for
   byte; fields with a `%` format (serial number, MAC, dates, checksums) are
   per unit and checked for their format, `%CS0` block checksums and the CRC
   are verified, and fields stored twice (serial and part number in the TLV
   and MFG block) must agree. The ONIE version TLV (0x29) is written by the
   ONIE installer, so its value is per unit and, as its length varies, the
   layout leaves it and the TLVs after it (CRC) to the TLV decoder; the
   padding must be zero from the end of the TLV area. The expected `vpd_data` lines come from running
   `usr/usr/bin/hw-management-vpd-parser.py` (`--vpd-parser`) on images built
   from the template, so they use the names and formats of hw-management.

   The devtree supplies the hw-management labels and tells which BOM
   alternative the SKU uses. `--devtree` takes it from a hw-management-virtual
   tarball, which can lag behind hw-management; `--devtree-from-bom` instead
   runs the SMBIOS BOM decoder of `hw-management-devtree.sh` on the BOM
   string of the I2C table, for the SKU and VMOD of `--hw-mgt-id` and the
   CPU type of `--cpu-type`, with the SKU `devtree.json` of
   `usr/etc/hw-management-cfg` when there is one and the board config
   `pre_devtr_init` of `hw-management.sh` writes for the SKU (number of
   switch boards and their bus offsets), and adds the static tables
   `hw-management.sh` writes for the SKU (cable cartridge EEPROMs). Rows without an MPN get the
   type of the devtree. `--bom` replaces an outdated BOM string of the sheet
   by the one of a unit (`dmidecode -s system-version`); a row missing from
   the devtree then takes the address of the devtree device of its type on
   its bus. The mux and native controller options (`--mux-*`,
   `--native-*`) default to the N7200_LD layout; check them for a new CPU or
   CPLD. `--mux-addr none` is a mux without an I2C client (`i2c-mux-reg`,
   address `-` in `I2C_MUXES`). Rows the script cannot
   map are listed as comments at the end of `i2c.conf`. It needs `openpyxl`,
   and `xlrd` for `.xls` templates.

2. Write `platforms/<NAME>/platform.conf` with everything the documents do
   not describe (and `PLATFORM_SKUS` if there is no FRU template): formats of per unit EEPROM fields, switch
   board FRUs, SMBIOS fields, non I2C drivers, services, ASIC PCIe generation
   and PCI addresses, CPLD part numbers, SSD model, and overrides of generated
   rows. It is sourced last, so add to generated lists
   (`EEPROM_FIELDS="$EEPROM_FIELDS ..."`) instead of redefining them.
   `platforms/N7200_LD/platform.conf` is a complete example. A variant of
   the same hardware only needs its own generated files and a
   `platform.conf` sourcing the other one, see `platforms/N7210_LD`.

   Platforms that share a SKU (N7200_LD and N7210_LD are both HI194) are told
   apart by the product name, DMI `product_name` or else the hw-management
   `vpd_data`, so the directory must be named after the product.

3. Do not edit the generated files; regenerate them when the sheets change and
   put corrections in `platform.conf` (`I2C_DEVICES_EXTRA`,
   `I2C_DEVICES_EXCLUDE` or plain variable overrides).

## Adding a test

A test is `tests/NN-<id>.sh` with a `DESC` header and a `run_test` function.
It runs in a subshell after the config is loaded, and reports through the
library functions of `lib/bringup-lib.sh`:

```sh
# DESC: One line description shown by -l and in the logs
# TAGS: write          (optional: needs -w)

run_test()
{
	bu_section "Something"
	if [ "$(bu_read "$BU_HWM/config/foo")" = "$FOO_EXPECTED" ]; then
		bu_pass "foo is $FOO_EXPECTED"
	else
		bu_fail "foo is not $FOO_EXPECTED"
	fi
}
```

Read system files through `$BU_SYS`, `$BU_PROC`, `$BU_DEV`, `$BU_VARLOG` and
`$BU_HWM` (default `/sys`, `/proc`, `/dev`, `/var/log`,
`/var/run/hw-management`) so the suite can run against a copy of a system.
Keep to POSIX sh and to the tools busybox provides: no arrays or `[[ ]]`, no
`comm`, and remember that busybox awk reads numbers with a leading 0 as octal.

## N7200_LD open points

The N7200_LD config comes from `Portia_NE_V3000_B00_SMBIOS_I2C_Devices.xlsx`,
`Portia_MGMT_SW_RegMap_01.xlsx`, `Portia-Non-Expandable-FRU-ONIE_rev001.xlsx`,
`FruInfoEepromFormat_rev2.22.xlsx`, the schematics `Portia_MGMT_Schematics_602-9T750-0300-B00` and
`Portia_NEX_SWB_Schematics_602-9K51W-1000-B00`, and the HI194
hw-management-virtual data. To confirm on the first system:

- ASIC Quantum-5 (`15b3:d2fa`) per the HW_MGT_ID sheet, consistent with the
  switch board part `QM05-B00X22X-A1`.
- N7210_LD (Portia NEX surrogate) is generated from the same documents with
  `Portia-Non-Expandable-Surrogate-FRU-ONIE_rev001.xlsx`; it differs in the
  product name and in its Quantum-3 ASICs (`15b3:d2f4`, from the HW_MGT_ID
  sheet, the generator warns that the schematic shows the Quantum-5 part).
  Its `platform.conf` sources the N7200_LD one, so the open points below
  apply to both.
- From the schematics: ASIC PCIe x1, NVMe SSD x2, BMC present, and two
  management ports (CPU SGMII 0 and 1, routed through the backplane) on `amd-xgbe`; both
  must be enabled by the BIOS. The MGMT schematic is shared with the
  expandable system (8 ASIC links), the switch board decides.
- From the FRU template and `FruInfoEepromFormat_rev2.22.xlsx`: DMI type 1
  Product Name `N7200_LD`, type 1 and 2 Manufacturer `Nvidia` (matched
  exactly), SKU `HI194`, baseboard `VMOD0026`.
- ASIC order checked on hardware: on the current switch board revision the
  ASICs enumerate in the ASIC1 to ASIC4 order (the first revision had the
  reverse order), so `ASIC_PCI_ORDER=lspci`, as hw-management HI194 maps
  them.
- ASIC PCIe generation: Quantum-5 supports Gen4, its bring-up firmware
  starts at Gen1 and is raised to Gen4 once stable, so N7200_LD accepts
  Gen1 to Gen4 (`ASIC_PCIE_GEN_MAX=4`, `-D ASIC_PCIE_GEN=N` locks a step);
  the Quantum-3 surrogate, with mature firmware, must train at its maximum.
- Not in any document (marked `TODO` in `platform.conf`): the model string
  of the second SSD BOM alternative (`MD681GEFBC82` assumed).
- `bios_version.sh` prints `BIOS Version:`, `BIOS Release Date:` and `BIOS
  SubVersion:` lines (e.g. 5.13, 08/31/2026, 0ACTV_01.01.044); test 17
  requires a SubVersion, set `BIOS_SUBVERSION` to the release to lock it.
- First N7210_LD MGMT board run: MGMT CPLD part number 535, the mux channels
  and `bmc_present` 0 (active low, BMC present) confirmed. The SMBIOS BOM
  string of the BIOS matches the I2C table once its sheet was fixed (one
  GPIO expander less on the platform and on the switch board).
- First N7200_LD run (stage mgmt on a unit with SWB1 only): SWB1 CPLD part
  number 515 (version 0.3), MAC EEPROM, both management ports, BMC over
  usb0 with Redfish, SSD and BIOS 5.24 (`0ACUZ_01.00.014`) confirmed. Its
  SWB1 power converter (`xdpe1a2g7c` at 7-005c) reported pout2 13.8 and
  10.8 W for 12 V x 1.41-1.47 A (17 W), 22-36% apart; in the chipless run
  (`-D BOARDS_ABSENT=SWB2`) both outputs were within tolerance (17.8 and
  20.6 W). The SWB1 FRU serial is 14 digits (04960000000012), as on
  N6100_LD, not an MT one.
- First complete N7210_LD run (stage surrogate): 4 Quantum-3 ASICs at
  01:00.0, 02:00.0, 04:00.0 and 05:00.0 in lspci order, x1 Gen3, FW
  35.2020.2998; CPLDs 535 (1.5), 515 and 515 (0.3); SSD MD681GEEBC82. Both
  switch board FRUs report serial 65165180200001. Nothing answers at the
  switch board CPLD address of the I2C table (0x31); `i2cdetect` finds 0x32
  on every channel of both switch boards and not on the management ones, so
  `platform.conf` moves the CPLD rows to 12-0032 and 28-0032.
- The current switch board revision has no MCU; the I2C table strikes
  through the switch board MCUs (0x40), the cable cartridges (channels
  0x40-0x43), the BMC GPIO expanders and the second SPD (10-0053), which
  are left out. The MGMT MCU is not on a CPU bus.
- The management port MACs are checked against the ID/MAC EEPROM (M24128
  U57_1, CPU I2C3 at 0x50), MAC1 at offset 81 and MAC2 at 87 as
  `amd_xgbe_config_mac.sh` programs them on V3000 (`AMDI0010:03`).

## N7400_LD open points

The N7400_LD (Portia Expandable NPO, HI200, VMOD0026) has the N7200_LD
management board and CPLD register map and two switch boards with 4
Quantum-5 ASICs each. Its config comes from
`Portia_E_NPO_V3000_SMBIOS_I2C_Devices 3.xlsx`,
`Portia-Expandable-NPO-FRU-ONIE_rev001.xlsx`, the switch board schematic
`Portia_NPO_SWB_Schematics_602-9K57E-b0b0-B0B` and the N7200_LD register
map, FRU format workbook and management board schematic:

```sh
tools/gen-platform-config.py --i2c 'Portia_E_NPO_V3000_SMBIOS_I2C_Devices 3.xlsx' \
    --skip-desc 'Cartridge' \
    --regmap Portia_MGMT_SW_RegMap_01.xlsx \
    --hw-mgt-id FruInfoEepromFormat_rev2.22.xlsx \
    --schematic 'Portia_MGMT_Schematics_602-9T750-0300-B00 3.pdf' \
    --schematic 'Portia_NPO_SWB_Schematics_602-9K57E-b0b0-B0B 1.pdf' \
    --devtree-from-bom --mux-count 116 \
    --onie Portia-Expandable-NPO-FRU-ONIE_rev001.xlsx \
    --out platforms/N7400_LD
```

- The hw-management-virtual HI200 tarball is a mock (4 ASICs, N6100_LD
  style busses), so the devtree comes from the BOM string of the sheet with
  the HI200 `devtree.json` and the `pre_devtr_init` board config: 38
  devices, SWB2 at +64 busses for the VRs and power converters and +16 for
  the hotswap controller and the FRU EEPROM, as in the sheet.
- The `nvsw-host-nvl7` mux of HI200 has 116 channels (busses 4-119). The
  cable cartridge rows (channels 0x40-0x43, from the N7200_LD sheet) would
  fall on SWB2 NVS1 busses and hw-management has no cartridges on HI200;
  they are left out with `--skip-desc` (and are now struck through in the
  sheet, as are the MCUs and the second SPD).
- The register map is the N7200_LD one: `ASIC_NUM=8` is set in
  `platform.conf`. hw-management HI200 takes the ASICs in lspci order, not
  confirmed on hardware.
- N7410_LD (surrogate) is generated the same way with
  `Portia-Expandable-NPO-Surrogate-FRU-ONIE_rev001.xlsx` and
  `--out platforms/N7410_LD`; it differs in the product and platform names.
  The HW_MGT_ID sheet gives it Quantum-5 like N7400_LD, its `platform.conf`
  sets Quantum-3 (`15b3:d2f4`) and sources the N7400_LD one, so the open
  points apply to both.
- Same as N7200_LD, to confirm: MGMT CPLD 535, MAC EEPROM offsets 81 and
  87, ASIC PCIe x1, NVMe SSD x2, two management ports, BMC.
- Not in any document (`TODO` in `platform.conf`): system part number,
  switch board serial format and CPLD part numbers, ASIC PCI addresses,
  SSD model. The ASIC PCIe generation is handled as on N7200_LD (Gen1 to
  Gen4 on Quantum-5, the maximum on the surrogate).

## N7300_LD open points

The N7300_LD (Portia Expandable CPO, HI199, VMOD0026) has the N7200_LD
management board and CPLD register map and two CPO switch boards with 4
Quantum-5 ASICs and an ELS board each. Its config comes from
`Portia_E_CPO_V3000_SMBIOS_I2C_Devices_REV 0.2.xlsx`,
`Portia-Expandable-CPO-FRU-ONIE_rev001.xlsx`, the switch board schematic
`Portia_CPO_SWB_Schematics_602-9K57P-0100-A01` and the N7200_LD register
map, FRU format workbook and management board schematic:

```sh
tools/gen-platform-config.py \
    --i2c 'Portia_E_CPO_V3000_SMBIOS_I2C_Devices_REV 0.2.xlsx' \
    --regmap Portia_MGMT_SW_RegMap_01.xlsx \
    --hw-mgt-id FruInfoEepromFormat_rev2.22.xlsx \
    --schematic 'Portia_MGMT_Schematics_602-9T750-0300-B00 3.pdf' \
    --schematic Portia_CPO_SWB_Schematics_602-9K57P-0100-A01.pdf \
    --devtree-from-bom --mux-count 116 \
    --onie Portia-Expandable-CPO-FRU-ONIE_rev001.xlsx \
    --out platforms/N7300_LD
```

- The devtree comes from the BOM string of the sheet with the HI199
  `devtree.json` and the `pre_devtr_init` board config: 38 devices, SWB2
  at +64 busses for the VRs and +16 for the hotswap controller, the FRU
  EEPROM and the three high voltage bucks (busses 15-17, SWB2 31-33), which
  have their own channels unlike on N7400_LD. `platform.conf` checks
  `config/swb_brd_pwr_conv_bus_offset` 16.
- The `nvsw-host-nvl7` mux has 116 channels (busses 4-119), as on HI200.
  The sheet has no cable cartridge rows.
- The sheet strikes through the switch board MCUs, the BMC GPIO expanders
  and the second SPD, which are left out. Each switch board has an ELS
  board with a MAX1363 eFuse
  current A2D at 0x34 (busses 17 and 33). hw-management creates no client
  for the A2D, it is probed. The fiber temperature header J15 is not
  stuffed and left out.
- The register map is the N7200_LD one: `ASIC_NUM=8` is set in
  `platform.conf`. hw-management HI199 takes the ASICs in lspci order, not
  confirmed on hardware. The FRU template has no surrogate product.
- Same as N7200_LD, to confirm: MGMT CPLD 535, MAC EEPROM offsets 81 and
  87, ASIC PCIe x1, NVMe SSD x2, two management ports, BMC.
- Not in any document (`TODO` in `platform.conf`): system part number,
  switch board serial format and CPLD part numbers, ASIC PCI addresses,
  SSD model. The ASIC PCIe generation is handled as on N7200_LD (Gen1 to
  Gen4).

## N6100_LD open points

The N6100_LD (Rosalind NSO, HI180, VMOD0023) config comes from
`Rosalind_I2C_Devices_SW.xlsx`, `Rosalind_SW_RegMap_04.xlsx`,
`Rosalind-NSO144-C03R-FRU-ONIE_rev001.xlsx`,
`FruInfoEepromFormat_rev2.22.xlsx` and the schematics
`Rosalind_MGMT_Schematics_602-9T500-0200-B00` and
`Rosalind_SWB_C06_Schematics_602-9K42W-1306-C06`:

```sh
tools/gen-platform-config.py --i2c Rosalind_I2C_Devices_SW.xlsx \
    --regmap Rosalind_SW_RegMap_04.xlsx \
    --onie Rosalind-NSO144-C03R-FRU-ONIE_rev001.xlsx \
    --hw-mgt-id FruInfoEepromFormat_rev2.22.xlsx \
    --schematic Rosalind_MGMT_Schematics_602-9T500-0200-B00.pdf \
    --schematic Rosalind_SWB_C06_Schematics_602-9K42W-1306-C06_SWB.pdf \
    --devtree-from-bom \
    --bom 'V0-L*EgEiFcGbGbRiRaSbT0XbCb-S*EiFcGbGbGeHcOfOfRmRmRmRmRmRmRmRmRmRmRmRmRmRmRmRmXe' \
    --mux-parent 0 --mux-addr none --mux-first-bus 5 --mux-count 67 \
    --board '^(CPU|MEM|MGMT)\b|VPD=MGMT' --board '.=SWB' \
    --out platforms/N6100_LD
```

- The mux is the `i2c-mux-reg` device of `nvsw-host-l1`: channels 1-67 of
  i2c-0 at i2c-5..71, selected through an LPC register, no I2C client.
- The devtree is the one hw-management builds from the BOM string, with
  the AMD SNW CPU type (`cpu_type` 0x171 in the HI180 mock, DDR4); the
  HI180 virtual tarball is stale.
- The I2C table holds for N6100_LD and its N6150_LD surrogate; its MPNs
  are the surrogate ones (Quantum-3 debug ports, MACHXO3D CPLDs), which are
  probed, not bound.
- It has no Location column: the boards come from `--board`, matching the
  `L*` (MGMT) and `S*` (SWB) parts of the BOM string. The PDB hotswap and
  converters and the cable cartridges are on SWB.
- The register map names a third, reserved, CPLD (left out) and 6 leakage
  inputs; the host sees the A2D interrupts of the MGMT and SWB leakage
  sensors only (`leakage1`/`leakage2`), `LEAKAGE_NUM=2` in `platform.conf`.
- From the schematics: ASIC PCIe x2, NVMe x4, two management ports (SoC
  XGBE0 and XGBE1 to 1G PHYs), BMC present over USB, `bmc_present` 0 with a
  BMC (active low `GP_BMC_SOC_PRESENT_STRAP_L`), Quantum-4 `15b3:d2f8`
  (`mt54008` in `mst status`).
- Not in any document (`TODO` in `platform.conf`): the system part number
  format, ASIC PCI addresses (a first unit: ASIC1 03:00.0, ASIC2 01:00.0,
  ASIC3 04:00.0, ASIC4 05:00.0), SSD model.
- First N6100_LD run (stage mgmt on a complete system): CPLD part numbers
  472 (MGMT) and 450 (SWB), the mux, `bmc_present`, drivers, services and
  LEDs confirmed.
- The BOM string is the one of the BIOS of that unit (`--bom`): the one of
  the I2C table is outdated. It has the ASIC VRs as `Rj` (mp29816, the
  fourth at 0x6E) where the system has `Rm` (mp29816-6x, the fourth at
  0x69), and other GPIO expander, EROT, oscillator and RTC codes. The four
  VR rows take the 0x69 of the devtree (noted in `i2c.conf`). Drop `--bom`
  once the sheet is updated.
- First full stage run, same unit: ASIC links x2 Gen3 and the ASIC PCI order
  confirmed, the switch board FRU serial is 14 digits (not an MT one), the
  DIMM jc42 sensors are on I2C2 (in `platform.conf`, the sheet has them on
  "I2C0 & I2C2"). ASIC4 ran FW 41.2018.1264, the other three 41.2018.0514.
- The management port MACs (3c:8b:6e:12:21:2e/2f on the first unit) are
  not ONIE ones: they are kept in the MAC/ID EEPROM of the I2C table
  (BR24G128 U57 at 0x50), which hw-management does not expose. Test
  mgmt_eth reads MAC1 and MAC2 where `amd_xgbe_config_mac.sh` programs
  them on the SNW SoC I2C5 (`AMDI0010:05`, offsets 77 and 83), with
  `i2ctransfer` as no driver is bound. The schematic has a CPLD-enabled
  switch on that path (`I2C5_SOC_SPST_EN`).
- No N6150_LD platform yet, so stage surrogate is not supported.

## N6164_LD open points

The N6164_LD (Kessel, HI196, VMOD0023) is an N6100_LD without the cable
cartridges and the leakage sensors: same management and switch boards and
CPLD register map. Its config comes from the N6100_LD documents with
`Kessel-FRU-ONIE_rev001.xlsx`; hw-management supports HI196 on the
`n6164_bu` branch, so the devtree comes from its scripts (`--hwm-script`):

```sh
tools/gen-platform-config.py --i2c Rosalind_I2C_Devices_SW.xlsx \
    --skip-desc Cartridge \
    --regmap Rosalind_SW_RegMap_04.xlsx \
    --onie Kessel-FRU-ONIE_rev001.xlsx \
    --hw-mgt-id FruInfoEepromFormat_rev2.22.xlsx \
    --schematic Rosalind_MGMT_Schematics_602-9T500-0200-B00.pdf \
    --schematic Rosalind_SWB_C06_Schematics_602-9K42W-1306-C06_SWB.pdf \
    --devtree-from-bom \
    --bom 'V0-L*EgEiFcGbGbRiRaSbT0XbCb-S*EiFcGbGbGeHcOfOfRmRmRmRmRmRmRmRmRmRmRmRmRmRmRmRmXe' \
    --hwm-script <n6164_bu>/usr/usr/bin/hw-management.sh \
    --mux-parent 0 --mux-addr none --mux-first-bus 5 --mux-count 67 \
    --board '^(CPU|MEM|MGMT)\b|VPD=MGMT' --board '.=SWB' \
    --out platforms/N6164_LD
```

- The I2C table is the N6100_LD one; its cartridge EEPROM rows (0x50 and
  0x51 on channels 64-67) are left out with `--skip-desc`, as hw-management
  HI196 creates no cartridge device. The other 32 devices match N6100_LD.
- `platform.conf` sources the N6100_LD one, so its open points apply, and
  sets the differences: platform driver `nvsw-host-nvl6` (DMI HI196),
  `config/cartridge_counter` 0 and `LEAKAGE_NUM=0` (`leakage_counter`).
- The BOM string is the N6100_LD unit one, to replace by the one of the
  first N6164_LD (`dmidecode -s system-version`).
- No surrogate in the HW_MGT_ID sheet, stage surrogate is not supported.

## N6350_LD open points

The N6350_LD (Belmont CPO, HI204, VMOD0023) has the N6100_LD management
board and CPLD register map and its own switch board with one Quantum-4.
Its config comes from `Belmont_I2C_Devices_SW_REV01.xlsx`,
`Belmont-CPO-FRU-ONIE_rev002.xlsx`, the switch board schematic
`Belmont_SBW602-9T973-0100-A00` and the N6100_LD register map, FRU format
workbook and management board schematic:

```sh
tools/gen-platform-config.py --i2c Belmont_I2C_Devices_SW_REV01.xlsx \
    --skip-notes '^NA$' \
    --regmap Rosalind_SW_RegMap_04.xlsx \
    --onie Belmont-CPO-FRU-ONIE_rev002.xlsx \
    --hw-mgt-id FruInfoEepromFormat_rev2.22.xlsx \
    --schematic Rosalind_MGMT_Schematics_602-9T500-0200-B00.pdf \
    --schematic 'Belmont_SBW602-9T973-0100-A00 1.pdf' \
    --devtree-from-bom \
    --bom 'V0-L*EgEiFcGbGbRiRaSbT0XbCb-S*EiFcRjRjRjRmRj' \
    --mux-parent 0 --mux-addr none --mux-first-bus 5 --mux-count 67 \
    --out platforms/N6350_LD
```

- The I2C table is the Rosalind surrogate one with the Belmont rows added
  (Location set, notes "same as rosalind" or "new"); the rows noted "NA"
  (NVS2-4 debug ports and VRs, PDB, cartridges, MCU2, SWB A2D) are not on
  Belmont and are left out with `--skip-notes`.
- The SMBIOS sheet has no Belmont BOM string (its strings are the Rosalind
  ones). The `--bom` one is the N6100_LD management board part and the
  switch board as the HI204 devtree has it: SWB FRU EEPROM, CPLD and five
  MP29816 VRs, the fourth `Rm` (0x69). Replace it by the one of the first
  unit (`dmidecode -s system-version`).
- The fifth VR is at "0x6D (check if to change to 0x6A)" in the sheet and
  at 0x6a in the hw-management devtree (voltmon5); `i2c.conf` uses 0x6a.
- The PSU (PMBus 0x59, FRU EEPROM 0x51 on mux channel 3) is connected
  statically by hw-management as `dps460` (`pmbus` driver); its EEPROM is
  connected by the psu hwmon handler, `platform.conf` adds it as a 24c02.
- The register map is the Rosalind one: `ASIC_NUM=1` and `LEAKAGE_NUM=0`
  (no leakage net on the switch board, hw-management HI204 has none) are
  set in `platform.conf`. The schematic terminates the ASIC2-4 PCIe nets of
  the management board connector, ASIC1 has 2 lanes.
- N6360_LD (Belmont NPO) is the same hardware and SKU, generated with
  `Belmont-NPO-FRU-ONIE_rev002.xlsx` and `--out platforms/N6360_LD`; its
  template differs in the product and platform names and SYS_DISPLAY
  (`NVL_SW_NPO`). Its `platform.conf` sources the N6350_LD one, so the
  open points of N6350_LD apply to both.
- First unit (full stage): the hardware matches the config. Mux channels
  1-67, jc42 on I2C2, MGMT CPLD 472, MAC EEPROM offsets 77 and 83 as on
  N6100_LD; switch board CPLD PN 600 v0.2, ASIC at 02:00.0 (x2 Gen3), PSU
  at 7/0x59 with its EEPROM as `psu1_info`. Its ONIE EEPROM held N6100_LD
  content, its switch board FRU EEPROM was blank, its BIOS (01.01.030)
  reported the Rosalind BOM string and its ASIC had an engineering firmware
  (41_2020_7002-010). Its platform driver is `nvsw_host_nvl6`, not the
  `nvsw_host_l1` of N6100_LD; test 03 names the module of each platform
  driver.
- Not in any document (`TODO` in `platform.conf`): system part number and
  switch board serial formats.
