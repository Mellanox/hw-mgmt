# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# DESC: hw-management UI label tree: no dangling links, every label of the labels file present
#
# Config: UI_TREE_DIR, UI_UNEXPECTED_FAIL
#
# The tree is ui/<class>/<device>/<label>/<attr> -> sysfs attribute, built by
# hw-management-labels-maker.sh from config/lm_sensors_labels. A label is
# expected when its source attribute exists.

ui_class()
{
	case $1 in
	in*|volt*) echo voltage ;;
	curr*) echo current ;;
	power*) echo power ;;
	temp*|drivetemp*) echo temperature ;;
	fan*) echo fan ;;
	*) return 1 ;;
	esac
}

# "key|name" rows of the labels that apply to this system.
expected_labels()
{
	local sku="$1" json="$2"

	bu_json_flat "$json" > "$BU_TMP/labels"
	awk -F'\t' -v p="labels_${sku}_rev1_array/" \
		'index($1, p) == 1 { print substr($1, length(p) + 1) "|" $2 }' "$BU_TMP/labels"

	# Alternatives apply to the chip type the devtree instantiated.
	[ -s "$BU_HWM/config/devtree" ] || return 0
	tr -s ' \t' '\n\n' < "$BU_HWM/config/devtree" | awk 'NF { w[n++] = $1 } END {
		for (i = 0; i + 3 < n; i += 4)
			print w[i + 3] "/" w[i]
	}' > "$BU_TMP/devtree"
	awk -F'\t' -v p="labels_${sku}_alternatives/" -v dt="$BU_TMP/devtree" '
		BEGIN {
			while ((getline l < dt) > 0)
				have[l] = 1
		}
		index($1, p) == 1 {
			n = split(substr($1, length(p) + 1), a, "/")
			if (n == 4 && a[4] == "name" && ((a[1] "/" a[2]) in have))
				print a[1] "_" a[3] "|" $2
		}' "$BU_TMP/labels"
}

source_exists()
{
	local d f

	for d in environment thermal power system alarm; do
		for f in "$BU_HWM/$d/$1" "$BU_HWM/$d/$1"_*; do
			[ -e "$f" ] && return 0
		done
	done
	return 1
}

check_links()
{
	local n=0 bad=0 l

	bu_section "Symbolic links"
	find "$UI_TREE_DIR" -type l > "$BU_TMP/links"
	while IFS= read -r l; do
		n=$((n + 1))
		if [ ! -e "$l" ]; then
			bad=$((bad + 1))
			bu_fail "dangling ${l#"$UI_TREE_DIR"/} -> $(readlink "$l")"
		fi
	done < "$BU_TMP/links"
	[ "$bad" -eq 0 ] && bu_pass "$n links, all valid"
	[ "$n" -gt 0 ] || bu_warn "no links in $UI_TREE_DIR"
}

check_labels()
{
	local sku json key name attr folder class dir ok=0 nosrc=0 v l nl

	bu_section "Labels"
	json=$BU_HWM/config/lm_sensors_labels
	sku=$(bu_sku)
	if [ ! -s "$json" ]; then
		bu_fail "no labels file $json"
		return
	fi
	expected_labels "$sku" "$json" | sort -u > "$BU_TMP/expected"
	if [ ! -s "$BU_TMP/expected" ]; then
		bu_fail "labels file defines no label for $sku"
		return
	fi
	: > "$BU_TMP/dirs"
	while IFS='|' read -r key name; do
		attr=$(printf '%s\n' "$key" | awk '{
			if (match($0, /_(in|curr|power|temp|fan|volt)[0-9]*$/))
				print substr($0, RSTART + 1)
		}')
		if [ -n "$attr" ]; then
			folder=${key%_"$attr"}
		else
			attr=$key
			folder=$key
		fi
		class=$(ui_class "$attr") || { bu_info "label key $key not handled by labels-maker"; continue; }
		dir=$class/$folder/$name
		echo "$dir" >> "$BU_TMP/dirs"
		if ! source_exists "$key"; then
			nosrc=$((nosrc + 1))
			[ -d "$UI_TREE_DIR/$dir" ] && bu_warn "$dir present but $key has no source attribute"
			continue
		fi
		if [ ! -d "$UI_TREE_DIR/$dir" ]; then
			bu_fail "$dir missing ($key)"
			continue
		fi
		nl=0
		for l in "$UI_TREE_DIR/$dir"/*; do
			[ -L "$l" ] && nl=$((nl + 1))
		done
		if [ "$nl" -eq 0 ]; then
			bu_fail "$dir has no attribute links"
			continue
		fi
		for l in "$UI_TREE_DIR/$dir/input" "$UI_TREE_DIR/$dir/$key"; do
			[ -L "$l" ] || continue
			v=$(bu_read "$l")
			if ! bu_is_number "$v"; then
				bu_fail "$dir/${l##*/} reads '$v'"
				continue 2
			fi
		done
		ok=$((ok + 1))
	done < "$BU_TMP/expected"
	bu_pass "$ok labels present with valid attributes"
	[ "$nosrc" -gt 0 ] && bu_info "$nosrc labels without a source attribute on this system"

	find "$UI_TREE_DIR" -mindepth 3 -maxdepth 3 -type d | sed "s|^$UI_TREE_DIR/||" |
		sort > "$BU_TMP/present"
	sort -u "$BU_TMP/dirs" > "$BU_TMP/dirs.sorted"
	grep -vxF -f "$BU_TMP/dirs.sorted" "$BU_TMP/present" > "$BU_TMP/unexpected"
	while IFS= read -r dir; do
		if [ "$UI_UNEXPECTED_FAIL" = 1 ]; then
			bu_fail "$dir not defined by the labels file"
		else
			bu_warn "$dir not defined by the labels file"
		fi
	done < "$BU_TMP/unexpected"
}

run_test()
{
	if [ ! -d "$UI_TREE_DIR" ]; then
		bu_fail "no UI tree $UI_TREE_DIR"
		return
	fi
	if [ -e "$BU_HWM/sysfs_labels_rdy" ]; then
		bu_pass "sysfs_labels_rdy set"
	else
		bu_warn "sysfs_labels_rdy not set, label creation may still be running"
	fi
	check_links
	check_labels
}
