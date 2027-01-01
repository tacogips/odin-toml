package toml

// RFC 3339 / TOML 1.0 & 1.1 date and time validation and late parsing.

@(private)
is_leap_year :: #force_inline proc "contextless" (y: u16) -> bool {
	return (y % 4 == 0 && y % 100 != 0) || (y % 400 == 0)
}

@(private)
days_in_month :: proc "contextless" (y: u16, m: u8) -> u8 {
	switch m {
	case 1, 3, 5, 7, 8, 10, 12:
		return 31
	case 4, 6, 9, 11:
		return 30
	case 2:
		return 29 if is_leap_year(y) else 28
	}
	return 0
}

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
		fail(p, .Invalid_Time_Format, tok_start, err_end)
		return 0, false
	}
	if hh > 23 {
		fail(p, .Hour_Out_Of_Range, j, j + 2)
		return 0, false
	}
	j += 3
	mm, mok := read_two_digits(p.s, j, p.n)
	if !mok {
		fail(p, .Invalid_Time_Format, tok_start, err_end)
		return 0, false
	}
	if mm > 59 {
		fail(p, .Minute_Out_Of_Range, j, j + 2)
		return 0, false
	}
	j += 2

	if j < p.n && p.s[j] == ':' {
		j += 1
		ss, sok := read_two_digits(p.s, j, p.n)
		if !sok {
			fail(p, .Invalid_Time_Format, tok_start, err_end)
			return 0, false
		}
		if ss > 60 {
			fail(p, .Second_Out_Of_Range, j, j + 2)
			return 0, false
		}
		j += 2
		// Optional fractional seconds.
		if j < p.n && p.s[j] == '.' {
			j += 1
			if j >= p.n || !is_digit(p.s[j]) {
				fail(p, .Invalid_Time_Format, tok_start, err_end)
				return 0, false
			}
			for j < p.n && is_digit(p.s[j]) {
				j += 1
			}
		}
	} else {
		// No :ss. Check if '.' follows (fraction without seconds is invalid in BOTH 1.0 and 1.1).
		if j < p.n && p.s[j] == '.' {
			fail(p, .Invalid_Time_Format, tok_start, err_end)
			return 0, false
		}
		if p.opts.version == .V1_0 {
			fail(p, .Seconds_Need_TOML_1_1, tok_start, max(j, err_end))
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
		fail(p, .Invalid_Date_Format, pos, err_end)
		return false
	}
	month, mok := read_two_digits(p.s, pos + 5, p.n)
	if !mok || pos + 7 >= p.n || p.s[pos + 7] != '-' {
		fail(p, .Invalid_Date_Format, pos, err_end)
		return false
	}
	day, dok := read_two_digits(p.s, pos + 8, p.n)
	if !dok {
		fail(p, .Invalid_Date_Format, pos, err_end)
		return false
	}
	if month < 1 || month > 12 {
		fail(p, .Month_Out_Of_Range, pos + 5, pos + 7)
		return false
	}
	if day < 1 || day > days_in_month(year, month) {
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
				fail(p, .Invalid_Offset_Format, off_start, max(err_end, j))
				return false
			}
			j += 3
			om, omok := read_two_digits(p.s, j, p.n)
			if !omok {
				fail(p, .Invalid_Offset_Format, off_start, max(err_end, j))
				return false
			}
			if oh > 23 || om > 59 {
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
			total := i16(oh) * 60 + i16(om)
			dt.offset_minutes = -total if neg else total
		}
	}
	return dt, true
}
