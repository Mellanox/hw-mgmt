# SPDX-FileCopyrightText: NVIDIA CORPORATION & AFFILIATES
# Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: GPL-2.0-only or BSD-3-Clause
#
# "sensors -u" analysis, POSIX awk (gawk, mawk, busybox).
#
# mode=parse  input: sensors -u output.
#             output: chip|label|type|attr|value, e.g.
#             mp2845-i2c-5-69|PMIC-1 Temp 1|temp1|input|45.000
# mode=check  input: parse rows of one sample.
#             vars: ign (file of "chip ERE|label ERE"), bnd (file of
#             "chip ERE|label ERE|min|max"), twarn, tfail.
#             output: VERDICT<TAB>message, VERDICT one of PASS FAIL WARN INFO.
# mode=pvi    input: parse rows of all samples, each prefixed by "sample|".
#             vars: ign, tol (percent, plus the resolution of each
#             reading), minw (W).
#             output: as for check, one line per rail.

function trim(s)
{
	sub(/^[ \t]+/, "", s)
	sub(/[ \t]+$/, "", s)
	return s
}

function absv(x)
{
	return x < 0 ? -x : x
}

# Resolution of a reading from its decimals: "3.000" is 1, "1.200" 0.1.
function step(s, bin,    d, n, r, f)
{
	if (s !~ /\./)
		return 1
	d = s
	sub(/^[^.]*\./, "", d)
	sub(/0+$/, "", d)
	n = length(d)
	r = 1
	while (length(d) > 0) {
		r /= 10
		d = substr(d, 2)
	}
	# PMBus linear readings come in binary steps, 0.125 A is one step
	# of 1/8 A, not of 1 mA.
	if (bin && n >= 3)
		for (f = 8; f <= 16; f *= 2)
			if (absv(s * f - int(s * f + 0.5)) < 1e-9)
				return 1 / f
	return r
}

function load(file, arr,    n, l)
{
	n = 0
	if (file == "")
		return 0
	while ((getline l < file) > 0)
		if (l != "")
			arr[n++] = l
	close(file)
	return n
}

function ignored(chip, label,    i, p)
{
	for (i = 0; i < nign; i++) {
		p = index(ig[i], "|")
		if (chip ~ substr(ig[i], 1, p - 1) && label ~ substr(ig[i], p + 1))
			return 1
	}
	return 0
}

# Quantity class of a sensors feature type: in1 -> in, curr2 -> curr.
function cls(type,    c)
{
	c = type
	sub(/[0-9]+$/, "", c)
	return c
}

# Rail identity: the label without the quantity word, so that the voltage,
# current and power of one rail collapse onto one key. Raw PMBus labels
# (vin, iout1, pout1) are mapped the same way.
function rail(label,    n, w, i, out)
{
	if (label ~ /^[vip](in|out)[0-9]*$/)
		return substr(label, 2)
	n = split(label, w, " ")
	out = ""
	for (i = 1; i <= n; i++) {
		if (w[i] ~ /^(Volt|Vol|Voltage|Curr|Current|Pwr|Power|V|I|P)$/)
			continue
		out = (out == "") ? w[i] : out " " w[i]
	}
	return out
}

# Trailing "(in1)" of a rail without its digits, "(in)"; empty if none.
function side(r,    s)
{
	if (!match(r, /\([^()]*\)$/))
		return ""
	s = substr(r, RSTART)
	gsub(/[0-9]/, "", s)
	return s
}

function out(v, m)
{
	printf "%s\t%s\n", v, m
}

BEGIN {
	FS = "|"
	nign = load(ign, ig)
	nbnd = load(bnd, bd)
}

#-----------------------------------------------------------------------------
mode == "parse" {
	if ($0 ~ /^[ \t]*$/) {
		chip = ""
		next
	}
	if ($0 ~ /^Adapter: /)
		next
	if ($0 !~ /^[ \t]/) {
		if (chip == "" && index($0, ":") == 0) {
			chip = $0
			label = ""
		} else if ($0 ~ /:$/)
			label = substr($0, 1, length($0) - 1)
		next
	}
	if (chip == "")
		next
	p = index($0, ":")
	if (!p)
		next
	f = trim(substr($0, 1, p - 1))
	v = trim(substr($0, p + 1))
	u = index(f, "_")
	if (!u)
		next
	printf "%s|%s|%s|%s|%s\n", chip, label, substr(f, 1, u - 1), substr(f, u + 1), v
	next
}

#-----------------------------------------------------------------------------
mode == "check" {
	k = $1 SUBSEP $3
	if (!(k in lab)) {
		ord[nk++] = k
		lab[k] = $2
		chipof[k] = $1
		typ[k] = $3
		if (!($1 in seen)) {
			seen[$1] = 1
			chips[nc++] = $1
		}
	}
	val[k, $4] = $5
	attrs[k] = attrs[k] " " $4
	next
}

#-----------------------------------------------------------------------------
mode == "pvi" {
	# sample|chip|label|type|attr|value
	if ($5 != "input")
		next
	c = cls($4)
	if (c != "in" && c != "curr" && c != "power")
		next
	if (ignored($2, $3))
		next
	r = rail($3)
	if (!(($2, r) in rseen)) {
		rseen[$2, r] = 1
		rails[nr++] = $2 SUBSEP r
	}
	if (!(($1) in sseen)) {
		sseen[$1] = 1
		samples[ns++] = $1
	}
	q[$1, $2, r, c] = $6
	if (c == "in" && !(($2, r, c) in slot)) {
		vside[$2, side(r)]++
		vrail[$2, side(r)] = r
	}
	slot[$2, r, c] = $4
	next
}

END {
	if (mode == "check")
		check_end()
	else if (mode == "pvi")
		pvi_end()
}

function lim(k, a)
{
	if (!((k, a) in val))
		return ""
	return val[k, a]
}

function check_end(    i, j, k, chip, label, t, c, in_, a, nattr, b, hits, x, bx, what)
{
	for (i = 0; i < nk; i++) {
		k = ord[i]
		chip = chipof[k]
		label = lab[k]
		t = typ[k]
		c = cls(t)
		if (ignored(chip, label)) {
			out("INFO", chip " '" label "' ignored")
			continue
		}
		what = chip " '" label "' (" t ")"
		in_ = lim(k, "input")
		nattr = split(attrs[k], a, " ")
		for (j = 1; j <= nattr; j++) {
			if (a[j] ~ /alarm$/ && val[k, a[j]] + 0 != 0) {
				out("FAIL", what " " t "_" a[j] " is set" (in_ == "" ? "" : ", input " in_))
				failed[chip] = 1
			}
			if (a[j] == "fault" && val[k, a[j]] + 0 != 0) {
				out("FAIL", what " " t "_fault is set")
				failed[chip] = 1
			}
		}
		if (in_ == "") {
			if (c != "intrusion" && c != "beep")
				out("WARN", what " has no input")
			continue
		}
		in_ += 0
		checked[chip]++

		# Limits left at 0 are treated as not programmed.
		if ((x = lim(k, "crit")) != "" && x + 0 != 0 && in_ > x + 0) {
			out("FAIL", what " " in_ " above crit " x); failed[chip] = 1
		} else if ((x = lim(k, "max")) != "" && x + 0 != 0 && in_ > x + 0) {
			out("FAIL", what " " in_ " above max " x); failed[chip] = 1
		}
		if ((x = lim(k, "lcrit")) != "" && x + 0 != 0 && in_ < x + 0) {
			out("FAIL", what " " in_ " below lcrit " x); failed[chip] = 1
		} else if ((x = lim(k, "min")) != "" && x + 0 != 0 && in_ < x + 0) {
			out("FAIL", what " " in_ " below min " x); failed[chip] = 1
		}
		if (c == "temp") {
			if (in_ >= tfail) {
				out("FAIL", what " temperature " in_ " >= " tfail); failed[chip] = 1
			} else if (in_ >= twarn)
				out("WARN", what " temperature " in_ " >= " twarn)
		}
		for (b = 0; b < nbnd; b++) {
			split(bd[b], bx, "|")
			if (chip !~ bx[1] || label !~ bx[2])
				continue
			hits[b]++
			if ((bx[3] != "" && in_ < bx[3] + 0) || (bx[4] != "" && in_ > bx[4] + 0)) {
				out("FAIL", what " " in_ " outside [" bx[3] ", " bx[4] "]")
				failed[chip] = 1
			} else
				out("PASS", what " " in_ " within [" bx[3] ", " bx[4] "]")
		}
	}
	for (i = 0; i < nc; i++)
		if (!(chips[i] in failed))
			out("PASS", chips[i] ": " (checked[chips[i]] + 0) " readings within limits")
	for (b = 0; b < nbnd; b++)
		if (!(b in hits))
			out("WARN", "bound '" bd[b] "' matches no reading")
}

function pvi_end(    i, j, s, key, kx, chip, r, v, cur, p, vi, d, m, ok, idle, bad, nodata, detail, good, vr, sd, slots, what, slack)
{
	for (i = 0; i < nr; i++) {
		key = rails[i]
		split(key, kx, SUBSEP)
		chip = kx[1]
		r = kx[2]
		if (!((chip, r, "power") in slot) || !((chip, r, "curr") in slot))
			continue
		vr = r
		if (!((chip, r, "in") in slot)) {
			# Several inputs of one controller may share a single input
			# voltage, e.g. "(in1)" and "(in2)" fed from "(in)".
			sd = side(r)
			if (vside[chip, sd] == 1)
				vr = vrail[chip, sd]
			else {
				out("INFO", chip " '" r "' has current and power but no voltage")
				continue
			}
		}
		slots = slot[chip, vr, "in"] " " slot[chip, r, "curr"] " " slot[chip, r, "power"]
		ok = idle = bad = nodata = 0
		detail = ""
		for (j = 0; j < ns; j++) {
			s = samples[j]
			if (!((s, chip, vr, "in") in q) || !((s, chip, r, "curr") in q) || !((s, chip, r, "power") in q)) {
				nodata++
				continue
			}
			v = q[s, chip, vr, "in"] + 0
			cur = q[s, chip, r, "curr"] + 0
			p = q[s, chip, r, "power"] + 0
			vi = v * cur
			d = sprintf("P %.3f W, V x I %.3f x %.3f = %.3f W", p, v, cur, vi)
			if (absv(p) < minw && absv(vi) < minw) {
				idle++
				if (detail == "")
					detail = d
				continue
			}
			m = absv(p) > absv(vi) ? absv(p) : absv(vi)
			# Chips round or truncate to whole W and A at light load
			# and power and current are read one after the other,
			# allow a step of each reading on top of the tolerance.
			slack = step(q[s, chip, r, "power"], 1) + absv(v) * step(q[s, chip, r, "curr"], 1) \
				+ absv(cur) * step(q[s, chip, vr, "in"], 0)
			if (absv(p - vi) * 100 > tol * m + slack * 100) {
				bad++
				detail = d sprintf(", off by %.1f%%", absv(p - vi) * 100 / m)
			} else {
				ok++
				good = d
			}
		}
		what = chip " '" r "' [" slots "]"
		if (ok)
			out("PASS", what " " good)
		else if (bad && idle)
			out("FAIL", what " " detail " in " bad " of " (bad + idle) " samples, the others idle")
		else if (bad)
			out("FAIL", what " " detail " in all " bad " samples")
		else if (idle)
			out("INFO", what " idle, below " minw " W: " detail)
		else
			out("WARN", what " unreadable")
	}
}
