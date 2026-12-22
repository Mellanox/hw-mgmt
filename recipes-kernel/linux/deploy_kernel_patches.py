#!/usr/bin/python
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2022-2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only OR BSD-3-Clause

"""
Created on Jan 20, 2023
Author: Oleksandr Shamray <oleksandrs@nvidia.com>
Description: Kernel patch deploy automation tool
"""

#######################################################################
# Global imports
#######################################################################
import os
import sys
import argparse
import re
import pdb

#############################
# Global const
#############################
# pylint: disable=c0301,W0105

VERSION = "0.9.3"


class CONST(object):
    # Patch table string const
    PATCH_TABLE_NAME = "Patch_Status_Table.txt"
    PATCH_TABLE_DELIMITER = "----------------------"
    PATCH_OS_SUBFOLDERS = {"default": "./linux-{kver}",
                           "sonic": "./linux-{kver}/sonic",
                           "opt": "./linux-{kver}/opt",
                           "cumulus": "./linux-{kver}/cumulus",
                           "nvos": "./linux-{kver}/nvos",
                           "dvs": "./linux-{kver}/dvs"}
    # Point-release overlay dir names. Used for --arch arm64 and aspeed.
    # x86 keeps linux-<major.minor>/<nos>/ (os[...]). amd64 reserved for later.
    PATCH_ARCH_FOLDERS = {"amd64": "amd64",
                          "arm64": "arm",
                          "aspeed": "aspeed"}
    ARM_KVER_OVERLAY_ARCHES = ("arm64", "aspeed")
    PATCH_NAME = "patch name"
    SUBVERSION = "subversion"
    PATCH_DST = "dst_type"
    PATCH_ACCEPTED = "accepted"
    PATCH_CANDIDATE = "candidate"

    # internal string const
    OS_ALT_PATCH = "os"
    TAKE_PATCH = "take"
    SKIP_PATCH = "skip"
    STATUS = "status"
    FILTER = "filter"
    SRC = "src"
    DST = "dst"

    SERIES_DELIMITER = """\n# Patches updated from hw-mgmt {hw_mgmt_ver}\n"""
    CONFIG_DELIMITER = """\n# New hw-mgmt {hw_mgmt_ver} kernel config flags\n"""
    REFERENCE_CONFIG = "kconfig.txt"
    DIFF_CONFIG = "kconfig.diff"

#############################
# Local const
#############################


PATCH_RULES = {"feature upstream": {CONST.FILTER: "copy_to_accepted_filter"},
               "feature accepted": {CONST.FILTER: "copy_to_accepted_filter"},
               "feature pending": {CONST.FILTER: "copy_to_accepted_filter"},
               "downstream": {CONST.FILTER: "copy_to_candidate_filter"},
               "downstream accepted": {CONST.FILTER: "copy_to_accepted_filter"},
               "bugfix upstream": {CONST.FILTER: "copy_to_accepted_filter"},
               "bugfix accepted": {CONST.FILTER: "copy_to_accepted_filter"},
               "bugfix pending": {CONST.FILTER: "copy_to_accepted_filter"},
               "rejected": {CONST.FILTER: "skip_patch_filter"}
               }

# ----------------------------------------------------------------------


def trim_array_str(str_list):
    ret = [elem.strip() for elem in str_list]
    return ret

# ----------------------------------------------------------------------


def get_line_elements(line):
    columns_raw = line.split("|")
    if len(columns_raw) < 3:
        return []
    # remove empty firsta and last elem
    columns_raw = columns_raw[1:-1]
    columns = trim_array_str(columns_raw)
    return columns

# ----------------------------------------------------------------------


def parse_status(line, patch_name):
    """
    parse patch status.
    Example:
    Feature upstream
        {"status": "Feature upstream", "take" : ["All"], "skip" : ["None"] }
    Feature upstream, skip[cumulus]
        {"status": "Feature upstream", "take" : ["All"], "skip" : ["cumulus"] }
    Rejected, take[sonic]
        {"status": "Rejected", "take" : ["sonic"], "skip" : ["All"] }
    """
    status_dict = {}
    line_arr = line.split(";")
    status = line_arr[0].lower()
    if status not in PATCH_RULES.keys():
        return None
    status_dict = {CONST.STATUS: status}
    status_dict.update(PATCH_RULES[status])
    # parse status line
    if len(line_arr) > 1:
        # parse additional rule per OS
        for rule in line_arr[1:]:
            rule = rule.strip()
            try:
                ret = re.match(r'(\S+)\[(.*)\]', rule)
            except BaseException:
                print("Incompatible status {} for {}".format(line, patch_name))
                return None
            if not ret or len(ret.groups()) < 2:
                print("Error on parsing line {}".format(line))
                return None
            status_dict[ret.group(1)] = ret.group(2).split(',')
    return status_dict

# ----------------------------------------------------------------------


def load_patch_table(path, k_version, patch_table_name=None):
    """
    Load patch list for kernel major.minor (e.g. 6.12) from a status table file.
    patch_table_name: basename or absolute path. Default: Patch_Status_Table.txt
                      in path (same directory as other patch metadata).
    """
    if not patch_table_name:
        patch_table_name = CONST.PATCH_TABLE_NAME
    if os.path.isabs(patch_table_name):
        patch_table_filename = patch_table_name
    else:
        patch_table_filename = os.path.join(path, patch_table_name)

    print("Loading patch table {} kver:{}".format(patch_table_filename, k_version))

    if not os.path.isfile(patch_table_filename):
        print("Err: file {} not found".format(patch_table_filename))
        return None

    # opening the file
    patch_table_file = open(patch_table_filename, "r")
    # reading the data from the file
    patch_table_data = patch_table_file.read()
    # splitting the file data into lines
    patch_table_lines = patch_table_data.splitlines()
    patch_table_file.close()

    # Extract patch table for specified kernel version
    kversion_line = "Kernel-{}".format(k_version)
    table_ofset = 0
    for table_ofset, line in enumerate(patch_table_lines):
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        if stripped == kversion_line:
            break

    # if kernel version not found
    if table_ofset >= len(patch_table_lines) - 5:
        print("Err: kernel version {} not found in {}".format(k_version, patch_table_filename))
        return None

    table = []
    delimiter_count = 0
    column_names = None
    for idx, line in enumerate(patch_table_lines[table_ofset:]):
        stripped = line.strip()
        if stripped.startswith("#"):
            continue
        if CONST.PATCH_TABLE_DELIMITER in line:
            delimiter_count += 1
            if delimiter_count >= 3:
                print("Err: too much leading delimers line #{}: {}".format(table_ofset + idx, line))
                return None
            elif table or delimiter_count == 2:
                break
            continue

        # line without delimiter but header still not found
        if delimiter_count > 0:
            if not column_names:
                column_names = get_line_elements(line)
                if not column_names:
                    print("Err: parsing table header line #{}: {}".format(table_ofset + idx, line))
                    return None
                delimiter_count = 0
                continue
            elif column_names:
                if not stripped:
                    continue
                line_arr = get_line_elements(line)
                if len(line_arr) != len(column_names):
                    print("Err: patch table wrong format linex #{}: {}".format(table_ofset + idx, line))
                    return None
                table_line = dict(zip(column_names, line_arr))
                patch_status_line = table_line[CONST.STATUS]
                patch_status = parse_status(patch_status_line, table_line[CONST.PATCH_NAME])
                if not patch_status:
                    print("Err: can't parse patch {} line #{} status: \"{}\"".format(table_line[CONST.PATCH_NAME],
                                                                                     idx,
                                                                                     patch_status_line))
                    return None
                table_line[CONST.STATUS] = patch_status
                table_line[CONST.PATCH_DST] = None
                table.append(table_line)

    return table

# ----------------------------------------------------------------------


def is_version_greater(v1, v2):
    def parse_version(v):
        v = v.replace('v', '')
        if not v.replace('.', '').isdigit():
            raise ValueError("Invalid version format: {}".format(v))
        return list(map(int, v.split('.')))

    parts1 = parse_version(v1)
    parts2 = parse_version(v2)

    # Pad shorter list with zeros so lengths match
    max_len = max(len(parts1), len(parts2))
    parts1.extend([0] * (max_len - len(parts1)))
    parts2.extend([0] * (max_len - len(parts2)))

    return parts1 >= parts2

# ----------------------------------------------------------------------


def copy_to_accepted_filter(patch, accepted_folder, candidate_folder, kver):
    ret = accepted_folder
    if patch[CONST.SUBVERSION]:
        if is_version_greater(kver, patch[CONST.SUBVERSION]):
            ret = None
    patch[CONST.PATCH_DST] = CONST.PATCH_ACCEPTED
    return ret

# ----------------------------------------------------------------------


def copy_to_candidate_filter(patch, accepted_folder, candidate_folder, kver):
    ret = candidate_folder
    if patch[CONST.SUBVERSION]:
        if is_version_greater(kver, patch[CONST.SUBVERSION]):
            ret = None
    patch[CONST.PATCH_DST] = CONST.PATCH_CANDIDATE
    return ret

# ----------------------------------------------------------------------


def copy_to_accepted_ver_filter(patch, accepted_folder, candidate_folder, kver):
    ret = candidate_folder
    if is_version_greater(kver, patch[CONST.SUBVERSION]):
        ret = None
    patch[CONST.PATCH_DST] = CONST.PATCH_ACCEPTED
    return ret

# ----------------------------------------------------------------------


def copy_to_candidate_ver_filter(patch, accepted_folder, candidate_folder, kver):
    ret = candidate_folder
    if is_version_greater(kver, patch[CONST.SUBVERSION]):
        ret = None
    patch[CONST.PATCH_DST] = CONST.PATCH_CANDIDATE
    return ret

# ----------------------------------------------------------------------


def skip_patch_filter(patch, accepted_folder, candidate_folder, kver):
    patch[CONST.PATCH_DST] = CONST.PATCH_CANDIDATE
    return None

# ----------------------------------------------------------------------


def resolve_patch_src(src_folder, patch_name, kver, kver_major, nos, os_list, arch, kver_list):
    """Pick a local fix, a NOS overlay, or the base patch.

    Order:
      1. linux-<major.minor>/third-party/<kver>/<patch>, then
         linux-<major.minor>/third-party/<patch>. A same-named file here
         is a local fix (often a third-party conflict). It is not part of
         the hw-mgmt series; send it upstream.
      2. arm64 and aspeed: linux-<major.minor>/<nos>/<arch>/<kver>/<patch>
         (arm64 folder is arm, aspeed folder is aspeed). Overwrites
         linux-x.y/<patch> for that NOS/kver.
      3. linux-<major.minor>/<nos>/<patch> when status has os[<nos>]
         (existing x86 and all-arch NOS copy; amd64 does not walk <arch>/<kver>/).
      4. linux-<major.minor>/<patch>
    kver[6.12.94] documents an overlay; a matching file is also auto-selected.
    """
    base = os.path.join(src_folder, "linux-{}".format(kver_major))
    candidates = [
        os.path.join(base, "third-party", kver, patch_name),
        os.path.join(base, "third-party", patch_name),
    ]
    nos_ok = nos and nos != "None" and nos in CONST.PATCH_OS_SUBFOLDERS and nos != "default"
    use_arm_kver_overlay = (
        arch in CONST.ARM_KVER_OVERLAY_ARCHES and
        nos_ok and
        ((not kver_list) or (kver in kver_list))
    )
    if use_arm_kver_overlay:
        arch_folder = CONST.PATCH_ARCH_FOLDERS.get(arch, "arm")
        candidates.append(os.path.join(base, nos, arch_folder, kver, patch_name))
    if nos in os_list and nos in CONST.PATCH_OS_SUBFOLDERS:
        candidates.append(os.path.join(base, nos, patch_name))
    candidates.append(os.path.join(base, patch_name))

    for path in candidates:
        if os.path.isfile(path):
            return path
    return candidates[-1]


def filter_patch_list(patch_list, src_folder, accepted_folder, candidate_folder, kver, nos=None, arch=None):
    kver_major = ".".join(kver.split('.')[0:2])

    for patch in patch_list:
        patch_status = patch[CONST.STATUS]
        take_list = patch_status.get(CONST.TAKE_PATCH, [])
        skip_list = patch_status.get(CONST.SKIP_PATCH, [])
        os_list = patch_status.get(CONST.OS_ALT_PATCH, [])
        kver_list = [v.strip() for v in patch_status.get("kver", []) if v.strip()]
        from_list = [v.strip() for v in patch_status.get("from", []) if v.strip()]

        filter_name = patch_status[CONST.FILTER]
        filter_fn = globals()[filter_name]
        dst_folder = filter_fn(patch, accepted_folder, candidate_folder, kver)

        take_strong = nos in take_list or nos in os_list
        skip_strong = nos in skip_list
        if from_list and not any(is_version_greater(kver, v) for v in from_list):
            continue
        # The change is part of the kernel from "subversion" on, so the patch
        # cannot apply there. take[]/os[] must not bring it back.
        subversion = patch.get(CONST.SUBVERSION)
        if subversion and is_version_greater(kver, subversion):
            continue
        if (take_strong and skip_strong) or ("ALL" in take_list and "ALL" in skip_list) or "ALL" in os_list:
            print("ERR: Conflict in patch status options\n{} : {}".format(patch[CONST.PATCH_NAME], patch[CONST.STATUS]))
            sys.exit(1)

        if skip_strong:
            continue
        elif take_strong:
            if not dst_folder:
                dst_folder = candidate_folder
        elif "ALL" in take_list:
            if not dst_folder:
                dst_folder = candidate_folder
        elif "ALL" in skip_list or dst_folder is None:
            continue

        src_path = resolve_patch_src(src_folder, patch[CONST.PATCH_NAME], kver, kver_major,
                                     nos, os_list, arch, kver_list)
        default_src = os.path.join(src_folder, "linux-{}".format(kver_major), patch[CONST.PATCH_NAME])
        if src_path != default_src:
            print("Using overlay {} for {}".format(src_path, patch[CONST.PATCH_NAME]))
        patch[CONST.SRC] = src_path
        patch[CONST.DST] = "{}/{}".format(dst_folder, patch[CONST.PATCH_NAME])

# ----------------------------------------------------------------------


def os_cmd(cmd):
    return os.system(cmd)

# ----------------------------------------------------------------------


def print_patch_all(patch_list):
    for patch_ent in patch_list:
        print("{} -> {}".format(patch_ent.get(CONST.SRC, "None"), patch_ent.get(CONST.DST, "Skip")))

# ----------------------------------------------------------------------


def process_patch_list(patch_list):
    files_copyed = 0
    for patch in patch_list:
        if CONST.DST in patch.keys():
            src_path = patch[CONST.SRC]
            dst_path = patch[CONST.DST]
            if not os.path.isfile(src_path):
                print("Err: patch source missing: {}".format(src_path))
                return False
            if not os_cmd('cp {} {}'.format(src_path, dst_path)):
                files_copyed += 1
    print("Copyed {} files".format(files_copyed))
    return True

# ----------------------------------------------------------------------


def update_series(patch_list, series_path, delimiter="", dst_type=None):
    # Load seried file
    if not os.path.isfile(series_path):
        print("Err. Series file {} missing.".format(series_path))
        return 1
    siries_file = open(series_path, "r")
    siries_file_lines = siries_file.readlines()
    siries_file_lines = trim_array_str(siries_file_lines)
    siries_file.close()
    new_patch_list = []

    for patch in patch_list:
        if CONST.DST not in patch.keys():
            continue
        # Add patches only from specific dst
        if dst_type and patch[CONST.PATCH_DST] != dst_type:
            continue
        patch_name = patch[CONST.PATCH_NAME]
        if patch_name not in siries_file_lines:
            print("Add to sieries {}".format(patch_name))
            new_patch_list.append(patch_name)

    if new_patch_list:
        print("Updating series {}".format(series_path))
        siries_file = open(series_path, "a")
        siries_file.write('{}\n'.format(delimiter))
        siries_file.write('\n'.join(new_patch_list))
        siries_file.close()
        print("Updated")
    else:
        print("No need to update series")

    return 0

# ----------------------------------------------------------------------


def parse_config_line(config_option_line):
    option = None
    status = None
    if "=" in config_option_line:
        option_res = re.match(r'^(\S+)=(\S+)', config_option_line)
        if option_res:
            option = option_res.group(1)
            status = option_res.group(2)
    elif "is not set" in config_option_line:
        option_res = re.match(r'#\s*(\S+) is not set', config_option_line)
        if option_res:
            option = option_res.group(1)
            status = None
    if option:
        return option, status

    return None, None

# ----------------------------------------------------------------------


def produce_config_line(option, status):
    if status is None:
        config_option_line = "# {} is not set".format(option)
    else:
        config_option_line = "{}={}".format(option, status)

    return config_option_line

# ----------------------------------------------------------------------


def load_config_to_dict(config_path, section):

    if not os.path.isfile(config_path):
        print("Err. File {} missing.".format(config_path))
        return False
    config_file = open(config_path, "r")
    config_file_lines = config_file.readlines()
    config_file.close()
    config_file_lines = trim_array_str(config_file_lines)

    config_dict = {}
    curr_section = None
    for line in config_file_lines:
        re_section = re.match(r'.*\[([a-z0-9:]+)\]', line)
        if re_section:
            curr_section = re_section.group(1)
            continue
        if curr_section == section:
            option, status = parse_config_line(line)
            if option:
                config_dict[option] = status
    return config_dict

# ----------------------------------------------------------------------


def parse_kconfig_filename(path):
    """Return (major, minor) for kconfig_7_2.txt, else None. Ignore kconfig_*_full.txt."""
    name = os.path.basename(path)
    match = re.match(r'^kconfig_(\d+)_(\d+)\.txt$', name)
    if not match:
        return None
    return int(match.group(1)), int(match.group(2))


def resolve_kconfig_file(src_folder, kver_arr):
    """kconfig_<major>_<minor>.txt, else closest older file.

    Example: kconfig_7_3.txt missing -> kconfig_7_2.txt, then 7.1, 7.0.
    If this major has no kconfig, use the newest lower major (6.12 for 7.3).
    Never pick a newer kconfig than the requested kernel.
    """
    want_major = int(kver_arr[0])
    want_minor = int(kver_arr[1])
    exact = os.path.join(src_folder, "kconfig_{}_{}.txt".format(want_major, want_minor))
    if os.path.isfile(exact):
        return exact

    found = []
    if os.path.isdir(src_folder):
        for name in os.listdir(src_folder):
            parsed = parse_kconfig_filename(name)
            if not parsed:
                continue
            major, minor = parsed
            if (major, minor) >= (want_major, want_minor):
                continue
            found.append((major, minor, os.path.join(src_folder, name)))
    if not found:
        print("Err. File {} missing.".format(exact))
        return None

    same_major = [item for item in found if item[0] == want_major]
    pool = sorted(same_major if same_major else found)
    path = pool[-1][2]
    print("Warn. {} missing; using closest {}".format(exact, path))
    return path


def process_config(ref_cfg_filename, dst_cfg, delimiter="", arch="amd64", sub_type=""):
    # Load src config file
    ref_config = load_config_to_dict(ref_cfg_filename, "{}:{}".format(arch, sub_type))
    if ref_config is False:
        ref_config = {}
    if not ref_config:
        print("Info. Not found config for [{}:{}] in ref config file {}".format(arch, sub_type, ref_cfg_filename))
    else:
        print("Trget [{}:{}]".format(arch, sub_type))
    if os.path.isfile(dst_cfg):
        src_config_file = open(dst_cfg, "r")
        src_config_file_lines = src_config_file.readlines()
        src_config_file.close()
        src_config_file_lines = trim_array_str(src_config_file_lines)
    else:
        print("Warn. Missing config file {}. It will be creted.".format(dst_cfg))
        src_config_file_lines = []

    dst_config_lines = []
    ref_config_keys = ref_config.keys()

    for conf_line in src_config_file_lines:
        option, _ = parse_config_line(conf_line)
        if option and option in ref_config_keys:
            conf_line_new = produce_config_line(option, ref_config[option])
            if conf_line_new != conf_line:
                print("Change config: \"{}\" -> \"{}\"".format(conf_line, conf_line_new))
            ref_config.pop(option)
            ref_config_keys = ref_config.keys()
        else:
            conf_line_new = conf_line

        dst_config_lines.append(conf_line_new)

    if ref_config:
        dst_config_lines.append(delimiter)

    for key, val in ref_config.items():
        conf_line_new = produce_config_line(key, val)
        print("Add config:    \"{}\"".format(conf_line_new))
        dst_config_lines.append(conf_line_new)

    return dst_config_lines


def get_tool_path():
    tool_path = os.path.dirname(os.path.abspath(__file__))
    return tool_path + "/"

# ----------------------------------------------------------------------


def get_hw_mgmt_ver():
    ver = ""
    tool_path = get_tool_path()
    changelog_path = "{}/../../debian/changelog".format(tool_path)
    changelog_file = open(changelog_path, "r")
    changelog_ver_line = changelog_file.readline().strip('\n')
    version_res = re.match(r'.*\(1.mlnx.(.*)\)', changelog_ver_line)
    if version_res:
        ver = version_res.group(1)
    return ver

# ----------------------------------------------------------------------


class RawTextArgumentDefaultsHelpFormatter(
    argparse.ArgumentDefaultsHelpFormatter,
    argparse.RawTextHelpFormatter
):
    """
        @summary:
            Formatter class for pretty print ArgumentParser help
    """
    pass


# ----------------------------------------------------------------------
if __name__ == '__main__':
    CMD_PARSER = argparse.ArgumentParser(formatter_class=RawTextArgumentDefaultsHelpFormatter, description="hw-management thermal control")
    CMD_PARSER.add_argument("--version", action="version", version="{}".format(VERSION))
    CMD_PARSER.add_argument("--kernel_version",
                            dest="k_version",
                            help="Kernel version: 5.10.43/5.10.103/any other",
                            required=True)
    CMD_PARSER.add_argument("--patch_table",
                            dest="patch_table",
                            help="Patch status table file: basename under --src_folder, or absolute path.\n"
                            "Default: Patch_Status_Table.txt. Use Patch_BMC_Status_Table.txt for a second\n"
                            "deploy pass (e.g. SONiC BMC after vendor table + Aspeed baseline patches).",
                            default=CONST.PATCH_TABLE_NAME,
                            required=False)
    CMD_PARSER.add_argument("-s", "--src_folder",
                            dest="src_folder",
                            help=argparse.SUPPRESS,
                            default=None,
                            required=False)
    CMD_PARSER.add_argument("--dst_accepted_folder",
                            dest="dst_accepted_folder",
                            help="Dst folder with accepted patches.\n"
                            "If not specified - all patches will be copied to candidate folder",
                            default=None,
                            required=False)
    CMD_PARSER.add_argument("--dst_candidate_folder",
                            dest="dst_candidate_folder",
                            help="Dst folder with candidate patches",
                            required=True)
    CMD_PARSER.add_argument("--series_file",
                            dest="series_file",
                            help="Update series file located by passed path.\n"
                            "In case this argument is missing - skip series update\n"
                            "All added patches will be added to the end of series",
                            required=True)
    CMD_PARSER.add_argument("--config_file",
                            dest="config_file",
                            help="Will update kernel CONFIG with the all flags.\n"
                            "In case of using together with --config_file_downstream argument - will be copied\n"
                            "only CONFIG_(s) marked as upstream",
                            required=False)
    CMD_PARSER.add_argument("--config_file_downstream",
                            dest="config_file_downstream",
                            help="Will update kernel CONFIG with the flags related only to  downstream configuration.\n"
                            "In case this argument is missing - all CONFIG_* options will be passed\n"
                            "to file specified in --config_file argument\n"
                            "This argument can be used only together with --config_file",
                            required=False)
    CMD_PARSER.add_argument("--os_type",
                            dest="os_type",
                            help="Special integration type.\n"
                            "In case this argument is missing - don't apply special integration rule\n",
                            default="None",
                            choices=["None", "sonic", "opt", "cumulus", "nvos", "dvs"],
                            required=False)
    CMD_PARSER.add_argument("--arch",
                            dest="arch",
                            help="Arch type...",
                            default="amd64",
                            choices=["amd64", "arm64", "aspeed"],
                            required=False)
    CMD_PARSER.add_argument("--verbose",
                            dest="verbose",
                            help="Verbose output",
                            default=False,
                            required=False)

    hw_mgmt_ver = get_hw_mgmt_ver()
    args = vars(CMD_PARSER.parse_args())
    src_folder = args["src_folder"]
    if not src_folder:
        src_folder = get_tool_path()

    accepted_folder = args["dst_accepted_folder"]
    candidate_folder = args["dst_candidate_folder"]
    k_version = args["k_version"]

    kver_arr = k_version.split(".")
    if len(kver_arr) < 3:
        print("Err: wrong kernel version {}. Should be specified in format XX.XX.XX".format(k_version))
        sys.exit(1)
    k_version_major = ".".join(kver_arr[0:2])

    patch_table = None
    config_diff = None

    print("-> Process patches")
    patch_table = load_patch_table(src_folder, k_version_major, args["patch_table"])
    if patch_table is None:
        print("Can't load patch table from folder {}".format(src_folder))
        sys.exit(1)

    if not accepted_folder:
        print("Accepted folder not specified.\nAll patches will be copied to: {}".format(candidate_folder))
        filter_patch_list(patch_table,
                          src_folder,
                          candidate_folder,
                          candidate_folder,
                          k_version,
                          args["os_type"],
                          args["arch"])
    else:
        filter_patch_list(patch_table,
                          src_folder,
                          accepted_folder,
                          candidate_folder,
                          k_version,
                          args["os_type"],
                          args["arch"])

    if args["verbose"]:
        print_patch_all(patch_table)

    print("-> Copy patches")
    res = process_patch_list(patch_table)
    if not res:
        print("-> Copy patches error")
        sys.exit(1)
    print("-> Copy patches done")

    if args["series_file"]:
        print("-> Process series")
        delimiter_line = CONST.SERIES_DELIMITER.format(hw_mgmt_ver=hw_mgmt_ver)
        res = update_series(patch_table,
                            args["series_file"],
                            delimiter_line,
                            dst_type=None)
        if res:
            sys.exit(1)
        print("-> Update series done")

    config_file_name = args["config_file"]
    if config_file_name:
        src_cfg_filename = resolve_kconfig_file(src_folder, kver_arr)
        if not src_cfg_filename:
            print("Warn. No kconfig_*.txt found; leaving {} unchanged".format(config_file_name))
            sys.exit(0)
        print("-> Processing upstream config {}".format(args["config_file"]))
        delimiter_line = CONST.CONFIG_DELIMITER.format(hw_mgmt_ver=hw_mgmt_ver)
        config_res = process_config(src_cfg_filename, config_file_name, delimiter_line, arch=args["arch"], sub_type="upstream")

        if config_res:
            config_file = open(config_file_name, "w")
            config_file.write('\n'.join(config_res))
            config_file.close()

        if args["config_file_downstream"]:
            config_file_name = args["config_file_downstream"]

        print("-> Processing downstream config {}".format(config_file_name))
        delimiter_line = CONST.CONFIG_DELIMITER.format(hw_mgmt_ver=hw_mgmt_ver)
        config_res = process_config(src_cfg_filename, config_file_name, delimiter_line, arch=args["arch"], sub_type="downstream")

        if config_res:
            config_file = open(config_file_name, "w")
            config_file.write('\n'.join(config_res))
            config_file.close()
        print("-> Update config done")
    sys.exit(0)
