# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# Check an ONIE EEPROM image against the byte layout of its FRU template.
#
# Usage: awk -f onie_layout.awk LAYOUT BYTES
#   LAYOUT  rows "offset|size|name|spec"
#   BYTES   the image as decimal bytes ("od -An -v -tu1")
#
# Specs, fixed content:
#   hex:HEX   these bytes
#   str:TEXT  this string, NUL padded
#   zero      all bytes 0
#   pad       all bytes 0 from the end of the TLV area (TlvInfo length)
# Specs, per unit content:
#   str       printable string, NUL padded, not empty
#   text      printable string, may be space padded, not empty
#   mac       MAC address, unicast, not all 0 or all ff
#   guid      not all 0 or all ff
#   num       any number, reported
#   any       anything, reported
#   crc32     the ONIE CRC, verified by the TLV decoder
#   cs:A:B    bytes A to B sum to 0 modulo 256
#   same:OFF  same bytes as at offset OFF
#
# Output, tab separated: PASS|FAIL|INFO <message>.

function hex(off, len, sep,    s, i)
{
	s = sprintf("%02x", b[off])
	for (i = 1; i < len; i++)
		s = s sep sprintf("%02x", b[off + i])
	return s
}

# Printable form, up to the first NUL.
function str(off, len,    s, i, v)
{
	s = ""
	for (i = 0; i < len; i++) {
		v = b[off + i]
		if (v == 0)
			break
		if (v >= 32 && v < 127)
			s = s sprintf("%c", v)
		else
			s = s "."
	}
	return s
}

# Number of leading printable bytes and whether only NULs follow them.
function printable(off, len,    i)
{
	for (i = 0; i < len && b[off + i] >= 32 && b[off + i] < 127; i++)
		;
	plen = i
	for (; i < len; i++)
		if (b[off + i] != 0)
			return 0
	return 1
}

function allbytes(off, len, v,    i)
{
	for (i = 0; i < len; i++)
		if (b[off + i] != v)
			return 0
	return 1
}

function num(off, len,    v, i)
{
	v = 0
	for (i = 0; i < len; i++)
		v = v * 256 + b[off + i]
	return v
}

function out(verdict, msg)
{
	printf "%s\t%s\n", verdict, msg
}

FNR == NR {
	if (split($0, f, "|") < 4)
		next
	nr++
	r_off[nr] = f[1] + 0; r_len[nr] = f[2] + 0; r_name[nr] = f[3]; r_spec[nr] = f[4]
	if (r_off[nr] + r_len[nr] > need)
		need = r_off[nr] + r_len[nr]
	next
}

{
	for (i = 1; i <= NF; i++)
		b[n++] = $i + 0
}

END {
	if (n < need)
		out("FAIL", sprintf("image has %d bytes, the layout needs %d", n, need))
	nfix = 0; nvar = 0; ncs = 0; nsame = 0
	for (k = 1; k <= nr; k++) {
		off = r_off[k]; len = r_len[k]; spec = r_spec[k]
		what = sprintf("%s @%d", r_name[k], off)
		if (off + len > n)
			continue
		arg = ""
		if ((p = index(spec, ":")) > 0) {
			arg = substr(spec, p + 1)
			spec = substr(spec, 1, p - 1)
		}
		if (spec == "hex") {
			want = tolower(arg)
			while (length(want) < 2 * len)
				want = "0" want
			got = hex(off, len, "")
			if (want == got) {
				nfix++
			} else {
				out("FAIL", sprintf("%s is 0x%s, template 0x%s", what, got, want))
			}
		} else if (spec == "str" && arg != "") {
			ok = length(arg) <= len
			for (i = 0; ok && i < len; i++) {
				if (i < length(arg))
					ok = sprintf("%c", b[off + i]) == substr(arg, i + 1, 1)
				else
					ok = b[off + i] == 0
			}
			if (ok) {
				nfix++
			} else if (str(off, len) == arg) {
				out("FAIL", sprintf("%s is '%s' but not NUL padded: %s", what, arg, hex(off, len, "")))
			} else {
				out("FAIL", sprintf("%s is '%s', template '%s'", what, str(off, len), arg))
			}
		} else if (spec == "zero" || spec == "pad") {
			start = 0
			if (spec == "pad") {
				# TlvInfo header: 8 bytes id, version, 2 bytes length.
				start = 11 + b[9] * 256 + b[10] - off
				if (start < 0)
					start = 0
				if (start > 0)
					out("INFO", sprintf("%s: TLV area ends at %d, zero from there", what, off + start))
			}
			nz = 0
			for (i = len - 1; i >= start; i--)
				if (b[off + i]) {
					nz++
					first = i
				}
			if (nz == 0)
				nfix++
			else
				out("FAIL", sprintf("%s must be %d zero bytes, %d are not, the first at offset %d is 0x%02x",
					what, len - start, nz, off + first, b[off + first]))
		} else if (spec == "str" || spec == "text") {
			if (spec == "str")
				ok = printable(off, len) && plen > 0
			else
				ok = printable(off, len) && plen > 0 && !allbytes(off, plen, 32)
			if (ok) {
				nvar++
				out("INFO", sprintf("%s: '%s'", what, str(off, len)))
			} else {
				out("FAIL", sprintf("%s is not a printable string: %s", what, hex(off, len, "")))
			}
		} else if (spec == "mac") {
			if (allbytes(off, len, 0) || allbytes(off, len, 255) || b[off] % 2) {
				out("FAIL", sprintf("%s is not a valid MAC address: %s", what, hex(off, len, ":")))
			} else {
				nvar++
				out("INFO", sprintf("%s: %s", what, hex(off, len, ":")))
			}
		} else if (spec == "guid") {
			if (allbytes(off, len, 0) || allbytes(off, len, 255)) {
				out("FAIL", sprintf("%s is not a valid GUID: %s", what, hex(off, len, "")))
			} else {
				nvar++
				out("INFO", sprintf("%s: %s", what, hex(off, len, ":")))
			}
		} else if (spec == "num" || spec == "any") {
			nvar++
			if (spec == "num" && len <= 4)
				out("INFO", sprintf("%s: %d (0x%s)", what, num(off, len), hex(off, len, "")))
			else
				out("INFO", sprintf("%s: 0x%s", what, hex(off, len, "")))
		} else if (spec == "crc32") {
			nvar++
		} else if (spec == "cs") {
			split(arg, a, ":")
			s = 0
			for (i = a[1] + 0; i <= a[2] + 0 && i < n; i++)
				s += b[i]
			if (s % 256 == 0) {
				ncs++
			} else {
				out("FAIL", sprintf("%s: bytes %d-%d sum to 0x%02x, not 0", what, a[1], a[2], s % 256))
			}
		} else if (spec == "same") {
			ok = 1
			for (i = 0; i < len; i++)
				if (b[off + i] != b[arg + i])
					ok = 0
			if (ok)
				nsame++
			else if (printable(off, len) && printable(arg + 0, len))
				out("FAIL", sprintf("%s is '%s', differs from '%s' at offset %d", what, str(off, len), str(arg + 0, len), arg))
			else
				out("FAIL", sprintf("%s is 0x%s, differs from 0x%s at offset %d", what, hex(off, len, ""), hex(arg + 0, len, ""), arg))
		} else {
			out("FAIL", sprintf("%s: unknown spec '%s'", what, r_spec[k]))
		}
	}
	if (nfix)
		out("PASS", sprintf("%d fixed fields match the template", nfix))
	if (nvar)
		out("PASS", sprintf("%d per unit fields well formed", nvar))
	if (ncs)
		out("PASS", sprintf("%d block checksums correct", ncs))
	if (nsame)
		out("PASS", sprintf("%d fields equal to their copy", nsame))
}
