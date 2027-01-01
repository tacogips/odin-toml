package toml

import enc "core/utf8"

@(private)
is_hex_digit :: #force_inline proc "contextless" (c: u8) -> (u32, bool) {
	if c >= '0' && c <= '9' {
		return u32(c - '0'), true
	}
	if c >= 'a' && c <= 'f' {
		return u32(c - 'a' + 10), true
	}
	if c >= 'A' && c <= 'F' {
		return u32(c - 'A' + 10), true
	}
	return 0, false
}

@(private)
read_hex_escape :: proc(p: ^Parser, esc_pos: int, count: int) -> (rune, bool) {
	start := esc_pos + 2
	val: u32 = 0
	for k in 0 ..< count {
		if start + k >= p.n {
			fail(p, .Short_Hex_Escape, esc_pos, p.n)
			return 0, false
		}
		d, ok := is_hex_digit(p.s[start + k])
		if !ok {
			fail(p, .Short_Hex_Escape, esc_pos, start + k + 1)
			return 0, false
		}
		val = (val << 4) | d
	}
	if !enc.is_scalar(val) {
		fail(p, .Invalid_Code_Point, esc_pos, start + count)
		return 0, false
	}
	return rune(val), true
}

@(private)
append_escape_rune :: #force_no_inline proc(p: ^Parser, r: rune) -> bool {
	e := enc.encode(u32(r))
	return esc_append_bytes(p, e.bytes[:e.len])
}

// decode_escape appends the bytes of the escape at esc_pos to p.escapes and returns the offset behind it.
// The result is never longer than the raw text, for each escape and so for each prefix of a string:
// \b \" and the like 2 -> 1 bytes, \xHH 4 -> at most 2, \uHHHH 6 -> at most 3, \UHHHHHHHH 10 -> at most 4
// (TomlUtf8.encode_not_longer). The line-ending backslash of read_multiline_basic_string gives nothing.
// Callers may therefore write a decoded key or string over its raw form, from front to back.
@(private)
decode_escape :: proc(p: ^Parser, esc_pos: int, open_pos: int, is_key: bool, is_multiline: bool) -> (next_pos: int, ok: bool) {
	if esc_pos + 1 >= p.n {
		kind: Error_Kind = .Unclosed_Multiline_Basic_String if is_multiline else (.Unclosed_Quoted_Key if is_key else .Unclosed_Basic_String)
		fail(p, kind, p.n, p.n, open_pos)
		return 0, false
	}
	ec := p.s[esc_pos + 1]
	switch ec {
	case 'b':
		if !esc_append_byte(p, 0x08) {
			return 0, false
		}
		return esc_pos + 2, true
	case 't':
		if !esc_append_byte(p, '\t') {
			return 0, false
		}
		return esc_pos + 2, true
	case 'n':
		if !esc_append_byte(p, '\n') {
			return 0, false
		}
		return esc_pos + 2, true
	case 'f':
		if !esc_append_byte(p, 0x0C) {
			return 0, false
		}
		return esc_pos + 2, true
	case 'r':
		if !esc_append_byte(p, '\r') {
			return 0, false
		}
		return esc_pos + 2, true
	case '"':
		if !esc_append_byte(p, '"') {
			return 0, false
		}
		return esc_pos + 2, true
	case '\\':
		if !esc_append_byte(p, '\\') {
			return 0, false
		}
		return esc_pos + 2, true
	case 'e':
		if p.opts.version == .V1_0 {
			fail(p, .Escape_Needs_TOML_1_1, esc_pos, esc_pos + 2)
			return 0, false
		}
		if !esc_append_byte(p, 0x1B) {
			return 0, false
		}
		return esc_pos + 2, true
	case 'x':
		if p.opts.version == .V1_0 {
			end := min(esc_pos + 4, p.n)
			fail(p, .Escape_Needs_TOML_1_1, esc_pos, end)
			return 0, false
		}
		r, rok := read_hex_escape(p, esc_pos, 2)
		if !rok {
			return 0, false
		}
		if !append_escape_rune(p, r) {
			return 0, false
		}
		return esc_pos + 4, true
	case 'u':
		r, rok := read_hex_escape(p, esc_pos, 4)
		if !rok {
			return 0, false
		}
		if !append_escape_rune(p, r) {
			return 0, false
		}
		return esc_pos + 6, true
	case 'U':
		r, rok := read_hex_escape(p, esc_pos, 8)
		if !rok {
			return 0, false
		}
		if !append_escape_rune(p, r) {
			return 0, false
		}
		return esc_pos + 10, true
	case:
		if ec == '\r' {
			if esc_pos + 2 >= p.n || p.s[esc_pos + 2] != '\n' {
				fail(p, .Bare_Carriage_Return, esc_pos + 1, esc_pos + 2)
				return 0, false
			}
			fail(p, .Unknown_Escape, esc_pos, esc_pos + 1)
			return 0, false
		}
		if (ec < 0x20 && ec != '\t' && ec != '\n') || ec == 0x7F {
			fail(p, .Control_Character_In_String, esc_pos + 1, esc_pos + 2)
			return 0, false
		}
		end := esc_pos + 2
		if ec == '\n' {
			end = esc_pos + 1
		} else if ec >= 0x80 {
			seq := utf8_seq_len(p.s, esc_pos + 1, p.n)
			if seq > 0 {
				end = esc_pos + 1 + seq
			} else {
				fail(p, .Invalid_UTF8, esc_pos + 1, bad_utf8_end(p.s, esc_pos + 1, p.n))
				return 0, false
			}
		}
		fail(p, .Unknown_Escape, esc_pos, end)
		return 0, false
	}
}

@(private)
read_basic_string :: #force_inline proc(p: ^Parser, is_key: bool) -> (off: u32, length: u32, escaped: bool, ok: bool) {
	open_pos := p.i
	content_start := open_pos + 1
	stop := next_stop(p, content_start, '"', true)
	if stop < p.n && p.s[stop] == '"' {
		p.i = stop + 1
		return u32(content_start), u32(stop - content_start), false, true
	}
	return read_basic_string_slow(p, open_pos, stop, is_key)
}

@(private, cold)
read_basic_string_slow :: #force_no_inline proc(p: ^Parser, open_pos, first_stop: int, is_key: bool) -> (off: u32, length: u32, escaped: bool, ok: bool) {
	content_start := open_pos + 1
	stop := first_stop
	if stop == p.n {
		kind: Error_Kind = .Unclosed_Quoted_Key if is_key else .Unclosed_Basic_String
		fail(p, kind, p.n, p.n, open_pos)
		return 0, 0, false, false
	}
	c := p.s[stop]
	if c != '\\' {
		report_single_line_string_stop(p, stop, open_pos, is_key, true)
		return 0, 0, false, false
	}

	// Slow path: string contains escapes.
	if is_key {
		if !esc_append_u32(p, u32(open_pos)) {
			return 0, 0, false, false
		}
	}
	esc_start := p.esc_len
	if !esc_append_bytes(p, p.s[content_start:stop]) {
		return 0, 0, false, false
	}

	cur := stop
	for {
		next_pos, dok := decode_escape(p, cur, open_pos, is_key, false)
		if !dok {
			return 0, 0, false, false
		}
		seg_start := next_pos
		stop = next_stop(p, seg_start, '"', true)
		if stop < p.n && p.s[stop] == '"' {
			if !esc_append_bytes(p, p.s[seg_start:stop]) {
				return 0, 0, false, false
			}
			p.i = stop + 1
			return esc_start, p.esc_len - esc_start, true, true
		}
		if stop == p.n {
			kind: Error_Kind = .Unclosed_Quoted_Key if is_key else .Unclosed_Basic_String
			fail(p, kind, p.n, p.n, open_pos)
			return 0, 0, false, false
		}
		sc := p.s[stop]
		if sc == '\\' {
			if !esc_append_bytes(p, p.s[seg_start:stop]) {
				return 0, 0, false, false
			}
			cur = stop
			continue
		}
		report_single_line_string_stop(p, stop, open_pos, is_key, true)
		return 0, 0, false, false
	}
}

@(private)
report_single_line_string_stop :: proc(p: ^Parser, stop: int, open_pos: int, is_key: bool, is_basic: bool) {
	c := p.s[stop]
	if c == '\n' {
		kind: Error_Kind = .Unclosed_Quoted_Key if is_key else (.Unclosed_Basic_String if is_basic else .Unclosed_Literal_String)
		fail(p, kind, stop, stop, open_pos)
		return
	}
	if c == '\r' {
		if stop + 1 < p.n && p.s[stop + 1] == '\n' {
			kind: Error_Kind = .Unclosed_Quoted_Key if is_key else (.Unclosed_Basic_String if is_basic else .Unclosed_Literal_String)
			fail(p, kind, stop, stop, open_pos)
			return
		}
		fail(p, .Bare_Carriage_Return, stop, stop + 1)
		return
	}
	if c >= 0x80 {
		fail(p, .Invalid_UTF8, stop, bad_utf8_end(p.s, stop, p.n))
		return
	}
	fail(p, .Control_Character_In_String, stop, stop + 1)
}

@(private)
read_literal_string :: proc(p: ^Parser, is_key: bool) -> (off: u32, length: u32, ok: bool) {
	open_pos := p.i
	content_start := open_pos + 1
	stop := next_stop(p, content_start, '\'', false)
	if stop < p.n && p.s[stop] == '\'' {
		p.i = stop + 1
		return u32(content_start), u32(stop - content_start), true
	}
	if stop == p.n {
		kind: Error_Kind = .Unclosed_Quoted_Key if is_key else .Unclosed_Literal_String
		fail(p, kind, p.n, p.n, open_pos)
		return 0, 0, false
	}
	report_single_line_string_stop(p, stop, open_pos, is_key, false)
	return 0, 0, false
}

@(private)
read_multiline_basic_string :: proc(p: ^Parser) -> (off: u32, length: u32, escaped: bool, ok: bool) {
	open_pos := p.i
	cur := open_pos + 3
	// Trim one immediate newline after opening """.
	if cur < p.n && p.s[cur] == '\n' {
		cur += 1
	} else if cur + 1 < p.n && p.s[cur] == '\r' && p.s[cur + 1] == '\n' {
		cur += 2
	}
	content_start := cur
	seg_start := cur
	using_esc := false
	esc_start: u32 = 0

	for {
		stop := next_stop(p, cur, '"', true)
		if stop == p.n {
			fail(p, .Unclosed_Multiline_Basic_String, p.n, p.n, open_pos)
			return 0, 0, false, false
		}
		c := p.s[stop]
		switch c {
		case '\n':
			cur = stop + 1
		case '\r':
			if stop + 1 < p.n && p.s[stop + 1] == '\n' {
				cur = stop + 2
			} else {
				fail(p, .Bare_Carriage_Return, stop, stop + 1)
				return 0, 0, false, false
			}
		case '"':
			q := stop
			for q < p.n && p.s[q] == '"' {
				q += 1
			}
			q_count := q - stop
			if q_count < 3 {
				cur = q
				continue
			}
			if q_count >= 6 {
				fail(p, .Too_Many_Quotes, stop, q, open_pos)
				return 0, 0, false, false
			}
			extra := q_count - 3 // 0, 1, or 2 quotes belong to content
			end_content := stop + extra
			p.i = q
			if using_esc {
				if !esc_append_bytes(p, p.s[seg_start:end_content]) {
					return 0, 0, false, false
				}
				return esc_start, p.esc_len - esc_start, true, true
			}
			return u32(content_start), u32(end_content - content_start), false, true
		case '\\':
			if !using_esc {
				using_esc = true
				if !ensure_escapes(p) {
					return 0, 0, false, false
				}
				esc_start = p.esc_len
			}
			if !esc_append_bytes(p, p.s[seg_start:stop]) {
				return 0, 0, false, false
			}
			// Check for line-ending backslash: \ [space|tab]* (\n | \r\n)
			j := stop + 1
			for j < p.n && (p.s[j] == ' ' || p.s[j] == '\t') {
				j += 1
			}
			if j < p.n && (p.s[j] == '\n' || (p.s[j] == '\r' && j + 1 < p.n && p.s[j + 1] == '\n')) {
				// Line-ending backslash: trim all following spaces, tabs, and newlines.
				if p.s[j] == '\r' {
					j += 2
				} else {
					j += 1
				}
				for j < p.n {
					ch := p.s[j]
					if ch == ' ' || ch == '\t' || ch == '\n' {
						j += 1
					} else if ch == '\r' {
						if j + 1 < p.n && p.s[j + 1] == '\n' {
							j += 2
						} else {
							fail(p, .Bare_Carriage_Return, j, j + 1)
							return 0, 0, false, false
						}
					} else {
						break
					}
				}
				seg_start = j
				cur = j
				continue
			}
			if j > stop + 1 {
				// There was horizontal whitespace after \, not followed by newline!
				if j < p.n && p.s[j] == '\r' {
					fail(p, .Bare_Carriage_Return, j, j + 1)
					return 0, 0, false, false
				}
				end := j
				if j < p.n {
					end = j + 1
					if p.s[j] >= 0x80 {
						seq := utf8_seq_len(p.s, j, p.n)
						if seq > 0 {
							end = j + seq
						} else {
							fail(p, .Invalid_UTF8, j, bad_utf8_end(p.s, j, p.n))
							return 0, 0, false, false
						}
					}
				}
				fail(p, .Text_After_Line_Ending_Backslash, j, end)
				return 0, 0, false, false
			}
			if j < p.n && p.s[j] == '\r' {
				fail(p, .Bare_Carriage_Return, j, j + 1)
				return 0, 0, false, false
			}
			next_pos, dok := decode_escape(p, stop, open_pos, false, true)
			if !dok {
				return 0, 0, false, false
			}
			seg_start = next_pos
			cur = next_pos
		case:
			if c >= 0x80 {
				fail(p, .Invalid_UTF8, stop, bad_utf8_end(p.s, stop, p.n))
			} else {
				fail(p, .Control_Character_In_String, stop, stop + 1)
			}
			return 0, 0, false, false
		}
	}
}

@(private)
read_multiline_literal_string :: proc(p: ^Parser) -> (off: u32, length: u32, ok: bool) {
	open_pos := p.i
	cur := open_pos + 3
	if cur < p.n && p.s[cur] == '\n' {
		cur += 1
	} else if cur + 1 < p.n && p.s[cur] == '\r' && p.s[cur + 1] == '\n' {
		cur += 2
	}
	content_start := cur

	for {
		stop := next_stop(p, cur, '\'', false)
		if stop == p.n {
			fail(p, .Unclosed_Multiline_Literal_String, p.n, p.n, open_pos)
			return 0, 0, false
		}
		c := p.s[stop]
		switch c {
		case '\n':
			cur = stop + 1
		case '\r':
			if stop + 1 < p.n && p.s[stop + 1] == '\n' {
				cur = stop + 2
			} else {
				fail(p, .Bare_Carriage_Return, stop, stop + 1)
				return 0, 0, false
			}
		case '\'':
			q := stop
			for q < p.n && p.s[q] == '\'' {
				q += 1
			}
			q_count := q - stop
			if q_count < 3 {
				cur = q
				continue
			}
			if q_count >= 6 {
				fail(p, .Too_Many_Quotes, stop, q, open_pos)
				return 0, 0, false
			}
			extra := q_count - 3
			p.i = q
			return u32(content_start), u32(stop + extra - content_start), true
		case:
			if c >= 0x80 {
				fail(p, .Invalid_UTF8, stop, bad_utf8_end(p.s, stop, p.n))
			} else {
				fail(p, .Control_Character_In_String, stop, stop + 1)
			}
			return 0, 0, false
		}
	}
}

@(private)
is_utf8_at :: #force_inline proc "contextless" (s: [^]u8, i, n: int, b0, b1, b2: u8) -> bool {
	return i + 2 < n && s[i] == b0 && s[i + 1] == b1 && s[i + 2] == b2
}

// is_fullwidth_sep checks for U+FF1D (＝), U+FF1A (：), or U+3000 (full-width space).
@(private)
is_fullwidth_sep :: #force_inline proc "contextless" (s: [^]u8, i, n: int) -> bool {
	return is_utf8_at(s, i, n, 0xEF, 0xBC, 0x9D) ||
		is_utf8_at(s, i, n, 0xEF, 0xBC, 0x9A) ||
		is_utf8_at(s, i, n, 0xE3, 0x80, 0x80)
}

@(private)
scan_bad_bare_key_end :: proc "contextless" (s: [^]u8, start, n: int) -> int {
	j := start
	for j < n {
		c := s[j]
		if c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '=' || c == '.' || c == ']' || c == '}' || c == ',' || c == '#' {
			break
		}
		if c < 0x20 || c == 0x7F {
			break
		}
		if c >= 0x80 {
			if is_fullwidth_sep(s, j, n) {
				break
			}
			seq := utf8_seq_len(s, j, n)
			if seq == 0 {
				break
			}
			j += seq
			continue
		}
		j += 1
	}
	return j
}

@(private)
Key_Part :: struct {
	off:     u32,
	len:     u32,
	escaped: bool,
	start:   int,
	end:     int,
}

// read_key_part reads one key segment (bare, basic quoted, or literal quoted).
// missing_kind is reported when nothing valid is present (e.g. Empty_Key_Part, Empty_Header, Missing_Key).
@(private)
read_key_part :: #force_inline proc(p: ^Parser, missing_kind: Error_Kind) -> (part: Key_Part, ok: bool) {
	if p.i >= p.n {
		fail(p, missing_kind, p.i, p.i)
		return {}, false
	}
	start := p.i
	c := p.s[start]
	if c == '"' {
		if start + 2 < p.n && p.s[start + 1] == '"' && p.s[start + 2] == '"' {
			fail(p, .Multiline_String_As_Key, start, start + 3)
			return {}, false
		}
		off, length, esc, sok := read_basic_string(p, true)
		if !sok {
			return {}, false
		}
		return Key_Part{off = off, len = length, escaped = esc, start = start, end = p.i}, true
	}
	if BARE_KEY[c] {
		j := start + 1
		for j < p.n && BARE_KEY[p.s[j]] {
			j += 1
		}
		if j < p.n {
			nc := p.s[j]
			if nc == ' ' || nc == '=' || nc == ']' || nc == '.' || nc == '\t' || nc == '\n' || nc == '\r' || nc == '}' || nc == ',' || nc == '#' || nc == ':' {
				p.i = j
				return Key_Part{off = u32(start), len = u32(j - start), escaped = false, start = start, end = j}, true
			}
			return read_key_part_bad_tail(p, start, j)
		}
		p.i = j
		return Key_Part{off = u32(start), len = u32(j - start), escaped = false, start = start, end = j}, true
	}
	return read_key_part_other(p, start, missing_kind)
}

@(private, cold)
read_key_part_bad_tail :: #force_no_inline proc(p: ^Parser, start, j: int) -> (part: Key_Part, ok: bool) {
	nc := p.s[j]
	if nc < 0x20 || nc == 0x7F {
		if nc == '\r' {
			fail(p, .Bare_Carriage_Return, j, j + 1)
		} else {
			fail(p, .Control_Character, j, j + 1)
		}
		return {}, false
	}
	if nc >= 0x80 {
		if !is_fullwidth_sep(p.s, j, p.n) {
			if is_utf8_at(p.s, j, p.n, 0xEF, 0xBB, 0xBF) {
				fail(p, .Misplaced_BOM, j, j + 3)
				return {}, false
			}
			seq := utf8_seq_len(p.s, j, p.n)
			if seq == 0 {
				fail(p, .Invalid_UTF8, j, bad_utf8_end(p.s, j, p.n))
				return {}, false
			}
			end := scan_bad_bare_key_end(p.s, j, p.n)
			fail(p, .Invalid_Bare_Key_Character, start, end)
			return {}, false
		}
		p.i = j
		return Key_Part{off = u32(start), len = u32(j - start), escaped = false, start = start, end = j}, true
	}
	end := scan_bad_bare_key_end(p.s, j, p.n)
	fail(p, .Invalid_Bare_Key_Character, start, end)
	return {}, false
}

@(private)
read_key_part_other :: #force_no_inline proc(p: ^Parser, start: int, missing_kind: Error_Kind) -> (part: Key_Part, ok: bool) {
	c := p.s[start]
	if c == '\'' {
		if start + 2 < p.n && p.s[start + 1] == '\'' && p.s[start + 2] == '\'' {
			fail(p, .Multiline_String_As_Key, start, start + 3)
			return {}, false
		}
		off, length, sok := read_literal_string(p, true)
		if !sok {
			return {}, false
		}
		return Key_Part{off = off, len = length, escaped = false, start = start, end = p.i}, true
	}

	// Not a valid start of a key part.
	if c == '=' || c == '.' || c == ']' || c == '}' || c == ',' || c == '\n' || c == '#' {
		fail(p, missing_kind, start, start)
		return {}, false
	}
	if c == '\r' {
		if start + 1 < p.n && p.s[start + 1] == '\n' {
			fail(p, missing_kind, start, start)
		} else {
			fail(p, .Bare_Carriage_Return, start, start + 1)
		}
		return {}, false
	}
	if c < 0x20 || c == 0x7F {
		fail(p, .Control_Character, start, start + 1)
		return {}, false
	}
	if c >= 0x80 {
		// Check for misplaced UTF-8 BOM.
		if is_utf8_at(p.s, start, p.n, 0xEF, 0xBB, 0xBF) {
			fail(p, .Misplaced_BOM, start, start + 3)
			return {}, false
		}
		seq := utf8_seq_len(p.s, start, p.n)
		if seq == 0 {
			fail(p, .Invalid_UTF8, start, bad_utf8_end(p.s, start, p.n))
			return {}, false
		}
		if is_fullwidth_sep(p.s, start, p.n) {
			fail(p, .Invalid_Bare_Key_Character, start, start + seq)
			return {}, false
		}
		end := scan_bad_bare_key_end(p.s, start, p.n)
		fail(p, .Invalid_Bare_Key_Character, start, end)
		return {}, false
	}
	end := scan_bad_bare_key_end(p.s, start, p.n)
	if end == start {
		end = start + 1
	}
	fail(p, .Invalid_Bare_Key_Character, start, end)
	return {}, false
}
