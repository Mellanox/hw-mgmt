#!/bin/bash
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only OR BSD-3-Clause
#
# Offline checks for the BMC VR DPC flashing tool and the HI189 BOM JSON that
# feeds its devtree:
#   1. the five scripts parse (bash -n), carry the SPDX header, --help works;
#   2. the Infineon updater finds crc32 through BusyBox when the image has none;
#   3. usr/etc/HI189/hw-management-bmc-bom.json is consistent and describes the
#      20 MP29816 VRs of the Salamandra AST2700 board.
# The MPS CSV/CRC parsing is covered by hw-management-bmc-dpc-csv-crc-validation.sh.
# No hardware access required; fully offline.
#
# Exit: 0 if all checks pass; 1 otherwise.

set -u
set +e

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
BIN="$SCRIPT_DIR/../usr/usr/bin"
BOM_JSON="$SCRIPT_DIR/../usr/etc/HI189/hw-management-bmc-bom.json"

DPC_SCRIPTS=(
	hw-management-dpc-update.sh
	hw-management-read-vr-model-version.sh
	hw-management-vr-dpc-update.sh
	hw-management-vr-dpc-infineon-update.sh
	hw-management-vr-dpc-renesas-update.sh
)

failures=0

ok()   { echo "OK: $*"; }
fail() { echo "FAIL: $*" >&2; failures=$((failures + 1)); }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# ── 1. scripts ────────────────────────────────────────────────────────────────

for s in "${DPC_SCRIPTS[@]}"; do
	f="$BIN/$s"
	if [[ ! -f "$f" ]]; then
		fail "$s: missing"
		continue
	fi
	if bash -n "$f" 2>"$WORK/syntax.err"; then
		ok "$s: bash -n"
	else
		fail "$s: bash -n: $(head -n1 "$WORK/syntax.err")"
	fi
	spdx='GPL-2.0-only OR BSD-3-Clause'
	# The Renesas updater is derived from the Renesas script and keeps its license.
	[[ "$s" == hw-management-vr-dpc-renesas-update.sh ]] && spdx='BSD-3-Clause'
	if grep -q "^# SPDX-License-Identifier: $spdx\$" "$f"; then
		ok "$s: SPDX license identifier"
	else
		fail "$s: SPDX license identifier missing"
	fi
	if [[ -x "$f" ]]; then
		ok "$s: executable"
	else
		fail "$s: not executable"
	fi
done

help_out=$(bash "$BIN/hw-management-dpc-update.sh" --help 2>&1)
help_rc=$?
if [[ $help_rc -eq 0 ]] && grep -q -- '--ignore-poweron' <<<"$help_out" \
	&& grep -q -- '--verify' <<<"$help_out"; then
	ok "dpc-update --help: exit 0, lists --verify and --ignore-poweron"
else
	fail "dpc-update --help: rc=$help_rc, missing options"
fi

# ── 2. Infineon updater: crc32 through BusyBox ────────────────────────────────

INF="$BIN/hw-management-vr-dpc-infineon-update.sh"
extract_fn() {
	local f
	for f in "$@"; do
		awk -v n="$f" '$0 ~ "^"n"\\(\\)" {p=1} p {print} p && /^}/ {exit}' "$INF"
	done
}
{
	echo 'log_debug() { :; }; log_error() { :; }; log_info() { :; }'
	extract_fn check_dependencies _crc32_cli_to_hex
} >"$WORK/crc_fn.sh"

# check_dependencies only tests that the tools exist; stub them. awk and tr
# are really executed by _crc32_cli_to_hex, so link the real ones.
mkdir "$WORK/bin_nobb" "$WORK/bin_bb"
for t in i2cdetect i2cget i2cset i2ctransfer cmp hexdump tail dd head md5sum sha256sum; do
	printf '#!/bin/sh\nexit 0\n' >"$WORK/bin_nobb/$t"
	chmod +x "$WORK/bin_nobb/$t"
done
for t in awk tr; do
	ln -s "$(command -v "$t")" "$WORK/bin_nobb/$t"
done
cp -a "$WORK/bin_nobb/." "$WORK/bin_bb/"
# BusyBox: "busybox crc32 FILE" prints "<hex> FILE"; 'test' is d87f7e0c as in zlib.
cat >"$WORK/bin_bb/busybox" <<'EOF'
#!/bin/sh
[ "$1" = crc32 ] || exit 1
[ "$2" = /dev/null ] && { echo "00000000 /dev/null"; exit 0; }
echo "d87f7e0c $2"
EOF
chmod +x "$WORK/bin_bb/busybox"

crc_run() {
	PATH="$1" HAS_CRC32= "$BASH" -c 'source "$1"; check_dependencies >/dev/null 2>&1; echo "deps=$? has=$HAS_CRC32 crc=$(_crc32_cli_to_hex /some/file)"' _ "$WORK/crc_fn.sh"
}
got=$(crc_run "$WORK/bin_bb")
if [[ "$got" == "deps=0 has=1 crc=0xd87f7e0c" ]]; then
	ok "infineon: crc32 resolved via busybox applet"
else
	fail "infineon: busybox crc32 fallback: got '$got'"
fi
got=$(crc_run "$WORK/bin_nobb")
if [[ "$got" == "deps=0 has= crc=" ]]; then
	ok "infineon: no crc32 and no busybox leaves HAS_CRC32 empty"
else
	fail "infineon: no-crc32 control: got '$got'"
fi

# ── 3. HI189 BOM JSON ─────────────────────────────────────────────────────────

# shellcheck source=/dev/null
source "$BIN/hw-management-bmc-json-parser.sh"

if json_validate "$BOM_JSON"; then
	ok "bom.json: valid JSON"
else
	fail "bom.json: json_validate failed"
fi

# One line per entry: "<section> <key> <spec...>"
: >"$WORK/bom.tsv"
for section in swb platform pwr port; do
	n=$(json_count_nested_array "$section" <"$BOM_JSON")
	[[ "$n" =~ ^[0-9]+$ ]] || n=0
	if [[ $n -gt 0 ]]; then
		ok "bom.json: section $section has $n entries"
	else
		fail "bom.json: section $section is empty"
	fi
	for ((i = 0; i < n; i++)); do
		block=$(json_get_nested_array_element "$section" "$i" <"$BOM_JSON")
		k=$(json_get_string key <<<"$block")
		v=$(json_get_string spec <<<"$block")
		echo "$section $k $v" >>"$WORK/bom.tsv"
	done
done

dups=$(awk '{print $1, $2}' "$WORK/bom.tsv" | sort | uniq -d)
if [[ -z "$dups" ]]; then
	ok "bom.json: keys unique within each section"
else
	fail "bom.json: duplicate keys: $dups"
fi

# spec = "<chip> <0xaddr> <bus> <name>"; key = "<chip>_<index>". The platform
# section is skipped for the key/chip match: it has deliberate aliases such as
# emc1412_1 -> "emc1403 ...".
bad=$(awk '$1 != "platform" {
	split($2, k, "_")
	if (NF != 6 || $3 != substr($2, 1, length($2) - length(k[length(k)]) - 1) || $4 !~ /^0x[0-9a-f]+$/ || $5 !~ /^[0-9]+$/)
		print $1, $2
}' "$WORK/bom.tsv")
if [[ -z "$bad" ]]; then
	ok "bom.json: every spec is '<chip> <0xaddr> <bus> <name>' and matches its key"
else
	fail "bom.json: malformed or key-mismatched entries: $(echo $bad)"
fi

# Salamandra AST2700 (HI189) VRs as seen on hardware with i2cdetect:
# bus 24 0x61-0x6a, bus 25 0x60-0x69.
expected=$(
	for i in 1 2 3 4 5 6 7; do printf 'voltmon%d 24 0x6%x\n' "$i" "$i"; done
	echo "voltmon8 24 0x6a"
	for i in 0 1 2 3 4 5 6 7 8 9; do printf 'voltmon%d 25 0x6%x\n' "$((i + 9))" "$i"; done
	echo "voltmon19 24 0x68"
	echo "voltmon20 24 0x69"
)
got=$(awk '$3 == "mp29816" && ($1 == "swb" || $1 == "port") {print $6, $5, $4}' "$WORK/bom.tsv")
if [[ "$(sort <<<"$got")" == "$(sort <<<"$expected")" ]]; then
	ok "bom.json: swb+port describe the 20 MP29816 VRs on buses 24 and 25"
else
	fail "bom.json: MP29816 layout differs from hardware"
	diff <(sort <<<"$expected") <(sort <<<"$got") >&2
fi

echo
if [[ $failures -eq 0 ]]; then
	echo "RESULT: all checks passed"
	exit 0
fi
echo "RESULT: $failures check(s) failed" >&2
exit 1
