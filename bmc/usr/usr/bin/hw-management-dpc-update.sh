#!/bin/bash
################################################################################
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2025-2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
#
# Redistribution and use in source and binary forms, with or without
# modification, are permitted provided that the following conditions are met:
#
# 1. Redistributions of source code must retain the above copyright
#    notice, this list of conditions and the following disclaimer.
# 2. Redistributions in binary form must reproduce the above copyright
#    notice, this list of conditions and the following disclaimer in the
#    documentation and/or other materials provided with the distribution.
# 3. Neither the names of the copyright holders nor the names of its
#    contributors may be used to endorse or promote products derived from
#    this software without specific prior written permission.
#
# Alternatively, this software may be distributed under the terms of the
# GNU General Public License ("GPL") version 2 as published by the Free
# Software Foundation.
#
# THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
# AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
# IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
# ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE
# LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
# CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
# SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
# INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
# CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
# ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
# POSSIBILITY OF SUCH DAMAGE.
#
# VR DPC Update - BMC package / JSON entrypoint
#
# Installed path:
#   /usr/bin/hw-management-dpc-update.sh
#
# OpenBMC port of the CPU hw-management-dpc-update.sh wrapper:
# - BusyBox userland (tar/awk/sed/grep/mktemp); requires bash + jq (recipe RDEPENDS)
# - No Python
# - JSON matches hw-management-vr-dpc-update-all.sh (BomRecords preferred, optional
#   RevId[] flavours, legacy Devices)
#
# Usage:
#   hw-management-dpc-update.sh <pkg.tar.gz|config.json>
#   hw-management-dpc-update.sh --verify <pkg.tar.gz|config.json>
#   hw-management-dpc-update.sh --force <pkg.tar.gz|config.json>
#   hw-management-dpc-update.sh --ignore-poweron <pkg.tar.gz|config.json>
#   hw-management-dpc-update.sh --show [--json]
#
# Notes:
# - Flags can appear before/after the package or JSON path.
# - Debug output must never contaminate stdout that callers parse:
#   set DPC_DEBUG=1 for stderr-only debug logs.
# - Tar extraction is quiet by default; set DPC_VERBOSE=1 to print tar file lists.
#
# Tool lookup order (preferred first):
#   1) /usr/bin
#   2) $DPC_TOOLS_PATHS (colon-separated directories)
#
# Dependencies:
# - bash, tar, jq
# - VR readout: i2cget/i2cset and /var/run/hw-management/config/devtree
################################################################################

# OpenBMC images may invoke this via BusyBox sh; re-exec bash when available.
if [ -z "${BASH_VERSION:-}" ]; then
  if command -v bash >/dev/null 2>&1; then
    exec bash "$0" "$@"
  fi
  echo "[DPC] ERROR: This script requires bash (not /bin/sh). 'bash' not found." >&2
  exit 1
fi

set -euo pipefail

LOG_PREFIX="[DPC]"
LOG_TAG="vr_dpc_update"
SYSTEM_BOM_FILE="${DPC_SYSTEM_BOM_FILE:-/var/run/hw-management/config/bom}"
SYSTEM_REV_ID_FILE="${DPC_SYSTEM_REV_ID_FILE:-/var/run/hw-management/config/rev_id}"
SYSTEM_HID_FILE="${DPC_SYSTEM_HID_FILE:-/var/run/hw-management/config/hid}"
BMC_TO_CPU_CTRL="${DPC_BMC_TO_CPU_CTRL:-/var/run/hw-management/system/bmc_to_cpu_ctrl}"
PWR_DOWN_FILE="${DPC_PWR_DOWN_FILE:-/var/run/hw-management/system/pwr_down}"

# EXIT traps run after locals go out of scope under `set -u`.
DPC_TMPDIR=""
DPC_TGT_FILE=""
DPC_PKG_DIR=""
DPC_JSON_FILE=""
DPC_ALLOW_ABSOLUTE=0
DPC_DEVICES_PATH=""
DPC_SKIP_IDENTICAL=1
DPC_VERIFY_ONLY=0
DPC_IGNORE_POWERON=0
DPC_ENTRY_STATUS=""
DPC_ENTRY_HW_DEV=""
DPC_ENTRY_CUR_MODEL=""
DPC_ENTRY_CUR_REV=""
# After a Renesas flash, load this OTP configuration into RAM (RESTORE_CFG 0xF2)
# so USER_DATA revision is visible without an AC cycle. Rails must not be regulating.
DPC_RENESAS_RESTORE_CFG_ID="${DPC_RENESAS_RESTORE_CFG_ID:-14}"

dpc_cleanup() {
  [ -n "${DPC_TGT_FILE:-}" ] && rm -f "$DPC_TGT_FILE"
  [ -n "${DPC_TMPDIR:-}" ] && rm -rf "$DPC_TMPDIR"
  return 0
}
trap dpc_cleanup EXIT

die() {
  echo "${LOG_PREFIX} ERROR: $*" >&2
  logger -t "$LOG_TAG" -p daemon.err "$*" 2>/dev/null || true
  exit 1
}

info() {
  echo "${LOG_PREFIX} $*"
  logger -t "$LOG_TAG" -p daemon.info "$*" 2>/dev/null || true
}

debug() {
  if [ "${DPC_DEBUG:-0}" = "1" ]; then
    echo "${LOG_PREFIX} DEBUG: $*" >&2
  fi
}

if [ "${DPC_DEBUG:-0}" = "1" ]; then
  debug "Debug logging enabled (DPC_DEBUG=1)"
  debug "DPC_TOOLS_PATHS=${DPC_TOOLS_PATHS:-}"
  debug "DPC_DEVTREE_PATH=${DPC_DEVTREE_PATH:-/var/run/hw-management/config/devtree}"
fi

usage() {
  cat >&2 <<'EOF'
Usage:
  hw-management-dpc-update.sh <dpc_pkg.tar.gz|json_config_file>
  hw-management-dpc-update.sh --show [--json]
  hw-management-dpc-update.sh [--force] [--verify] [--ignore-poweron] <dpc_pkg.tar.gz|json_config_file>

Options:
  --show             Print current VR model+revision information
  --json             With --show, output machine-readable JSON
  --force            Run update even if identical
  --verify           Verify prerequisites (pkg/JSON layout, scripts, I2C) but do not update
                     Requires BMC I2C ownership (echo 1 > bmc_to_cpu_ctrl)
  --ignore-poweron   Flash even if the CPU/main domain is powered on (pwr_down != 1).
                     BMC I2C ownership is still required.

JSON format matches hw-management-vr-dpc-update-all.sh:
  BomRecords[] (preferred; glob-match runtime BOM) or legacy top-level Devices[].
  Optional BomRecords[].RevId[] selects Devices by SYS_FRU revision (e.g. 18a1).
  Empty or omitted RevId is ignored (use BomRecords[].Devices).
  Runtime revision: /var/run/hw-management/config/rev_id or $DPC_SYSTEM_REV_ID.

Relative ConfigFile / CrcFile / DeviceConfigFile paths are resolved against the
extracted package directory (tar) or the JSON file's directory. Tar packages
reject absolute paths and any path that escapes the package directory.
JSON-file mode allows absolute paths (hw-management-vr-dpc-update-all.sh format).

Exit codes:
  0  Success (including "skipped: identical")
  1  Failure
EOF
}

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Missing required command: $1"
}

dpc_tolower() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

is_tar_pkg() {
  case "$1" in
    *.tar.gz|*.tgz|*.tar) return 0 ;;
    *) return 1 ;;
  esac
}

is_json_cfg() {
  case "$1" in
    *.json) return 0 ;;
    *) return 1 ;;
  esac
}

is_infineon_device_type() {
  case "$(dpc_tolower "$1")" in
    xdpe*) return 0 ;;
    *) return 1 ;;
  esac
}

is_renesas_device_type() {
  case "$(dpc_tolower "$1")" in
    raa*|rrv*) return 0 ;;
    *) return 1 ;;
  esac
}

_iter_tool_dirs() {
  echo "/usr/bin"
  if [ -n "${DPC_TOOLS_PATHS:-}" ]; then
    local IFS=":"
    local d
    for d in $DPC_TOOLS_PATHS; do
      [ -n "$d" ] && echo "$d"
    done
  fi
}

find_tool() {
  local name="$1"
  local d
  debug "find_tool name=$name"
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    if [ -f "$d/$name" ]; then
      debug "find_tool hit: $d/$name"
      echo "$d/$name"
      return 0
    fi
  done <<EOF
$(_iter_tool_dirs)
EOF
  debug "find_tool miss: $name"
  return 1
}

realpath_fallback() {
  if command -v realpath >/dev/null 2>&1; then
    realpath "$1"
    return 0
  fi
  if command -v readlink >/dev/null 2>&1 && readlink -f / >/dev/null 2>&1; then
    readlink -f "$1"
    return 0
  fi
  case "$1" in
    /*) echo "$1" ;;
    *) echo "$(pwd -P)/$1" ;;
  esac
}

# True if any path component is '..' (BusyBox-safe; no GNU realpath -m).
path_has_dotdot() {
  local rest="$1"
  local comp
  while [ -n "$rest" ]; do
    case "$rest" in
      */*)
        comp="${rest%%/*}"
        rest="${rest#*/}"
        ;;
      *)
        comp="$rest"
        rest=""
        ;;
    esac
    if [ "$comp" = ".." ]; then
      return 0
    fi
  done
  return 1
}

# Resolve ConfigFile / CrcFile / DeviceConfigFile against base_dir.
# Tar packages (allow_absolute=0): relative paths only; after realpath the
# result must stay under base_dir ($base_abs/*). Absolute paths and '..'
# components are rejected so a crafted package cannot point privileged
# vendor updaters at host files.
# JSON-file mode (allow_absolute=1): absolute paths are allowed (standalone
# BMC JSON, same as hw-management-vr-dpc-update-all.sh). Relative paths must
# still stay under base_dir (the JSON file's directory). '..' is always rejected.
# If the file does not exist, a logical path under base_dir is returned so
# callers can report "file not found" instead of a confusing escape error.
resolve_pkg_file() {
  local base_dir="$1"
  local path="$2"
  local allow_absolute="${3:-${DPC_ALLOW_ABSOLUTE:-0}}"
  local resolved base_abs joined

  [ -n "$path" ] || { echo ""; return 0; }

  if path_has_dotdot "$path"; then
    die "Package path contains '..': $path"
  fi

  case "$path" in
    /*)
      if [ "$allow_absolute" != "1" ]; then
        die "Absolute package paths are not allowed: $path"
      fi
      echo "$path"
      return 0
      ;;
  esac

  base_abs="$(realpath_fallback "$base_dir" 2>/dev/null)" || \
    die "Cannot resolve package base directory: $base_dir"
  [ -n "$base_abs" ] || die "Cannot resolve package base directory: $base_dir"

  joined="${base_dir}/${path}"
  if [ -e "$joined" ]; then
    resolved="$(realpath_fallback "$joined" 2>/dev/null)" || \
      die "Cannot resolve package path: $path"
    case "$resolved" in
      "$base_abs"/*) echo "$resolved" ;;
      *) die "Package path escapes base directory: $path" ;;
    esac
  else
    # Missing file: return a logical path under the canonical base so
    # validate_devices_at_path can report "not found" (never allow '..').
    resolved="${base_abs}/${path}"
    case "$resolved" in
      "$base_abs"/*) echo "$resolved" ;;
      *) die "Package path escapes base directory: $path" ;;
    esac
  fi
}

dpc_tar_tf() {
  tar -tf "$1" 2>/dev/null || tar -tzf "$1"
}

dpc_tar_tvf() {
  tar -tvf "$1" 2>/dev/null || tar -tvzf "$1"
}

# Reject tar members that can escape the extraction directory.
assert_safe_tar_members() {
  local pkg_path="$1"
  local member rest comp line

  while IFS= read -r member; do
    [ -z "$member" ] && continue
    case "$member" in
      /*|~*)
        die "Unsafe archive member (absolute path): $member"
        ;;
    esac
    rest="$member"
    while [ -n "$rest" ]; do
      case "$rest" in
        */*)
          comp="${rest%%/*}"
          rest="${rest#*/}"
          ;;
        *)
          comp="$rest"
          rest=""
          ;;
      esac
      if [ "$comp" = ".." ]; then
        die "Unsafe archive member (parent-directory path): $member"
      fi
    done
  done <<EOF
$(dpc_tar_tf "$pkg_path")
EOF

  while IFS= read -r line; do
    [ -z "$line" ] && continue
    case "$line" in
      l*|h*)
        die "Unsafe archive member (symlink/hardlink not allowed): $line"
        ;;
    esac
  done <<EOF
$(dpc_tar_tvf "$pkg_path" 2>/dev/null || true)
EOF
}

extract_tar_to_dir() {
  local pkg_path="$1"
  local dest="$2"
  assert_safe_tar_members "$pkg_path"
  if [ "${DPC_VERBOSE:-0}" = "1" ]; then
    tar -xvf "$pkg_path" -C "$dest" 2>/dev/null || tar -xvzf "$pkg_path" -C "$dest"
  else
    tar -xf "$pkg_path" -C "$dest" >/dev/null 2>&1 || tar -xzf "$pkg_path" -C "$dest"
  fi
}

conf_get() {
  local file="$1"
  local var="$2"
  local default="${3:-}"
  local line val
  line="$(grep -E "^[[:space:]]*${var}=" "$file" 2>/dev/null | tail -n 1 || true)"
  if [ -z "$line" ]; then
    echo "$default"
    return 0
  fi
  val="${line#*=}"
  val="$(echo "$val" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//")"
  echo "$val"
}

dpc_json_tsv_empty() {
  [ -z "$1" ] || [ "$1" = "-" ]
}

dpc_devtype_match() {
  [ "$(dpc_tolower "$1")" = "$(dpc_tolower "$2")" ]
}

dpc_mps_csv_addr_from_cfg() {
  local csv_file="$1"
  awk -F',' '
    NR==1 { next }
    {
      a=$1
      gsub(/\r/,"",a)
      gsub(/^[[:space:]]+|[[:space:]]+$/,"",a)
      if (a!="") { print tolower(a); exit }
    }
  ' "$csv_file"
}

csv_expected_for_page_cmd() {
  local csv_file="$1"
  local page="$2"
  local cmd_code="$3"
  local val_col
  case "$page" in
    0) val_col=6 ;;
    1) val_col=9 ;;
    2) val_col=12 ;;
    *) return 1 ;;
  esac

  awk -F',' -v cmd="$cmd_code" -v col="$val_col" '
    NR==1 { next }
    {
      c=tolower($2)
      if (c==tolower(cmd)) {
        v=$col
        gsub(/\r/,"",v)
        v=tolower(substr(v,1,6))
        print v
        exit
      }
    }
  ' "$csv_file"
}

renesas_hex_expected_user_data() {
  local hex_file="$1"
  local cmd="$2"

  awk -v wanted="$(dpc_tolower "$cmd")" '
    function hb(c) {
      if (c >= 97 && c <= 102) return c - 87
      if (c >= 48 && c <= 57) return c - 48
      return 0
    }
    function h2n(s) { return hb(substr(s, 1, 1)) * 16 + hb(substr(s, 2, 1)) }
    function word16(lo, hi) { return sprintf("0x%04x", h2n(lo) + h2n(hi) * 256) }
    {
      line = tolower($0)
      gsub(/\r/, "", line)
      gsub(/[[:space:]]/, "", line)
      if (substr(line, 1, 2) != "00") next
      n = length(line)
      if (n < 14 || n % 2 != 0) next
      if (substr(line, 7, 2) != wanted) next
      if ((n / 2) - 5 < 2) next
      last = word16(substr(line, 9, 2), substr(line, 11, 2))
    }
    END { if (last != "") print last }
  ' "$hex_file"
}

renesas_hex_expected_from_filename() {
  local hex_file="$1"
  local which="$2"
  local base="${hex_file##*/}"
  local num

  case "$which" in
    model)
      num="$(printf '%s\n' "$base" | sed -n 's/.*[Dd][Pp][Cc]\([0-9][0-9][0-9][0-9][0-9][0-9]\).*/\1/p' | head -n 1)"
      [ -n "$num" ] || return 1
      printf '0x%s\n' "$(printf '%s' "$num" | tail -c 4)"
      ;;
    rev)
      num="$(printf '%s\n' "$base" | sed -n 's/.*[Rr][Ee][Vv]\([0-9][0-9][0-9][0-9]\).*/\1/p' | head -n 1)"
      [ -n "$num" ] || return 1
      printf '0x%s\n' "$num"
      ;;
    *) return 1 ;;
  esac
}

renesas_hex_expected_model() {
  local hex_file="$1"
  local v=""
  v="$(renesas_hex_expected_from_filename "$hex_file" model)" && {
    echo "$v"
    return 0
  }
  v="$(renesas_hex_expected_user_data "$hex_file" b2)"
  [ -n "$v" ] && echo "$v"
}

renesas_hex_expected_rev() {
  local hex_file="$1"
  local v=""
  v="$(renesas_hex_expected_from_filename "$hex_file" rev)" && {
    echo "$v"
    return 0
  }
  v="$(renesas_hex_expected_user_data "$hex_file" b3)"
  [ -n "$v" ] && echo "$v"
}

infineon_txt_field_get() {
  local txt_file="$1"
  local field="$2"
  local line val
  [ -f "$txt_file" ] || { echo ""; return 0; }
  line="$(grep -iE "^[[:space:]]*${field}[[:space:]]*[:=]" "$txt_file" 2>/dev/null | head -n 1 || true)"
  [ -z "$line" ] && { echo ""; return 0; }
  case "$line" in
    *=*) val="${line#*=}" ;;
    *) val="${line#*:}" ;;
  esac
  val="$(echo "$val" | tr -d '\r' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's/#.*//')"
  echo "$val"
}

infineon_txt_expected_mfr() {
  local txt_file="$1"
  local which="$2"
  local raw
  case "$which" in
    model) raw="$(infineon_txt_field_get "$txt_file" "Loop A USER_DATA_01")" ;;
    rev)   raw="$(infineon_txt_field_get "$txt_file" "Loop A USER_DATA_00")" ;;
    *) echo ""; return 1 ;;
  esac
  [ -z "$raw" ] && { echo ""; return 0; }
  raw="$(dpc_tolower "$raw")"
  case "$raw" in
    0x[0-9a-f]|0x[0-9a-f][0-9a-f]|0x[0-9a-f][0-9a-f][0-9a-f]|0x[0-9a-f][0-9a-f][0-9a-f][0-9a-f])
      printf '0x%04x\n' "$((raw))"
      return 0
      ;;
  esac
  case "$raw" in
    [0-9a-f]|[0-9a-f][0-9a-f]|[0-9a-f][0-9a-f][0-9a-f]|[0-9a-f][0-9a-f][0-9a-f][0-9a-f])
      printf '0x%04x\n' "$((0x$raw))"
      return 0
      ;;
  esac
  echo ""
}

normalize_i2c_addr() {
  local addr="$1"
  addr="$(echo "${addr:-}" | tr -d '\r' | tr '[:upper:]' '[:lower:]')"
  [ -z "$addr" ] && { echo ""; return 0; }
  case "$addr" in
    0x[0-9a-f]*)
      echo "$addr"
      return 0
      ;;
  esac
  case "$addr" in
    [0-9a-f]*)
      printf '0x%02x\n' "$((0x$addr))"
      return 0
      ;;
  esac
  echo ""
}

normalize_system_hid_for_mps() {
  echo "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/^hi(d)?/hid/'
}

read_system_bom() {
  if [ ! -f "$SYSTEM_BOM_FILE" ]; then
    return 1
  fi
  tr -d '\r\n' < "$SYSTEM_BOM_FILE" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//'
}

# SYS_FRU extras "18" + "A1" -> "18a1". Strip NULs/whitespace; case-insensitive match.
normalize_rev_id() {
  printf '%s' "${1:-}" | tr -d '\0\r\n[:space:]' | tr '[:upper:]' '[:lower:]'
}

# RevId from one FRU's Board Extra list. HI180: two extras before HI###.
# HI183: HID is Board Product; extras start with "18" + "A2".
dpc_rev_id_from_fru_extras() {
  local extra hid_i=-1 i=0
  local extras=("$@")
  [ "${#extras[@]}" -ge 2 ] || return 1
  i=0
  while [ "$i" -lt "${#extras[@]}" ]; do
    extra="${extras[$i]}"
    if echo "$extra" | grep -qiE '^hi(d)?[0-9]{3}$'; then
      hid_i=$i
      break
    fi
    i=$((i + 1))
  done
  if [ "$hid_i" -ge 2 ]; then
    extra="$(normalize_rev_id "${extras[$((hid_i - 2))]}${extras[$((hid_i - 1))]}")"
  elif echo "${extras[0]}" | grep -qE '^[0-9]+$' && \
       echo "${extras[1]}" | grep -qiE '^[a-z][0-9a-z]*$'; then
    extra="$(normalize_rev_id "${extras[0]}${extras[1]}")"
  else
    return 1
  fi
  [ -n "$extra" ] || return 1
  printf '%s\n' "$extra"
}

# Parse ipmitool fru print per FRU. Do not flatten Board Extra across FRUs.
# Prefer the FRU whose Board Product matches SYSTEM_HID_FILE (HI183).
# HI180 keeps HID as a Board Extra on that same FRU (N6100_LD / HI180).
# If SYSTEM_HID_FILE is missing, use SYS_FRU extras before any other HID FRU.
dpc_rev_id_from_ipmitool() {
  local want_hid="" line val extra extra_hid prod_hid fru_desc
  local fru_seen_product=0 fru_product_match=0 fru_extra_hid_match=0 fru_is_sys=0
  local fru_extras=()
  local matched_product_extras=()
  local matched_hid_extras=()
  local sys_fru_extras=()
  command -v ipmitool >/dev/null 2>&1 || return 1
  if [ -f "$SYSTEM_HID_FILE" ]; then
    want_hid="$(normalize_system_hid_for_mps "$(normalize_rev_id "$(tr -d '\r\n' < "$SYSTEM_HID_FILE")")")"
  fi

  dpc_fru_commit_current() {
    [ "${#fru_extras[@]}" -gt 0 ] || return 0
    if [ "$fru_product_match" -eq 1 ] && \
       { [ "${#matched_product_extras[@]}" -eq 0 ] || [ "$fru_is_sys" -eq 1 ]; }; then
      matched_product_extras=("${fru_extras[@]}")
    fi
    if [ "$fru_extra_hid_match" -eq 1 ] && \
       { [ "${#matched_hid_extras[@]}" -eq 0 ] || [ "$fru_is_sys" -eq 1 ]; }; then
      matched_hid_extras=("${fru_extras[@]}")
    fi
    if [ "$fru_is_sys" -eq 1 ] && [ "${#sys_fru_extras[@]}" -eq 0 ]; then
      sys_fru_extras=("${fru_extras[@]}")
    fi
  }

  while IFS= read -r line || [ -n "$line" ]; do
    if echo "$line" | grep -qE '^[[:space:]]*FRU[[:space:]]+Device[[:space:]]+Description[[:space:]]*:'; then
      dpc_fru_commit_current
      fru_desc="$(echo "$line" | sed 's/^[[:space:]]*FRU[[:space:]]\{1,\}Device[[:space:]]\{1,\}Description[[:space:]]*:[[:space:]]*//')"
      [ "$fru_desc" = "__END__" ] && break
      fru_extras=()
      fru_seen_product=0
      fru_product_match=0
      fru_extra_hid_match=0
      fru_is_sys=0
      echo "$fru_desc" | grep -q 'SYS_FRU' && fru_is_sys=1
      continue
    fi
    if echo "$line" | grep -qE '^[[:space:]]*Board[[:space:]]+Product[[:space:]]*:'; then
      fru_seen_product=1
      val="$(echo "$line" | sed 's/^[[:space:]]*Board[[:space:]]\{1,\}Product[[:space:]]*:[[:space:]]*//;s/[[:space:]]*$//')"
      prod_hid="$(normalize_system_hid_for_mps "$(normalize_rev_id "$val")")"
      if [ -n "$want_hid" ] && [ "$prod_hid" = "$want_hid" ]; then
        fru_product_match=1
      fi
      continue
    fi
    # Board Extra is below Board Product in the IPMI board area. Skip extras
    # that appear before Product so a prior FRU cannot leak into this one.
    [ "$fru_seen_product" -eq 1 ] || continue
    if echo "$line" | grep -qE '^[[:space:]]*Board[[:space:]]+Extra[[:space:]]*:'; then
      extra="$(normalize_rev_id "$(echo "$line" | sed 's/^[[:space:]]*Board[[:space:]]\{1,\}Extra[[:space:]]*:[[:space:]]*//;s/[[:space:]]*$//')")"
      [ -n "$extra" ] || continue
      fru_extras+=("$extra")
      if echo "$extra" | grep -qiE '^hi(d)?[0-9]{3}$'; then
        extra_hid="$(normalize_system_hid_for_mps "$extra")"
        if [ -z "$want_hid" ] || [ "$extra_hid" = "$want_hid" ]; then
          fru_extra_hid_match=1
        fi
      fi
    fi
  done <<EOF
$(ipmitool fru print 2>/dev/null || true)
FRU Device Description : __END__
EOF
  unset -f dpc_fru_commit_current

  if [ -z "$want_hid" ] && [ "${#sys_fru_extras[@]}" -ge 2 ]; then
    dpc_rev_id_from_fru_extras "${sys_fru_extras[@]}"
  elif [ "${#matched_product_extras[@]}" -ge 2 ]; then
    dpc_rev_id_from_fru_extras "${matched_product_extras[@]}"
  elif [ "${#matched_hid_extras[@]}" -ge 2 ]; then
    dpc_rev_id_from_fru_extras "${matched_hid_extras[@]}"
  else
    return 1
  fi
}

# Persist so other tools (and later invocations) see /var/run/hw-management/config/rev_id.
persist_system_rev_id() {
  local rev="$1"
  local dir
  [ -n "$rev" ] || return 0
  dir="$(dirname "$SYSTEM_REV_ID_FILE")"
  mkdir -p "$dir" 2>/dev/null || return 0
  echo "$rev" > "$SYSTEM_REV_ID_FILE" 2>/dev/null || true
}

read_system_rev_id() {
  local rev=""
  if [ -n "${DPC_SYSTEM_REV_ID:-}" ]; then
    rev="$(normalize_rev_id "$DPC_SYSTEM_REV_ID")"
    [ -n "$rev" ] || return 1
    persist_system_rev_id "$rev"
    printf '%s\n' "$rev"
    return 0
  fi
  if [ -f "$SYSTEM_REV_ID_FILE" ]; then
    rev="$(normalize_rev_id "$(cat "$SYSTEM_REV_ID_FILE")")"
    if [ -n "$rev" ]; then
      printf '%s\n' "$rev"
      return 0
    fi
  fi
  if rev="$(dpc_rev_id_from_ipmitool)"; then
    persist_system_rev_id "$rev"
    printf '%s\n' "$rev"
    return 0
  fi
  return 1
}

json_has_bom_records() {
  [ "$(jq -r '.BomRecords | type // "null"' "$1" 2>/dev/null)" = "array" ]
}

json_has_legacy_devices() {
  [ "$(jq -r '.Devices | type // "null"' "$1" 2>/dev/null)" = "array" ]
}

# Prints array | string | empty for a jq path (empty means ignore RevId).
json_rev_id_kind() {
  local json_file="$1"
  local path="$2"
  local t n v

  t="$(jq -r "${path} | type // \"null\"" "$json_file" 2>/dev/null)" || t="null"
  case "$t" in
    array)
      n="$(jq -r "${path} | length // 0" "$json_file" 2>/dev/null)"
      echo "$n" | grep -qE '^[1-9][0-9]*$' && printf '%s\n' "array" || printf '%s\n' "empty"
      ;;
    string)
      v="$(normalize_rev_id "$(jq -r "${path} // empty" "$json_file" 2>/dev/null)")"
      [ -n "$v" ] && printf '%s\n' "string" || printf '%s\n' "empty"
      ;;
    *)
      printf '%s\n' "empty"
      ;;
  esac
}

find_matching_bom_record_indices() {
  local json_file="$1"
  local system_bom="$2"
  local idx pattern

  while IFS="$(printf '\t')" read -r idx pattern; do
    [ -n "$pattern" ] || continue
    # Unquoted pattern enables glob matching (e.g. V0-K*...-S*...Ab).
    if [[ "$system_bom" == $pattern ]]; then
      printf '%s\n' "$idx"
    fi
  done <<EOF
$(jq -r '.BomRecords | to_entries[] | "\(.key)\t\(.value.bom // "")"' "$json_file" 2>/dev/null)
EOF
}

# First matching BOM index (legacy helper).
find_matching_bom_record_index() {
  find_matching_bom_record_indices "$1" "$2" | head -n 1
}

# Prints RevId[] index whose RevId string matches system_rev (normalized).
find_matching_rev_id_index() {
  local json_file="$1"
  local bom_idx="$2"
  local system_rev="$3"
  local idx rid

  while IFS="$(printf '\t')" read -r idx rid; do
    rid="$(normalize_rev_id "$rid")"
    [ -n "$rid" ] || continue
    if [ "$rid" = "$system_rev" ]; then
      printf '%s\n' "$idx"
      return 0
    fi
  done <<EOF
$(jq -r '.BomRecords['"$bom_idx"'].RevId | to_entries[] | "\(.key)\t\(.value.RevId // "")"' "$json_file" 2>/dev/null)
EOF
  return 1
}

# Sets DPC_DEVICES_PATH to .Devices, .BomRecords[N].Devices, or
# .BomRecords[N].RevId[M].Devices
resolve_devices_path() {
  local json_file="$1"
  local require_system_bom="$2"
  local system_bom=""
  local system_rev=""
  local match_indices=""
  local idx="" kind="" rec_rev="" rev_idx=""
  local specific_path="" fallback_path=""
  local needs_rev=0
  local has_fallback=0

  DPC_DEVICES_PATH=""

  if json_has_bom_records "$json_file"; then
    if ! system_bom="$(read_system_bom)"; then
      if [ "$require_system_bom" = "1" ]; then
        die "System BOM file not found: $SYSTEM_BOM_FILE"
      fi
      return 2
    fi
    if [ -z "$system_bom" ]; then
      if [ "$require_system_bom" = "1" ]; then
        die "System BOM file is empty: $SYSTEM_BOM_FILE"
      fi
      return 2
    fi
    match_indices="$(find_matching_bom_record_indices "$json_file" "$system_bom")"
    if [ -z "$match_indices" ]; then
      die "No BomRecords entry matches system BOM: $system_bom"
    fi

    while IFS= read -r idx; do
      [ -n "$idx" ] || continue
      kind="$(json_rev_id_kind "$json_file" ".BomRecords[$idx].RevId")"
      [ "$kind" != "empty" ] && needs_rev=1
      [ "$kind" = "empty" ] && has_fallback=1
    done <<EOF
$match_indices
EOF

    if [ "$needs_rev" -eq 1 ]; then
      if system_rev="$(read_system_rev_id)"; then
        info "System revision Id: $system_rev"
      elif [ "$has_fallback" -eq 0 ]; then
        die "JSON uses RevId but system revision Id was not found (set $SYSTEM_REV_ID_FILE or DPC_SYSTEM_REV_ID)"
      fi
    fi

    while IFS= read -r idx; do
      [ -n "$idx" ] || continue
      kind="$(json_rev_id_kind "$json_file" ".BomRecords[$idx].RevId")"
      case "$kind" in
        array)
          rev_idx="$(find_matching_rev_id_index "$json_file" "$idx" "$system_rev" || true)"
          if [ -n "$rev_idx" ] && echo "$rev_idx" | grep -qE '^[0-9]+$'; then
            specific_path=".BomRecords[$idx].RevId[$rev_idx].Devices"
            info "Matched BomRecords[$idx] RevId[$rev_idx]=$system_rev for system BOM"
            DPC_DEVICES_PATH="$specific_path"
            return 0
          fi
          ;;
        string)
          rec_rev="$(normalize_rev_id "$(jq -r ".BomRecords[$idx].RevId // empty" "$json_file")")"
          if [ -n "$rec_rev" ] && [ "$rec_rev" = "$system_rev" ]; then
            specific_path=".BomRecords[$idx].Devices"
            info "Matched BomRecords[$idx] RevId=$system_rev for system BOM"
            DPC_DEVICES_PATH="$specific_path"
            return 0
          fi
          ;;
        empty)
          if [ -z "$fallback_path" ]; then
            fallback_path=".BomRecords[$idx].Devices"
          fi
          ;;
      esac
    done <<EOF
$match_indices
EOF

    if [ -n "$fallback_path" ]; then
      info "Matched $fallback_path for system BOM (RevId omitted/empty, ignored)"
      DPC_DEVICES_PATH="$fallback_path"
      return 0
    fi
    die "No BomRecords RevId matches system revision Id: ${system_rev:-<unset>} (BOM: $system_bom)"
  fi

  if json_has_legacy_devices "$json_file"; then
    DPC_DEVICES_PATH=".Devices"
    return 0
  fi

  die "JSON must contain BomRecords[] or legacy Devices[]"
}

json_path_needs_vendor() {
  local json_file="$1"
  local devices_path="$2"
  local vendor="$3"
  local dt

  while IFS= read -r dt; do
    [ -z "$dt" ] && continue
    case "$vendor" in
      infineon) is_infineon_device_type "$dt" && return 0 ;;
      renesas) is_renesas_device_type "$dt" && return 0 ;;
      mps)
        case "$(dpc_tolower "$dt")" in
          mp*) return 0 ;;
        esac
        ;;
    esac
  done <<EOF
$(jq -r "${devices_path}"'[]?.DeviceType // empty' "$json_file" 2>/dev/null || true)
EOF
  return 1
}

dpc_lookup_at_bus_addr() {
  local current_json="$1"
  local bus="$2"
  local addr="$3"
  local naddr hw_dev hw_bus hw_addr hw_model hw_rev

  naddr="$(dpc_tolower "$addr")"
  printf '%s\n' "$current_json" | jq -r '.[] | [.device_name, .bus, .address, .model, .revision_id] | @tsv' | \
  while IFS="$(printf '\t')" read -r hw_dev hw_bus hw_addr hw_model hw_rev; do
    [ "$hw_bus" = "$bus" ] || continue
    [ "$(dpc_tolower "$hw_addr")" = "$naddr" ] || continue
    printf '%s\t%s\t%s\n' "$hw_dev" "$hw_model" "$hw_rev"
    break
  done
}

dpc_eval_target_entry() {
  local current_json="$1"
  local bus="$2"
  local devtype="$3"
  local addr="$4"
  local exp_model="$5"
  local exp_rev="$6"
  local hw_line hw_dev hw_model hw_rev
  local n_cur_model n_cur_rev n_exp_model n_exp_rev

  DPC_ENTRY_STATUS=""
  DPC_ENTRY_HW_DEV=""
  DPC_ENTRY_CUR_MODEL=""
  DPC_ENTRY_CUR_REV=""

  hw_line="$(dpc_lookup_at_bus_addr "$current_json" "$bus" "$addr")"
  if [ -z "$hw_line" ]; then
    DPC_ENTRY_STATUS="NO_HW"
    return 0
  fi
  IFS="$(printf '\t')" read -r hw_dev hw_model hw_rev <<EOF
$hw_line
EOF
  DPC_ENTRY_HW_DEV="$hw_dev"
  DPC_ENTRY_CUR_MODEL="$hw_model"
  DPC_ENTRY_CUR_REV="$hw_rev"

  if ! dpc_devtype_match "$hw_dev" "$devtype"; then
    DPC_ENTRY_STATUS="VENDOR_SKIP"
    return 0
  fi

  if [ -z "${exp_model:-}" ] || [ -z "${exp_rev:-}" ]; then
    DPC_ENTRY_STATUS="NO_TARGET"
    return 0
  fi

  n_cur_model="$(dpc_tolower "$hw_model")"
  n_cur_rev="$(dpc_tolower "$hw_rev")"
  n_exp_model="$(dpc_tolower "$exp_model")"
  n_exp_rev="$(dpc_tolower "$exp_rev")"

  if [ "$n_cur_model" = "$n_exp_model" ] && [ "$n_cur_rev" = "$n_exp_rev" ]; then
    DPC_ENTRY_STATUS="UP_TO_DATE"
  else
    DPC_ENTRY_STATUS="NEEDS_UPDATE"
  fi
}

# Refuse I2C reads/writes unless BMC owns the bus (needed for --verify and flash).
check_bmc_i2c_ownership() {
  local val

  if [ ! -f "$BMC_TO_CPU_CTRL" ]; then
    die "Missing $BMC_TO_CPU_CTRL (take I2C ownership: echo 1 > $BMC_TO_CPU_CTRL)"
  fi
  val="$(tr -d '[:space:]' < "$BMC_TO_CPU_CTRL" 2>/dev/null)"
  if [ "$val" != "1" ]; then
    die "BMC does not own I2C bus ($BMC_TO_CPU_CTRL=$val, need 1)"
  fi
}

# Refuse programming unless BMC owns the I2C bus and main power is down.
# --ignore-poweron skips the pwr_down check (CPU may still be on).
check_vr_programming_safety() {
  local val

  check_bmc_i2c_ownership

  if [ "${DPC_IGNORE_POWERON:-0}" = "1" ]; then
    info "Ignoring main power-down check (--ignore-poweron); CPU may be powered on"
    info "VR programming safety checks passed (I2C ownership)"
    return 0
  fi

  if [ ! -f "$PWR_DOWN_FILE" ]; then
    die "Missing $PWR_DOWN_FILE (power down main domain: echo 1 > $PWR_DOWN_FILE)"
  fi
  val="$(tr -d '[:space:]' < "$PWR_DOWN_FILE" 2>/dev/null)"
  if [ "$val" != "1" ]; then
    die "Main power domain is not down ($PWR_DOWN_FILE=$val, need 1)"
  fi

  info "VR programming safety checks passed (I2C ownership + power down)"
}

show_cmd() {
  local json=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --json) json=1; shift ;;
      -h|--help) usage; exit 0 ;;
      *) die "Unknown option for show: $1" ;;
    esac
  done

  local read_vr="/usr/bin/hw-management-read-vr-model-version.sh"
  [ -f "$read_vr" ] || die "Missing required read-vr script: $read_vr"

  if [ "$json" -eq 1 ]; then
    exec bash "$read_vr" --show --json
  else
    exec bash "$read_vr" --show
  fi
}

pick_json_cfg() {
  local pkg_dir="$1"
  local f

  if [ -f "${pkg_dir}/dpc_rosalind.json" ]; then
    echo "dpc_rosalind.json"
    return 0
  fi
  for f in "${pkg_dir}"/dpc_*.json "${pkg_dir}"/*.json; do
    if [ -f "$f" ]; then
      echo "${f##*/}"
      return 0
    fi
  done
  return 1
}

read_vr_json_or_die() {
  local read_vr="/usr/bin/hw-management-read-vr-model-version.sh"
  local dt out
  [ -f "$read_vr" ] || die "Missing required read-vr script: $read_vr"

  dt="${DPC_DEVTREE_PATH:-${DEVTREE_FILE:-/var/run/hw-management/config/devtree}}"
  out="$(DEVTREE_FILE="$dt" bash "$read_vr" --show --json)" || die "read-vr failed: $read_vr --show --json"
  printf '%s\n' "$out" | jq empty >/dev/null 2>&1 || die "read-vr did not return valid JSON"
  printf '%s\n' "$out"
}

# Emit TSV: bus<TAB>devtype<TAB>addr<TAB>exp_model<TAB>exp_rev
build_targets_tsv() {
  local pkg_dir="$1"
  local json_file="$2"
  local devices_path="${3:-$DPC_DEVICES_PATH}"
  local bus devtype json_addr cfg cfgconf addr exp_model exp_rev
  local model_reg rev_reg model_page rev_page
  local jq_out

  [ -n "$devices_path" ] || die "Internal error: Devices path not resolved"

  # Collect jq output first so die() in the loop aborts this shell
  # (jq | while would run the loop in a subshell).
  jq_out="$(jq -r "${devices_path}"'[] | [.Bus, .DeviceType, (.Addr // "-"), .ConfigFile, (.DeviceConfigFile // "-")] | @tsv' "$json_file")" || \
    die "Failed to parse Devices array for target derivation"

  while IFS="$(printf '\t')" read -r bus devtype json_addr cfg cfgconf; do
    [ -n "$bus" ] && [ -n "$devtype" ] || continue
    dpc_json_tsv_empty "$json_addr" && json_addr=""
    dpc_json_tsv_empty "$cfgconf" && cfgconf=""

    cfg="$(resolve_pkg_file "$pkg_dir" "$cfg" "${DPC_ALLOW_ABSOLUTE:-0}")"
    if [ -n "$cfgconf" ]; then
      cfgconf="$(resolve_pkg_file "$pkg_dir" "$cfgconf" "${DPC_ALLOW_ABSOLUTE:-0}")"
    fi

    if is_renesas_device_type "$devtype"; then
      addr="$(normalize_i2c_addr "$json_addr")"
      [ -z "$addr" ] && [ -n "$json_addr" ] && addr="$json_addr"
      exp_model="$(renesas_hex_expected_model "$cfg")"
      exp_rev="$(renesas_hex_expected_rev "$cfg")"
      printf '%s\t%s\t%s\t%s\t%s\n' "$bus" "$devtype" "$addr" "$exp_model" "$exp_rev"
      continue
    fi

    if is_infineon_device_type "$devtype"; then
      addr="$(normalize_i2c_addr "$json_addr")"
      if [ -z "$addr" ]; then
        addr="$(normalize_i2c_addr "$(infineon_txt_field_get "$cfg" "PMBus Address")")"
      fi
      exp_model="$(infineon_txt_expected_mfr "$cfg" model)"
      exp_rev="$(infineon_txt_expected_mfr "$cfg" rev)"
      printf '%s\t%s\t%s\t%s\t%s\n' "$bus" "$devtype" "$addr" "$exp_model" "$exp_rev"
      continue
    fi

    model_reg="$(conf_get "$cfgconf" DPC_MODEL_ID 0xba)"
    rev_reg="$(conf_get "$cfgconf" DPC_REVISION_ID 0xbb)"
    model_page="$(conf_get "$cfgconf" DPC_MODEL_ID_PAGE 1)"
    rev_page="$(conf_get "$cfgconf" DPC_REVISION_ID_PAGE 1)"
    addr="$(dpc_mps_csv_addr_from_cfg "$cfg")"
    exp_model="$(csv_expected_for_page_cmd "$cfg" "$model_page" "$model_reg")"
    exp_rev="$(csv_expected_for_page_cmd "$cfg" "$rev_page" "$rev_reg")"
    printf '%s\t%s\t%s\t%s\t%s\n' "$bus" "$devtype" "$addr" "$exp_model" "$exp_rev"
  done <<EOF
$jq_out
EOF
}

validate_devices_at_path() {
  local pkg_dir="$1"
  local json_file="$2"
  local devices_path="$3"
  local label="$4"
  local errors=0
  local num_devices devices_check
  local i device_type bus addr config_file crc_file device_config_file
  local is_infineon is_renesas

  devices_check="$(jq -r "${devices_path} | type // empty" "$json_file" 2>/dev/null || true)"
  if [ "$devices_check" != "array" ]; then
    info "ERROR: '$devices_path' is missing or not an array ($label)"
    return 1
  fi

  num_devices="$(jq -r "${devices_path} | length // 0" "$json_file")"
  echo "$num_devices" | grep -qE '^[0-9]+$' || num_devices=0

  i=0
  while [ "$i" -lt "$num_devices" ]; do
    device_type="$(jq -r "${devices_path}[$i].DeviceType // empty" "$json_file")"
    bus="$(jq -r "${devices_path}[$i].Bus // empty" "$json_file")"
    addr="$(jq -r "${devices_path}[$i].Addr // empty" "$json_file")"
    config_file="$(jq -r "${devices_path}[$i].ConfigFile // empty" "$json_file")"
    crc_file="$(jq -r "${devices_path}[$i].CrcFile // empty" "$json_file")"
    device_config_file="$(jq -r "${devices_path}[$i].DeviceConfigFile // empty" "$json_file")"

    is_infineon=0
    is_renesas=0
    is_infineon_device_type "$device_type" && is_infineon=1
    is_renesas_device_type "$device_type" && is_renesas=1

    if [ -z "$device_type" ]; then
      info "ERROR: ${label}[$i] missing DeviceType"
      errors=$((errors + 1))
    fi
    if [ -z "$bus" ] || ! echo "$bus" | grep -qE '^[0-9]+$'; then
      info "ERROR: ${label}[$i] invalid Bus: '${bus}'"
      errors=$((errors + 1))
    fi
    if [ -z "$config_file" ]; then
      info "ERROR: ${label}[$i] missing ConfigFile"
      errors=$((errors + 1))
    fi

    if [ "$is_infineon" -eq 1 ] || [ "$is_renesas" -eq 1 ]; then
      if [ -z "$addr" ]; then
        info "ERROR: ${label}[$i] missing Addr for DeviceType=$device_type"
        errors=$((errors + 1))
      elif ! echo "$addr" | grep -qE '^0x[0-9a-fA-F]{2}$'; then
        info "ERROR: ${label}[$i] invalid Addr: '$addr'"
        errors=$((errors + 1))
      fi
    else
      if [ -z "$crc_file" ]; then
        info "ERROR: ${label}[$i] missing CrcFile (required for MPS)"
        errors=$((errors + 1))
      fi
      if [ -z "$device_config_file" ]; then
        info "ERROR: ${label}[$i] missing DeviceConfigFile (required for MPS)"
        errors=$((errors + 1))
      fi
    fi

    if [ -n "$config_file" ]; then
      config_file="$(resolve_pkg_file "$pkg_dir" "$config_file" "${DPC_ALLOW_ABSOLUTE:-0}")"
      [ -f "$config_file" ] || { info "ERROR: ${label}[$i] ConfigFile not found: $config_file"; errors=$((errors + 1)); }
    fi
    if [ "$is_infineon" -eq 0 ] && [ "$is_renesas" -eq 0 ] && [ -n "$crc_file" ]; then
      crc_file="$(resolve_pkg_file "$pkg_dir" "$crc_file" "${DPC_ALLOW_ABSOLUTE:-0}")"
      [ -f "$crc_file" ] || { info "ERROR: ${label}[$i] CrcFile not found: $crc_file"; errors=$((errors + 1)); }
    fi
    if [ "$is_infineon" -eq 0 ] && [ "$is_renesas" -eq 0 ] && [ -n "$device_config_file" ]; then
      device_config_file="$(resolve_pkg_file "$pkg_dir" "$device_config_file" "${DPC_ALLOW_ABSOLUTE:-0}")"
      [ -f "$device_config_file" ] || { info "ERROR: ${label}[$i] DeviceConfigFile not found: $device_config_file"; errors=$((errors + 1)); }
    fi

    i=$((i + 1))
  done

  if [ "$errors" -ne 0 ]; then
    return 1
  fi
  info "Package JSON validation OK ($label: ${num_devices} device(s))"
  return 0
}

validate_json_syntax_and_hid() {
  local json_file="$1"
  local errors=0
  local system_hid

  jq empty "$json_file" >/dev/null 2>&1 || { info "ERROR: Invalid JSON syntax: $json_file"; return 1; }

  system_hid="$(jq -r '."System HID" // empty' "$json_file")"
  if [ -z "$system_hid" ]; then
    info "ERROR: JSON missing 'System HID'"
    errors=$((errors + 1))
  elif ! echo "$system_hid" | grep -qE '^[Hh][Ii]([Dd])?[0-9]{3}$'; then
    info "ERROR: Invalid 'System HID' format (expected HI### or HID###): $system_hid"
    errors=$((errors + 1))
  fi

  if [ "$errors" -ne 0 ]; then
    return 1
  fi
  return 0
}

# BomRecords[] vs legacy Devices[], and each BomRecords[i].bom string.
# Does not inspect per-device files (unused flavours may be incomplete).
validate_json_layout() {
  local json_file="$1"
  local errors=0
  local num_records rec_idx bom_str rev_type

  if json_has_bom_records "$json_file"; then
    num_records="$(jq -r '.BomRecords | length // 0' "$json_file")"
    if [ -z "$num_records" ] || ! echo "$num_records" | grep -qE '^[0-9]+$' || [ "$num_records" -eq 0 ]; then
      info "ERROR: 'BomRecords' must be a non-empty array"
      return 1
    fi
    rec_idx=0
    while [ "$rec_idx" -lt "$num_records" ]; do
      bom_str="$(jq -r ".BomRecords[$rec_idx].bom // empty" "$json_file")"
      if [ -z "$bom_str" ]; then
        info "ERROR: BomRecords[$rec_idx] missing 'bom' string"
        errors=$((errors + 1))
      elif ! echo "$bom_str" | grep -qE '^V[0-9]-'; then
        info "ERROR: BomRecords[$rec_idx] invalid 'bom' format (expected Vx-...): $bom_str"
        errors=$((errors + 1))
      fi
      rev_type="$(jq -r ".BomRecords[$rec_idx].RevId | type // \"null\"" "$json_file" 2>/dev/null)"
      case "$rev_type" in
        null) ;;
        string|array) ;;
        *)
          info "ERROR: BomRecords[$rec_idx].RevId must be a string, array, or omitted (got $rev_type)"
          errors=$((errors + 1))
          ;;
      esac
      rec_idx=$((rec_idx + 1))
    done
  elif json_has_legacy_devices "$json_file"; then
    :
  else
    info "ERROR: JSON must contain BomRecords[] or legacy Devices[]"
    return 1
  fi

  if [ "$errors" -ne 0 ]; then
    info "ERROR: Package JSON layout validation failed"
    return 1
  fi
  return 0
}

validate_json_syntax_and_layout() {
  validate_json_syntax_and_hid "$1" || return 1
  validate_json_layout "$1" || return 1
  return 0
}

# --verify only: unused BomRecords flavours are not required to be complete.
warn_unused_bom_records() {
  local json_file="$1"
  local matched_path="$2"
  local num_records rec_idx devices_check rec_path rev_check prefix

  json_has_bom_records "$json_file" || return 0
  num_records="$(jq -r '.BomRecords | length // 0' "$json_file")"
  echo "$num_records" | grep -qE '^[0-9]+$' || return 0

  rec_idx=0
  while [ "$rec_idx" -lt "$num_records" ]; do
    prefix=".BomRecords[$rec_idx]."
    if [[ "$matched_path" == "$prefix"* ]]; then
      rec_idx=$((rec_idx + 1))
      continue
    fi
    rec_path=".BomRecords[$rec_idx].Devices"
    devices_check="$(jq -r "${rec_path} | type // empty" "$json_file" 2>/dev/null || true)"
    rev_check="$(jq -r ".BomRecords[$rec_idx].RevId | type // empty" "$json_file" 2>/dev/null || true)"
    if [ "$devices_check" != "array" ] && [ "$rev_check" != "array" ] && [ "$rev_check" != "string" ]; then
      info "WARNING: unused BomRecords[$rec_idx] has no Devices or RevId (ignored)"
    fi
    rec_idx=$((rec_idx + 1))
  done
}

ensure_vendor_tools() {
  local json_file="$1"
  local devices_path="$2"

  if json_path_needs_vendor "$json_file" "$devices_path" mps; then
    find_tool hw-management-vr-dpc-update.sh >/dev/null 2>&1 || \
      die "Missing hw-management-vr-dpc-update.sh (searched /usr/bin and \$DPC_TOOLS_PATHS)"
  fi
  if json_path_needs_vendor "$json_file" "$devices_path" infineon; then
    find_tool hw-management-vr-dpc-infineon-update.sh >/dev/null 2>&1 || \
      die "Missing hw-management-vr-dpc-infineon-update.sh (JSON has Infineon xdpe* devices)"
  fi
  if json_path_needs_vendor "$json_file" "$devices_path" renesas; then
    find_tool hw-management-vr-dpc-renesas-update.sh >/dev/null 2>&1 || \
      die "Missing hw-management-vr-dpc-renesas-update.sh (JSON has Renesas raa*/rrv* devices)"
  fi
}

# Unique numeric I2C buses from the matched DPC Devices list.
dpc_json_buses() {
  local json_file="$1"
  local devices_path="$2"

  [ -n "$json_file" ] && [ -f "$json_file" ] && [ -n "$devices_path" ] || return 0
  jq -r "${devices_path}[]?.Bus // empty" "$json_file" 2>/dev/null | \
    grep -E '^[0-9]+$' | sort -n | uniq || true
}

# Unique numeric buses for VR-like names in hw-management devtree
# (driver addr bus name). Skips EEPROM/hotswap/etc.
dpc_devtree_vr_buses() {
  local devtree="$1"

  [ -n "$devtree" ] && [ -r "$devtree" ] || return 0
  awk '$4 ~ /voltmon|pwr_conv/ { print $3 }' "$devtree" 2>/dev/null | \
    grep -E '^[0-9]+$' | sort -n | uniq || true
}

verify_i2c_access() {
  local json_file="${1:-$DPC_JSON_FILE}"
  local devices_path="${2:-$DPC_DEVICES_PATH}"
  local devtree="${DPC_DEVTREE_PATH:-${DEVTREE_FILE:-/var/run/hw-management/config/devtree}}"
  local buses b out count_ok src_label

  need_cmd i2cget
  need_cmd i2cset
  check_bmc_i2c_ownership
  [ -r "$devtree" ] || die "Missing or unreadable devtree: $devtree"

  # Do not require /dev/i2c-N for every devtree component. BMC topologies
  # include FRU EEPROMs on buses that have no adapter node (e.g. vpd_info
  # bus 1 -> /dev/i2c-1). Check buses we will actually program, else VR names.
  src_label="DPC JSON"
  buses="$(dpc_json_buses "$json_file" "$devices_path")"
  if [ -z "$buses" ]; then
    src_label="devtree VR entries"
    buses="$(dpc_devtree_vr_buses "$devtree")"
  fi

  if [ -n "$buses" ]; then
    while IFS= read -r b; do
      [ -n "$b" ] || continue
      if [ ! -e "/dev/i2c-$b" ]; then
        die "Missing I2C device node: /dev/i2c-$b (from $src_label)"
      fi
      if [ ! -r "/dev/i2c-$b" ] || [ ! -w "/dev/i2c-$b" ]; then
        die "Insufficient permissions for /dev/i2c-$b (need read+write)"
      fi
    done <<EOF
$buses
EOF
  fi

  info "Verifying I2C access..."
  out="$(read_vr_json_or_die)"
  printf '%s\n' "$out" | jq empty >/dev/null 2>&1 || die "read-vr did not return valid JSON"
  count_ok="$(printf '%s\n' "$out" | jq '[.[] | select(.model!="N/A" and .revision_id!="N/A")] | length')"
  echo "$count_ok" | grep -qE '^[0-9]+$' || die "Unexpected JSON from internal read"
  [ "$count_ok" -gt 0 ] || die "I2C access check failed: no readable VR model/revision values"
  info "I2C access OK (readable VR model/revision values found)."
}

print_verify_summary() {
  local pkg_dir="$1"
  local json_file="$2"
  local current_json targets
  local bus devtype addr exp_model exp_rev status mismatch

  info "Reading current VR versions..."
  current_json="$(read_vr_json_or_die)"

  info "Deriving target VR versions from package..."
  targets="$(build_targets_tsv "$pkg_dir" "$json_file" "$DPC_DEVICES_PATH")" || \
    die "Failed to derive target VR versions from package"

  echo ""
  echo "[DPC] VERIFY SUMMARY"
  printf "%-6s %-8s %-12s %-16s %-16s %-16s %-16s %-8s\n" "BUS" "ADDR" "DEVTYPE" "CUR_MODEL" "CUR_REV" "TGT_MODEL" "TGT_REV" "STATUS"
  printf "%-6s %-8s %-12s %-16s %-16s %-16s %-16s %-8s\n" "======" "========" "============" "================" "================" "================" "================" "========"

  mismatch=0
  while IFS="$(printf '\t')" read -r bus devtype addr exp_model exp_rev; do
    [ -n "$bus" ] && [ -n "$devtype" ] || continue
    dpc_eval_target_entry "$current_json" "$bus" "$devtype" "${addr:-}" "${exp_model:-}" "${exp_rev:-}"
    status="OK"
    case "$DPC_ENTRY_STATUS" in
      VENDOR_SKIP) status="SKIP_VND" ;;
      NO_HW) status="SKIP_NHW" ;;
      UP_TO_DATE) status="OK" ;;
      NEEDS_UPDATE) status="DIFF"; mismatch=1 ;;
      NO_TARGET) status="NO_TGT"; mismatch=1 ;;
      *) status="UNK"; mismatch=1 ;;
    esac
    printf "%-6s %-8s %-12s %-16s %-16s %-16s %-16s %-8s\n" \
      "$bus" "${addr:-}" "$devtype" "${DPC_ENTRY_CUR_MODEL:-}" "${DPC_ENTRY_CUR_REV:-}" \
      "${exp_model:-}" "${exp_rev:-}" "$status"
  done <<EOF
$targets
EOF

  echo ""
  if [ "$mismatch" -eq 0 ]; then
    info "VERIFY RESULT: All applicable targets match current model+revision (others skipped by vendor)."
    info "VERIFY NOTE: Use --force to run the update anyway."
  else
    info "VERIFY RESULT: New revisions are available in the package"
  fi
  echo ""
}

print_vr_versions_table() {
  local label="$1"
  local json="$2"
  echo ""
  echo "[DPC] VR versions ${label}:"
  printf "%-6s %-8s %-12s %-16s %-16s\n" "BUS" "ADDR" "DEVTYPE" "MODEL" "REV"
  printf "%-6s %-8s %-12s %-16s %-16s\n" "======" "========" "============" "================" "================"
  printf '%s\n' "$json" | jq -r '.[] | [.bus, .address, .device_name, .model, .revision_id] | @tsv' | \
  while IFS="$(printf '\t')" read -r bus addr dev model rev; do
    printf "%-6s %-8s %-12s %-16s %-16s\n" "$bus" "$addr" "$dev" "$model" "$rev"
  done
  echo ""
}

eval_targets_mismatch() {
  local pkg_dir="$1"
  local json_file="$2"
  local current_json="$3"
  local targets bus devtype addr exp_model exp_rev
  local mismatch=0

  targets="$(build_targets_tsv "$pkg_dir" "$json_file" "$DPC_DEVICES_PATH")" || \
    die "Failed to derive target VR versions from package"
  while IFS="$(printf '\t')" read -r bus devtype addr exp_model exp_rev; do
    [ -n "$bus" ] && [ -n "$devtype" ] || continue
    dpc_eval_target_entry "$current_json" "$bus" "$devtype" "${addr:-}" "${exp_model:-}" "${exp_rev:-}"
    case "$DPC_ENTRY_STATUS" in
      VENDOR_SKIP)
        info "Skipping (vendor mismatch): package DeviceType=$devtype Bus=$bus Addr=${addr:-} hardware=$DPC_ENTRY_HW_DEV"
        ;;
      NO_HW)
        info "Skipping (no device): DeviceType=$devtype Bus=$bus Addr=${addr:-}"
        ;;
      UP_TO_DATE)
        info "Up-to-date: DeviceType=$devtype Bus=$bus model=$DPC_ENTRY_CUR_MODEL rev=$DPC_ENTRY_CUR_REV"
        ;;
      NEEDS_UPDATE)
        info "Needs update: DeviceType=$devtype Bus=$bus current(model=$DPC_ENTRY_CUR_MODEL rev=$DPC_ENTRY_CUR_REV) target(model=$exp_model rev=$exp_rev)"
        mismatch=1
        ;;
      NO_TARGET)
        die "Could not parse expected model/revision from package for DeviceType=$devtype Bus=$bus Addr=${addr:-}; refusing update"
        ;;
      *)
        die "Unexpected entry status '$DPC_ENTRY_STATUS' for DeviceType=$devtype Bus=$bus Addr=${addr:-}; refusing update"
        ;;
    esac
  done <<EOF
$targets
EOF
  return "$mismatch"
}

run_update_from_json() {
  local pkg_dir="$1"
  local json_file="$2"
  local system_hid system_hid_lower
  local num_devices current_json
  local i device_type bus addr config_file crc_file device_config_file
  local is_infineon is_renesas
  local lookup_addr exp_model exp_rev tgt_file tgt_line _tgt_bus _tgt_dev
  local updater ok=0 skip=0 fail=0 rc=0

  [ -f "$json_file" ] || die "JSON configuration file not found: $json_file"
  jq empty "$json_file" >/dev/null 2>&1 || die "Invalid JSON syntax: $json_file"
  [ -n "$DPC_DEVICES_PATH" ] || die "Internal error: Devices path not resolved"

  system_hid="$(jq -r '."System HID" // empty' "$json_file")"
  [ -n "$system_hid" ] || die "Missing 'System HID' in JSON configuration"
  echo "$system_hid" | grep -qE '^[Hh][Ii]([Dd])?[0-9]{3}$' || \
    die "Invalid 'System HID' format (expected HI### or HID###): $system_hid"
  system_hid_lower="$(normalize_system_hid_for_mps "$system_hid")"

  ensure_vendor_tools "$json_file" "$DPC_DEVICES_PATH"

  num_devices="$(jq -r "${DPC_DEVICES_PATH} | length // 0" "$json_file")"
  echo "$num_devices" | grep -qE '^[0-9]+$' || die "Invalid Devices array length in JSON"
  [ "$num_devices" -gt 0 ] || die "Matched Devices array is empty at $DPC_DEVICES_PATH"

  current_json="$(read_vr_json_or_die)"
  info "Applying update from JSON (System HID: $system_hid, Devices: $num_devices, path: $DPC_DEVICES_PATH)"

  tgt_file=""
  tgt_file="$(mktemp "${DPC_TMPDIR:-/tmp}/dpc-targets.XXXXXX" 2>/dev/null)" || \
    tgt_file="$(mktemp 2>/dev/null)" || \
    die "mktemp failed for dpc-targets"
  [ -n "$tgt_file" ] || die "mktemp failed for dpc-targets"
  DPC_TGT_FILE="$tgt_file"
  build_targets_tsv "$pkg_dir" "$json_file" "$DPC_DEVICES_PATH" > "$tgt_file" || \
    die "Failed to derive target VR versions from package"

  i=0
  while [ "$i" -lt "$num_devices" ]; do
    device_type="$(jq -r "${DPC_DEVICES_PATH}[$i].DeviceType // empty" "$json_file")"
    bus="$(jq -r "${DPC_DEVICES_PATH}[$i].Bus // empty" "$json_file")"
    addr="$(jq -r "${DPC_DEVICES_PATH}[$i].Addr // empty" "$json_file")"
    config_file="$(jq -r "${DPC_DEVICES_PATH}[$i].ConfigFile // empty" "$json_file")"
    crc_file="$(jq -r "${DPC_DEVICES_PATH}[$i].CrcFile // empty" "$json_file")"
    device_config_file="$(jq -r "${DPC_DEVICES_PATH}[$i].DeviceConfigFile // empty" "$json_file")"

    if [ -z "$device_type" ] || [ -z "$bus" ] || [ -z "$config_file" ]; then
      info "ERROR: JSON device[$i] missing DeviceType, Bus, or ConfigFile"
      fail=$((fail + 1))
      i=$((i + 1))
      continue
    fi
    if ! echo "$bus" | grep -qE '^[0-9]+$'; then
      info "ERROR: JSON device[$i] Bus is not numeric: $bus"
      fail=$((fail + 1))
      i=$((i + 1))
      continue
    fi

    is_infineon=0
    is_renesas=0
    is_infineon_device_type "$device_type" && is_infineon=1
    is_renesas_device_type "$device_type" && is_renesas=1

    config_file="$(resolve_pkg_file "$pkg_dir" "$config_file" "${DPC_ALLOW_ABSOLUTE:-0}")"
    if [ "$is_infineon" -eq 0 ] && [ "$is_renesas" -eq 0 ]; then
      crc_file="$(resolve_pkg_file "$pkg_dir" "$crc_file" "${DPC_ALLOW_ABSOLUTE:-0}")"
      device_config_file="$(resolve_pkg_file "$pkg_dir" "$device_config_file" "${DPC_ALLOW_ABSOLUTE:-0}")"
    fi
    [ -f "$config_file" ] || { info "ERROR: Missing ConfigFile for device[$i]: $config_file"; fail=$((fail + 1)); i=$((i + 1)); continue; }

    lookup_addr=""
    exp_model=""
    exp_rev=""
    tgt_line="$(sed -n "$((i + 1))p" "$tgt_file")"
    if [ -n "$tgt_line" ]; then
      IFS="$(printf '\t')" read -r _tgt_bus _tgt_dev lookup_addr exp_model exp_rev <<EOF
$tgt_line
EOF
    fi
    if [ -z "$lookup_addr" ] && echo "${addr:-}" | grep -qE '^0x[0-9a-fA-F]{2}$'; then
      lookup_addr="$addr"
    fi
    if [ -z "$lookup_addr" ] && [ "$is_infineon" -eq 0 ] && [ "$is_renesas" -eq 0 ]; then
      lookup_addr="$(dpc_mps_csv_addr_from_cfg "$config_file")"
    fi

    dpc_eval_target_entry "$current_json" "$bus" "$device_type" "${lookup_addr:-}" "${exp_model:-}" "${exp_rev:-}"
    case "$DPC_ENTRY_STATUS" in
      VENDOR_SKIP)
        info "Skipping device[$i] (vendor mismatch): Type=$device_type Bus=$bus Addr=${lookup_addr:-} hardware=$DPC_ENTRY_HW_DEV"
        skip=$((skip + 1))
        i=$((i + 1))
        continue
        ;;
      NO_HW)
        info "Skipping device[$i] (no device): Type=$device_type Bus=$bus Addr=${lookup_addr:-}"
        skip=$((skip + 1))
        i=$((i + 1))
        continue
        ;;
      UP_TO_DATE)
        if [ "$DPC_SKIP_IDENTICAL" -eq 1 ]; then
          info "Skipping device[$i] (up-to-date): Type=$device_type Bus=$bus Addr=${lookup_addr:-} model=$DPC_ENTRY_CUR_MODEL rev=$DPC_ENTRY_CUR_REV"
          skip=$((skip + 1))
          i=$((i + 1))
          continue
        fi
        info "Forcing update for device[$i] (already up-to-date): Type=$device_type Bus=$bus Addr=${lookup_addr:-} model=$DPC_ENTRY_CUR_MODEL rev=$DPC_ENTRY_CUR_REV"
        ;;
      NO_TARGET)
        die "Could not parse expected model/revision from package for device[$i] Type=$device_type Bus=$bus Addr=${lookup_addr:-}; refusing update"
        ;;
    esac

    if [ "$is_infineon" -eq 1 ]; then
      echo "${addr:-}" | grep -qE '^0x[0-9a-fA-F]{2}$' || { info "ERROR: Missing/invalid Addr for Infineon device[$i]: $addr"; fail=$((fail + 1)); i=$((i + 1)); continue; }
      updater="$(find_tool hw-management-vr-dpc-infineon-update.sh)" || die "Infineon updater not found"
      info "Updating device[$i]: Type=$device_type Bus=$bus Addr=${lookup_addr:-${addr:-}}"
      if "$updater" flash -y -b "$bus" -a "$addr" -f "$config_file"; then
        ok=$((ok + 1))
      else
        rc=$?
        info "ERROR: Update failed for device[$i]: Type=$device_type Bus=$bus rc=$rc"
        fail=$((fail + 1))
      fi
    elif [ "$is_renesas" -eq 1 ]; then
      echo "${addr:-}" | grep -qE '^0x[0-9a-fA-F]{2}$' || { info "ERROR: Missing/invalid Addr for Renesas device[$i]: $addr"; fail=$((fail + 1)); i=$((i + 1)); continue; }
      updater="$(find_tool hw-management-vr-dpc-renesas-update.sh)" || die "Renesas updater not found"
      info "Updating device[$i]: Type=$device_type Bus=$bus Addr=${lookup_addr:-${addr:-}}"
      if "$updater" flash -y -b "$bus" -a "$addr" -f "$config_file" -S "$DPC_RENESAS_RESTORE_CFG_ID"; then
        ok=$((ok + 1))
      else
        rc=$?
        info "ERROR: Update failed for device[$i]: Type=$device_type Bus=$bus rc=$rc"
        fail=$((fail + 1))
      fi
    else
      [ -f "$crc_file" ] || { info "ERROR: Missing CrcFile for device[$i]: $crc_file"; fail=$((fail + 1)); i=$((i + 1)); continue; }
      [ -f "$device_config_file" ] || { info "ERROR: Missing DeviceConfigFile for device[$i]: $device_config_file"; fail=$((fail + 1)); i=$((i + 1)); continue; }
      updater="$(find_tool hw-management-vr-dpc-update.sh)" || die "MPS updater not found"
      info "Updating device[$i]: Type=$device_type Bus=$bus Addr=${lookup_addr:-${addr:-}}"
      if [ "$DPC_SKIP_IDENTICAL" -eq 0 ]; then
        if "$updater" --force "$bus" "$device_type" "$system_hid_lower" "$config_file" "$crc_file" "$device_config_file"; then
          ok=$((ok + 1))
        else
          rc=$?
          info "ERROR: Update failed for device[$i]: Type=$device_type Bus=$bus rc=$rc"
          fail=$((fail + 1))
        fi
      else
        if "$updater" "$bus" "$device_type" "$system_hid_lower" "$config_file" "$crc_file" "$device_config_file"; then
          ok=$((ok + 1))
        else
          rc=$?
          info "ERROR: Update failed for device[$i]: Type=$device_type Bus=$bus rc=$rc"
          fail=$((fail + 1))
        fi
      fi
    fi

    i=$((i + 1))
  done

  rm -f "$tgt_file"
  DPC_TGT_FILE=""

  info "Batch summary: updated=$ok skipped=$skip failed=$fail"
  [ "$fail" -eq 0 ] || return 1
  return 0
}

prepare_source() {
  # Sets: DPC_PKG_DIR DPC_JSON_FILE DPC_ALLOW_ABSOLUTE
  local src_abs="$1"
  local tmp top_dir json_cfg

  DPC_ALLOW_ABSOLUTE=0

  if is_json_cfg "$src_abs"; then
    DPC_JSON_FILE="$src_abs"
    DPC_PKG_DIR="$(dirname "$DPC_JSON_FILE")"
    DPC_ALLOW_ABSOLUTE=1
    debug "json input pkg_dir=$DPC_PKG_DIR json=$DPC_JSON_FILE allow_absolute=1"
    return 0
  fi

  is_tar_pkg "$src_abs" || die "Expected a .tar.gz package or .json config file: $src_abs"
  need_cmd tar

  tmp="$(
    mktemp -d 2>/dev/null || \
    mktemp -d -t dpc-fw-XXXXXX 2>/dev/null || \
    mktemp -d "/tmp/dpc-fw.XXXXXX" 2>/dev/null
  )"
  [ -n "$tmp" ] || die "mktemp failed (no usable mktemp implementation?)"
  DPC_TMPDIR="$tmp"
  debug "tmpdir=$tmp"

  info "Extracting package: $src_abs"
  extract_tar_to_dir "$src_abs" "$tmp"

  top_dir="$(dpc_tar_tf "$src_abs" | awk -F/ 'NR==1{print $1}')"
  [ -n "$top_dir" ] || die "Could not detect top-level directory inside tar"
  case "$top_dir" in
    /*|..|*/..|*/../*|../*) die "Unsafe top-level directory in archive: $top_dir" ;;
  esac

  DPC_PKG_DIR="${tmp}/${top_dir}"
  [ -d "$DPC_PKG_DIR" ] || die "Extracted top-level directory not found: $DPC_PKG_DIR"

  json_cfg="$(pick_json_cfg "$DPC_PKG_DIR")" || die "JSON configuration file not found in package dir"
  DPC_JSON_FILE="${DPC_PKG_DIR}/${json_cfg}"
  debug "apply extracted pkg_dir=$DPC_PKG_DIR json_cfg=$json_cfg"
}

apply_cmd() {
  local src_abs current_json vr_before vr_after mismatch

  DPC_SKIP_IDENTICAL=1
  DPC_VERIFY_ONLY=0
  DPC_IGNORE_POWERON=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --skip-identical) shift ;;
      --force) DPC_SKIP_IDENTICAL=0; shift ;;
      --verify) DPC_VERIFY_ONLY=1; shift ;;
      --ignore-poweron) DPC_IGNORE_POWERON=1; shift ;;
      -h|--help) usage; exit 0 ;;
      --) shift; break ;;
      -*) die "Unknown option: $1" ;;
      *) break ;;
    esac
  done
  export DPC_IGNORE_POWERON

  [ $# -eq 1 ] || die "Expected exactly one package tar.gz or JSON config path"
  [ -f "$1" ] || die "Not found: $1"
  src_abs="$(realpath_fallback "$1")"
  debug "apply src=$src_abs"

  need_cmd jq
  prepare_source "$src_abs"

  validate_json_syntax_and_layout "$DPC_JSON_FILE" || die "JSON validation failed"
  resolve_devices_path "$DPC_JSON_FILE" "1"
  validate_devices_at_path "$DPC_PKG_DIR" "$DPC_JSON_FILE" "$DPC_DEVICES_PATH" "$DPC_DEVICES_PATH" || \
    die "JSON device validation failed"
  ensure_vendor_tools "$DPC_JSON_FILE" "$DPC_DEVICES_PATH"

  if [ "$DPC_VERIFY_ONLY" -eq 1 ]; then
    info "Verify mode: checking prerequisites only."
    warn_unused_bom_records "$DPC_JSON_FILE" "$DPC_DEVICES_PATH"
    verify_i2c_access "$DPC_JSON_FILE" "$DPC_DEVICES_PATH"
    print_verify_summary "$DPC_PKG_DIR" "$DPC_JSON_FILE"
    info "VERIFY PASSED."
    exit 0
  fi

  info "Checking current vs package targets..."
  current_json="$(read_vr_json_or_die)"
  mismatch=0
  eval_targets_mismatch "$DPC_PKG_DIR" "$DPC_JSON_FILE" "$current_json" || mismatch=$?

  if [ "$DPC_SKIP_IDENTICAL" -eq 1 ] && [ "$mismatch" -eq 0 ]; then
    info "No changes needed. Skipping update."
    exit 0
  fi
  if [ "$DPC_SKIP_IDENTICAL" -eq 0 ]; then
    info "Force: proceeding with update (identical-version skip disabled)."
  fi

  check_vr_programming_safety

  vr_before="$(read_vr_json_or_die)"
  print_vr_versions_table "BEFORE update" "$vr_before"

  info "Running package update (from JSON via per-device updater)..."
  run_update_from_json "$DPC_PKG_DIR" "$DPC_JSON_FILE"

  vr_after="$(read_vr_json_or_die)"
  print_vr_versions_table "AFTER update" "$vr_after"

  info "Update completed."
  info "NOTE: Reboot (or AC cycle) is required to fully apply DPC changes."
}

main() {
  [ $# -ge 1 ] || { usage; exit 1; }

  local show=0
  local json=0
  local force=0
  local verify=0
  local ignore_poweron=0
  local pkg=""
  local apply_args=()

  while [ $# -gt 0 ]; do
    case "$1" in
      --show) show=1; shift ;;
      --json) json=1; shift ;;
      --force) force=1; shift ;;
      --verify) verify=1; shift ;;
      --ignore-poweron) ignore_poweron=1; shift ;;
      --skip-identical) shift ;;
      -h|--help|help) usage; exit 0 ;;
      --) shift; break ;;
      -*)
        die "Unknown option: $1"
        ;;
      *)
        if [ -n "$pkg" ]; then
          die "Expected exactly one package tar.gz or JSON config path"
        fi
        pkg="$1"
        shift
        ;;
    esac
  done

  while [ $# -gt 0 ]; do
    if [ -n "$pkg" ]; then
      die "Expected exactly one package tar.gz or JSON config path"
    fi
    pkg="$1"
    shift
  done

  if [ "$show" -eq 1 ]; then
    if [ -n "$pkg" ] || [ "$force" -eq 1 ] || [ "$verify" -eq 1 ] || [ "$ignore_poweron" -eq 1 ]; then
      die "--show does not take a package path and cannot be combined with --force/--verify/--ignore-poweron"
    fi
    if [ "$json" -eq 1 ]; then
      show_cmd --json
    else
      show_cmd
    fi
    exit $?
  fi

  [ "$json" -eq 0 ] || die "--json is only valid with --show"
  [ -n "$pkg" ] || die "Expected exactly one package tar.gz or JSON config path"

  [ "$force" -eq 1 ] && apply_args+=(--force)
  [ "$verify" -eq 1 ] && apply_args+=(--verify)
  [ "$ignore_poweron" -eq 1 ] && apply_args+=(--ignore-poweron)
  apply_cmd "${apply_args[@]}" "$pkg"
  exit $?
}

main "$@"
