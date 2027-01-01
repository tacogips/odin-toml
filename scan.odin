package toml

// Byte-by-byte table-driven scanner, strict UTF-8 validation, structural counting,
// and newline counting. No SIMD, no processor-specific branches.

@(private, rodata)
BARE_KEY := [256]bool{
	'a' ..= 'z' = true,
	'A' ..= 'Z' = true,
	'0' ..= '9' = true,
	'-'         = true,
	'_'         = true,
}

// Per-mode 256-entry stop tables:
// 0 = normal ASCII byte (advance 1)
// 1 = stop byte (control character other than tab, DEL, quote, or backslash)
// 2 = plain 3-byte UTF-8 lead (E1..EC, EE..EF: advance 3 when two continuation bytes follow)
// 3 = other non-ASCII byte (2-byte, E0, ED, 4-byte, or invalid UTF-8)
@(private, rodata)
STOP_BASIC := [256]u8{
	0x00 ..< 0x09 = 1,
	0x0A ..< 0x20 = 1,
	'"'           = 1,
	'\\'          = 1,
	0x7F          = 1,
	0x80 ..= 0xE0 = 3,
	0xE1 ..= 0xEC = 2,
	0xED          = 3,
	0xEE ..= 0xEF = 2,
	0xF0 ..= 0xFF = 3,
}

@(private, rodata)
STOP_LITERAL := [256]u8{
	0x00 ..< 0x09 = 1,
	0x0A ..< 0x20 = 1,
	'\''          = 1,
	0x7F          = 1,
	0x80 ..= 0xE0 = 3,
	0xE1 ..= 0xEC = 2,
	0xED          = 3,
	0xEE ..= 0xEF = 2,
	0xF0 ..= 0xFF = 3,
}

@(private, rodata)
STOP_COMMENT := [256]u8{
	0x00 ..< 0x09 = 1,
	0x0A ..< 0x20 = 1,
	0x7F          = 1,
	0x80 ..= 0xE0 = 3,
	0xE1 ..= 0xEC = 2,
	0xED          = 3,
	0xEE ..= 0xEF = 2,
	0xF0 ..= 0xFF = 3,
}

// Bit 0 = counts toward node upper bound (',' '=' '[' '.'); bit 1 = counts toward key upper bound ('=' '[' '.').
@(private, rodata)
STRUCTURAL_CLASS := [256]u8{
	',' = 1,
	'=' = 3,
	'[' = 3,
	'.' = 3,
}

@(private)
skip_ws :: #force_inline proc "contextless" (p: ^Parser) {
	for p.i < p.n {
		c := p.s[p.i]
		if c == ' ' || c == '\t' {
			p.i += 1
		} else {
			break
		}
	}
}

// utf8_seq_len returns the byte length (1..4) of a valid UTF-8 sequence at s[i:e],
// or 0 if s[i] is not the start of a valid sequence within [i, e).
@(private)
utf8_seq_len :: proc "contextless" (s: [^]u8, i, e: int) -> int {
	if i >= e {
		return 0
	}
	c := s[i]
	if c < 0x80 {
		return 1
	}
	if c >= 0xC2 && c < 0xE0 {
		if i + 2 <= e && (s[i + 1] & 0xC0) == 0x80 {
			return 2
		}
		return 0
	}
	if c >= 0xE0 && c < 0xF0 {
		if i + 3 <= e {
			b1, b2 := s[i + 1], s[i + 2]
			if (b1 & 0xC0) == 0x80 && (b2 & 0xC0) == 0x80 {
				if (c == 0xE0 && b1 < 0xA0) || (c == 0xED && b1 >= 0xA0) {
					return 0
				}
				return 3
			}
		}
		return 0
	}
	if c >= 0xF0 && c < 0xF5 {
		if i + 4 <= e {
			b1, b2, b3 := s[i + 1], s[i + 2], s[i + 3]
			if (b1 & 0xC0) == 0x80 && (b2 & 0xC0) == 0x80 && (b3 & 0xC0) == 0x80 {
				if (c == 0xF0 && b1 < 0x90) || (c == 0xF4 && b1 >= 0x90) {
					return 0
				}
				return 4
			}
		}
		return 0
	}
	return 0
}

// bad_utf8_end returns the end offset of an invalid UTF-8 run starting at i:
// the bad byte plus up to 3 directly following 10xxxxxx continuation bytes (4 at most).
@(private)
bad_utf8_end :: proc "contextless" (s: [^]u8, i, n: int) -> int {
	if i >= n {
		return n
	}
	e := i + 1
	lim := min(i + 4, n)
	for e < lim && (s[e] & 0xC0) == 0x80 {
		e += 1
	}
	return e
}

// next_stop scans forward from i in p.s[:p.n] until a stop byte (control character other than tab,
// DEL, Quote, '\\' when Escapes is true, or invalid UTF-8) or end of input.
@(private)
next_stop :: #force_inline proc "contextless" (p: ^Parser, i: int, $Quote: u8, $Escapes: bool) -> int {
	s := p.s
	n := p.n
	j := i
	when Quote == '"' && Escapes {
		tbl := &STOP_BASIC
	} else when Quote == '\'' && !Escapes {
		tbl := &STOP_LITERAL
	} else {
		#assert(Quote == 0 && !Escapes)
		tbl := &STOP_COMMENT
	}
	for j < n {
		cls := tbl[s[j]]
		if cls == 0 {
			j += 1
			continue
		}
		if cls == 2 {
			if j + 3 <= n && ((s[j + 1] ~ 0x80) | (s[j + 2] ~ 0x80)) < 0x40 {
				j += 3
				continue
			}
			return j
		}
		if cls == 1 {
			return j
		}
		seq := utf8_seq_len(s, j, n)
		if seq > 0 {
			j += seq
			continue
		}
		return j
	}
	return n
}

@(private)
count_structural :: proc "contextless" (s: [^]u8, from, n: int) -> (all: int, keys: int) {
	a := 0
	k := 0
	for i := from; i < n; i += 1 {
		v := STRUCTURAL_CLASS[s[i]]
		a += int(v & 1)
		k += int(v >> 1)
	}
	return a, k
}

@(private)
count_newlines :: proc "contextless" (s: [^]u8, from, to: int) -> (count: int, last_nl: int) {
	last_nl = -1
	for i := from; i < to; i += 1 {
		if s[i] == '\n' {
			count += 1
			last_nl = i
		}
	}
	return
}
