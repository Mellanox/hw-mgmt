# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# Decode an ONIE TlvInfo EEPROM image given as decimal bytes ("od -An -tu1").
# Output, tab separated:
#   TLV <code> <name> <value>
#   CRC ok|bad <stored> <computed>
#   END <offset of the first byte after the TLV area>
#   ERR <message>
# Only POSIX awk arithmetic is used, mawk has no bit operations.

function bxor(a, b,    r, p, i)
{
	r = 0; p = 1
	for (i = 0; i < 32; i++) {
		if ((a % 2) != (b % 2))
			r += p
		a = int(a / 2); b = int(b / 2); p *= 2
	}
	return r
}

function crc32(n,    c, i, k)
{
	c = 4294967295
	for (i = 0; i < n; i++) {
		c = bxor(c, b[i])
		for (k = 0; k < 8; k++) {
			if (c % 2)
				c = bxor(int(c / 2), 3988292384)
			else
				c = int(c / 2)
		}
	}
	return bxor(c, 4294967295)
}

# Busybox awk parses "name (" as a function call, so concatenations below
# never put a parenthesis right after a variable.
# Printable form of a string TLV. Like onie-syseeprom, the string ends at the
# first NUL, vendors pad fields with them.
function str(off, len,    s, i, v, c)
{
	s = ""
	for (i = 0; i < len; i++) {
		v = b[off + i]
		if (v == 0)
			break
		c = "."
		if (v >= 32 && v < 127)
			c = sprintf("%c", v)
		s = s c
	}
	return s
}

# Busybox awk clamps %x arguments to a signed int, print 16 bits at a time.
function hex32(x)
{
	return sprintf("0x%04x%04x", int(x / 65536), x % 65536)
}

function hex(off, len, sep,    s, i)
{
	s = sprintf("%02x", b[off])
	for (i = 1; i < len; i++)
		s = s sep sprintf("%02x", b[off + i])
	return s
}

BEGIN {
	name[33] = "Product Name";  name[34] = "Part Number"
	name[35] = "Serial Number"; name[36] = "Base MAC Address"
	name[37] = "Manufacture Date"; name[38] = "Device Version"
	name[39] = "Label Revision"; name[40] = "Platform Name"
	name[41] = "ONIE Version";  name[42] = "MAC Addresses"
	name[43] = "Manufacturer";  name[44] = "Country Code"
	name[45] = "Vendor";        name[46] = "Diag Version"
	name[47] = "Service Tag";   name[253] = "Vendor Extension"
	name[254] = "CRC-32"
	n = 0
}

{
	for (i = 1; i <= NF; i++)
		b[n++] = $i + 0
}

END {
	if (n < 11 || str(0, 7) != "TlvInfo" || b[7] != 0) {
		print "ERR\tno TlvInfo header"
		exit
	}
	total = b[9] * 256 + b[10]
	end = 11 + total
	if (end > n) {
		printf "ERR\tTLV length %d exceeds EEPROM size %d\n", total, n
		exit
	}
	crc_seen = 0
	i = 11
	while (i + 2 <= end) {
		t = b[i]; l = b[i + 1]; v = i + 2
		if (v + l > end) {
			printf "ERR\tTLV 0x%02x at offset %d overruns the TLV area\n", t, i
			exit
		}
		if (t == 36 && l == 6)
			val = hex(v, l, ":")
		else if (t == 38)
			val = b[v]
		else if (t == 42 && l == 2)
			val = b[v] * 256 + b[v + 1]
		else if (t == 253)
			val = hex(v, l, "")
		else if (t == 254 && l == 4)
			val = hex32(((b[v] * 256 + b[v + 1]) * 256 + b[v + 2]) * 256 + b[v + 3])
		else
			val = str(v, l)
		nm = "Unknown"
		if (t in name)
			nm = name[t]
		printf "TLV\t0x%02x\t%s\t%s\n", t, nm, val
		if (t == 254) {
			crc_seen = 1
			stored = val
			calc = hex32(crc32(v))
			st = "bad"
			if (stored == calc)
				st = "ok"
			printf "CRC\t%s\t%s\t%s\n", st, stored, calc
		}
		i = v + l
	}
	if (!crc_seen)
		print "ERR\tno CRC-32 TLV"
	printf "END\t%d\n", end
}
