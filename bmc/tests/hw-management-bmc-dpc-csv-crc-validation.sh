#!/bin/bash
# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only OR BSD-3-Clause
#
# Offline test: the MPS VR DPC updater (hw-management-vr-dpc-update.sh) must
# read the 15-column package CSV (Page4 triplet) and the bare "0xNNNN" CRC file.
#
# Runs the real functions of the script with fake i2cget and i2cset, so it
# needs neither a BMC nor a VR.
#
# Usage: hw-management-bmc-dpc-csv-crc-validation.sh [path/to/hw-management-vr-dpc-update.sh]
#
# Exit: 0 if all checks pass; 1 otherwise.

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
script="${1:-$here/../usr/usr/bin/hw-management-vr-dpc-update.sh}"
work="$(mktemp -d)" || exit 2
trap 'rm -rf "$work"' EXIT
fix="$work/fix"
mkdir "$fix"
. "$here/hw-management-bmc-dpc-test-lib.sh"
dpc_write_fixtures "$fix"

pass=0
fail=0
CR=$(printf '\r')

check()
{
	local name="$1" want="$2" got="$3"

	if [[ "$got" == "$want" ]]; then
		pass=$((pass + 1))
		echo "PASS: $name"
	else
		fail=$((fail + 1))
		echo "FAIL: $name"
		echo "  want: $want"
		echo "  got:  $got"
	fi
}

# Top-level functions of the script under test; the script itself runs main on source.
extract_fn()
{
	local f
	for f in "$@"; do
		awk -v n="$f" '$0 ~ "^"n"\\(\\)" {p=1} p {print} p && /^}/ {exit}' "$script"
	done
}

fns=(_validate_i2c_hex_addr _validate_i2c_hex_reg _validate_i2c_page_num
	_validate_i2c_byte_width _csv_hex_val_normalize i2c_cmd hex_word_to_int
	cfg_to_int crc_token_normalize parse_crc_file compare_and_flash_device)

{
	cat <<'HDR'
log_info() { echo "$1" >> "$LOG"; }
PAGE=0x00
WRITE_PROTECT=0x10
PAGE2_MAX_REG=0x1e
DEVICE_NAME=mp29816
I2C_BUS=28
FORCE_UPDATE=0
HDR
	extract_fn "${fns[@]}"
} > "$work/fn.sh"

# Fake I2C: registers keyed by page and command, every register write is logged.
mkdir "$work/bin"
cat > "$work/bin/i2cset" <<'EOF2'
#!/bin/bash
# i2cset -y -f BUS ADDR REG VAL [w]
st="$STATE"; mkdir -p "$st"
if (( $((16#${5#0x})) == 0 )); then echo "$6" > "$st/page"; exit 0; fi
page=$(cat "$st/page" 2>/dev/null || echo 0)
echo "$6" > "$st/p$((page))_$5"
echo "$((page)) ${5,,} ${6,,}" >> "$st/writes"
EOF2
cat > "$work/bin/i2cget" <<'EOF2'
#!/bin/bash
# i2cget -y -f BUS ADDR REG [w]
st="$STATE"
page=$(cat "$st/page" 2>/dev/null || echo 0)
v=$(cat "$st/p$((page))_$5" 2>/dev/null || echo 0x0000)
printf '0x%04x\n' "$v"
EOF2
chmod +x "$work/bin/"*

run_flash()
{
	local csv="$1" fnfile="${2:-$work/fn.sh}"

	rm -rf "$work/state"
	: > "$work/log"
	PATH="$work/bin:$PATH" STATE="$work/state" LOG="$work/log" CSV_FILE="$csv" \
		bash -c 'source "$1"; compare_and_flash_device' _ "$fnfile" > "$work/out" 2>/dev/null
	echo $? > "$work/rc"
}

# Page, command and value of every write the updater made, in file order.
expected_writes=$'0 0x05 0x640a\n1 0x05 0x7714\n2 0x1d 0xb816\n4 0x40 0x1234'

sed "s/\$/$CR/" "$fix/pkg_15col.csv" > "$work/pkg_15col_crlf.csv"

for variant in lf crlf; do
	csv="$fix/pkg_15col.csv"
	[[ $variant == crlf ]] && csv="$work/pkg_15col_crlf.csv"
	run_flash "$csv"
	check "15-column CSV ($variant): flash succeeds" "rc=0 fixed=4" "rc=$(cat "$work/rc") fixed=$(tail -n1 "$work/out")"
	check "15-column CSV ($variant): page-2 0xB816 and page-4 value written intact" "$expected_writes" "$(cat "$work/state/writes" 2>/dev/null)"
	check "15-column CSV ($variant): no invalid value reported" "0" "$(grep -c 'Invalid CSV value' "$work/log")"
done

# Control: the same test must catch a reader that has only the 12 page 0-2 columns.
sed -e '/^[[:space:]]*p4_name p4_byte p4_val$/d' \
    -e 's/p2_name p2_byte p2_val \\$/p2_name p2_byte p2_val/' "$work/fn.sh" > "$work/fn12.sh"
if cmp -s "$work/fn.sh" "$work/fn12.sh"; then
	# The control proves nothing if the edit did not apply: a reader layout the
	# sed no longer matches must fail the test, not pass it silently.
	check "12-column control derived from the script" "derived" "not derived"
else
	run_flash "$work/pkg_15col_crlf.csv" "$work/fn12.sh"
	check "12-column reader is rejected (test sensitivity)" "1" "$(grep -c "Invalid CSV value '0xB816,,,.*' for 0x66 0x1D page 2" "$work/log")"
fi

parse_crc()
{
	PATH="$work/bin:$PATH" LOG="$work/log" \
		bash -c 'source "$1"; declare -a CRC_EXP; parse_crc_file "$2"; echo "count=$CRC_EXP_COUNT normal=${CRC_EXP[0]} multi=${CRC_EXP[1]}"' _ "$work/fn.sh" "$1"
}

check "CRC bare token, no newline"   "count=1 normal=2947 multi=" "$(parse_crc "$fix/crc_bare_nonl")"
check "CRC bare token, newline"      "count=1 normal=2947 multi=" "$(parse_crc "$fix/crc_bare")"
sed "s/\$/$CR/" "$fix/crc_bare" > "$work/crc_bare_crlf"
check "CRC bare token, CRLF"         "count=1 normal=2947 multi=" "$(parse_crc "$work/crc_bare_crlf")"
check "CRC legacy three-word format" "count=2 normal=96ca multi=1234" "$(parse_crc "$fix/crc_legacy")"
check "CRC unparseable line ignored" "count=0 normal= multi=" "$(parse_crc "$fix/crc_garbage")"

echo "RESULT: $pass passed, $fail failed"
[[ $fail -eq 0 ]]
