# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# Flatten a JSON document into "path<TAB>value" lines, one per scalar leaf.
# Object keys and array indexes are joined with '/', e.g.
#   labels_HI194_alternatives/voltmon1/mp29816/in1/name	PMIC-1+...
# Tokens are scanned line by line, JSON strings never span lines.

# Busybox awk parses "name (" as a function call, so concatenations below
# never put a parenthesis right after a variable.
function emit(v,    p, k, leaf)
{
	p = ""
	for (k = 2; k <= d; k++)
		p = p comp[k] "/"
	leaf = key[d]
	if (typ[d] == "a")
		leaf = idx[d]
	print p leaf "\t" v
}

function open_c(t,    c)
{
	if (d == 0)
		c = ""
	else if (typ[d] == "a")
		c = idx[d]
	else
		c = key[d]
	d++
	typ[d] = t; comp[d] = c; idx[d] = 0; key[d] = ""
	want_key = (t == "o")
}

BEGIN { d = 0; want_key = 0 }

{
	line = $0
	n = length(line)
	i = 1
	while (i <= n) {
		ch = substr(line, i, 1)
		if (ch == "\"") {
			s = ""
			i++
			while (i <= n) {
				ch = substr(line, i, 1)
				if (ch == "\\") {
					i++
					e = substr(line, i, 1)
					if (e == "n") e = "\n"
					else if (e == "t") e = "\t"
					s = s e
				} else if (ch == "\"") {
					break
				} else {
					s = s ch
				}
				i++
			}
			i++
			if (typ[d] == "o" && want_key) {
				key[d] = s
				want_key = 0
			} else {
				emit(s)
			}
			continue
		}
		if (ch == "{") { open_c("o"); i++; continue }
		if (ch == "[") { open_c("a"); i++; continue }
		if (ch == "}" || ch == "]") { d--; want_key = 0; i++; continue }
		if (ch == ",") {
			if (typ[d] == "a")
				idx[d]++
			else
				want_key = 1
			i++
			continue
		}
		if (ch == ":" || ch == " " || ch == "\t" || ch == "\r") { i++; continue }
		j = i
		while (j <= n && substr(line, j, 1) !~ /[],} \t\r]/)
			j++
		emit(substr(line, i, j - i))
		i = j
	}
}
