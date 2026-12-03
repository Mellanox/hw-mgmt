# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# DESC: SMBIOS customization: dmidecode system and baseboard fields
#
# Config: SMBIOS_FIELDS
#
# dmidecode needs root. Without it, or without dmidecode (ONIE), the fields
# the kernel exports in /sys/devices/virtual/dmi/id are used instead.

# Field $2 of the first structure of type $1 in the dmidecode output cache.
dmi_field()
{
	[ -s "$BU_TMP/dmi-$1" ] || return 1
	awk -v f="$2" '
		/^Handle / { h++; next }
		h == 1 && /^\t[^\t]/ {
			line = substr($0, 2)
			i = index(line, ":")
			if (!i || substr(line, 1, i - 1) != f)
				next
			v = substr(line, i + 1)
			sub(/^ /, "", v); sub(/[ \t\r]+$/, "", v)
			print v
			found = 1
			exit
		}
		END { exit !found }' "$BU_TMP/dmi-$1"
}

# sysfs DMI attribute holding field $2 of type $1.
dmi_sysfs_attr()
{
	case "$1|$2" in
	"0|Vendor") echo bios_vendor ;;
	"0|Version") echo bios_version ;;
	"0|Release Date") echo bios_date ;;
	"1|Manufacturer") echo sys_vendor ;;
	"1|Product Name") echo product_name ;;
	"1|Version") echo product_version ;;
	"1|Serial Number") echo product_serial ;;
	"1|UUID") echo product_uuid ;;
	"1|SKU Number") echo product_sku ;;
	"1|Family") echo product_family ;;
	"2|Manufacturer") echo board_vendor ;;
	"2|Product Name") echo board_name ;;
	"2|Version") echo board_version ;;
	"2|Serial Number") echo board_serial ;;
	"2|Asset Tag") echo board_asset_tag ;;
	"3|Manufacturer") echo chassis_vendor ;;
	"3|Type") echo chassis_type ;;
	"3|Version") echo chassis_version ;;
	"3|Serial Number") echo chassis_serial ;;
	"3|Asset Tag") echo chassis_asset_tag ;;
	*) return 1 ;;
	esac
}

run_test()
{
	local use_dmidecode=0 type field spec val src attr

	bu_rows "$SMBIOS_FIELDS" > "$BU_TMP/fields"
	[ -s "$BU_TMP/fields" ] || { bu_skip "no SMBIOS_FIELDS configured"; return; }

	bu_section "Source"
	if bu_have dmidecode && bu_is_root; then
		use_dmidecode=1
		for type in $(cut -d'|' -f1 "$BU_TMP/fields" | sort -u); do
			dmidecode -t "$type" > "$BU_TMP/dmi-$type" 2>&1 ||
				bu_fail "dmidecode -t $type failed"
		done
		bu_info "dmidecode $(dmidecode --version 2>/dev/null)"
		for type in 1 2; do
			[ -s "$BU_TMP/dmi-$type" ] && bu_detail < "$BU_TMP/dmi-$type"
		done
	else
		bu_info "dmidecode unavailable or not root, using $BU_DMI"
	fi

	bu_section "SMBIOS fields"
	while IFS='|' read -r type field spec; do
		val=
		src=
		if [ "$use_dmidecode" = 1 ] && val=$(dmi_field "$type" "$field"); then
			src=dmidecode
		elif attr=$(dmi_sysfs_attr "$type" "$field") && [ -r "$BU_DMI/$attr" ]; then
			val=$(bu_read "$BU_DMI/$attr")
			src=sysfs
		fi
		if [ -z "$src" ]; then
			bu_fail "type $type '$field' not found"
		elif bu_match "$val" "$spec"; then
			bu_pass "type $type $field = '$val' ($src)"
		else
			bu_fail "type $type $field = '$val', expected $(bu_spec_desc "$spec") ($src)"
		fi

		# The kernel parses SMBIOS on its own, both views must agree.
		if [ "$src" = dmidecode ] && attr=$(dmi_sysfs_attr "$type" "$field") &&
		   [ -r "$BU_DMI/$attr" ] && [ "$(bu_read "$BU_DMI/$attr")" != "$val" ]; then
			bu_warn "type $type $field: dmidecode '$val', sysfs $attr '$(bu_read "$BU_DMI/$attr")'"
		fi
	done < "$BU_TMP/fields"
}
