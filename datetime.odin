package toml

import num "core/num"

// RFC 3339 / TOML 1.0 & 1.1 date and time validation and late parsing.

@(private)
read_two_digits :: #force_inline proc "contextless" (s: [^]u8, i, n: int) -> (u8, bool) {
	if i + 1 >= n || !is_digit(s[i]) || !is_digit(s[i + 1]) {
		return 0, false
	}
	return (s[i] - '0') * 10 + (s[i + 1] - '0'), true
}

@(private)
read_four_digits :: #force_inline proc "contextless" (s: [^]u8, i, n: int) -> (u16, bool) {
	if i + 3 >= n || !is_digit(s[i]) || !is_digit(s[i + 1]) || !is_digit(s[i + 2]) || !is_digit(s[i + 3]) {
		return 0, false
	}
	return u16(s[i] - '0') * 1000 + u16(s[i + 1] - '0') * 100 + u16(s[i + 2] - '0') * 10 + u16(s[i + 3] - '0'), true
}

@(private)
scan_datetime_end :: proc "contextless" (s: [^]u8, pos, n: int) -> int {
	j := scan_token_end(s, pos, n)
	// Include space-separated time part if present (single space followed by digit).
	if j + 1 < n && s[j] == ' ' && is_digit(s[j + 1]) {
		j = scan_token_end(s, j + 1, n)
	}
	return j
}

@(private)
validate_time_part :: proc(p: ^Parser, start: int, tok_start: int, err_end: int) -> (end_pos: int, ok: bool) {
	j := start
	hh, hok := read_two_digits(p.s, j, p.n)
	if !hok || j + 2 >= p.n || p.s[j + 2] != ':' {
		if !fail_bad_byte(p, err_end) {
			fail(p, .Invalid_Time_Format, tok_start, err_end)
		}
		return 0, false
	}
	if num.time_error(hh, 0, 0) != .None {
		fail(p, .Hour_Out_Of_Range, j, j + 2)
		return 0, false
	}
	j += 3
	mm, mok := read_two_digits(p.s, j, p.n)
	if !mok {
		if !fail_bad_byte(p, err_end) {
			fail(p, .Invalid_Time_Format, tok_start, err_end)
		}
		return 0, false
	}
	if num.time_error(hh, mm, 0) != .None {
		fail(p, .Minute_Out_Of_Range, j, j + 2)
		return 0, false
	}
	j += 2

	if j < p.n && p.s[j] == ':' {
		j += 1
		ss, sok := read_two_digits(p.s, j, p.n)
		if !sok {
			if !fail_bad_byte(p, err_end) {
				fail(p, .Invalid_Time_Format, tok_start, err_end)
			}
			return 0, false
		}
		if num.time_error(hh, mm, ss) != .None {
			fail(p, .Second_Out_Of_Range, j, j + 2)
			return 0, false
		}
		j += 2
		// Optional fractional seconds.
		if j < p.n && p.s[j] == '.' {
			j += 1
			if j >= p.n || !is_digit(p.s[j]) {
				if !fail_bad_byte(p, err_end) {
					fail(p, .Invalid_Time_Format, tok_start, err_end)
				}
				return 0, false
			}
			for j < p.n && is_digit(p.s[j]) {
				j += 1
			}
		}
	} else {
		// No :ss. Check if '.' follows (fraction without seconds is invalid in BOTH 1.0 and 1.1).
		if j < p.n && p.s[j] == '.' {
			if !fail_bad_byte(p, err_end) {
				fail(p, .Invalid_Time_Format, tok_start, err_end)
			}
			return 0, false
		}
		if p.opts.version == .V1_0 {
			if !fail_bad_byte(p, err_end) {
				fail(p, .Seconds_Need_TOML_1_1, tok_start, max(j, err_end))
			}
			return 0, false
		}
	}
	return j, true
}

@(private)
read_date_or_datetime :: proc(p: ^Parser, node_id: u32) -> bool {
	pos := p.i
	err_end := scan_datetime_end(p.s, pos, p.n)

	year, yok := read_four_digits(p.s, pos, p.n)
	if !yok || pos + 4 >= p.n || p.s[pos + 4] != '-' {
		if !fail_bad_byte(p, err_end) {
			fail(p, .Invalid_Date_Format, pos, err_end)
		}
		return false
	}
	month, mok := read_two_digits(p.s, pos + 5, p.n)
	if !mok || pos + 7 >= p.n || p.s[pos + 7] != '-' {
		if !fail_bad_byte(p, err_end) {
			fail(p, .Invalid_Date_Format, pos, err_end)
		}
		return false
	}
	day, dok := read_two_digits(p.s, pos + 8, p.n)
	if !dok {
		if !fail_bad_byte(p, err_end) {
			fail(p, .Invalid_Date_Format, pos, err_end)
		}
		return false
	}
	if month < 1 || month > 12 {
		fail(p, .Month_Out_Of_Range, pos + 5, pos + 7)
		return false
	}
	if day < 1 || day > num.days_in_month(year, month) {
		fail(p, .Day_Out_Of_Range, pos + 8, pos + 10)
		return false
	}

	j := pos + 10
	// Check if there is a time part: T, t, or single space followed by a digit.
	has_time := false
	if j < p.n {
		sep := p.s[j]
		if sep == 'T' || sep == 't' {
			has_time = true
			j += 1
		} else if sep == ' ' && j + 1 < p.n && is_digit(p.s[j + 1]) {
			has_time = true
			j += 1
		}
	}

	if !has_time {
		if j < p.n && !is_value_end(p.s[j]) {
			if fail_bad_byte(p, j) {
				return false
			}
			fail(p, .Invalid_Date_Format, pos, max(err_end, j + 1))
			return false
		}
		p.i = j
		p.nodes[node_id].val_pos = u32(pos)
		p.nodes[node_id].kind = .Local_Date
		p.nodes[node_id].text = {off = u32(pos), len = u32(j - pos)}
		return true
	}

	time_end, tok := validate_time_part(p, j, pos, err_end)
	if !tok {
		return false
	}
	j = time_end

	// Optional timezone offset: Z, z, or [+-]hh:mm
	val_kind: Kind = .Local_Date_Time
	if j < p.n {
		oc := p.s[j]
		if oc == 'Z' || oc == 'z' {
			val_kind = .Offset_Date_Time
			j += 1
		} else if oc == '+' || oc == '-' {
			val_kind = .Offset_Date_Time
			off_start := j
			j += 1
			oh, ohok := read_two_digits(p.s, j, p.n)
			if !ohok || j + 2 >= p.n || p.s[j + 2] != ':' {
				if !fail_bad_byte(p, err_end) {
					fail(p, .Invalid_Offset_Format, off_start, max(err_end, j))
				}
				return false
			}
			j += 3
			om, omok := read_two_digits(p.s, j, p.n)
			if !omok {
				if !fail_bad_byte(p, err_end) {
					fail(p, .Invalid_Offset_Format, off_start, max(err_end, j))
				}
				return false
			}
			if !num.offset_ok(oh, om) {
				fail(p, .Offset_Out_Of_Range, off_start, j + 2)
				return false
			}
			j += 2
		}
	}

	if j < p.n && !is_value_end(p.s[j]) {
		if fail_bad_byte(p, j) {
			return false
		}
		end := scan_unquoted_end(p.s, j, p.n)
		if val_kind == .Offset_Date_Time {
			fail(p, .Invalid_Offset_Format, pos, max(end, j + 1))
		} else {
			fail(p, .Invalid_Time_Format, pos, max(end, j + 1))
		}
		return false
	}

	p.i = j
	p.nodes[node_id].val_pos = u32(pos)
	p.nodes[node_id].kind = val_kind
	p.nodes[node_id].text = {off = u32(pos), len = u32(j - pos)}
	return true
}

@(private)
read_local_time :: proc(p: ^Parser, node_id: u32) -> bool {
	pos := p.i
	err_end := scan_token_end(p.s, pos, p.n)
	j, ok := validate_time_part(p, pos, pos, err_end)
	if !ok {
		return false
	}
	if j < p.n && !is_value_end(p.s[j]) {
		if fail_bad_byte(p, j) {
			return false
		}
		end := scan_unquoted_end(p.s, j, p.n)
		fail(p, .Invalid_Time_Format, pos, max(end, j + 1))
		return false
	}
	p.i = j
	p.nodes[node_id].val_pos = u32(pos)
	p.nodes[node_id].kind = .Local_Time
	p.nodes[node_id].text = {off = u32(pos), len = u32(j - pos)}
	return true
}

@(private)
parse_datetime_value :: proc "contextless" (raw: []u8, k: Kind) -> (Date_Time, bool) {
	context = {} // for core/, which never uses it
	dt: Date_Time
	s := raw_data(raw)
	n := len(raw)
	i := 0
	if k != .Local_Time {
		y, yok := read_four_digits(s, 0, n)
		m, mok := read_two_digits(s, 5, n)
		d, dok := read_two_digits(s, 8, n)
		if !yok || !mok || !dok {
			return {}, false
		}
		dt.year = y
		dt.month = m
		dt.day = d
		if k == .Local_Date {
			return dt, true
		}
		i = 11 // skip YYYY-MM-DD + separator
	}

	hh, hok := read_two_digits(s, i, n)
	mm, mok := read_two_digits(s, i + 3, n)
	if !hok || !mok {
		return {}, false
	}
	dt.hour = hh
	dt.minute = mm
	i += 5

	if i < n && s[i] == ':' {
		ss, sok := read_two_digits(s, i + 1, n)
		if !sok {
			return {}, false
		}
		dt.second = ss
		i += 3
		if i < n && s[i] == '.' {
			i += 1
			ns: u32 = 0
			scale: u32 = 100_000_000
			for i < n && is_digit(s[i]) {
				if scale > 0 {
					ns += u32(s[i] - '0') * scale
					scale /= 10
				}
				i += 1
			}
			dt.nanosecond = ns
		}
	}

	if k == .Offset_Date_Time && i < n {
		if s[i] == 'Z' || s[i] == 'z' {
			dt.offset_minutes = 0
		} else if s[i] == '+' || s[i] == '-' {
			neg := s[i] == '-'
			oh, _ := read_two_digits(s, i + 1, n)
			om, _ := read_two_digits(s, i + 4, n)
			dt.offset_minutes = num.offset_minutes(neg, oh, om)
		}
	}
	return dt, true
}
