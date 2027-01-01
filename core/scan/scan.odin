package toml_scan

Mode :: enum u8 {
	Basic,
	Literal,
	Comment,
}

// 0 plain, 1 stop, 2 lead of a 3-byte sequence without exceptions, 3 other byte above 0x7F.
stop_class :: proc(b: u8, mode: Mode) -> u8 {
	if b >= 0x80 {
		if b >= 0xE1 && b <= 0xEF && b != 0xED {
			return 2
		}
		return 3
	}
	if (b < 0x20 && b != 0x09) || b == 0x7F {
		return 1
	}
	if mode == .Basic && (b == 0x22 || b == 0x5C) {
		return 1
	}
	if mode == .Literal && b == 0x27 {
		return 1
	}
	return 0
}

// Length which the first byte announces, 0 if no sequence starts with it.
lead_len :: #force_inline proc(b0: u8) -> u8 {
	if b0 < 0x80 {
		return 1
	}
	if b0 < 0xC2 || b0 > 0xF4 {
		return 0
	}
	if b0 < 0xE0 {
		return 2
	}
	if b0 < 0xF0 {
		return 3
	}
	return 4
}

cont :: #force_inline proc(b: u8) -> bool {
	return (b & 0xC0) == 0x80
}

// Two continuation bytes, tested together.
both_cont :: #force_inline proc(b1, b2: u8) -> bool {
	return ((b1 ~ 0x80) | (b2 ~ 0x80)) < 0x40
}

three_ok :: #force_inline proc(b0, b1, b2: u8) -> bool {
	return both_cont(b1, b2) && !(b0 == 0xE0 && b1 < 0xA0) && !(b0 == 0xED && b1 >= 0xA0)
}

four_ok :: #force_inline proc(b0, b1, b2, b3: u8) -> bool {
	return cont(b1) && both_cont(b2, b3) && !(b0 == 0xF0 && b1 < 0x90) && !(b0 == 0xF4 && b1 >= 0x90)
}

// The plain form, for proofs and tests: length of the valid sequence at s[i], else 0.
seq_len :: proc(s: []u8, i: u64) -> u64 {
	n := u64(len(s))
	if i >= n {
		return 0
	}
	want := u64(lead_len(s[i]))
	if want == 0 || n - i < want {
		return 0
	}
	if want == 2 && !cont(s[i + 1]) {
		return 0
	}
	if want == 3 && !three_ok(s[i], s[i + 1], s[i + 2]) {
		return 0
	}
	if want == 4 && !four_ok(s[i], s[i + 1], s[i + 2], s[i + 3]) {
		return 0
	}
	return want
}

// The plain form: first offset from `from` on with a stop byte or a bad sequence, else len(s).
next_stop :: proc(s: []u8, from: u64, mode: Mode) -> u64 {
	n := u64(len(s))
	j := from // behind the last character
	for k in from ..< n {
		if k < j {
			continue
		}
		if stop_class(s[k], mode) == 1 {
			return k
		}
		seq := seq_len(s, k)
		if seq == 0 {
			return k
		}
		j = k + seq
	}
	return n
}

// A character start with its line and column, both from 1.
Place :: struct {
	at:     u64,
	line:   u64,
	column: u64,
}

// Moves from a character start to the beginning of the line that holds `offset`; stays if no line feed lies between.
skip_lines :: proc(s: []u8, from: Place, offset: u64) -> Place {
	count := u64(0)
	start := from.at
	for k in from.at ..< offset {
		if s[k] == 10 {
			count += 1
			start = k + 1
		}
	}
	if count == 0 {
		return from
	}
	return Place{at = start, line = from.line + count, column = 1}
}

// Moves from a character start to the last character start at or before `offset`. A bad byte is one character.
advance :: proc(s: []u8, from: Place, offset: u64) -> Place {
	p := from
	for k in from.at ..< offset {
		if k < p.at {
			continue
		}
		width := seq_len(s, k)
		if width == 0 {
			width = 1
		}
		if width > offset - k {
			return p
		}
		if s[k] == 10 {
			p = Place{at = k + 1, line = p.line + 1, column = 1}
		} else {
			p = Place{at = k + width, line = p.line, column = p.column + 1}
		}
	}
	return p
}
