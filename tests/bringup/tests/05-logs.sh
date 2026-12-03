# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# DESC: Errors and warnings of the current boot in dmesg, journal and syslog
#
# Config: LOG_SOURCES, LOG_SYSLOG_FILES, LOG_FAIL_PATTERNS, LOG_IGNORE,
#         LOG_SYSLOG_ERR, LOG_SYSLOG_WARN, LOG_WARN_AS_FAIL, LOG_MAX_SHOW,
#         BOARDS_ABSENT
#
# Messages are collected as "level|text", level 0..7 or "-" when the source
# has no priority, then classified into E|text and W|text lines, deduplicated.
# Messages without a priority are classified by the keyword EREs $1 (error)
# and $2 (warning), default LOG_SYSLOG_ERR and LOG_SYSLOG_WARN.

classify()
{
	awk -v ign="$BU_TMP/ignore" -v fat="$BU_TMP/fatal" -v abs="$BU_TMP/absent" \
	    -v err_re="${1-$LOG_SYSLOG_ERR}" -v warn_re="${2-$LOG_SYSLOG_WARN}" '
		BEGIN {
			while ((getline l < ign) > 0)
				ig[ni++] = l
			while ((getline l < fat) > 0)
				fa[nf++] = l
			while ((getline l < abs) > 0)
				ab[na++] = l
		}
		{
			i = index($0, "|")
			lv = substr($0, 1, i - 1)
			m = substr($0, i + 1)
			for (k = 0; k < ni; k++)
				if (m ~ ig[k])
					next
			for (k = 0; k < na; k++)
				if (m ~ ab[k]) {
					if (!seen["A" m]++)
						print "A|" m
					next
				}
			c = ""
			for (k = 0; k < nf; k++)
				if (m ~ fa[k]) {
					c = "E"
					break
				}
			if (c == "" && lv != "-") {
				if (lv <= 3)
					c = "E"
				else if (lv == 4)
					c = "W"
			} else if (c == "") {
				lm = tolower(m)
				if (err_re != "" && lm ~ err_re)
					c = "E"
				else if (warn_re != "" && lm ~ warn_re)
					c = "W"
			}
			if (c != "" && !seen[c m]++)
				print c "|" m
		}'
}

report()
{
	local src="$1" file="$2" nerr nwarn nabs

	nerr=$(grep -c '^E|' "$file")
	nwarn=$(grep -c '^W|' "$file")
	nabs=$(grep -c '^A|' "$file")
	[ "$nabs" -eq 0 ] ||
		bu_info "$src: $nabs distinct messages about devices of the absent boards ($BOARDS_ABSENT), not checked"
	if [ "$nerr" -eq 0 ]; then
		bu_pass "$src: no errors"
	else
		grep '^E|' "$file" | head -n "$LOG_MAX_SHOW" | cut -d'|' -f2- > "$BU_TMP/show"
		while IFS= read -r m; do
			bu_fail "$src: $m"
		done < "$BU_TMP/show"
		[ "$nerr" -gt "$LOG_MAX_SHOW" ] &&
			bu_fail "$src: $((nerr - LOG_MAX_SHOW)) more distinct errors"
	fi
	[ "$nwarn" -eq 0 ] && return
	grep '^W|' "$file" | head -n "$LOG_MAX_SHOW" | cut -d'|' -f2- > "$BU_TMP/show"
	while IFS= read -r m; do
		if [ "$LOG_WARN_AS_FAIL" = 1 ]; then
			bu_fail "$src: $m"
		else
			bu_warn "$src: $m"
		fi
	done < "$BU_TMP/show"
	[ "$nwarn" -gt "$LOG_MAX_SHOW" ] &&
		bu_info "$src: $((nwarn - LOG_MAX_SHOW)) more distinct warnings"
}

scan_dmesg()
{
	bu_section "dmesg"
	if dmesg -r > "$BU_TMP/raw" 2>/dev/null && grep -q '^<[0-9]' "$BU_TMP/raw"; then
		awk '{
			if (match($0, /^<[0-9]+>/)) {
				lv = substr($0, 2, RLENGTH - 2) % 8
				m = substr($0, RLENGTH + 1)
			} else {
				lv = "-"
				m = $0
			}
			sub(/^\[[ 0-9.]+\] ?/, "", m)
			print lv "|" m
		}' "$BU_TMP/raw" > "$BU_TMP/msgs"
	elif dmesg > "$BU_TMP/raw" 2>/dev/null && [ -s "$BU_TMP/raw" ]; then
		bu_info "dmesg has no priorities, classifying by keyword"
		sed -e 's/^\[[ 0-9.]*\] *//' -e 's/^/-|/' "$BU_TMP/raw" > "$BU_TMP/msgs"
	else
		bu_skip "dmesg unreadable (dmesg_restrict, not root?)"
		return
	fi
	bu_info "$(wc -l < "$BU_TMP/msgs") kernel messages"
	classify < "$BU_TMP/msgs" > "$BU_TMP/dmesg.cls"
	report dmesg "$BU_TMP/dmesg.cls"
}

journal_ok()
{
	bu_have journalctl && journalctl -b -n 1 -q --no-pager > /dev/null 2>&1
}

# journalctl -p filters by priority, query each class on its own.
scan_journal()
{
	local p lv

	bu_section "journal"
	if ! journal_ok; then
		bu_skip "no journal"
		return
	fi
	: > "$BU_TMP/msgs"
	for p in 0..3 4..4; do
		lv=${p#*..}
		journalctl -b -q --no-pager -o short-monotonic -p "$p" 2>/dev/null |
			sed -e 's/^\[[^]]*\] [^ ]* //' -e 's/\[[0-9]*\]:/:/' |
			{
				if bu_in_list "$LOG_SOURCES" dmesg; then
					grep -v '^kernel: '
				else
					cat
				fi
			} | sed "s/^/$lv|/" >> "$BU_TMP/msgs"
	done
	bu_info "$(wc -l < "$BU_TMP/msgs") journal messages of priority warning or higher"
	classify < "$BU_TMP/msgs" > "$BU_TMP/journal.cls"
	report journal "$BU_TMP/journal.cls"
}

# Syslog has no priorities. With the journal scanned, syslog holds the same
# messages forwarded by rsyslog: only LOG_FAIL_PATTERNS are looked for, the
# journal priorities classify the rest.
scan_syslog()
{
	local f found=0 n err_re="$LOG_SYSLOG_ERR" warn_re="$LOG_SYSLOG_WARN"

	bu_section "syslog"
	if bu_in_list "$LOG_SOURCES" journal && journal_ok; then
		bu_info "journal scanned, syslog checked for LOG_FAIL_PATTERNS only"
		err_re=
		warn_re=
	fi
	for f in $LOG_SYSLOG_FILES; do
		[ -f "$f" ] || continue
		found=1
		if [ ! -r "$f" ]; then
			bu_skip "$f unreadable"
			continue
		fi
		n=$(grep -n 'kernel: .*Linux version' "$f" | tail -n 1 | cut -d: -f1)
		if [ -z "$n" ]; then
			bu_info "$f: no boot marker, scanning the whole file"
			n=1
		fi
		sed -n "$n,\$p" "$f" |
			sed -E 's/^([A-Z][a-z]{2} +[0-9]+ [0-9:.]+|[0-9]{4}-[0-9]{2}-[0-9]{2}T[^ ]+) [^ ]+ //' |
			sed -e 's/\[[0-9]*\]:/:/' |
			{
				if bu_in_list "$LOG_SOURCES" dmesg; then
					grep -v '^kernel: '
				else
					cat
				fi
			} | sed 's/^/-|/' > "$BU_TMP/msgs"
		bu_info "$f: $(wc -l < "$BU_TMP/msgs") lines since line $n"
		classify "$err_re" "$warn_re" < "$BU_TMP/msgs" > "$BU_TMP/syslog.cls"
		report "$(basename "$f")" "$BU_TMP/syslog.cls"
	done
	[ "$found" = 1 ] || bu_skip "no syslog file"
}

run_test()
{
	local s

	bu_lines "$LOG_IGNORE" > "$BU_TMP/ignore"
	bu_lines "$LOG_FAIL_PATTERNS" > "$BU_TMP/fatal"
	# Messages naming an I2C device of an absent board: the kernel client
	# name (6-0012) or the hw-management "0x12 on bus 6".
	bu_i2c_absent | awk -F'|' '{
		a = tolower($3)
		sub(/^0x/, "", a)
		printf "(^|[^0-9])%s([^0-9a-f]|$)\n", $1
		printf "0x%s on bus %s([^0-9]|$)\n", a, $2
	}' > "$BU_TMP/absent"
	for s in $LOG_SOURCES; do
		case $s in
		dmesg) scan_dmesg ;;
		journal) scan_journal ;;
		syslog) scan_syslog ;;
		*) bu_fail "unknown log source '$s'" ;;
		esac
	done
}
