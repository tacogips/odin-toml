package toml_utf8

Encoded :: struct {
	bytes: [4]u8,
	len:   u8,
}

// A code point that text may hold: at most 0x10FFFF and no surrogate.
is_scalar :: #force_inline proc(cp: u32) -> bool {
	return cp < 0xD800 || (cp > 0xDFFF && cp <= 0x10FFFF)
}

encode :: proc(cp: u32) -> Encoded {
	if cp < 0x80 {
		return Encoded{bytes = [4]u8{u8(cp), 0, 0, 0}, len = 1}
	}
	if cp < 0x800 {
		return Encoded{bytes = [4]u8{u8(0xC0 + cp / 64), u8(0x80 + cp % 64), 0, 0}, len = 2}
	}
	if cp < 0x10000 {
		return Encoded{bytes = [4]u8{u8(0xE0 + cp / 4096), u8(0x80 + cp / 64 % 64), u8(0x80 + cp % 64), 0}, len = 3}
	}
	return Encoded{bytes = [4]u8{u8(0xF0 + cp / 262144), u8(0x80 + cp / 4096 % 64), u8(0x80 + cp / 64 % 64), u8(0x80 + cp % 64)}, len = 4}
}
