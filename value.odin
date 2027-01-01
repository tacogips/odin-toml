package toml

import "core:math"
import "core:strconv"

@(private)
is_value_end :: #force_inline proc "contextless" (c: u8) -> bool {
	return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '#' || c == ',' || c == ']' || c == '}'
}

@(private)
is_digit :: #force_inline proc "contextless" (c: u8) -> bool {
	return c >= '0' && c <= '9'
}

@(private)
is_token_char :: #force_inline proc "contextless" (c: u8) -> bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') ||
		c == '+' || c == '-' || c == '_' || c == '.' || c == ':'
}

@(private)
scan_token_end :: proc "contextless" (s: [^]u8, start, n: int) -> int {
	j := start
	for j < n && is_token_char(s[j]) {
		j += 1
	}
	return j
}

@(private)
scan_unquoted_end :: proc "contextless" (s: [^]u8, start, n: int) -> int {
	j := start
	for j < n {
		c := s[j]
		if is_value_end(c) || c < 0x20 || c == 0x7F {
			break
		}
		if c >= 0x80 {
			if is_utf8_at(s, j, n, 0xEF, 0xBB, 0xBF) {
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
ascii_eq_ci :: proc "contextless" (s: []u8, lower_target: string) -> bool {
	if len(s) != len(lower_target) {
		return false
	}
	for i in 0 ..< len(s) {
		c := s[i]
		if c >= 'A' && c <= 'Z' {
			c += 32
		}
		if c != lower_target[i] {
			return false
		}
	}
	return true
}

@(private)
read_value :: proc(p: ^Parser, node_id: u32, depth: int) -> bool {
	if p.i >= p.n {
		fail(p, .Missing_Value, p.i, p.i)
		return false
	}
	pos := p.i
	c := p.s[pos]
	switch c {
	case '"':
		if pos + 2 < p.n && p.s[pos + 1] == '"' && p.s[pos + 2] == '"' {
			off, length, esc, ok := read_multiline_basic_string(p)
			if !ok {
				return false
			}
			flags: Flags = {.Value_Escaped} if esc else {}
			p.nodes[node_id].val_pos = u32(pos)
			p.nodes[node_id].kind = .String
			p.nodes[node_id].flags = flags
			p.nodes[node_id].text = {off = off, len = length}
			return true
		}
		off, length, esc, ok := read_basic_string(p, false)
		if !ok {
			return false
		}
		nd := Node{val_pos = u32(pos), parent = NIL, kind = .String, flags = {.Value_Escaped} if esc else {}}
		nd.text = {off = off, len = length}
		p.nodes[node_id] = nd
		return true

	case '\'':
		if pos + 2 < p.n && p.s[pos + 1] == '\'' && p.s[pos + 2] == '\'' {
			off, length, ok := read_multiline_literal_string(p)
			if !ok {
				return false
			}
			nd := Node{val_pos = u32(pos), parent = NIL, kind = .String}
			nd.text = {off = off, len = length}
			p.nodes[node_id] = nd
			return true
		}
		off, length, ok := read_literal_string(p, false)
		if !ok {
			return false
		}
		nd := Node{val_pos = u32(pos), parent = NIL, kind = .String}
		nd.text = {off = off, len = length}
		p.nodes[node_id] = nd
		return true

	case '[':
		return read_array(p, node_id, depth)

	case '{':
		return read_inline_table(p, node_id, depth)

	case 't':
		if pos + 4 <= p.n && p.s[pos + 1] == 'r' && p.s[pos + 2] == 'u' && p.s[pos + 3] == 'e' &&
		   (pos + 4 == p.n || is_value_end(p.s[pos + 4])) {
			p.i = pos + 4
			p.nodes[node_id].val_pos = u32(pos)
			p.nodes[node_id].kind = .Boolean
			p.nodes[node_id].flags = {.True}
			return true
		}
		return read_word_error(p, pos)

	case 'f':
		if pos + 5 <= p.n && p.s[pos + 1] == 'a' && p.s[pos + 2] == 'l' && p.s[pos + 3] == 's' && p.s[pos + 4] == 'e' &&
		   (pos + 5 == p.n || is_value_end(p.s[pos + 5])) {
			p.i = pos + 5
			p.nodes[node_id].val_pos = u32(pos)
			p.nodes[node_id].kind = .Boolean
			return true
		}
		return read_word_error(p, pos)

	case 'i':
		if pos + 3 <= p.n && p.s[pos + 1] == 'n' && p.s[pos + 2] == 'f' &&
		   (pos + 3 == p.n || is_value_end(p.s[pos + 3])) {
			p.i = pos + 3
			p.nodes[node_id].val_pos = u32(pos)
			p.nodes[node_id].kind = .Float
			p.nodes[node_id].text = {off = u32(pos), len = 3}
			return true
		}
		return read_word_error(p, pos)

	case 'n':
		if pos + 3 <= p.n && p.s[pos + 1] == 'a' && p.s[pos + 2] == 'n' &&
		   (pos + 3 == p.n || is_value_end(p.s[pos + 3])) {
			p.i = pos + 3
			p.nodes[node_id].val_pos = u32(pos)
			p.nodes[node_id].kind = .Float
			p.nodes[node_id].text = {off = u32(pos), len = 3}
			return true
		}
		return read_word_error(p, pos)

	case '+', '-', '0' ..= '9':
		return read_number_or_date(p, node_id)

	case '.':
		// Leading dot: .5 is Missing_Integer_Part, bare . is Missing_Value.
		if pos + 1 < p.n && is_digit(p.s[pos + 1]) {
			end := scan_token_end(p.s, pos, p.n)
			fail(p, .Missing_Integer_Part, pos, end)
			return false
		}
		fail(p, .Missing_Value, pos, pos + 1)
		return false

	case '_', '=', ',', ':', ']', '}':
		if c == '_' && pos + 1 < p.n && is_digit(p.s[pos + 1]) {
			end := scan_token_end(p.s, pos, p.n)
			fail(p, .Misplaced_Underscore, pos, end)
			return false
		}
		if c == '_' {
			return read_word_error(p, pos)
		}
		fail(p, .Missing_Value, pos, pos + 1)
		return false

	case '\n', '#':
		fail(p, .Missing_Value, pos, pos)
		return false

	case '\r':
		if pos + 1 < p.n && p.s[pos + 1] == '\n' {
			fail(p, .Missing_Value, pos, pos)
		} else {
			fail(p, .Bare_Carriage_Return, pos, pos + 1)
		}
		return false

	case:
		if c < 0x20 || c == 0x7F {
			fail(p, .Control_Character, pos, pos + 1)
			return false
		}
		if c >= 0x80 {
			if is_utf8_at(p.s, pos, p.n, 0xEF, 0xBB, 0xBF) {
				fail(p, .Misplaced_BOM, pos, pos + 3)
				return false
			}
			seq := utf8_seq_len(p.s, pos, p.n)
			if seq == 0 {
				fail(p, .Invalid_UTF8, pos, bad_utf8_end(p.s, pos, p.n))
				return false
			}
		}
		return read_word_error(p, pos)
	}
}

@(private)
read_word_error :: proc(p: ^Parser, pos: int) -> bool {
	end := scan_unquoted_end(p.s, pos, p.n)
	if end < p.n && fail_bad_byte(p, end) {
		return false
	}
	if end == pos {
		end = pos + 1
	}
	word := p.s[pos:end]
	if ascii_eq_ci(word, "true") || ascii_eq_ci(word, "false") || ascii_eq_ci(word, "inf") || ascii_eq_ci(word, "nan") {
		fail(p, .Wrong_Case_Keyword, pos, end)
		return false
	}
	fail(p, .Unquoted_Value, pos, end)
	return false
}

@(private)
read_number_or_date :: #force_inline proc(p: ^Parser, node_id: u32) -> bool {
	pos := p.i
	c := p.s[pos]

	// Fast path for plain decimal integers (up to 18 digits) and plain floats ([+-]?(0|[1-9][0-9]*).[0-9]+).
	j := pos
	if c == '+' || c == '-' {
		j += 1
	}
	if j < p.n {
		d0 := p.s[j]
		if d0 >= '1' && d0 <= '9' {
			dig_start := j
			j += 1
			for j < p.n && is_digit(p.s[j]) {
				j += 1
			}
			if j == p.n || is_value_end(p.s[j]) {
				if j - dig_start <= 18 {
					p.i = j
					nd := Node{val_pos = u32(pos), parent = NIL, kind = .Integer}
					nd.text = {off = u32(pos), len = u32(j - pos)}
					p.nodes[node_id] = nd
					return true
				}
			} else if p.s[j] == '.' {
				j += 1
				fstart := j
				for j < p.n && is_digit(p.s[j]) {
					j += 1
				}
				if j > fstart && (j == p.n || is_value_end(p.s[j])) {
					p.i = j
					nd := Node{val_pos = u32(pos), parent = NIL, kind = .Float}
					nd.text = {off = u32(pos), len = u32(j - pos)}
					p.nodes[node_id] = nd
					return true
				}
			}
		} else if d0 == '0' {
			j += 1
			if j == p.n || is_value_end(p.s[j]) {
				p.i = j
				nd := Node{val_pos = u32(pos), parent = NIL, kind = .Integer}
				nd.text = {off = u32(pos), len = u32(j - pos)}
				p.nodes[node_id] = nd
				return true
			} else if p.s[j] == '.' {
				j += 1
				fstart := j
				for j < p.n && is_digit(p.s[j]) {
					j += 1
				}
				if j > fstart && (j == p.n || is_value_end(p.s[j])) {
					p.i = j
					nd := Node{val_pos = u32(pos), parent = NIL, kind = .Float}
					nd.text = {off = u32(pos), len = u32(j - pos)}
					p.nodes[node_id] = nd
					return true
				}
			}
		}
	}

	// Slow path.
	return read_number_or_date_slow(p, node_id)
}

@(private, cold)
read_number_or_date_slow :: #force_no_inline proc(p: ^Parser, node_id: u32) -> bool {
	pos := p.i
	c := p.s[pos]

	// Check for signed inf / nan (and wrong-case variants).
	if c == '+' || c == '-' {
		if pos + 4 <= p.n && (pos + 4 == p.n || is_value_end(p.s[pos + 4])) {
			rest := p.s[pos + 1 : pos + 4]
			if (rest[0] == 'i' && rest[1] == 'n' && rest[2] == 'f') ||
			   (rest[0] == 'n' && rest[1] == 'a' && rest[2] == 'n') {
				p.i = pos + 4
				p.nodes[node_id].val_pos = u32(pos)
				p.nodes[node_id].kind = .Float
				p.nodes[node_id].text = {off = u32(pos), len = 4}
				return true
			}
			if ascii_eq_ci(rest, "inf") || ascii_eq_ci(rest, "nan") {
				fail(p, .Wrong_Case_Keyword, pos, pos + 4)
				return false
			}
		}
	}

	// Scan token end for diagnostics and classification.
	tok_end := scan_token_end(p.s, pos, p.n)
	tok := p.s[pos:tok_end]

	// Check date / time patterns (unsigned tokens containing '-' or ':').
	if c >= '0' && c <= '9' {
		// Look for '-' (not preceded by e/E) or ':' inside the token.
		has_colon := false
		has_date_dash := false
		for k in 0 ..< len(tok) {
			if tok[k] == ':' {
				has_colon = true
				break
			}
			if tok[k] == '-' && (k == 0 || (tok[k - 1] != 'e' && tok[k - 1] != 'E')) {
				has_date_dash = true
				break
			}
		}
		if has_date_dash {
			return read_date_or_datetime(p, node_id)
		}
		if has_colon {
			return read_local_time(p, node_id)
		}
	}

	// Check prefixed integer: [+-]? 0 [xXoObB] ...
	idx := 0
	signed := false
	if tok[0] == '+' || tok[0] == '-' {
		signed = true
		idx = 1
	}
	if idx == len(tok) {
		fail(p, .Missing_Digits, pos, tok_end)
		return false
	}
	if tok[idx] == '0' && idx + 1 < len(tok) {
		p2 := tok[idx + 1]
		if p2 == 'x' || p2 == 'o' || p2 == 'b' || p2 == 'X' || p2 == 'O' || p2 == 'B' {
			if signed {
				fail(p, .Signed_Prefixed_Integer, pos, tok_end)
				return false
			}
			if p2 == 'X' || p2 == 'O' || p2 == 'B' {
				fail(p, .Uppercase_Prefix, pos, tok_end)
				return false
			}
			return validate_prefixed_int(p, node_id, pos, tok_end, p2)
		}
	}

	// Decimal integer or float.
	if tok[idx] == '.' {
		fail(p, .Missing_Integer_Part, pos, tok_end)
		return false
	}
	if tok[idx] == '_' {
		fail(p, .Misplaced_Underscore, pos, tok_end)
		return false
	}
	if !is_digit(tok[idx]) {
		if signed && (ascii_eq_ci(tok[1:], "inf") || ascii_eq_ci(tok[1:], "nan")) {
			if tok_end < p.n && fail_bad_byte(p, tok_end) {
				return false
			}
			fail(p, .Wrong_Case_Keyword, pos, tok_end)
			return false
		}
		fail(p, .Invalid_Digit, pos, tok_end)
		return false
	}

	// Leading zero check on integer part.
	if tok[idx] == '0' && idx + 1 < len(tok) {
		next_ch := tok[idx + 1]
		if is_digit(next_ch) || next_ch == '_' {
			fail(p, .Leading_Zero, pos, tok_end)
			return false
		}
	}

	// Walk integer digits + underscores.
	prev_us := false
	k := idx
	for k < len(tok) {
		ch := tok[k]
		if is_digit(ch) {
			prev_us = false
			k += 1
		} else if ch == '_' {
			if prev_us {
				fail(p, .Misplaced_Underscore, pos, tok_end)
				return false
			}
			prev_us = true
			k += 1
		} else {
			break
		}
	}
	if prev_us {
		fail(p, .Misplaced_Underscore, pos, tok_end)
		return false
	}

	is_float := false
	// Fraction part.
	if k < len(tok) && tok[k] == '.' {
		is_float = true
		k += 1
		if k >= len(tok) {
			fail(p, .Missing_Fraction, pos, tok_end)
			return false
		}
		if tok[k] == '_' {
			fail(p, .Misplaced_Underscore, pos, tok_end)
			return false
		}
		if !is_digit(tok[k]) {
			fail(p, .Missing_Fraction, pos, tok_end)
			return false
		}
		prev_us = false
		for k < len(tok) {
			ch := tok[k]
			if is_digit(ch) {
				prev_us = false
				k += 1
			} else if ch == '_' {
				if prev_us {
					fail(p, .Misplaced_Underscore, pos, tok_end)
					return false
				}
				prev_us = true
				k += 1
			} else {
				break
			}
		}
		if prev_us {
			fail(p, .Misplaced_Underscore, pos, tok_end)
			return false
		}
	}

	// Exponent part.
	if k < len(tok) && (tok[k] == 'e' || tok[k] == 'E') {
		is_float = true
		k += 1
		if k < len(tok) && (tok[k] == '+' || tok[k] == '-') {
			k += 1
		}
		if k >= len(tok) {
			fail(p, .Missing_Exponent, pos, tok_end)
			return false
		}
		if tok[k] == '_' {
			fail(p, .Misplaced_Underscore, pos, tok_end)
			return false
		}
		if !is_digit(tok[k]) {
			fail(p, .Missing_Exponent, pos, tok_end)
			return false
		}
		prev_us = false
		for k < len(tok) {
			ch := tok[k]
			if is_digit(ch) {
				prev_us = false
				k += 1
			} else if ch == '_' {
				if prev_us {
					fail(p, .Misplaced_Underscore, pos, tok_end)
					return false
				}
				prev_us = true
				k += 1
			} else {
				break
			}
		}
		if prev_us {
			fail(p, .Misplaced_Underscore, pos, tok_end)
			return false
		}
	}

	if k < len(tok) {
		fail(p, .Invalid_Digit, pos, tok_end)
		return false
	}

	// Check trailing non-token characters immediately attached (e.g. 123abc or 123!).
	if tok_end < p.n && !is_value_end(p.s[tok_end]) {
		if fail_bad_byte(p, tok_end) {
			return false
		}
		end := scan_unquoted_end(p.s, tok_end, p.n)
		fail(p, .Invalid_Digit, pos, end)
		return false
	}

	if is_float {
		p.i = tok_end
		nd := Node{val_pos = u32(pos), parent = NIL, kind = .Float}
		nd.text = {off = u32(pos), len = u32(tok_end - pos)}
		p.nodes[node_id] = nd
		return true
	}

	// Decimal integer overflow check.
	if _, ok := parse_int_value(tok); !ok {
		fail(p, .Integer_Overflow, pos, tok_end)
		return false
	}

	p.i = tok_end
	nd := Node{val_pos = u32(pos), parent = NIL, kind = .Integer}
	nd.text = {off = u32(pos), len = u32(tok_end - pos)}
	p.nodes[node_id] = nd
	return true
}

@(private)
validate_prefixed_int :: proc(p: ^Parser, node_id: u32, pos, tok_end: int, prefix: u8) -> bool {
	tok := p.s[pos:tok_end]
	if len(tok) <= 2 {
		fail(p, .Missing_Digits, pos, tok_end)
		return false
	}
	if tok[2] == '_' {
		fail(p, .Misplaced_Underscore, pos, tok_end)
		return false
	}

	base: u64 = 16 if prefix == 'x' else (8 if prefix == 'o' else 2)
	val: u64 = 0
	max_u64: u64 = u64(max(i64))
	prev_us := false
	has_digit := false
	overflow := false

	for k := 2; k < len(tok); k += 1 {
		ch := tok[k]
		if ch == '_' {
			if prev_us {
				fail(p, .Misplaced_Underscore, pos, tok_end)
				return false
			}
			prev_us = true
			continue
		}
		prev_us = false
		d: u64 = 0
		valid := false
		if base == 16 {
			dv, ok := is_hex_digit(ch)
			d, valid = u64(dv), ok
		} else if base == 8 {
			if ch >= '0' && ch <= '7' {
				d = u64(ch - '0')
				valid = true
			}
		} else {
			if ch == '0' || ch == '1' {
				d = u64(ch - '0')
				valid = true
			}
		}
		if !valid {
			fail(p, .Invalid_Digit, pos, tok_end)
			return false
		}
		has_digit = true
		if !overflow {
			if val > (max_u64 - d) / base {
				overflow = true
			} else {
				val = val * base + d
			}
		}
	}
	if prev_us {
		fail(p, .Misplaced_Underscore, pos, tok_end)
		return false
	}
	if !has_digit {
		fail(p, .Missing_Digits, pos, tok_end)
		return false
	}
	if tok_end < p.n && !is_value_end(p.s[tok_end]) {
		if fail_bad_byte(p, tok_end) {
			return false
		}
		end := scan_unquoted_end(p.s, tok_end, p.n)
		fail(p, .Invalid_Digit, pos, end)
		return false
	}
	if overflow {
		fail(p, .Integer_Overflow, pos, tok_end)
		return false
	}

	p.i = tok_end
	nd := Node{val_pos = u32(pos), parent = NIL, kind = .Integer}
	nd.text = {off = u32(pos), len = u32(tok_end - pos)}
	p.nodes[node_id] = nd
	return true
}

@(private)
read_array :: proc(p: ^Parser, node_id: u32, depth: int) -> bool {
	open_pos := p.i
	if depth + 1 > p.opts.max_depth {
		fail(p, .Too_Deep, open_pos, open_pos + 1)
		return false
	}

	p.nodes[node_id].val_pos = u32(open_pos)
	p.nodes[node_id].kind = .Array
	p.nodes[node_id].def = .Static
	p.i = open_pos + 1

	for {
		if !skip_ws_newlines_comments(p, false, false) {
			return false
		}
		if p.i >= p.n {
			fail(p, .Unclosed_Array, p.n, p.n, open_pos)
			return false
		}
		c := p.s[p.i]
		if c == ']' {
			p.i += 1
			return true
		}
		if c == '}' {
			fail(p, .Unclosed_Array, p.i, p.i + 1, open_pos)
			return false
		}
		if c == ',' {
			fail(p, .Extra_Comma, p.i, p.i + 1)
			return false
		}
		elem_id, aok := alloc_node(p)
		if !aok {
			return false
		}
		if !read_value(p, elem_id, depth + 1) {
			return false
		}
		link_child(p, node_id, elem_id)

		if !skip_ws_newlines_comments(p, false, false) {
			return false
		}
		if p.i >= p.n {
			fail(p, .Unclosed_Array, p.n, p.n, open_pos)
			return false
		}
		nc := p.s[p.i]
		if nc == ',' {
			p.i += 1
			continue
		}
		if nc == ']' {
			p.i += 1
			return true
		}
		if nc == '}' {
			fail(p, .Unclosed_Array, p.i, p.i + 1, open_pos)
			return false
		}
		if fail_bad_byte(p, p.i) {
			return false
		}
		fail(p, .Missing_Comma, p.i, p.i, open_pos)
		return false
	}
}

@(private)
skip_inline_space :: proc(p: ^Parser, allow_newlines: bool) -> (saw_newline: bool, nl_pos: int, ok: bool) {
	for p.i < p.n {
		c := p.s[p.i]
		if c == ' ' || c == '\t' {
			p.i += 1
		} else if c == '\n' {
			if !allow_newlines {
				return true, p.i, true
			}
			saw_newline = true
			p.i += 1
		} else if c == '\r' {
			if p.i + 1 < p.n && p.s[p.i + 1] == '\n' {
				if !allow_newlines {
					return true, p.i, true
				}
				saw_newline = true
				p.i += 2
			} else {
				fail(p, .Bare_Carriage_Return, p.i, p.i + 1)
				return false, 0, false
			}
		} else if c == '#' {
			if !allow_newlines {
				return true, p.i, true
			}
			if !skip_comment(p, false, false) {
				return false, 0, false
			}
		} else {
			break
		}
	}
	return saw_newline, 0, true
}

@(private)
read_inline_table :: proc(p: ^Parser, node_id: u32, depth: int) -> bool {
	open_pos := p.i
	if depth + 1 > p.opts.max_depth {
		fail(p, .Too_Deep, open_pos, open_pos + 1)
		return false
	}

	p.nodes[node_id].val_pos = u32(open_pos)
	p.nodes[node_id].kind = .Table
	p.nodes[node_id].def = .Inline
	p.i = open_pos + 1

	allow_nl := p.opts.version == .V1_1
	first := true
	last_comma_pos := -1

	for {
		saw_nl, nl_pos, sok := skip_inline_space(p, allow_nl)
		if !sok {
			return false
		}
		if !allow_nl && saw_nl {
			fail(p, .Newline_Needs_TOML_1_1, nl_pos, nl_pos + 1, open_pos)
			return false
		}
		if p.i >= p.n {
			fail(p, .Unclosed_Inline_Table, p.n, p.n, open_pos)
			return false
		}
		c := p.s[p.i]
		if c == '}' {
			if !first && last_comma_pos >= 0 && p.opts.version == .V1_0 {
				fail(p, .Trailing_Comma_Needs_TOML_1_1, last_comma_pos, last_comma_pos + 1)
				return false
			}
			p.i += 1
			return true
		}
		if c == ']' {
			fail(p, .Unclosed_Inline_Table, p.i, p.i + 1, open_pos)
			return false
		}
		if c == ',' {
			fail(p, .Extra_Comma, p.i, p.i + 1)
			return false
		}

		first = false
		last_comma_pos = -1

		// Read dotted key = value inside inline table.
		if !read_key_value_into(p, node_id, depth + 1, true) {
			return false
		}

		saw_nl2, nl_pos2, sok2 := skip_inline_space(p, allow_nl)
		if !sok2 {
			return false
		}
		if !allow_nl && saw_nl2 {
			fail(p, .Newline_Needs_TOML_1_1, nl_pos2, nl_pos2 + 1, open_pos)
			return false
		}
		if p.i >= p.n {
			fail(p, .Unclosed_Inline_Table, p.n, p.n, open_pos)
			return false
		}
		nc := p.s[p.i]
		if nc == ',' {
			last_comma_pos = p.i
			p.i += 1
			continue
		}
		if nc == '}' {
			p.i += 1
			return true
		}
		if nc == ']' {
			fail(p, .Unclosed_Inline_Table, p.i, p.i + 1, open_pos)
			return false
		}
		if fail_bad_byte(p, p.i) {
			return false
		}
		fail(p, .Missing_Comma, p.i, p.i, open_pos)
		return false
	}
}

// --- Late value conversions (shared by parser validation and accessors) ---

@(private)
parse_int_value :: proc "contextless" (raw: []u8) -> (i64, bool) {
	if len(raw) == 0 {
		return 0, false
	}
	neg := false
	i := 0
	if raw[0] == '-' {
		neg = true
		i = 1
	} else if raw[0] == '+' {
		i = 1
	}
	base: u64 = 10
	if !neg && i == 0 && len(raw) > 2 && raw[0] == '0' {
		switch raw[1] {
		case 'x':
			base = 16
			i = 2
		case 'o':
			base = 8
			i = 2
		case 'b':
			base = 2
			i = 2
		}
	}
	limit: u64 = (u64(1) << 63) if neg else u64(max(i64))
	val: u64 = 0
	for ; i < len(raw); i += 1 {
		ch := raw[i]
		if ch == '_' {
			continue
		}
		d: u64
		if ch >= '0' && ch <= '9' {
			d = u64(ch - '0')
		} else if ch >= 'a' && ch <= 'f' {
			d = u64(ch - 'a' + 10)
		} else if ch >= 'A' && ch <= 'F' {
			d = u64(ch - 'A' + 10)
		} else {
			return 0, false
		}
		if val > (limit - d) / base {
			return 0, false
		}
		val = val * base + d
	}
	if neg {
		if val == (u64(1) << 63) {
			return min(i64), true
		}
		return -i64(val), true
	}
	return i64(val), true
}

@(private)
parse_float_value :: proc(raw: []u8) -> (f64, bool) {
	if len(raw) == 0 {
		return 0, false
	}
	s := string(raw)
	switch s {
	case "inf", "+inf":
		return math.inf_f64(1), true
	case "-inf":
		return math.inf_f64(-1), true
	case "nan", "+nan":
		return math.nan_f64(), true
	case "-nan":
		return -math.nan_f64(), true
	}
	v, _, _ := strconv.parse_f64_prefix(s)
	return v, true
}
