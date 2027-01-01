package toml_num

Status :: enum u8 {
	Ok,
	Overflow,
	Bad_Digit,
}

Acc :: struct {
	value:  u64,
	status: Status,
}

// value * base + digit, or Overflow if the exact result is above `limit`. Needs digit < base <= limit.
push_digit :: #force_inline proc(value, base, digit, limit: u64) -> Acc {
	if value > (limit - digit) / base {
		return Acc{value = value, status = .Overflow}
	}
	return Acc{value = value * base + digit, status = .Ok}
}

// Value of a hexadecimal digit, 16 for any other byte.
digit_of :: #force_inline proc(b: u8) -> u8 {
	if b >= 48 && b <= 57 {
		return b - 48
	}
	if b >= 65 && b <= 70 {
		return b - 55
	}
	if b >= 97 && b <= 102 {
		return b - 87
	}
	return 16
}

// Value of the digits from `from` on, `_` skipped. Stops at the first digit that does not fit.
digits :: proc(s: []u8, from, base, limit: u64) -> Acc {
	value := u64(0)
	n := u64(len(s))
	for k in from ..< n {
		if s[k] == 95 {
			continue
		}
		d := u64(digit_of(s[k]))
		if d >= base {
			return Acc{value = value, status = .Bad_Digit}
		}
		acc := push_digit(value, base, d, limit)
		if acc.status != .Ok {
			return acc
		}
		value = acc.value
	}
	return Acc{value = value, status = .Ok}
}

is_leap_year :: #force_inline proc(y: u16) -> bool {
	return (y % 4 == 0 && y % 100 != 0) || y % 400 == 0
}

days_in_month :: proc(y: u16, m: u8) -> u8 {
	switch m {
	case 1, 3, 5, 7, 8, 10, 12:
		return 31
	case 4, 6, 9, 11:
		return 30
	case 2:
		if is_leap_year(y) {
			return 29
		}
		return 28
	case:
		return 0
	}
}

Time_Error :: enum u8 {
	None,
	Hour,
	Minute,
	Second,
}

// The first part that is out of range. RFC 3339 allows second 60.
time_error :: proc(hour, minute, second: u8) -> Time_Error {
	if hour > 23 {
		return .Hour
	}
	if minute > 59 {
		return .Minute
	}
	if second > 60 {
		return .Second
	}
	return .None
}

offset_ok :: proc(hour, minute: u8) -> bool {
	return hour <= 23 && minute <= 59
}

// Minutes east of UTC.
offset_minutes :: proc(negative: bool, hour, minute: u8) -> i16 {
	total := i16(hour) * 60 + i16(minute)
	if negative {
		return -total
	}
	return total
}
