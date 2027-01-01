package toml

// Locations, error messages, details, and error path extraction.
// All public procedures here perform zero heap allocations and never mutate doc.

@(private)
locate_offset :: proc "contextless" (l: ^Locator, source: []u8, offset: int) -> Location {
	off := offset
	if off < 0 {
		off = 0
	}
	if off > len(source) {
		off = len(source)
	}
	has_bom := len(source) >= 3 && source[0] == 0xEF && source[1] == 0xBB && source[2] == 0xBF
	bom_skip := 3 if has_bom else 0

	if off < bom_skip {
		l.offset = bom_skip
		l.line = 1
		l.line_start = bom_skip
		l.column = 1
		return Location{line = 1, column = 1, offset = off}
	}

	if l.line == 0 || off < l.offset {
		l.offset = bom_skip
		l.line = 1
		l.line_start = bom_skip
		l.column = 1
	}

	if off > l.offset {
		cnt, last_nl := count_newlines(raw_data(source), l.offset, off)
		if cnt > 0 {
			l.line += cnt
			l.line_start = last_nl + 1
			l.offset = last_nl + 1
			l.column = 1
		}
		s := raw_data(source)
		n := len(source)
		i := l.offset
		col := l.column
		for i < off {
			if s[i] < 0x80 {
				col += 1
				i += 1
			} else {
				seq := utf8_seq_len(s, i, n)
				if seq > 0 {
					if i + seq <= off {
						col += 1
						i += seq
					} else {
						// off lies inside a multi-byte UTF-8 sequence: keep Locator at the
						// character start so a later call at i + seq counts it as one character.
						l.offset = i
						l.column = col
						return Location{
							line   = l.line,
							column = col + (off - i),
							offset = off,
						}
					}
				} else {
					col += 1
					i += 1
				}
			}
		}
		l.offset = i
		l.column = col
	}

	return Location{
		line   = l.line,
		column = l.column,
		offset = off,
	}
}

@(private)
compute_error_locations :: proc "contextless" (doc: ^Document, errs: []Error) {
	l: Locator
	for &e in errs {
		loc := locate_offset(&l, doc.source, e.start)
		e.line = loc.line
		e.column = loc.column
	}
}

@(private)
is_static_error_kind :: #force_inline proc "contextless" (kind: Error_Kind) -> bool {
	return kind == .Out_Of_Memory || kind == .File_Unreadable || kind == .Too_Large
}

@(private)
doc_has_valid_error :: #force_inline proc "contextless" (doc: ^Document, e: Error) -> bool {
	if doc == nil || doc.node_count == 0 || len(doc.nodes) == 0 || is_static_error_kind(e.kind) {
		return false
	}
	if e.start < 0 || e.start > len(doc.source) || e.end < e.start || e.end > len(doc.source) {
		return false
	}
	return true
}

error_message :: proc(kind: Error_Kind) -> string {
	switch kind {
	// General
	case .Out_Of_Memory:                    return "out of memory"
	case .File_Unreadable:                  return "file cannot be read"
	case .Too_Large:                        return "input exceeds maximum size"
	case .Too_Deep:                         return "nesting exceeds maximum depth"

	// Characters
	case .Invalid_UTF8:                     return "invalid UTF-8 byte sequence"
	case .Misplaced_BOM:                    return "byte order mark is only allowed at the start of the input"
	case .Bare_Carriage_Return:             return "bare carriage return must be followed by a line feed"
	case .Control_Character:                return "unexpected control character"
	case .Control_Character_In_Comment:     return "control character is not allowed in a comment"
	case .Control_Character_In_String:      return "control character is not allowed in a string"

	// Keys
	case .Missing_Key:                      return "missing key"
	case .Empty_Key_Part:                   return "empty key part"
	case .Invalid_Bare_Key_Character:       return "invalid character in bare key; quote keys that are not ASCII letters, digits, \"-\" or \"_\""
	case .Multiline_String_As_Key:          return "multi-line strings cannot be used as keys"
	case .Unclosed_Quoted_Key:              return "unclosed quoted key"
	case .Missing_Equals:                   return "expected \"=\" after key"

	// Headers
	case .Empty_Header:                     return "empty table header"
	case .Unclosed_Header:                  return "unclosed table header"
	case .Split_Header_Brackets:            return "table header brackets cannot have spaces between them"
	case .Text_After_Header:                return "unexpected text after table header"

	// Statements
	case .Missing_Value:                    return "missing value after \"=\""
	case .Text_After_Value:                 return "unexpected text after value"
	case .Unquoted_Value:                   return "unquoted value; strings must be quoted"
	case .Wrong_Case_Keyword:               return "keyword must be lower-case"

	// Strings
	case .Unclosed_Basic_String:            return "unclosed basic string"
	case .Unclosed_Literal_String:          return "unclosed literal string"
	case .Unclosed_Multiline_Basic_String:  return "unclosed multi-line basic string"
	case .Unclosed_Multiline_Literal_String:return "unclosed multi-line literal string"
	case .Too_Many_Quotes:                  return "too many consecutive quotes in multi-line string"
	case .Unknown_Escape:                   return "unknown escape sequence"
	case .Short_Hex_Escape:                 return "incomplete hexadecimal escape sequence"
	case .Invalid_Code_Point:               return "escape sequence is not a valid Unicode scalar value"
	case .Escape_Needs_TOML_1_1:            return "escape sequence requires TOML 1.1"
	case .Text_After_Line_Ending_Backslash: return "only whitespace and a newline may follow a line-ending backslash"

	// Numbers
	case .Missing_Digits:                   return "missing digits in number"
	case .Leading_Zero:                     return "leading zeros are not allowed in decimal numbers"
	case .Misplaced_Underscore:             return "underscore must be surrounded by digits"
	case .Invalid_Digit:                    return "invalid digit in number"
	case .Uppercase_Prefix:                 return "integer base prefix must be lower-case"
	case .Signed_Prefixed_Integer:          return "hexadecimal, octal and binary integers cannot have a sign"
	case .Integer_Overflow:                 return "integer does not fit in a signed 64-bit integer"
	case .Missing_Integer_Part:             return "float must have digits before the decimal point"
	case .Missing_Fraction:                 return "float must have digits after the decimal point"
	case .Missing_Exponent:                 return "float exponent must have at least one digit"

	// Dates
	case .Invalid_Date_Format:              return "invalid date format"
	case .Invalid_Time_Format:              return "invalid time format"
	case .Invalid_Offset_Format:            return "invalid timezone offset format"
	case .Month_Out_Of_Range:               return "month must be between 01 and 12"
	case .Day_Out_Of_Range:                 return "day is out of range for the given month and year"
	case .Hour_Out_Of_Range:                return "hour must be between 00 and 23"
	case .Minute_Out_Of_Range:              return "minute must be between 00 and 59"
	case .Second_Out_Of_Range:              return "second must be between 00 and 60"
	case .Offset_Out_Of_Range:              return "timezone offset is out of range"
	case .Seconds_Need_TOML_1_1:            return "omitting seconds in a time requires TOML 1.1"

	// Arrays and inline tables
	case .Unclosed_Array:                   return "unclosed array"
	case .Unclosed_Inline_Table:            return "unclosed inline table"
	case .Missing_Comma:                    return "missing comma between elements"
	case .Extra_Comma:                      return "unexpected comma"
	case .Trailing_Comma_Needs_TOML_1_1:    return "trailing comma in inline table requires TOML 1.1"
	case .Newline_Needs_TOML_1_1:           return "newlines and comments in inline tables require TOML 1.1"

	// Definitions
	case .Duplicate_Key:                    return "duplicate key"
	case .Duplicate_Table:                  return "duplicate table"
	case .Table_Defined_By_Dotted_Key:      return "table was already defined by a dotted key"
	case .Dotted_Key_Into_Defined_Table:    return "dotted key cannot extend a table defined by a header"
	case .Inline_Table_Extended:            return "inline table cannot be extended"
	case .Static_Array_Extended:            return "static array cannot be extended as an array of tables"
	case .Key_Is_Array_Of_Tables:           return "key is already an array of tables"
	case .Key_Is_Table:                     return "key is already a table"
	case .Key_Is_Not_Table:                 return "key is not a table"
	}
	return "parse error"
}

@(private)
expected_text :: proc "contextless" (kind: Error_Kind) -> string {
	switch kind {
	case .Out_Of_Memory, .File_Unreadable, .Too_Large:
		return ""
	case .Too_Deep:                         return "shallower nesting"
	case .Invalid_UTF8:                     return "valid UTF-8"
	case .Misplaced_BOM:                    return "key, table header or comment"
	case .Bare_Carriage_Return:             return "line feed after carriage return"
	case .Control_Character:                return "printable character or whitespace"
	case .Control_Character_In_Comment:     return "printable character or tab"
	case .Control_Character_In_String:      return "printable character, tab or escape sequence"
	case .Missing_Key:                      return "key"
	case .Empty_Key_Part:                   return "key part after \".\""
	case .Invalid_Bare_Key_Character:       return "bare key character or quoted key"
	case .Multiline_String_As_Key:          return "bare or single-line quoted key"
	case .Unclosed_Quoted_Key:              return "closing quote"
	case .Missing_Equals:                   return "\"=\""
	case .Empty_Header:                     return "table key"
	case .Unclosed_Header:                  return "\"]\""
	case .Split_Header_Brackets:            return "adjacent brackets"
	case .Text_After_Header:                return "end of line or comment"
	case .Missing_Value:                    return "value"
	case .Text_After_Value:                 return "end of line or comment"
	case .Unquoted_Value:                   return "quoted string, number, boolean, date, array or table"
	case .Wrong_Case_Keyword:               return "\"true\", \"false\", \"inf\" or \"nan\""
	case .Unclosed_Basic_String:            return "\"\\\"\""
	case .Unclosed_Literal_String:          return "\"'\""
	case .Unclosed_Multiline_Basic_String:  return "\"\\\"\\\"\\\"\""
	case .Unclosed_Multiline_Literal_String:return "\"'''\""
	case .Too_Many_Quotes:                  return "at most five closing quotes"
	case .Unknown_Escape:                   return "valid escape sequence"
	case .Short_Hex_Escape:                 return "hexadecimal digits"
	case .Invalid_Code_Point:               return "Unicode scalar value"
	case .Escape_Needs_TOML_1_1:            return "TOML 1.0 escape sequence"
	case .Text_After_Line_Ending_Backslash: return "whitespace and newline"
	case .Missing_Digits:                   return "digits"
	case .Leading_Zero:                     return "number without leading zero"
	case .Misplaced_Underscore:             return "digit around \"_\""
	case .Invalid_Digit:                    return "valid digit"
	case .Uppercase_Prefix:                 return "\"0x\", \"0o\" or \"0b\""
	case .Signed_Prefixed_Integer:          return "unsigned prefixed integer"
	case .Integer_Overflow:                 return "64-bit signed integer"
	case .Missing_Integer_Part:             return "digits before \".\""
	case .Missing_Fraction:                 return "digits after \".\""
	case .Missing_Exponent:                 return "digits after exponent"
	case .Invalid_Date_Format:              return "YYYY-MM-DD"
	case .Invalid_Time_Format:              return "HH:MM:SS"
	case .Invalid_Offset_Format:            return "\"Z\" or ±HH:MM"
	case .Month_Out_Of_Range:               return "01..12"
	case .Day_Out_Of_Range:                 return "valid day of month"
	case .Hour_Out_Of_Range:                return "00..23"
	case .Minute_Out_Of_Range:              return "00..59"
	case .Second_Out_Of_Range:              return "00..60"
	case .Offset_Out_Of_Range:              return "±00:00..±23:59"
	case .Seconds_Need_TOML_1_1:            return "\":SS\""
	case .Unclosed_Array:                   return "\",\" or \"]\""
	case .Unclosed_Inline_Table:            return "\",\" or \"}\""
	case .Missing_Comma:                    return "\",\""
	case .Extra_Comma:                      return "value or closing bracket"
	case .Trailing_Comma_Needs_TOML_1_1:    return "\"}\""
	case .Newline_Needs_TOML_1_1:           return "entry or \"}\" on same line"
	case .Duplicate_Key:                    return "unique key"
	case .Duplicate_Table:                  return "new table header"
	case .Table_Defined_By_Dotted_Key:      return "new table header"
	case .Dotted_Key_Into_Defined_Table:    return "new key or implicit table"
	case .Inline_Table_Extended:            return "non-inline table"
	case .Static_Array_Extended:            return "array of tables"
	case .Key_Is_Array_Of_Tables:           return "table"
	case .Key_Is_Table:                     return "array of tables"
	case .Key_Is_Not_Table:                 return "table"
	}
	return ""
}

@(private)
found_slice :: proc "contextless" (source: []u8, start, end: int) -> string {
	n := len(source)
	if start < end {
		return string(source[start:end])
	}
	if start >= n {
		return "end of file"
	}
	c := source[start]
	if c == '\n' || (c == '\r' && start + 1 < n && source[start + 1] == '\n') {
		return "end of line"
	}
	s := raw_data(source)
	j := start
	for j < n {
		ch := s[j]
		if ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r' ||
		   ch == ',' || ch == '=' || ch == ']' || ch == '}' || ch == '#' {
			break
		}
		if ch >= 0x80 {
			seq := utf8_seq_len(s, j, n)
			if seq > 0 {
				j += seq
			} else {
				if j == start {
					j += 1
				}
				break
			}
		} else {
			j += 1
		}
	}
	if j == start {
		if c >= 0x80 {
			seq := utf8_seq_len(s, start, n)
			j = start + (seq if seq > 0 else 1)
		} else {
			j = start + 1
		}
	}
	return string(source[start:j])
}

error_details :: proc(doc: ^Document, e: Error) -> Details {
	if !doc_has_valid_error(doc, e) {
		return Details{}
	}
	d := Details{
		expected = expected_text(e.kind),
		found    = found_slice(doc.source, e.start, e.end),
	}
	if e.related >= 0 && e.related <= len(doc.source) {
		l: Locator
		d.related = locate_offset(&l, doc.source, e.related)
		d.has_related = true
	}
	return d
}

// --- Fixed-buffer UTF-8-safe writer (zero allocations) ---

@(private)
Buf_Writer :: struct {
	buf: []u8,
	pos: int,
}

@(private)
bw_write_byte :: proc "contextless" (w: ^Buf_Writer, b: u8) {
	if w.pos < len(w.buf) {
		w.buf[w.pos] = b
		w.pos += 1
	}
}

@(private)
bw_write_string :: proc "contextless" (w: ^Buf_Writer, s: string) {
	if len(s) == 0 || w.pos >= len(w.buf) {
		return
	}
	rem := len(w.buf) - w.pos
	if len(s) <= rem {
		copy(w.buf[w.pos:], s)
		w.pos += len(s)
		return
	}
	// Truncate cleanly at a UTF-8 character boundary.
	raw := raw_data(s)
	n := len(s)
	take := 0
	for take < n {
		c := raw[take]
		step := 1
		if c >= 0x80 {
			seq := utf8_seq_len(raw, take, n)
			step = seq if seq > 0 else 1
		}
		if take + step > rem {
			break
		}
		take += step
	}
	if take > 0 {
		copy(w.buf[w.pos:], s[:take])
		w.pos += take
	}
}

@(private)
bw_write_int :: proc "contextless" (w: ^Buf_Writer, v: int) {
	if v == 0 {
		bw_write_byte(w, '0')
		return
	}
	x := v
	if x < 0 {
		bw_write_byte(w, '-')
		x = -x
	}
	tmp: [24]u8
	k := 0
	for x > 0 {
		tmp[k] = u8('0' + (x % 10))
		k += 1
		x /= 10
	}
	for j := k - 1; j >= 0; j -= 1 {
		bw_write_byte(w, tmp[j])
	}
}

@(private)
bw_write_repeat :: proc "contextless" (w: ^Buf_Writer, b: u8, count: int) {
	for _ in 0 ..< count {
		if w.pos >= len(w.buf) {
			return
		}
		w.buf[w.pos] = b
		w.pos += 1
	}
}

@(private)
bw_string :: #force_inline proc "contextless" (w: ^Buf_Writer) -> string {
	return string(w.buf[:w.pos])
}

@(private)
key_needs_quotes :: proc "contextless" (k: []u8) -> bool {
	if len(k) == 0 {
		return true
	}
	for b in k {
		if !BARE_KEY[b] {
			return true
		}
	}
	return false
}

@(private)
bw_write_utf8_sanitized :: proc "contextless" (w: ^Buf_Writer, data: []u8, escape_quoted: bool) {
	raw := raw_data(data)
	n := len(data)
	i := 0
	for i < n && w.pos < len(w.buf) {
		b := raw[i]
		if b < 0x80 {
			if escape_quoted {
				switch b {
				case '"':  bw_write_string(w, "\\\"")
				case '\\': bw_write_string(w, "\\\\")
				case '\n': bw_write_string(w, "\\n")
				case '\r': bw_write_string(w, "\\r")
				case '\t': bw_write_string(w, "\\t")
				case:      bw_write_byte(w, b)
				}
			} else {
				bw_write_byte(w, b)
			}
			i += 1
			continue
		}
		seq := utf8_seq_len(raw, i, n)
		if seq > 0 {
			if w.pos + seq > len(w.buf) {
				return
			}
			copy(w.buf[w.pos:], data[i : i + seq])
			w.pos += seq
			i += seq
		} else {
			if w.pos + 3 > len(w.buf) {
				return
			}
			w.buf[w.pos] = 0xEF
			w.buf[w.pos + 1] = 0xBF
			w.buf[w.pos + 2] = 0xBD
			w.pos += 3
			i += 1
		}
	}
}

@(private)
bw_write_key_segment :: proc "contextless" (w: ^Buf_Writer, key: []u8, need_dot: ^bool) {
	if need_dot^ {
		bw_write_byte(w, '.')
	}
	need_dot^ = true
	if !key_needs_quotes(key) {
		bw_write_string(w, string(key))
		return
	}
	bw_write_byte(w, '"')
	bw_write_utf8_sanitized(w, key, true)
	bw_write_byte(w, '"')
}

@(private)
array_element_index :: proc "contextless" (doc: ^Document, parent_id, elem_id: u32) -> int {
	p := &doc.nodes[parent_id]
	if p.list.count == 0 {
		return 0
	}
	last := p.list.last
	cur := doc.nodes[last].next
	idx := 0
	for {
		if cur == elem_id {
			return idx
		}
		if cur == last {
			break
		}
		cur = doc.nodes[cur].next
		idx += 1
	}
	return idx
}

@(private)
scan_path_key_part :: proc "contextless" (s: []u8, i, lim: int) -> (key_start, key_end, next_i: int, quoted: bool, ok: bool) {
	j := i
	for j < lim && (s[j] == ' ' || s[j] == '\t') {
		j += 1
	}
	if j >= lim {
		return 0, 0, j, false, false
	}
	c := s[j]
	if c == '"' || c == '\'' {
		q := c
		start := j + 1
		j += 1
		for j < lim && s[j] != q && s[j] != '\n' {
			if q == '"' && s[j] == '\\' && j + 1 < lim {
				j += 2
			} else {
				j += 1
			}
		}
		if j < lim && s[j] == q {
			return start, j, j + 1, true, true
		}
		return 0, 0, j, true, false
	}
	if BARE_KEY[c] {
		start := j
		for j < lim && BARE_KEY[s[j]] {
			j += 1
		}
		return start, j, j, false, true
	}
	return 0, 0, j, false, false
}

error_path :: proc(buf: []u8, doc: ^Document, e: Error) -> string {
	if len(buf) == 0 || !doc_has_valid_error(doc, e) {
		return ""
	}
	if e.table >= doc.node_count || e.statement < 0 || e.statement > len(doc.source) {
		return ""
	}

	w := Buf_Writer{buf = buf}
	need_dot := false

	// Check if the broken statement itself is a header line: if so, path starts at root.
	stmt_i := e.statement
	for stmt_i < len(doc.source) && (doc.source[stmt_i] == ' ' || doc.source[stmt_i] == '\t') {
		stmt_i += 1
	}
	is_header_stmt := stmt_i < len(doc.source) && doc.source[stmt_i] == '['

	if !is_header_stmt && e.table != 0 {
		tbl := &doc.nodes[e.table]
		if .Bad_Header in tbl.flags {
			if tbl.key_len > 0 && int(tbl.key_off + tbl.key_len) <= len(doc.source) {
				bw_write_utf8_sanitized(&w, doc.source[tbl.key_off : tbl.key_off + tbl.key_len], false)
				need_dot = true
			}
		} else {
			// Walk parent chain up to root (0).
			chain: [1024]u32
			depth := 0
			cur := e.table
			for cur != 0 && cur != NIL && cur < doc.node_count && depth < len(chain) {
				chain[depth] = cur
				depth += 1
				cur = doc.nodes[cur].parent
			}
			for k := depth - 1; k >= 0; k -= 1 {
				nid := chain[k]
				n := &doc.nodes[nid]
				if n.parent != NIL && n.parent < doc.node_count && doc.nodes[n.parent].kind == .Array {
					idx := array_element_index(doc, n.parent, nid)
					bw_write_byte(&w, '[')
					bw_write_int(&w, idx)
					bw_write_byte(&w, ']')
					need_dot = true
				} else {
					bw_write_key_segment(&w, node_key_slice(doc.source, doc.escapes, n), &need_dot)
				}
			}
		}
	}

	// Second lightweight reading from e.statement to e.start (or e.end when the error range
	// itself is a key, such as definition errors) following keys, brackets, and commas.
	s := doc.source
	lim := min(e.end if is_definition_error(e.kind) else e.start, len(s))
	i := stmt_i
	if i >= lim {
		return bw_string(&w)
	}

	if is_header_stmt {
		i += 1
		if i < lim && s[i] == '[' {
			i += 1
		}
		for i < lim {
			ks, ke, nxt, _, ok := scan_path_key_part(s, i, lim)
			if !ok {
				break
			}
			bw_write_key_segment(&w, s[ks:ke], &need_dot)
			i = nxt
			for i < lim && (s[i] == ' ' || s[i] == '\t') {
				i += 1
			}
			if i < lim && s[i] == '.' {
				i += 1
				continue
			}
			break
		}
		return bw_string(&w)
	}

	// Key-value statement: read dotted keys, then '=', then follow nested '[' and '{'.
	Frame :: struct {
		base_pos: u32,
		index:    u32,
		is_array: bool,
		base_dot: bool,
	}
	frames: [1024]Frame
	fsp := 0
	overflow := 0

	// Read top-level dotted key parts before '='.
	for i < lim {
		ks, ke, nxt, _, ok := scan_path_key_part(s, i, lim)
		if !ok {
			break
		}
		bw_write_key_segment(&w, s[ks:ke], &need_dot)
		i = nxt
		for i < lim && (s[i] == ' ' || s[i] == '\t') {
			i += 1
		}
		if i < lim && s[i] == '.' {
			i += 1
			continue
		}
		if i < lim && s[i] == '=' {
			i += 1
		}
		break
	}

	// Scan value portion from i to lim, tracking array indices and inline table keys.
	expect_inline_key := false
	for i < lim {
		c := s[i]
		if c == ' ' || c == '\t' || c == '\n' || c == '\r' {
			i += 1
			continue
		}
		if c == '#' {
			for i < lim && s[i] != '\n' {
				i += 1
			}
			continue
		}
		if expect_inline_key {
			// Skip key parts inside inline table up to '='.
			for i < lim {
				ks, ke, nxt, _, ok := scan_path_key_part(s, i, lim)
				if !ok {
					expect_inline_key = false
					break
				}
				if overflow == 0 {
					bw_write_key_segment(&w, s[ks:ke], &need_dot)
				}
				i = nxt
				for i < lim && (s[i] == ' ' || s[i] == '\t') {
					i += 1
				}
				if i < lim && s[i] == '.' {
					i += 1
					continue
				}
				if i < lim && s[i] == '=' {
					i += 1
					expect_inline_key = false
				}
				break
			}
			continue
		}
		if c == '"' || c == '\'' {
			if i + 2 < lim && s[i + 1] == c && s[i + 2] == c {
				j := i + 3
				for j + 2 < lim && !(s[j] == c && s[j + 1] == c && s[j + 2] == c) {
					if c == '"' && s[j] == '\\' && j + 1 < lim {
						j += 2
					} else {
						j += 1
					}
				}
				i = min(j + 3, lim)
			} else {
				j := i + 1
				for j < lim && s[j] != c && s[j] != '\n' {
					if c == '"' && s[j] == '\\' && j + 1 < lim {
						j += 2
					} else {
						j += 1
					}
				}
				i = min(j + 1, lim)
			}
			continue
		}
		if c == '[' {
			if fsp < len(frames) && overflow == 0 {
				frames[fsp] = Frame{base_pos = u32(w.pos), index = 0, is_array = true, base_dot = need_dot}
				fsp += 1
				bw_write_string(&w, "[0]")
				need_dot = true
			} else {
				overflow += 1
			}
			i += 1
			continue
		}
		if c == '{' {
			if fsp < len(frames) && overflow == 0 {
				frames[fsp] = Frame{base_pos = u32(w.pos), index = 0, is_array = false, base_dot = need_dot}
				fsp += 1
				expect_inline_key = true
			} else {
				overflow += 1
			}
			i += 1
			continue
		}
		if c == ',' {
			if overflow == 0 && fsp > 0 {
				top := &frames[fsp - 1]
				w.pos = int(top.base_pos)
				need_dot = top.base_dot
				if top.is_array {
					top.index += 1
					bw_write_byte(&w, '[')
					bw_write_int(&w, int(top.index))
					bw_write_byte(&w, ']')
					need_dot = true
				} else {
					expect_inline_key = true
				}
			}
			i += 1
			continue
		}
		if c == ']' || c == '}' {
			if overflow > 0 {
				overflow -= 1
			} else if fsp > 0 {
				fsp -= 1
				w.pos = int(frames[fsp].base_pos)
				need_dot = frames[fsp].base_dot
			}
			expect_inline_key = false
			i += 1
			continue
		}
		i += 1
	}

	return bw_string(&w)
}
