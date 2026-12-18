#!/usr/bin/env python3
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
"""Generate the bring-up configuration of a platform from the HW team sheets.

Inputs:
  --i2c      system I2C table (xlsx): one row per device with the CPU bus, the
             mux channel ("0xDB value"), the slave address and the MPN. An
             optional "SMBIOS*" sheet provides the BOM string, and devices
             it notes as not connected to the CPU are skipped, as are rows
             whose notes match --skip-notes or whose description matches
             --skip-desc. Without a Location column the
             boards come from --board.
  --regmap   CPLD register map (xlsx): CPLD, ASIC, PSU, fan and leakage
             counts, LEDs and their colors, ONIE EEPROM write protection.
  --devtree  hw-management devtree of the system, the flat "type addr bus
             label" list of /var/run/hw-management/config/devtree, or a
             hw-management-virtual tarball holding it. Provides the labels
             and tells which devices hw-management instantiates.
  --devtree-from-bom  instead of --devtree: the devtree hw-management
             builds from the BOM string of the I2C table
             (hw-management-devtree.sh in simulation mode, SKU and VMOD of
             --hw-mgt-id, --cpu-type, the SKU devtree.json of
             hw-management-cfg and the board config of pre_devtr_init in
             hw-management.sh), plus the static tables hw-management.sh
             adds for the SKU.
  --bom      BOM string of the system, e.g. read from a unit with
             dmidecode -s system-version, when the SMBIOS sheet is outdated.
             It replaces the sheet one for SMBIOS_BOM and --devtree-from-bom.
             A row missing from the devtree takes the address of the single
             devtree device of its type on its bus that no row covers.
  --onie     ONIE EEPROM FRU template (xlsx or xls): one row per field with
             its offset, size, value and format. Fields with a value are
             fixed, fields with a "%" format are filled per unit. Sample
             images built from it are decoded by hw-management-vpd-parser.py
             (--vpd-parser) to learn how hw-management reports each field.
  --hw-mgt-id FRU EEPROM format workbook (FruInfoEepromFormat xlsx): the row
             of the template Product Name in its HW_MGT_ID sheet gives the
             VMOD (DMI baseboard name) and the switch ASIC family, and
             cross-checks HW_MGT_ID and SKU. Needs --onie.
  --schematic board schematic PDF, repeated for each board (needs pdftotext).
             The net names give the PCIe lanes of the ASICs and the NVMe
             SSD, the CPU SGMII ports and the BMC links; the ASIC MPN gives
             the PCI device id, looked up in hw-management.sh (--hwm-script).
             With several boards the smallest lane count and the SGMII
             ports routed on all of them are used.

Outputs, in --out (the platform directory):
  i2c.conf       I2C_NATIVE_BUSES, I2C_MUXES, I2C_DEVICES, I2C_DRIVERS,
                 BOARDS, SMBIOS_BOM
  regmap.conf    CPLD_NUM, CPLD_BOARDS, ASIC_NUM, PSU_NUM, FAN_NUM,
                 LEAKAGE_NUM, LEDS, ONIE_EEPROM_WP_ATTR
  eeprom.conf    ONIE_LAYOUT, ONIE_TLV_REQUIRED, EEPROM_FIELDS (vpd_data),
                 PLATFORM_SKUS, SMBIOS_FIELDS (DMI product name, manufacturers,
                 SKU, VMOD), PLATFORM_SURROGATE / PLATFORM_SURROGATE_FOR.
                 The ONIE version TLV is written by ONIE: its value is per
                 unit and the layout stops checking offsets at it.
  schematic.conf ASIC_PCIE_WIDTH, SSD_PCIE_WIDTH, ETH_MGMT_NUM, BMC_PRESENT,
                 BMC_PRESENT_ATTR, ASIC_PCI_IDS, with the nets they come from
                 as comments

The generated files are not meant to be edited; corrections go to
platform.conf (I2C_DEVICES_EXTRA, I2C_DEVICES_EXCLUDE or plain overrides).

The mux layout is a property of the platform driver, not of the sheet, so
it is given on the command line (see --mux-*; --mux-addr none for an
i2c-mux-reg mux without an I2C client).
"""

import argparse
import datetime
import fnmatch
import os
import re
import shlex
import subprocess
import sys
import tarfile
import tempfile
import zlib

try:
    import openpyxl
except ImportError:
    sys.exit("openpyxl is required: pip3 install openpyxl")

# MPN (regex on the upper case MPN) -> kernel device description.
#   types  list of (i2c client name, driver); driver "-" means no driver
#   kind   client: hw-mgmt instantiates a kernel device
#          noclient: no kernel device, presence checked by probing
#   flags  extra flags for the bring-up config (board=NAME is added from the
#          location column of the sheet)
MPN_MAP = [
    (r"^MP2845", [("mp2845", "mp2845")], "client", "hwmon"),
    (r"^MP2855", [("mp2855", "mp2855")], "client", "hwmon"),
    (r"^MP2975", [("mp2975", "mp2975")], "client", "hwmon"),
    (r"^MP29502", [("mp29502", "mp29502")], "client", "hwmon"),
    (r"^RAA228004", [("raa228004", "isl68137")], "client", "hwmon"),
    (r"^TMP102", [("tmp102", "tmp102")], "client", "hwmon"),
    (r"^MP29816", [("mp29816", "mp2869")], "client", "hwmon"),
    (r"^MP2891", [("mp2891", "mp2891")], "client", "hwmon"),
    (r"^XDPE1A2G7B", [("xdpe1a2g7b", "xdpe1a2g7b")], "client", "hwmon"),
    (r"^XDPE1A2G7C", [("xdpe1a2g7c", "xdpe1a2g7b")], "client", "hwmon"),
    (r"^LM5066I", [("lm5066i", "lm25066")], "client", "hwmon"),
    (r"^MP5926", [("mp5926", "mp5926")], "client", "hwmon"),
    (r"^SPD5118", [("spd5118", "spd5118")], "client", "hwmon"),
    (r"^DPS460", [("dps460", "pmbus")], "client", "hwmon"),
    (r"^(GT|AT|M)?24C?512", [("24c512", "at24")], "client", "eeprom"),
    (r"^(GT|AT|M)?24C?256", [("24c256", "at24")], "client", "eeprom"),
    (r"^(GT|AT|M)?24C?128", [("24c128", "at24")], "client", "eeprom"),
    (r"^(GT|AT|M)?24C?64", [("24c64", "at24")], "client", "eeprom"),
    (r"^(GT|AT|M)?24C?02", [("24c02", "at24")], "client", "eeprom"),
    (r"^PCF85053", [], "noclient", "probe"),
    (r"^LFMXO|^LCMXO|^MACHX[O0]", [], "noclient", "probe"),
    (r"^CEC17", [], "noclient", "optional"),
    (r"^MCXN", [], "noclient", "probe"),
    (r"^LMKDB", [], "noclient", "probe"),
    (r"^PCAL6524", [], "noclient", "probe"),
    (r"^MAX1363", [], "noclient", "probe"),
    (r"^QTM|^QUANTUM", [], "noclient", "optional"),
]

# Drivers built on the PMBus core module.
PMBUS_DRIVERS = {"mp2845", "mp2855", "mp2975", "mp29502", "isl68137", "mp2869", "mp2891",
                 "xdpe1a2g7b", "lm25066", "mp5926", "pmbus"}

LED_NAMES = {"power": "power", "fault": "status", "uid": "uid"}
LED_COLORS = [("green", "green"), ("yellow", "amber"), ("amber", "amber"),
              ("blue", "blue"), ("red", "red"), ("orange", "orange")]


def cell(v):
    if v is None:
        return ""
    return re.sub(r"\s+", " ", str(v)).strip()


def is_na(v):
    return v == "" or v.upper() in ("NA", "N/A", "-")


def parse_int(v):
    v = v.strip()
    try:
        return int(v, 16) if v.lower().startswith("0x") else int(v)
    except ValueError:
        return None


def mpn_info(mpn):
    up = mpn.upper().replace(" ", "")
    for pat, types, kind, flags in MPN_MAP:
        if re.search(pat, up):
            return types, kind, flags
    return None


def type_info(dtype):
    """mpn_info of the hw-management device type, for rows without an MPN."""
    for _, types, kind, flags in MPN_MAP:
        if any(t == dtype for t, _ in types):
            return [t for t in types if t[0] == dtype], kind, flags
    return None


def load_devtree(path):
    """Return {(bus, addr): (type, label)} from a flat devtree or a tarball."""
    if not path:
        return {}
    if tarfile.is_tarfile(path):
        with tarfile.open(path) as tf:
            member = next((m for m in tf.getmembers()
                           if m.name.endswith("config/devtree")), None)
            if member is None:
                sys.exit("%s: no config/devtree inside" % path)
            text = tf.extractfile(member).read().decode()
    else:
        with open(path) as f:
            text = f.read()
    return parse_devtree(text)


DEVTREE_SIM = r'''
cd "$1" || exit 1
. ./hw-management-helpers.sh >/dev/null 2>&1
. <(sed "s|/etc/hw-management-cfg/|$7/|g" ./hw-management-devtree.sh)
log_info() { :; }
log_err() { echo "$*" >&2; }
config_path=$2
devtree_json_parser=$1/hw-management-devtree-json-parser.py
sku_file=$2/sku; echo "$4" > "$sku_file"
board_type_file=$2/vmod; echo "$5" > "$board_type_file"
system_ver_file=$2/ver; echo "$3" > "$system_ver_file"
eval "cpu_type=\$$6"
[ -n "$cpu_type" ] || { echo "unknown CPU type $6" >&2; exit 1; }
board_type=$5; sku=$4
devtr_check_smbios_device_description "$3" 0 "" "$5" "$4" "$2/devtree" "$cpu_type"
'''


def hwm_sku_tables(hwm_sh, sku):
    """Words of the connect tables hw-management.sh appends to the devtree
    file for the SKU (echo -n "${table[@]}" >> "$devtree_file" in the case
    branch of the SKU)."""
    with open(hwm_sh) as f:
        text = f.read()
    arrays = {m.group(1): re.sub(r'\\\n|["\']', " ", m.group(2)).split()
              for m in re.finditer(r"(?m)^(\w+)=\(([^)]*)\)", text)}
    words, names, in_case = [], [], False
    for line in text.splitlines():
        m = re.match(r"^\s*([^\s()#]+)\)\s*$", line)
        if m:
            in_case = sku in m.group(1).split("|")
        elif in_case and re.match(r"^\s*;;", line):
            in_case = False
        elif in_case:
            m = re.search(r'echo -n "\$\{(\w+)\[@\]\}" >> "\$devtree_file"', line)
            if m and m.group(1) in arrays:
                names.append(m.group(1))
                words.extend(arrays[m.group(1)])
    return words, names


def hwm_pre_devtr_config(hwm_sh, vmod, sku):
    """{config file: value} pre_devtr_init of hw-management.sh writes for the
    board type and SKU before the devtree is built (number of switch boards,
    their bus offsets...). Only numeric values are taken."""
    with open(hwm_sh) as f:
        text = f.read()
    m = re.search(r"(?ms)^pre_devtr_init\(\)\n\{\n(.*?)^\}", text)
    if not m:
        return {}
    out, board, sub = {}, False, None
    for line in m.group(1).splitlines():
        tabs = len(line) - len(line.lstrip("\t"))
        c = re.match(r"^\s*([^\s()#]+)\)\s*$", line)
        if c:
            pats = c.group(1).split("|")
            if tabs == 1:
                board, sub = any(fnmatch.fnmatchcase(vmod, p) for p in pats), None
            elif tabs == 2 and board:
                sub = any(fnmatch.fnmatchcase(sku, p) for p in pats)
            continue
        e = re.match(r'^\s*echo\s+(\d+)\s*>\s*"?\$config_path"?/(\w+)\s*$', line)
        if e and board and sub is not False:
            out[e.group(2)] = e.group(1)
    return out


def devtree_from_bom(args, bom, hw):
    """Flat devtree hw-management builds from the BOM string: the SMBIOS BOM
    decoder of hw-management-devtree.sh in simulation mode, with the SKU
    devtree JSON of hw-management-cfg and the board config of pre_devtr_init,
    plus the static tables hw-management.sh adds for the SKU."""
    bindir = os.path.dirname(args.hwm_script)
    cfgdir = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(bindir))),
                          "etc", "hw-management-cfg")
    vmod = "VMOD%04d" % hw["vmod"]
    with tempfile.TemporaryDirectory() as tmp:
        for name, val in hwm_pre_devtr_config(args.hwm_script, vmod, hw["sku"]).items():
            with open(os.path.join(tmp, name), "w") as f:
                f.write(val + "\n")
        r = subprocess.run(["bash", "-c", DEVTREE_SIM, "devtree-sim", bindir, tmp, bom,
                            hw["sku"], vmod, args.cpu_type, cfgdir],
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True)
        path = os.path.join(tmp, "devtree")
        if r.returncode or not os.path.exists(path):
            sys.exit("hw-management-devtree.sh simulation of %s for %s %s failed (rc %d): %s"
                     % (bom, hw["sku"], vmod, r.returncode, (r.stderr or r.stdout).strip()))
        with open(path) as f:
            words = f.read().split()
    extra, names = hwm_sku_tables(args.hwm_script, hw["sku"])
    text = " ".join(words + extra)
    src = "hw-management-devtree.sh BOM %s, %s %s, %s" % (bom, hw["sku"], vmod, args.cpu_type)
    if names:
        src += ", hw-management.sh %s" % " ".join(names)
    return text, src


def parse_devtree(text):
    words = text.split()
    dt = {}
    for i in range(0, len(words) - 3, 4):
        typ, addr, bus, label = words[i:i + 4]
        dt[(int(bus), int(addr, 16))] = (typ, label)
    return dt


def find_header(ws, required):
    for row in ws.iter_rows(min_row=1, max_row=20):
        names = [cell(c.value).lower() for c in row]
        if all(any(r in n for n in names) for r in required):
            return row[0].row, names
    return None, None


def col(names, *keys):
    for k in keys:
        for i, n in enumerate(names):
            if n.startswith(k):
                return i
    return None


#-----------------------------------------------------------------------------
# I2C table
#-----------------------------------------------------------------------------
NO_CPU_NOTES = r"(?i)not connected to (the )?cpu|not used by sw|cpu does not communicate"


def norm(s):
    return re.sub(r"\s+", " ", s).strip().lower()


def smbios_sheets(wb):
    """The SMBIOS sheets of the I2C table, e.g. "SMBIOS" or "SMBIOS_STRING"."""
    return [wb[n] for n in wb.sheetnames if n.upper().startswith("SMBIOS")]


def smbios_no_cpu(wb):
    """{description: note} of the SMBIOS sheet device breakdown rows that
    the CPU does not access."""
    out = {}
    for ws in smbios_sheets(wb):
        out.update(smbios_no_cpu_sheet(ws))
    return out


def smbios_bom(wb):
    """The BOM string ("V0-L*...") of the SMBIOS sheets."""
    for ws in smbios_sheets(wb):
        for r in ws.iter_rows(values_only=True):
            for x in r:
                s = cell(x)
                if re.match(r"^V\d+-\w", s):
                    return s
    return ""


def smbios_no_cpu_sheet(ws):
    out = {}
    c_desc = None
    for r in ws.iter_rows(values_only=True):
        v = [cell(x) for x in r]
        names = [x.lower() for x in v]
        if "description" in names and any(n.startswith("i2c bus") for n in names):
            c_desc = names.index("description")
            continue
        if c_desc is None or c_desc >= len(v) or not v[c_desc]:
            continue
        note = next((x for x in v if re.search(NO_CPU_NOTES, x)), None)
        if note:
            out[norm(v[c_desc])] = note
    return out

def parse_i2c(args, dt):
    wb = openpyxl.load_workbook(args.i2c, data_only=True)
    ws = None
    for w in wb.worksheets:
        hrow, names = find_header(w, ["cpu i2c bus", "slave address"])
        if hrow:
            ws = w
            break
    if ws is None:
        sys.exit("%s: no sheet with 'CPU I2C bus' and 'I2C slave address' columns" % args.i2c)

    c_desc = col(names, "description")
    c_loc = col(names, "location")
    c_chan = col(names, "0xdb")
    c_bus = col(names, "cpu i2c bus")
    c_dev = col(names, "main device")
    c_addr = col(names, "i2c slave address")
    c_alt = col(names, "alternate device")
    c_alt_addr = col(names, "i2c address of alt")
    c_mpn = col(names, "mpn")
    c_ref = col(names, "refdes")
    c_notes = col(names, "notes")
    # The second "Description" column names the function of the device.
    c_func = next((i for i, n in enumerate(names) if n.startswith("description") and i != c_desc), c_desc)

    mux_first = args.mux_first_chan
    mux_last = mux_first + args.mux_count - 1
    rows = []
    skipped = []
    alt_notes = []
    # Without a Location column the board of a row comes from --board.
    boards = [] if c_loc is not None else [
        (b.rpartition("=")[0], b.rpartition("=")[2].upper()) for b in args.board]
    no_cpu = smbios_no_cpu(wb)
    native = set()
    prev = {"desc": "", "loc": "", "chan": "", "bus": ""}

    for r in ws.iter_rows(min_row=hrow + 1):
        v = [cell(x.value) for x in r]
        if not any(v):
            continue
        g = lambda i: v[i] if i is not None and i < len(v) else ""
        # A device removed from the board is struck through: its description,
        # or the main device of a continuation row.
        c_key = c_desc if g(c_desc) else c_dev
        struck = c_key is not None and c_key < len(r) and v[c_key] != "" and \
            bool(getattr(r[c_key], "font", None) and r[c_key].font.strike)
        desc, func = g(c_desc), g(c_func)
        mpn = g(c_mpn) or g(c_dev)
        if desc == "":
            # Continuation row of the previous group.
            desc = prev["desc"]
            loc, chan, bus = g(c_loc) or prev["loc"], prev["chan"], prev["bus"]
        else:
            loc, chan, bus = g(c_loc), g(c_chan), g(c_bus)
            if chan == "" and bus != "" and bus == prev["bus"]:
                chan = prev["chan"]
        prev = {"desc": desc, "loc": loc, "chan": chan, "bus": bus}
        name = "%s%s" % (desc, " / " + func if func and func != desc else "")
        what = "%s (%s%s%s)" % (name, loc, ", " + mpn if mpn else "",
                               ", " + g(c_ref) if g(c_ref) else "")
        if struck:
            skipped.append("%s: struck through in the sheet" % what)
            continue
        if args.skip_notes and re.search(args.skip_notes, g(c_notes)):
            skipped.append("%s: not on the system, notes '%s'" % (what, g(c_notes)))
            continue
        if args.skip_desc and re.search(args.skip_desc, name):
            skipped.append("%s: not on the system, --skip-desc" % what)
            continue

        m = re.match(r"(?i)^I2C(\d+)$", bus)
        if not m:
            if len(re.findall(r"(?i)\bI2C\d+\b", bus)) > 1:
                skipped.append("%s: on several CPU I2C buses ('%s')" % (what, bus))
            else:
                skipped.append("%s: not on a CPU I2C bus" % what)
            continue
        if re.search(r"(?i)\bnot assembled\b", g(c_notes)):
            skipped.append("%s: notes say '%s'" % (what, g(c_notes)))
            continue
        if re.search(r"(?i)\bno[ -]?stuff\b", g(c_dev)):
            skipped.append("%s: main device '%s'" % (what, g(c_dev)))
            continue
        if norm(desc) in no_cpu:
            skipped.append("%s: SMBIOS sheet says '%s'" % (what, no_cpu[norm(desc)]))
            continue
        cpu_bus = int(m.group(1)) + args.native_bus_offset
        # "0x6D / (check if to change to 0x6A)": the remark is not an address.
        addrs = [a for a in re.split(r"[/,\s]+", re.sub(r"\([^)]*\)", " ", g(c_addr))) if a]
        addrs = [parse_int(a) for a in addrs]
        if not addrs or None in addrs:
            skipped.append("%s: address '%s' unknown" % (what, g(c_addr)))
            continue

        if cpu_bus == args.mux_parent and not is_na(chan):
            ch = parse_int(chan)
            if ch is None or ch < mux_first or ch > mux_last:
                skipped.append("%s: mux channel '%s' outside %d..%d" % (what, chan, mux_first, mux_last))
                continue
            bus_nr = args.mux_first_bus + ch - mux_first
            via = "mux channel %d" % ch
        else:
            bus_nr = cpu_bus
            native.add(cpu_bus)
            via = "CPU I2C%s" % m.group(1)

        if not loc:
            loc = next((b for pat, b in boards if re.search(pat, "%s %s" % (name, mpn))), "")
            if loc:
                what = what.replace("(", "(%s" % loc, 1)
        alts = []
        alt_addr = g(c_alt_addr)
        alt_moved = [parse_int(a) for a in re.split(r"[/,&\s]+", alt_addr) if a]
        alt_moved = alt_moved and None not in alt_moved and not set(alt_moved) & set(addrs)
        for a in re.split(r"[/\s]+", g(c_alt)):
            if a and not is_na(a):
                ai = mpn_info(a)
                if ai and alt_moved:
                    alt_notes.append("%s: alternate %s at %s, not at the address of the main device"
                                     % (what, a, alt_addr))
                elif ai:
                    alts.extend(t for t in ai[0] if t not in alts)
        for addr in addrs:
            row = {"bus": bus_nr, "addr": addr, "what": what, "via": via}
            dte = dt.get((bus_nr, addr))
            info = mpn_info(mpn) if mpn else type_info(dte[0]) if dte else None
            if bus_nr == args.mux_parent and addr == args.mux_addr:
                row.update(types="%s=-" % args.mux_name, label="mux", flags="")
            elif info is None:
                row.update(types="*", label=dte[1] if dte else "-", flags="optional")
                row["note"] = ("MPN '%s' not in the generator table" % mpn if mpn
                               else "no MPN and not in the hw-management devtree")
            else:
                types, kind, flags = info
                pairs = list(types) + [t for t in alts if t not in types]
                if dte and dte[0] not in [t[0] for t in pairs]:
                    pairs.insert(0, (dte[0], "*"))
                if dte:
                    # The instantiated type first.
                    pairs.sort(key=lambda t: t[0] != dte[0])
                tstr = " ".join("%s=%s" % t for t in pairs) or "-"
                fl = [f for f in flags.split(",") if f]
                if kind == "noclient":
                    fl.insert(0, "noclient")
                elif not dte:
                    fl.append("optional")
                    row["note"] = "not in the hw-management devtree"
                row.update(types=tstr, label=dte[1] if dte else "-", flags=",".join(fl))
            if loc:
                row["flags"] = ",".join([f for f in row["flags"].split(",") if f]
                                        + ["board=" + re.sub(r"\W+", "", loc).upper()])
            rows.append(row)

    # A row missing from the devtree while the devtree has a device of one of
    # its types on the same bus that no row covers: the sheet address is
    # outdated, the devtree one is what hw-management instantiates.
    taken = {(r["bus"], r["addr"]) for r in rows}
    for r in rows:
        if r.get("note") != "not in the hw-management devtree":
            continue
        types = [t.partition("=")[0] for t in r["types"].split()]
        free = [k for k in sorted(dt) if k[0] == r["bus"] and k not in taken and dt[k][0] in types]
        if len(free) != 1:
            continue
        k = free[0]
        pairs = sorted(r["types"].split(), key=lambda t: t.partition("=")[0] != dt[k][0])
        r.update(addr=k[1], types=" ".join(pairs), label=dt[k][1],
                 flags=",".join(f for f in r["flags"].split(",") if f != "optional"),
                 note="at 0x%02x in the sheet, 0x%02x in the hw-management devtree" % (r["addr"], k[1]))
        taken.add(k)

    if args.board and c_loc is not None:
        print("warning: --board ignored, %s has a Location column" % args.i2c, file=sys.stderr)
    return rows, skipped + alt_notes, sorted(native), args.bom or smbios_bom(wb)


#-----------------------------------------------------------------------------
# Register map
#-----------------------------------------------------------------------------
def parse_regmap(path):
    wb = openpyxl.load_workbook(path, data_only=True)
    ws = None
    for w in wb.worksheets:
        hrow, names = find_header(w, ["register name", "located in cpld", "default"])
        if hrow:
            ws = w
            break
    if ws is None:
        sys.exit("%s: no sheet with 'Register name', 'Located in CPLD#' and 'Default' columns" % path)
    c_name = col(names, "register name")
    c_loc = col(names, "located in cpld")
    c_grp = col(names, "register group", "register / group")
    c_b7 = col(names, "bit7")
    c_def = col(names, "default")
    c_rem = col(names, "remarks")

    regs = []
    for r in ws.iter_rows(min_row=hrow + 1, values_only=True):
        v = [cell(x) for x in r]
        if not any(v) or c_name >= len(v):
            continue
        loc = v[c_loc]
        if is_na(loc) or loc.upper() == "RSRVD":
            continue
        regs.append({
            "name": v[c_name], "loc": loc, "group": v[c_grp] if c_grp is not None else "",
            "bits": v[c_b7:c_b7 + 8], "default": v[c_def], "remarks": v[c_rem] if c_rem is not None else "",
        })

    def field(token):
        """Value of a bit field in the register default, None if absent."""
        for reg in regs:
            pos = [7 - i for i, b in enumerate(reg["bits"]) if re.match(r"(?i)^%s(\[\d+\])?\b" % token, b)]
            if pos:
                d = parse_int(reg["default"])
                if d is None:
                    return None
                lo = min(pos)
                return (d >> lo) & ((1 << len(pos)) - 1)
        return None

    out = {"notes": []}
    # A version register of a "Reserved CPLD" is a placeholder.
    cplds = sorted({int(m.group(1)) for reg in regs
                    for m in [re.match(r"(?i)^CPLD(\d+)_VER", reg["name"])] if m
                    if not re.match(r"(?i)^\s*reserved\b", reg["remarks"] or "")})
    out["CPLD_NUM"] = len(cplds)
    out["cpld_locations"] = {i: reg["loc"] for reg in regs
                             for m in [re.match(r"(?i)^CPLD(\d+)_VER", reg["name"])] if m
                             for i in [int(m.group(1))] if i in cplds}
    # The version register remarks name the board of the CPLD, e.g. "SWB1
    # CPLD version, transmitted over SyncBus".
    out["cpld_boards"] = {i: m2.group(1).upper() for reg in regs
                          for m in [re.match(r"(?i)^CPLD(\d+)_VER", reg["name"])] if m
                          for i in [int(m.group(1))] if i in cplds
                          for m2 in [re.match(r"^\s*(\w+)\s+CPLD\b", reg["remarks"] or "")] if m2}

    asic = next((reg for reg in regs if reg["name"].upper() == "SWITCH_IC_QTY"), None)
    out["ASIC_NUM"] = parse_int(asic["default"]) if asic else None
    out["PSU_NUM"] = field("PSU_QTY")

    fans = set()
    leaks = set()
    for reg in regs:
        for t in [reg["name"]] + reg["bits"]:
            m = re.search(r"(?i)\bfan_?(?:fru)?(\d+)", t)
            if m:
                fans.add(int(m.group(1)))
            m = re.match(r"(?i)^leakage(?:_l)?\[(\d+)\]", t)
            if m:
                leaks.add(int(m.group(1)))
    out["FAN_NUM"] = len(fans)
    out["LEAKAGE_NUM"] = len(leaks)

    leds = []
    for reg in regs:
        if not re.match(r"(?i)^leds?$", reg["group"]):
            continue
        colors = []
        for word, color in LED_COLORS:
            if re.search(r"(?i)\b%s\b" % word, reg["remarks"]) and color not in colors:
                colors.append(color)
        seen = []
        for b in reg["bits"]:
            m = re.match(r"^([A-Za-z][\w]*?)_?\[\d+\]$", b)
            if not m or m.group(1).upper() == "RSRVD" or m.group(1) in seen:
                continue
            seen.append(m.group(1))
            base = m.group(1).lower()
            name = LED_NAMES.get(base, base.strip("_"))
            leds.append((name, colors, "%s %s" % (reg["name"], m.group(1))))
    out["LEDS"] = leds
    out["wp"] = field("ONIE_EEPROM_WP")
    return out


#-----------------------------------------------------------------------------
# ONIE EEPROM FRU template
#-----------------------------------------------------------------------------
ONIE_FORMATS = {"%STR_ZERO": "str", "%STR_SPC": "text", "%MAC": "mac", "%GUID": "guid",
                "%NUMLSB": "num", "%DECIMAL": "num", "%CRC32": "crc32"}
# TLVs ONIE writes itself, the template value is only an example.
ONIE_WRITTEN_TLVS = {0x29: "ONIE version, written by the ONIE installer"}


def load_rows(path):
    """Return [(sheet title, [[cell, ...], ...])] of an xlsx or xls workbook."""
    if path.lower().endswith(".xls"):
        try:
            import xlrd
        except ImportError:
            sys.exit("xlrd is required for .xls files: pip3 install xlrd")
        wb = xlrd.open_workbook(path)
        num = lambda v: int(v) if isinstance(v, float) and v.is_integer() else v
        return [(s.name, [[cell(num(x)) for x in s.row_values(i)] for i in range(s.nrows)])
                for s in wb.sheets()]
    wb = openpyxl.load_workbook(path, data_only=True)
    return [(ws.title, [[cell(x) for x in r] for r in ws.iter_rows(values_only=True)])
            for ws in wb.worksheets]


def parse_onie(path):
    """Return the template fields as dicts: off, size, name, spec, fixed bytes."""
    for title, rows in load_rows(path):
        for h, r in enumerate(rows[:20]):
            names = [x.lower() for x in r]
            if all(any(k in n for n in names) for k in ("offset", "item", "value", "size")):
                break
        else:
            continue
        c_off, c_item, c_val = col(names, "offset"), col(names, "item"), col(names, "value")
        c_fmt, c_size, c_desc = col(names, "format"), col(names, "size"), col(names, "description")
        rows = rows[h + 1:]
        break
    else:
        sys.exit("%s: no sheet with 'Offset', 'Item', 'Value' and 'Size' columns" % path)

    g = lambda r, i: r[i] if i is not None and i < len(r) else ""
    fields, warnings, section = [], [], ""
    for r in rows:
        off, size = parse_int(g(r, c_off)), parse_int(g(r, c_size))
        item, val, fmt = g(r, c_item), g(r, c_val), g(r, c_fmt).upper()
        if off is None or size is None or not item:
            continue
        m = re.match(r"(?i)^TLV_Vendor_Extension\s+(\w+)", item)
        if m:
            section = m.group(1).upper()
        elif re.match(r"(?i)^TLV\s", item):
            section = ""
        f = {"off": off, "size": size, "item": item, "desc": g(r, c_desc),
             "name": "%s.%s" % (section, item) if section else item, "bytes": None}
        if fmt.startswith("%CS"):
            a = [parse_int(x) for x in val.split(",")]
            f["spec"] = "cs:%d:%d" % tuple(a[:2]) if len(a) >= 2 and None not in a[:2] else "any"
        elif fmt.startswith("%"):
            f["spec"] = ONIE_FORMATS.get(fmt, "any")
            if fmt not in ONIE_FORMATS:
                warnings.append("%s: format %s unknown, not checked" % (f["name"], fmt))
        elif fmt in ("STR", "STR_ZERO") and val != "":
            if len(val) > size:
                warnings.append("%s: '%s' longer than %d bytes" % (f["name"], val, size))
            f["spec"] = "str:" + val
            f["bytes"] = val.encode()[:size].ljust(size, b"\0")
        elif val == "":
            f["spec"] = "zero" if fmt.startswith("STR") else "any"
            if f["spec"] == "zero":
                f["bytes"] = bytes(size)
        else:
            v = parse_int(val)
            if v is None or v >= 1 << (8 * size):
                warnings.append("%s: value '%s' does not fit %d bytes, not checked" % (f["name"], val, size))
                f["spec"] = "any"
            else:
                f["bytes"] = v.to_bytes(size, "big")
                f["spec"] = "hex:" + f["bytes"].hex()
        fields.append(f)

    # Copies of a per unit field: same item name, or "same value as X".
    first = {}
    for f in fields:
        key = f["item"].lower()
        m = re.search(r"(?i)same value as (\w+)", f["desc"])
        src = None
        if m:
            src = next((x for x in fields if x["item"].lower() == m.group(1).lower()), None)
        elif f["bytes"] is None and f["spec"] in ("str", "text", "mac", "guid", "num"):
            src = first.get(key)
            first.setdefault(key, f)
        if src is not None and src is not f and src["size"] == f["size"] and src["bytes"] is None:
            f["spec"] = "same:%d" % src["off"]
            f["src"] = src

    end = 0
    for f in sorted(fields, key=lambda f: f["off"]):
        if f["off"] != end:
            warnings.append("%s at offset %d, previous field ends at %d" % (f["name"], f["off"], end))
        end = max(end, f["off"] + f["size"])

    tlvs = []
    for f, nxt in zip(fields, fields[1:]):
        if re.match(r"(?i)^TLV", f["item"]) and f["size"] == 1 and nxt["item"].lower().startswith("length") \
           and f["bytes"] is not None and "0x%02x" % f["bytes"][0] not in tlvs:
            tlvs.append("0x%02x" % f["bytes"][0])

    # A TLV that ONIE writes has a unit dependent length: its value is a per
    # unit string, and the rows from it to the end of the TLV area move with
    # it, so they are left to the TLV decoder, and so is Total_Length.
    for i, f in enumerate(fields[:-2]):
        if not (re.match(r"(?i)^TLV", f["item"]) and f["size"] == 1 and f["bytes"] is not None
                and f["bytes"][0] in ONIE_WRITTEN_TLVS
                and fields[i + 1]["item"].lower().startswith("length")):
            continue
        crc = next((j for j in range(i, len(fields)) if fields[j]["spec"] == "crc32"), None)
        if crc is None:
            warnings.append("%s: no CRC32 after it, length not relaxed" % f["name"])
            break
        val = fields[i + 2]
        val["bytes"], val["spec"] = None, "str"
        for g in fields[i:crc + 1]:
            g["layout"] = False
        tlv_end = fields[crc]["off"] + fields[crc]["size"]
        for g in fields:
            if re.match(r"(?i)^total_?length$", g["item"]):
                g["layout_spec"] = "any"
            elif g["off"] == tlv_end and g["spec"] == "zero":
                g["layout_spec"] = "pad"
        f["onie_written"] = "%s (%s) and the TLVs after it, offsets %d..%d" % (
            val["name"], ONIE_WRITTEN_TLVS[f["bytes"][0]], f["off"], tlv_end - 1)
        break
    return fields, end, tlvs, warnings


def onie_image(fields, end, variant):
    """Image of the template with the per unit fields filled by variant 0 or
    1; variant 2 is variant 0 with zero numbers."""
    img = bytearray(end)
    for f in fields:
        o, n, s = f["off"], f["size"], f["spec"]
        if f["bytes"] is not None:
            img[o:o + n] = f["bytes"]
        elif s in ("str", "text"):
            t = ("%dUNIT" % (variant % 2)).encode()[:max(n - 1, 1) if s == "str" else n]
            img[o:o + n] = t.ljust(n, b"\0" if s == "str" else b" ")
        elif s == "mac":
            img[o:o + n] = bytes([0x00, 0x02, 0xc9, 0x00, 0x10, 0x20 + variant % 2])[:n].ljust(n, b"\0")
        elif s in ("guid", "num", "any"):
            img[o:o + n] = (0 if variant == 2 else variant + 1).to_bytes(n, "big")
    for f in fields:
        if f["spec"].startswith("same:"):
            src = f["src"]
            img[f["off"]:f["off"] + f["size"]] = img[src["off"]:src["off"] + src["size"]]
    for f in fields:
        if f["spec"].startswith("cs:"):
            a, b = [int(x) for x in f["spec"].split(":")[1:]]
            img[f["off"]] = 0
            img[f["off"]] = -sum(img[a:b + 1]) & 0xff
    for f in fields:
        if f["spec"] == "crc32":
            img[f["off"]:f["off"] + 4] = (zlib.crc32(bytes(img[:f["off"]])) & 0xffffffff).to_bytes(4, "big")
    return bytes(img)


def vpd_fields(parser, fields, end):
    """hw-management view of the template: [(field, spec)], spec exact for
    fields that do not depend on the unit, "*" for the others and "?" for
    those hw-management omits when zero."""
    out = []
    with tempfile.TemporaryDirectory() as tmp:
        parsed = []
        for variant in (0, 1, 2):
            img, txt = os.path.join(tmp, "img%d" % variant), os.path.join(tmp, "out%d" % variant)
            with open(img, "wb") as f:
                f.write(onie_image(fields, end, variant))
            subprocess.run([sys.executable, parser, "-i", img, "-t", "SYSTEM_VPD", "-o", txt],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
            d = {}
            if os.path.exists(txt):
                with open(txt) as f:
                    for line in f:
                        k, sep, v = line.partition(":")
                        if sep and k.strip() not in d:
                            d[k.strip()] = v.strip()
            parsed.append(d)
    if not parsed[0]:
        return None
    for k, v in parsed[0].items():
        if k not in parsed[1]:
            continue
        if v == parsed[1][k]:
            out.append((k, "=" + v if v[:1] in "=~*?" or v == "" else v))
        else:
            out.append((k, "*" if k in parsed[2] else "?"))
    return out


#-----------------------------------------------------------------------------
# Schematics
#-----------------------------------------------------------------------------
# Net name conventions of the NVIDIA switch schematics. A lane is a P/N pair,
# its tag (e.g. "0A") is what tells lanes of one link apart.
NET_ASIC_LANE = r"^PCIE_(?:SOC_)?ASIC(\d+)_(?:SOC_)?(\d*[A-Z])[PN](?:_C)?(?:_\d+)?$"
NET_NVME_LANE = r"^PCIE_(?:SOC_NVME|NVME_SOC)_(\d*[A-Z])[PN](?:_C)?(?:_\d+)?$"
NET_CPU_SGMII = [r"^(?:PCIE_)?SOC_SGMII(\d+)_(?:TX|RX)[PN](?:_C)?(?:_\d+)?$",
                 r"^SGMII_CPU_\w*?_(?:TX|RX)_L(\d+)_[PN]$",
                 r"^PCIE_(?:SOC_)?XGBE(\d+)_(?:SOC_)?(?:TX|RX)[PN](?:_C)?(?:_\d+)?$"]
NET_BMC = (r"^(USB_BMC_(?:CPU|CEX)_D[PN]|SGMII_BMC_(?:TX|RX)_L\d+_[PN]"
           r"|PCIE_(?:BMC_SGMII_TX|SGMII_BMC_RX)[PN])(?:_\d+)?$")
# BMC present signal into the CPU, the level of system/bmc_present.
NET_BMC_PRESENT_SOC = r"^GP_\w*(?:SOC_BMC|BMC_SOC)_PRESE?NT(?:_STRAP)?(_L)?(?:_\d+)?$"
# Switch ASIC part numbers: QM0N is Quantum-N.
ASIC_MPN = [(r"^QM0?(\d)-[A-Z0-9-]+$", "quantum%s")]


def pdf_nets(path):
    try:
        text = subprocess.run(["pdftotext", "-raw", path, "-"], stdout=subprocess.PIPE,
                              stderr=subprocess.DEVNULL, check=True).stdout.decode(errors="replace")
    except (OSError, subprocess.CalledProcessError) as e:
        sys.exit("%s: cannot extract the text (pdftotext from poppler-utils): %s" % (path, e))
    title = next((ln.strip() for ln in text.splitlines()
                  if re.search(r"(?i)\bBOARD\b", ln) and len(ln.strip()) > 15), os.path.basename(path))
    return title, set(re.findall(r"\b[A-Z0-9][A-Z0-9_-]+\b", text))


def hwm_pci_ids(hwm_sh):
    """{"quantum5": "d2fa", ...} from the hw-management script."""
    ids = {}
    try:
        with open(hwm_sh) as f:
            for m in re.finditer(r"^\s*(\w+?)_pci_id=([0-9a-fA-F]{4})\s*$", f.read(), re.M):
                ids[m.group(1)] = m.group(2).lower()
    except OSError:
        pass
    return ids


def parse_hw_mgt_id(path, product, hwid):
    """Row of product (and hwid when known) in the HW_MGT_ID sheet of the FRU
    format workbook: description, HW_MGT_ID, VMOD, SKU."""
    for title, rows in load_rows(path):
        for h, r in enumerate(rows[:10]):
            names = [x.lower() for x in r]
            if "hw_mgt_id" in names and any("vmod" in n for n in names):
                break
        else:
            continue
        c_prod = next(i for i, n in enumerate(names) if "produc" in n)
        c_sys, c_desc, c_id = col(names, "sys_name"), col(names, "description"), names.index("hw_mgt_id")
        c_vmod, c_sku = next(i for i, n in enumerate(names) if "vmod" in n), col(names, "sku")
        g = lambda r, i: r[i] if i is not None and i < len(r) else ""
        found = [r for r in rows[h + 1:] if g(r, c_prod).strip().lower() == product.lower()]
        if hwid is not None and len(found) > 1:
            found = [r for r in found if parse_int(g(r, c_id)) == hwid] or found
        if not found:
            sys.exit("%s: no %s in the %s sheet" % (path, product, title))
        r = found[0]
        out = {"sheet": title, "desc": g(r, c_desc), "hwid": parse_int(g(r, c_id)),
               "vmod": parse_int(g(r, c_vmod)), "sku": g(r, c_sku), "family": None}
        m = re.search(r"(?i)\b(quantum|spectrum)-?(\d+)\b", out["desc"])
        if m:
            out["family"] = "%s%s" % (m.group(1).lower(), m.group(2))
        # "<system> Surrogate" with the same HW_MGT_ID is the surrogate of
        # "<system>", the same hardware with ASICs of an older generation.
        sysname = re.sub(r"\s+", " ", g(r, c_sys)).strip().lower()
        out["surrogate"] = out["surrogate_for"] = None
        for o in rows[h + 1:]:
            oname = re.sub(r"\s+", " ", g(o, c_sys)).strip().lower()
            if o is r or not oname or parse_int(g(o, c_id)) != out["hwid"]:
                continue
            if oname == sysname + " surrogate":
                out["surrogate"] = g(o, c_prod).strip()
            elif sysname == oname + " surrogate":
                out["surrogate_for"] = g(o, c_prod).strip()
        return out
    sys.exit("%s: no sheet with 'HW_MGT_ID' and 'VMOD' columns" % path)


def parse_schematics(paths, hwm_sh, hw=None):
    out = {"evidence": {}}
    asic_widths, nvme_widths, sgmii, bmc, families, bmc_prs = [], [], [], [], set(), {}
    for path in paths:
        title, nets = pdf_nets(path)
        doc = "%s (%s)" % (title, os.path.basename(path))
        lanes, nvme, ports = {}, set(), set()
        for n in nets:
            m = re.match(NET_ASIC_LANE, n)
            if m:
                lanes.setdefault(int(m.group(1)), set()).add(m.group(2))
            m = re.match(NET_NVME_LANE, n)
            if m:
                nvme.add(m.group(1))
            for pat in NET_CPU_SGMII:
                m = re.match(pat, n)
                if m:
                    ports.add(int(m.group(1)))
            if re.match(NET_BMC, n):
                bmc.append((doc, n))
            m = re.match(NET_BMC_PRESENT_SOC, n)
            if m:
                bmc_prs["%s: %s" % (doc, n)] = 0 if m.group(1) else 1
            for pat, fam in ASIC_MPN:
                m = re.match(pat, n)
                if m:
                    families.add((fam % m.group(1), n))
        if lanes:
            w = max(len(t) for t in lanes.values())
            asic_widths.append((w, "%s: ASIC %s, lanes %s" % (
                doc, ",".join(map(str, sorted(lanes))), " ".join(sorted(set.union(*lanes.values()))))))
        if nvme:
            nvme_widths.append((len(nvme), "%s: NVMe lanes %s" % (doc, " ".join(sorted(nvme)))))
        if ports:
            sgmii.append((ports, "%s: CPU SGMII %s" % (doc, " ".join(map(str, sorted(ports))))))

    # A link is as wide as its narrowest side.
    if asic_widths:
        out["ASIC_PCIE_WIDTH"] = min(w for w, _ in asic_widths)
        out["evidence"]["ASIC_PCIE_WIDTH"] = [e for _, e in asic_widths]
    if nvme_widths:
        out["SSD_PCIE_WIDTH"] = min(w for w, _ in nvme_widths)
        out["evidence"]["SSD_PCIE_WIDTH"] = [e for _, e in nvme_widths]
    if sgmii:
        out["ETH_MGMT_NUM"] = len(set.intersection(*[p for p, _ in sgmii]))
        out["evidence"]["ETH_MGMT_NUM"] = [e for _, e in sgmii]
    if bmc:
        out["BMC_PRESENT"] = 1
        per_doc = {}
        for doc, n in bmc:
            per_doc.setdefault(doc, set()).add(re.sub(r"_[PN](_\d+)?$|(?<=_D)[PN](_\d+)?$", "", n))
        out["evidence"]["BMC_PRESENT"] = ["%s: %s" % (d, " ".join(sorted(v))) for d, v in sorted(per_doc.items())]
    if len(set(bmc_prs.values())) == 1:
        out["BMC_PRESENT_ATTR"] = next(iter(bmc_prs.values()))
    out["evidence"]["BMC_PRESENT_ATTR"] = sorted(bmc_prs) + (
        ["WARNING: present nets of both polarities"] if len(set(bmc_prs.values())) > 1 else [])
    fams = sorted({f for f, _ in families})
    ev = ["schematic part %s: %s" % (f, ", ".join(sorted({n for g, n in families if g == f}))) for f in fams]
    # The HW_MGT_ID registry names the ASIC of the product, the schematic
    # part number only cross-checks it.
    if hw and hw["family"]:
        ev.insert(0, "%s sheet: %s" % (hw["sheet"], hw["desc"]))
        if fams and fams != [hw["family"]]:
            out["warning"] = "ASIC is %s in the %s sheet, %s in the schematics" % (
                hw["family"], hw["sheet"], " ".join(fams))
            ev.append("WARNING: %s, using %s" % (out["warning"], hw["family"]))
        fams = [hw["family"]]
    if fams:
        ids = hwm_pci_ids(hwm_sh)
        known = [ids[f] for f in fams if f in ids]
        if known:
            out["ASIC_PCI_IDS"] = " ".join("15b3:%s" % i for i in known)
        ev.extend("no %s_pci_id in %s" % (f, hwm_sh) for f in fams if f not in ids)
        out["evidence"]["ASIC_PCI_IDS"] = ev
    return out


def write_schematic(args, sch):
    lines = [header(args, ", ".join(os.path.basename(p) for p in args.schematic))]
    what = {
        "ASIC_PCIE_WIDTH": "PCIe lanes between the CPU and each ASIC",
        "SSD_PCIE_WIDTH": "PCIe lanes between the CPU and the NVMe SSD",
        "ETH_MGMT_NUM": "CPU management ethernet ports routed on every board",
        "BMC_PRESENT": "BMC nets (USB link to the CPU, BMC ethernet)",
        "BMC_PRESENT_ATTR": "system/bmc_present with a BMC, the raw level of the CPU present net",
        "ASIC_PCI_IDS": "switch ASIC, PCI id from hw-management",
    }
    for k, desc in what.items():
        lines.append("# %s:\n" % desc)
        lines.extend("#   %s\n" % e for e in sch["evidence"].get(k, ["not found"]))
        if k in sch:
            lines.append("%s=\"%s\"\n\n" % (k, sch[k]))
        else:
            lines.append("\n")
    path = os.path.join(args.out, "schematic.conf")
    with open(path, "w") as f:
        f.write("".join(lines))
    return path


#-----------------------------------------------------------------------------
# Output
#-----------------------------------------------------------------------------
def header(args, what):
    return ("# Generated by tools/gen-platform-config.py on %s from\n# %s\n"
            "# Do not edit, regenerate or override in platform.conf.\n#\n# Command:\n#   %s\n\n"
            % (datetime.date.today().isoformat(), what, " ".join(shlex.quote(a) for a in sys.argv)))


def write_i2c(args, rows, skipped, native, bom):
    lines = [header(args, os.path.basename(args.i2c))]
    if args.devtree_src:
        lines.append("# Labels and instantiated devices: %s.\n\n" % args.devtree_src)
    if bom:
        lines.append("# BOM string of the %s, DMI type 1 Version.\nSMBIOS_BOM='%s'\n\n"
                     % ("--bom option" if args.bom else "SMBIOS sheet", bom))
    lines.append("# Native controllers used by the devices below.\nI2C_NATIVE_BUSES='\n")
    for b in native:
        lines.append("%d|%s|%s\n" % (b, args.native_name, args.native_path % (b - args.native_bus_offset)))
    lines.append("'\n\n")
    lines.append("# parent bus|mux address|first bus|first channel|channel count\n")
    lines.append("I2C_MUXES='\n%d|%s|%d|%d|%d\n'\n\n"
                 % (args.mux_parent, "-" if args.mux_addr is None else "0x%02x" % args.mux_addr,
                    args.mux_first_bus, args.mux_first_chan, args.mux_count))
    drivers = []
    for r in rows:
        if "optional" in r["flags"].split(","):
            continue
        # The first type is the one of the hw-management devtree.
        d = r["types"].split()[0].partition("=")[2]
        if d not in ("", "-", "*") and d not in drivers:
            drivers.append(d)
    if PMBUS_DRIVERS & set(drivers):
        drivers.insert(0, "pmbus_core")
    lines.append("# Kernel modules of the devices below, alternatives of the BOM excluded.\n"
                 "I2C_DRIVERS=\"%s\"\n\n" % " ".join(drivers))
    boards = sorted({f[6:] for r in rows for f in r["flags"].split(",") if f.startswith("board=")})
    if boards:
        lines.append("# Boards of the I2C devices (board= flags), see BOARDS_ABSENT.\nBOARDS=\"%s\"\n\n"
                     % " ".join(boards))
    lines.append("# bus|address|types|label|flags\nI2C_DEVICES='\n")
    for r in sorted(rows, key=lambda r: (r["bus"], r["addr"])):
        lines.append("# %s, %s%s\n" % (r["what"], r["via"], "; " + r["note"] if r.get("note") else ""))
        lines.append("%d|0x%02x|%s|%s|%s\n" % (r["bus"], r["addr"], r["types"], r["label"], r["flags"]))
    lines.append("'\n")
    if skipped:
        lines.append("\n# Rows and alternate devices of the sheet not used:\n")
        lines.extend("#   %s\n" % s for s in skipped)
    path = os.path.join(args.out, "i2c.conf")
    with open(path, "w") as f:
        f.write("".join(lines))
    return path


def write_regmap(args, rm):
    lines = [header(args, os.path.basename(args.regmap))]
    lines.append("# CPLDs with a version register located in a CPLD: %s\n"
                 % ", ".join("CPLD%d %s" % kv for kv in sorted(rm["cpld_locations"].items())
                             if not is_na(kv[1])))
    lines.append("CPLD_NUM=%d\n" % rm["CPLD_NUM"])
    if rm["cpld_boards"] and len(rm["cpld_boards"]) == rm["CPLD_NUM"]:
        lines.append("# Board of CPLD1, CPLD2, ..., from the CPLDn_VER remarks.\nCPLD_BOARDS=\"%s\"\n"
                     % " ".join(b for _, b in sorted(rm["cpld_boards"].items())))
    for k, what in [("ASIC_NUM", "SWITCH_IC_QTY default"), ("PSU_NUM", "PSU_QTY field default"),
                    ("FAN_NUM", "fan registers located in a CPLD"),
                    ("LEAKAGE_NUM", "leakage bits located in a CPLD")]:
        v = rm[k]
        lines.append("# %s\n%s=%s\n" % (what, k, "" if v is None else v))
    lines.append("\n# led|colors\nLEDS='\n")
    for name, colors, src in rm["LEDS"]:
        lines.append("# %s\n%s|%s\n" % (src, name, " ".join(colors)))
    lines.append("'\n")
    if rm["wp"] is not None:
        lines.append("\n# ONIE_EEPROM_WP bit present, default %d. vpd_wp is its hw-management attribute.\n"
                     "ONIE_EEPROM_WP_ATTR=vpd_wp\n" % rm["wp"])
    path = os.path.join(args.out, "regmap.conf")
    with open(path, "w") as f:
        f.write("".join(lines))
    return path


def onie_tlv_value(fields, code):
    """Fixed string of TLV code in the template: the field after its length."""
    for i, f in enumerate(fields[:-2]):
        if re.match(r"(?i)^TLV", f["item"]) and f["bytes"] == bytes([code]) \
           and fields[i + 1]["item"].lower().startswith("length") and fields[i + 2]["spec"].startswith("str:"):
            return fields[i + 2]["spec"][4:]
    return None


# DMI fields the BIOS fills from the ONIE EEPROM: (type, field, TLV code).
SMBIOS_FROM_ONIE = [
    (1, "Manufacturer", 0x2b),
    (1, "Product Name", 0x21),
    (2, "Manufacturer", 0x2b),
]


def onie_hw_mgt_id(fields):
    """HW_MGT_ID of the template, possibly split in several byte fields."""
    parts = [f for f in fields if f["item"].upper() == "HW_MGT_ID"]
    if not parts or any(f["bytes"] is None for f in parts):
        return None
    return int.from_bytes(b"".join(f["bytes"] for f in sorted(parts, key=lambda f: f["off"])), "big")


def write_eeprom(args, fields, end, tlvs, vpd, warnings, hw=None):
    src = [args.onie] + ([args.hw_mgt_id] if hw else [])
    lines = [header(args, ", ".join(os.path.basename(p) for p in src))]
    lines.append("# Byte layout of the ONIE EEPROM, %d bytes.\n" % end)
    lines.extend("# Not in the layout, the length depends on the unit:\n#   %s.\n"
                 "# Total_Length is not checked, the padding is zero from the end of the\n"
                 "# TLV area. The TLV decoder checks these TLVs and the CRC.\n"
                 % f["onie_written"] for f in fields if f.get("onie_written"))
    lines.append("# offset|size|name|spec\nONIE_LAYOUT='\n")
    for f in fields:
        if f.get("layout") is False:
            continue
        spec = f.get("layout_spec", f["spec"])
        if spec.startswith("str:") and "|" in spec:
            spec = "hex:" + f["bytes"].hex()
        lines.append("%d|%d|%s|%s\n" % (f["off"], f["size"], f["name"], spec))
    lines.append("'\n\n# TLV codes of the template.\nONIE_TLV_REQUIRED=\"%s\"\n" % " ".join(tlvs))
    if vpd is None:
        lines.append("\n# %s not found or failed, no vpd_data fields.\n" % args.vpd_parser)
    else:
        lines.append("\n# vpd_data as decoded by hw-management-vpd-parser.py from images of the\n"
                     "# template; \"*\" fields hold per unit data. platform.conf may add rows.\n"
                     "EEPROM_FIELDS='\n")
        w = max(len(k) for k, _ in vpd) if vpd else 0
        lines.extend("vpd_data | %-*s | %s\n" % (w, k, s) for k, s in vpd)
        lines.append("'\n")
    dmi = [(t, k, "TLV 0x%02x" % c, onie_tlv_value(fields, c)) for t, k, c in SMBIOS_FROM_ONIE]
    dmi = [d for d in dmi if d[3]]
    hwid = onie_hw_mgt_id(fields)
    if hw:
        if hwid is None:
            hwid = hw["hwid"]
        elif hw["hwid"] != hwid:
            warnings.append("HW_MGT_ID %d in the template, %s in the %s sheet" % (hwid, hw["hwid"], hw["sheet"]))
        if hw["sku"] and hwid and hw["sku"] != "HI%d" % hwid:
            warnings.append("SKU %s in the %s sheet, expected HI%d" % (hw["sku"], hw["sheet"], hwid))
    if hwid:
        sku = "HI%d" % hwid
        lines.append("\n# SKU, HI<HW_MGT_ID>.\nPLATFORM_SKUS=\"%s\"\n" % sku)
        dmi.append((1, "SKU Number", "HI<HW_MGT_ID>", sku))
    if hw and hw["surrogate"]:
        lines.append("\n# Same hardware with ASICs of an older generation (HW_MGT_ID sheet), the\n"
                     "# platform of bring-up stage \"surrogate\".\nPLATFORM_SURROGATE=\"%s\"\n" % hw["surrogate"])
    if hw and hw["surrogate_for"]:
        lines.append("\n# Surrogate of this platform (HW_MGT_ID sheet).\nPLATFORM_SURROGATE_FOR=\"%s\"\n"
                     % hw["surrogate_for"])
    if hw and hw["vmod"] is not None:
        dmi.append((2, "Product Name", "VMOD<Platform_ID> of the %s sheet" % hw["sheet"], "VMOD%04d" % hw["vmod"]))
    if hw and not args.schematic and hw["family"]:
        ids = hwm_pci_ids(args.hwm_script)
        if hw["family"] in ids:
            lines.append("\n# Switch ASIC of the %s sheet: %s.\nASIC_PCI_IDS=\"15b3:%s\"\n"
                         % (hw["sheet"], hw["desc"], ids[hw["family"]]))
    if dmi:
        lines.append("\n# DMI strings the BIOS copies from the ONIE EEPROM. platform.conf may add\n"
                     "# rows.\n")
        lines.extend("#   type %d %s: %s\n" % (t, k, src) for t, k, src, _ in dmi)
        lines.append("SMBIOS_FIELDS='\n")
        w = max(len(k) for _, k, _, _ in dmi)
        lines.extend("%d | %-*s | %s\n" % (t, w, k, "=" + v if v[:1] in "=~*?" else v) for t, k, _, v in dmi)
        lines.append("'\n")
    if warnings:
        lines.append("\n# Template problems:\n")
        lines.extend("#   %s\n" % s for s in warnings)
    path = os.path.join(args.out, "eeprom.conf")
    with open(path, "w") as f:
        f.write("".join(lines))
    return path


def main():
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0],
                                formatter_class=argparse.RawDescriptionHelpFormatter, epilog=__doc__)
    p.add_argument("--i2c", help="I2C table xlsx")
    p.add_argument("--regmap", help="CPLD register map xlsx")
    p.add_argument("--devtree", help="flat hw-management devtree file or hw-management-virtual tarball")
    p.add_argument("--devtree-from-bom", action="store_true",
                   help="build the devtree from the BOM string of the I2C table with "
                   "hw-management-devtree.sh, for the SKU and VMOD of --hw-mgt-id")
    p.add_argument("--bom", help="BOM string of the system (DMI type 1 Version), replacing the one "
                   "of the SMBIOS sheet for SMBIOS_BOM and --devtree-from-bom")
    p.add_argument("--cpu-type", default="AMD_SNW_CPU",
                   help="hw-management CPU type variable for --devtree-from-bom (default AMD_SNW_CPU)")
    p.add_argument("--onie", help="ONIE EEPROM FRU template xlsx or xls")
    p.add_argument("--hw-mgt-id", help="FRU EEPROM format workbook with the HW_MGT_ID sheet (needs --onie)")
    p.add_argument("--schematic", action="append", default=[],
                   help="board schematic PDF (repeatable: management board, switch board, ...)")
    p.add_argument("--hwm-script", default=os.path.normpath(os.path.join(
                   os.path.dirname(os.path.abspath(__file__)), "../../../usr/usr/bin/hw-management.sh")),
                   help="hw-management.sh holding the ASIC PCI ids (default: the one of this tree)")
    p.add_argument("--vpd-parser", default=os.path.normpath(os.path.join(
                   os.path.dirname(os.path.abspath(__file__)), "../../../usr/usr/bin/hw-management-vpd-parser.py")),
                   help="hw-management-vpd-parser.py (default: the one of this tree)")
    p.add_argument("--board", action="append", default=[], metavar="REGEX=NAME",
                   help="board of the I2C table rows matching REGEX (Python, on the description "
                   "and MPN), for tables without a Location column; repeatable, first match wins")
    p.add_argument("--skip-notes", metavar="REGEX",
                   help="I2C table rows whose notes match REGEX (Python) are not on the system, "
                   "e.g. '^NA$' in a sheet shared with another platform")
    p.add_argument("--skip-desc", metavar="REGEX",
                   help="I2C table rows whose description matches REGEX (Python) are not on "
                   "the system, e.g. rows left over from the sheet of another platform")
    p.add_argument("--out", required=True, help="platform directory")
    p.add_argument("--mux-parent", type=int, default=2, help="bus of the mux (default 2)")
    p.add_argument("--mux-addr", type=lambda s: None if s.lower() in ("none", "-") else int(s, 0),
                   default=0x33, help="I2C address of the mux client, 'none' for a mux without one "
                   "(i2c-mux-reg) (default 0x33)")
    p.add_argument("--mux-name", default="i2c-mux-mlxcpld", help="I2C client name of the mux")
    p.add_argument("--mux-first-bus", type=int, default=4, help="bus of the first channel (default 4)")
    p.add_argument("--mux-first-chan", type=int, default=1, help="first channel id (default 1)")
    p.add_argument("--mux-count", type=int, default=63, help="number of channels (default 63)")
    p.add_argument("--native-bus-offset", type=int, default=0,
                   help="Linux bus number of CPU I2Cn is n plus this offset (default 0)")
    p.add_argument("--native-name", default="Synopsys DesignWare I2C adapter",
                   help="adapter name of the native controllers")
    p.add_argument("--native-path", default="AMDI0010:%02d",
                   help="ERE found in the sysfs path of controller n, printf format (default AMDI0010:%%02d)")
    args = p.parse_args()
    if not args.i2c and not args.regmap and not args.onie and not args.schematic:
        p.error("nothing to do, give --i2c, --regmap, --onie and/or --schematic")
    if args.hw_mgt_id and not args.onie:
        p.error("--hw-mgt-id looks the product up by the name of the --onie template")
    if args.devtree_from_bom and (args.devtree or not args.i2c or not args.hw_mgt_id):
        p.error("--devtree-from-bom replaces --devtree and needs --i2c (BOM) and --hw-mgt-id (SKU, VMOD)")
    os.makedirs(args.out, exist_ok=True)

    hw = None
    if args.onie:
        fields, end, tlvs, warnings = parse_onie(args.onie)
        if args.hw_mgt_id:
            product = onie_tlv_value(fields, 0x21)
            if not product:
                sys.exit("%s: no Product Name (TLV 0x21) to look up in %s" % (args.onie, args.hw_mgt_id))
            hw = parse_hw_mgt_id(args.hw_mgt_id, product, onie_hw_mgt_id(fields))
            print("%s: %s, HW_MGT_ID %s, VMOD %s, SKU %s, %s" % (
                args.hw_mgt_id, product, hw["hwid"], hw["vmod"], hw["sku"], hw["desc"]))
    if args.i2c:
        args.devtree_src = os.path.basename(args.devtree) if args.devtree else None
        if args.devtree_from_bom:
            bom = args.bom or smbios_bom(openpyxl.load_workbook(args.i2c, data_only=True))
            if not bom:
                sys.exit("%s: no BOM string in an SMBIOS sheet for --devtree-from-bom, give --bom"
                         % args.i2c)
            text, args.devtree_src = devtree_from_bom(args, bom, hw)
            dt = parse_devtree(text)
            print("devtree: %d devices from %s" % (len(dt), args.devtree_src))
        else:
            dt = load_devtree(args.devtree)
        if not dt:
            print("warning: no devtree, labels unknown and all devices optional", file=sys.stderr)
        rows, skipped, native, bom = parse_i2c(args, dt)
        path = write_i2c(args, rows, skipped, native, bom)
        print("%s: %d devices, %d rows skipped" % (path, len(rows), len(skipped)))
        missing = set(dt) - {(r["bus"], r["addr"]) for r in rows}
        for k in sorted(missing):
            print("warning: devtree %s %s at %d-%04x not in the I2C table" % (dt[k] + k), file=sys.stderr)
    if args.regmap:
        rm = parse_regmap(args.regmap)
        path = write_regmap(args, rm)
        print("%s: %d CPLDs, %s ASICs, %d LEDs" % (path, rm["CPLD_NUM"], rm["ASIC_NUM"], len(rm["LEDS"])))
    if args.onie:
        vpd = vpd_fields(args.vpd_parser, fields, end) if os.path.exists(args.vpd_parser) else None
        if vpd is None:
            print("warning: %s not usable, no vpd_data fields" % args.vpd_parser, file=sys.stderr)
        path = write_eeprom(args, fields, end, tlvs, vpd, warnings, hw)
        print("%s: %d fields, %d bytes, %d vpd_data fields" % (path, len(fields), end, len(vpd or [])))
        for w in warnings:
            print("warning: %s" % w, file=sys.stderr)
    if args.schematic:
        sch = parse_schematics(args.schematic, args.hwm_script, hw)
        path = write_schematic(args, sch)
        print("%s: %s" % (path, ", ".join("%s=%s" % (k, v) for k, v in sch.items()
                                          if k not in ("evidence", "warning"))))
        if "warning" in sch:
            print("warning: %s" % sch["warning"], file=sys.stderr)


if __name__ == "__main__":
    main()
