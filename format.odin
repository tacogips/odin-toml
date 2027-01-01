package toml

// Formatted error rendering and hints. Zero heap allocations.

import "core:unicode/utf8"

@(private)
starts_with_fullwidth_quote :: proc "contextless" (s: string) -> bool {
	if len(s) < 3 {
		return false
	}
	b0, b1, b2 := s[0], s[1], s[2]
	if b0 == 0xE2 && b1 == 0x80 && (b2 == 0x9C || b2 == 0x9D || b2 == 0x98 || b2 == 0x99) {
		return true
	}
	if b0 == 0xEF && b1 == 0xBC && (b2 == 0x82 || b2 == 0x87) {
		return true
	}
	if b0 == 0xE3 && b1 == 0x80 && (b2 == 0x8C || b2 == 0x8D) {
		return true
	}
	return false
}

@(private)
starts_with_fullwidth_comma :: proc "contextless" (s: string) -> bool {
	if len(s) < 3 {
		return false
	}
	return (s[0] == 0xEF && s[1] == 0xBC && s[2] == 0x8C) ||
		(s[0] == 0xE3 && s[1] == 0x80 && s[2] == 0x81)
}

@(private)
starts_with_fullwidth_eq :: proc "contextless" (s: string) -> bool {
	return len(s) >= 3 && s[0] == 0xEF && s[1] == 0xBC && s[2] == 0x9D
}

@(private)
starts_with_fullwidth_colon :: proc "contextless" (s: string) -> bool {
	return len(s) >= 3 && s[0] == 0xEF && s[1] == 0xBC && s[2] == 0x9A
}

@(private)
starts_with_fullwidth_space :: proc "contextless" (s: string) -> bool {
	return len(s) >= 3 && s[0] == 0xE3 && s[1] == 0x80 && s[2] == 0x80
}

@(private)
is_clean_hint_utf8 :: proc "contextless" (s: []u8) -> bool {
	p := raw_data(s)
	n := len(s)
	i := 0
	for i < n {
		c := p[i]
		if c < 0x20 || c == 0x7F {
			return false
		}
		if c >= 0x80 {
			if is_utf8_at(p, i, n, 0xEF, 0xBB, 0xBF) {
				return false
			}
			seq := utf8_seq_len(p, i, n)
			if seq == 0 {
				return false
			}
			i += seq
		} else {
			i += 1
		}
	}
	return true
}

@(private)
contains_fullwidth_comma :: proc "contextless" (s: string) -> bool {
	for i := 0; i + 2 < len(s); i += 1 {
		if starts_with_fullwidth_comma(s[i:]) {
			return true
		}
	}
	return false
}

@(private)
write_hint :: proc(w: ^Buf_Writer, doc: ^Document, e: Error, found: string, line_start, line_end: int) {
	has_hint := false
	prefix :: proc "contextless" (w: ^Buf_Writer, has: ^bool) {
		if !has^ {
			bw_write_string(w, " help: ")
			has^ = true
		}
	}

	#partial switch e.kind {
	case .Invalid_Bare_Key_Character:
		if starts_with_fullwidth_quote(found) {
			prefix(w, &has_hint)
			bw_write_string(w, "use straight quotes \"...\" or '...'")
			return
		}
		if starts_with_fullwidth_space(found) {
			prefix(w, &has_hint)
			bw_write_string(w, "replace full-width space with a regular space")
			return
		}
		if starts_with_fullwidth_colon(found) {
			prefix(w, &has_hint)
			bw_write_string(w, "use ASCII \"=\" instead of full-width \"：\"")
			return
		}
		if len(found) > 0 && found[0] == '{' {
			prefix(w, &has_hint)
			bw_write_string(w, "TOML documents do not start with \"{\"; write key = value pairs directly")
			return
		}
		if len(found) > 0 && found[0] == '}' {
			prefix(w, &has_hint)
			bw_write_string(w, "unexpected \"}\" outside an inline table")
			return
		}
		if len(found) > 0 && len(found) <= 32 && is_clean_hint_utf8(transmute([]u8)found) {
			has_dq := false
			has_sq := false
			has_word := false
			for i in 0 ..< len(found) {
				b := found[i]
				if b == '"' || b == '\\' {
					has_dq = true
				} else if b == '\'' {
					has_sq = true
				}
				if b >= 0x80 || BARE_KEY[b] {
					has_word = true
				}
			}
			rest := doc.source[e.end:line_end]
			r0 := 0
			for r0 < len(rest) && (rest[r0] == ' ' || rest[r0] == '\t') {
				r0 += 1
			}
			looks_like_key := has_word || (r0 < len(rest) && (rest[r0] == '=' || rest[r0] == '.' || rest[r0] == ']'))
			if looks_like_key && !has_dq {
				prefix(w, &has_hint)
				bw_write_string(w, "write \"")
				bw_write_string(w, found)
				bw_write_byte(w, '"')
				if len(rest) > 0 && len(rest) <= 40 && is_clean_hint_utf8(rest) {
					bw_write_string(w, string(rest))
				}
				return
			}
			if looks_like_key && !has_sq {
				prefix(w, &has_hint)
				bw_write_string(w, "write '")
				bw_write_string(w, found)
				bw_write_byte(w, '\'')
				if len(rest) > 0 && len(rest) <= 40 && is_clean_hint_utf8(rest) {
					bw_write_string(w, string(rest))
				}
				return
			}
		}
		prefix(w, &has_hint)
		bw_write_string(w, "wrap the key in quotes \"...\"")

	case .Missing_Equals:
		if len(found) > 0 && found[0] == ':' {
			prefix(w, &has_hint)
			bw_write_string(w, "use \"=\" instead of \":\"")
		} else if starts_with_fullwidth_eq(found) {
			prefix(w, &has_hint)
			bw_write_string(w, "use ASCII \"=\" instead of full-width \"＝\"")
		} else if starts_with_fullwidth_colon(found) {
			prefix(w, &has_hint)
			bw_write_string(w, "use ASCII \"=\" instead of full-width \"：\"")
		} else if starts_with_fullwidth_space(found) {
			prefix(w, &has_hint)
			bw_write_string(w, "replace full-width space with a regular space")
		} else {
			// Check for an unquoted key containing spaces before '=' on the same line (e.g. `my key = 1`).
			eq_pos := -1
			for j := e.start; j < line_end; j += 1 {
				c := doc.source[j]
				if c == '#' || c == '"' || c == '\'' {
					break
				}
				if c == '=' {
					eq_pos = j
					break
				}
			}
			if eq_pos > e.start {
				ks := line_start
				for j := e.start - 1; j >= line_start; j -= 1 {
					c := doc.source[j]
					if c == '{' || c == ',' {
						ks = j + 1
						break
					}
				}
				for ks < eq_pos && (doc.source[ks] == ' ' || doc.source[ks] == '\t') {
					ks += 1
				}
				ke := eq_pos
				for ke > ks && (doc.source[ke - 1] == ' ' || doc.source[ke - 1] == '\t') {
					ke -= 1
				}
				key_bytes := doc.source[ks:ke]
				if len(key_bytes) > 0 && key_bytes[0] != '"' && key_bytes[0] != '\'' {
					has_dq := false
					for b in key_bytes {
						if b == '"' || b == '\\' {
							has_dq = true
							break
						}
					}
					prefix(w, &has_hint)
					if !has_dq && len(key_bytes) <= 32 && is_clean_hint_utf8(key_bytes) {
						bw_write_string(w, "write \"")
						bw_write_string(w, string(key_bytes))
						bw_write_byte(w, '"')
						rest := doc.source[ke:line_end]
						if len(rest) > 0 && len(rest) <= 40 && is_clean_hint_utf8(rest) {
							bw_write_string(w, string(rest))
						}
					} else {
						bw_write_string(w, "quote keys that contain spaces")
					}
				}
			}
		}

	case .Unquoted_Value:
		if starts_with_fullwidth_quote(found) {
			prefix(w, &has_hint)
			bw_write_string(w, "use straight quotes \"...\" or '...'")
		} else if starts_with_fullwidth_space(found) {
			prefix(w, &has_hint)
			bw_write_string(w, "replace full-width space with a regular space")
		} else if starts_with_fullwidth_comma(found) {
			prefix(w, &has_hint)
			bw_write_string(w, "use ASCII \",\" instead of full-width comma")
		} else if len(found) > 0 && len(found) <= 32 && is_clean_hint_utf8(transmute([]u8)found) {
			has_dq := false
			has_sq := false
			for i in 0 ..< len(found) {
				if found[i] == '"' || found[i] == '\\' {
					has_dq = true
				} else if found[i] == '\'' {
					has_sq = true
				}
			}
			prefix(w, &has_hint)
			if !has_dq {
				bw_write_string(w, "write \"")
				bw_write_string(w, found)
				bw_write_byte(w, '"')
			} else if !has_sq {
				bw_write_string(w, "write '")
				bw_write_string(w, found)
				bw_write_byte(w, '\'')
			} else {
				bw_write_string(w, "wrap string values in quotes")
			}
		} else {
			prefix(w, &has_hint)
			bw_write_string(w, "wrap string values in quotes")
		}

	case .Wrong_Case_Keyword:
		prefix(w, &has_hint)
		if ascii_eq_ci(transmute([]u8)found, "true") {
			bw_write_string(w, "write true")
		} else if ascii_eq_ci(transmute([]u8)found, "false") {
			bw_write_string(w, "write false")
		} else if ascii_eq_ci(transmute([]u8)found, "inf") || ascii_eq_ci(transmute([]u8)found, "+inf") {
			bw_write_string(w, "write inf")
		} else if ascii_eq_ci(transmute([]u8)found, "-inf") {
			bw_write_string(w, "write -inf")
		} else if ascii_eq_ci(transmute([]u8)found, "nan") || ascii_eq_ci(transmute([]u8)found, "+nan") {
			bw_write_string(w, "write nan")
		} else if ascii_eq_ci(transmute([]u8)found, "-nan") {
			bw_write_string(w, "write -nan")
		} else {
			bw_write_string(w, "use lower-case true, false, inf or nan")
		}

	case .Missing_Comma:
		prefix(w, &has_hint)
		if starts_with_fullwidth_comma(found) {
			bw_write_string(w, "use ASCII \",\" instead of full-width comma")
		} else {
			bw_write_string(w, "put \",\" between elements")
		}

	case .Invalid_Digit:
		if contains_fullwidth_comma(found) {
			prefix(w, &has_hint)
			bw_write_string(w, "use ASCII \",\" instead of full-width comma")
		}

	case .Text_After_Value:
		if starts_with_fullwidth_comma(found) {
			prefix(w, &has_hint)
			bw_write_string(w, "use ASCII \",\" instead of full-width comma")
		} else if starts_with_fullwidth_space(found) {
			prefix(w, &has_hint)
			bw_write_string(w, "replace full-width space with a regular space")
		}

	case .Unknown_Escape:
		prefix(w, &has_hint)
		bw_write_string(w, "use a literal string '...' or write \"\\\\\" for a backslash")

	case .Escape_Needs_TOML_1_1, .Seconds_Need_TOML_1_1, .Trailing_Comma_Needs_TOML_1_1, .Newline_Needs_TOML_1_1:
		prefix(w, &has_hint)
		bw_write_string(w, "enable TOML 1.1 with Options{version = .V1_1}")
	}
}

@(private)
is_definition_error :: proc "contextless" (kind: Error_Kind) -> bool {
	#partial switch kind {
	case .Duplicate_Key, .Duplicate_Table, .Table_Defined_By_Dotted_Key,
	     .Dotted_Key_Into_Defined_Table, .Inline_Table_Extended, .Static_Array_Extended,
	     .Key_Is_Array_Of_Tables, .Key_Is_Table, .Key_Is_Not_Table:
		return true
	}
	return false
}

@(private)
Display_Unit_Kind :: enum u8 {
	Text,
	Tab,
	Bad,
}

@(private)
Line_Iter :: struct {
	src:    []u8,
	le:     int,
	pos:    int,
	run_st: int,
	run_en: int,
	git:    utf8.Grapheme_Iterator,
	in_run: bool,
}

@(private)
line_iter_next :: proc(it: ^Line_Iter) -> (start, end, width: int, kind: Display_Unit_Kind, ok: bool) {
	if it.in_run {
		if _, g, gok := utf8.decode_grapheme_iterate(&it.git); gok {
			gs := it.run_st + g.byte_index
			return gs, gs + len(g.text), g.width, .Text, true
		}
		it.in_run = false
		it.pos = it.run_en
	}
	if it.pos >= it.le {
		return 0, 0, 0, .Text, false
	}
	raw := raw_data(it.src)
	c := raw[it.pos]
	if c == '\t' {
		p := it.pos
		it.pos += 1
		return p, p + 1, 1, .Tab, true
	}
	if c < 0x20 || c == 0x7F {
		p := it.pos
		it.pos += 1
		return p, p + 1, 1, .Bad, true
	}
	if c >= 0x80 {
		if is_utf8_at(raw, it.pos, it.le, 0xEF, 0xBB, 0xBF) {
			p := it.pos
			it.pos += 3
			return p, p + 3, 1, .Bad, true
		}
		if utf8_seq_len(raw, it.pos, it.le) == 0 {
			p := it.pos
			it.pos += 1
			return p, p + 1, 1, .Bad, true
		}
	}
	run_st := it.pos
	j := run_st
	for j < it.le {
		ch := raw[j]
		if ch < 0x20 || ch == 0x7F {
			break
		}
		if ch >= 0x80 {
			if is_utf8_at(raw, j, it.le, 0xEF, 0xBB, 0xBF) {
				break
			}
			seq := utf8_seq_len(raw, j, it.le)
			if seq == 0 {
				break
			}
			j += seq
		} else {
			j += 1
		}
	}
	it.run_st = run_st
	it.run_en = j
	it.git = utf8.decode_grapheme_iterator_make(string(it.src[run_st:j]))
	it.in_run = true
	if _, g, gok := utf8.decode_grapheme_iterate(&it.git); gok {
		gs := run_st + g.byte_index
		return gs, gs + len(g.text), g.width, .Text, true
	}
	it.in_run = false
	it.pos = j
	return 0, 0, 0, .Text, false
}

@(private)
int_digits :: proc "contextless" (v: int) -> int {
	if v < 10 {
		return 1
	}
	d := 0
	x := v
	for x > 0 {
		d += 1
		x /= 10
	}
	return d
}

format_error :: proc(buf: []u8, doc: ^Document, e: Error, file_name := "") -> string {
	if len(buf) == 0 {
		return ""
	}
	w := Buf_Writer{buf = buf}

	// Zero document or static errors: single line without position, source, or mark.
	if !doc_has_valid_error(doc, e) {
		if file_name != "" {
			bw_write_string(&w, file_name)
			bw_write_string(&w, ": ")
		}
		bw_write_string(&w, "error: ")
		bw_write_string(&w, error_message(e.kind))
		return bw_string(&w)
	}

	line := e.line
	col := e.column
	if line <= 0 || col <= 0 {
		l: Locator
		loc := locate_offset(&l, doc.source, e.start)
		line = loc.line
		col = loc.column
	}

	// 1. Header line: [file:]line:col: error: message
	if file_name != "" {
		bw_write_string(&w, file_name)
		bw_write_byte(&w, ':')
	}
	bw_write_int(&w, line)
	bw_write_byte(&w, ':')
	bw_write_int(&w, col)
	bw_write_string(&w, ": error: ")
	bw_write_string(&w, error_message(e.kind))

	// 2. Locate source line boundaries.
	src := doc.source
	n := len(src)
	bom_skip := 3 if (n >= 3 && src[0] == 0xEF && src[1] == 0xBB && src[2] == 0xBF) else 0
	ls := e.start
	for ls > bom_skip && src[ls - 1] != '\n' {
		ls -= 1
	}
	if line == 1 && ls < bom_skip {
		ls = bom_skip
	}
	le := e.start
	for le < n && src[le] != '\n' {
		le += 1
	}
	if le > ls && src[le - 1] == '\r' {
		le -= 1
	}

	mark_end := min(e.end, le)
	if mark_end < e.start {
		mark_end = e.start
	}

	total_cells := 0
	mark_start_cell := 0
	mark_end_cell := 0
	it1 := Line_Iter{src = src, le = le, pos = ls}
	for {
		u_start, u_end, cw, _, ok := line_iter_next(&it1)
		if !ok {
			break
		}
		if u_start == e.start {
			mark_start_cell = total_cells
		}
		if u_start == mark_end {
			mark_end_cell = total_cells
		}
		if u_start < e.start && u_end > e.start {
			mark_start_cell = total_cells
		}
		if u_start < mark_end && u_end > mark_end {
			mark_end_cell = total_cells + cw
		}
		total_cells += cw
	}
	if e.start >= le {
		mark_start_cell = total_cells
	}
	if mark_end >= le {
		mark_end_cell = total_cells
	}
	mark_cells := mark_end_cell - mark_start_cell
	if mark_cells < 1 {
		mark_cells = 1
	}

	// Determine visible cell window (max 100 cells, trimmed with "..." when longer).
	MAX_CELLS :: 100
	win_start_cell := 0
	win_end_cell := total_cells
	left_cut := false
	right_cut := false
	if total_cells > MAX_CELLS {
		left_room := MAX_CELLS / 2
		win_start_cell = mark_start_cell - left_room
		if win_start_cell < 0 {
			win_start_cell = 0
		}
		win_end_cell = win_start_cell + MAX_CELLS
		if win_end_cell > total_cells {
			win_end_cell = total_cells
			win_start_cell = max(0, win_end_cell - MAX_CELLS)
		}
		if win_start_cell > 0 {
			left_cut = true
			win_start_cell += 3
		}
		if win_end_cell < total_cells {
			right_cut = true
			win_end_cell -= 3
		}
	}

	// 3. Source snippet line: `  <line> | <rendered>`
	num_w := max(int_digits(line), 1)
	bw_write_string(&w, "\n  ")
	bw_write_int(&w, line)
	bw_write_string(&w, " | ")
	if left_cut {
		bw_write_string(&w, "...")
	}

	cur_cell := 0
	rendered_mark_start := 0
	rendered_mark_cells := 0
	if left_cut {
		rendered_mark_start += 3
	}
	it2 := Line_Iter{src = src, le = le, pos = ls}
	for {
		u_start, u_end, cw, ukind, ok := line_iter_next(&it2)
		if !ok {
			break
		}
		if cur_cell >= win_start_cell && cur_cell + cw <= win_end_cell {
			switch ukind {
			case .Tab:
				bw_write_byte(&w, ' ')
			case .Bad:
				bw_write_string(&w, "\xef\xbf\xbd")
			case .Text:
				bw_write_string(&w, string(src[u_start:u_end]))
			}
			if cur_cell < mark_start_cell {
				rendered_mark_start += cw
			} else if cur_cell < mark_start_cell + mark_cells {
				rendered_mark_cells += cw
			}
		}
		cur_cell += cw
	}
	if right_cut {
		bw_write_string(&w, "...")
	}
	if rendered_mark_cells < 1 {
		rendered_mark_cells = 1
	}

	// 4. Mark + optional hint line: `  <spaces> | <spaces><^^^> help: ...`
	bw_write_string(&w, "\n  ")
	bw_write_repeat(&w, ' ', num_w)
	bw_write_string(&w, " | ")
	bw_write_repeat(&w, ' ', rendered_mark_start)
	bw_write_repeat(&w, '^', rendered_mark_cells)

	details := error_details(doc, e)
	write_hint(&w, doc, e, details.found, ls, le)

	// 5. Optional note line for related location.
	if details.has_related {
		bw_write_string(&w, "\n  note: ")
		if is_definition_error(e.kind) {
			bw_write_string(&w, "first defined at ")
		} else {
			bw_write_string(&w, "opened at ")
		}
		bw_write_int(&w, details.related.line)
		bw_write_byte(&w, ':')
		bw_write_int(&w, details.related.column)
	}

	return bw_string(&w)
}
