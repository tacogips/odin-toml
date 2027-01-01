#+test
package toml

import "core:math/rand"
import "core:sys/posix"
import "core:testing"

@(private = "file")
ref_next_stop :: proc(data: []u8, start: int, quote: u8, escapes: bool) -> int {
	n := len(data)
	s := raw_data(data)
	i := start
	for i < n {
		c := data[i]
		if c < 0x80 {
			if (c < 0x20 && c != '\t') || c == 0x7F {
				return i
			}
			if quote != 0 && c == quote {
				return i
			}
			if escapes && c == '\\' {
				return i
			}
			i += 1
			continue
		}
		seq := utf8_seq_len(s, i, n)
		if seq > 0 {
			i += seq
			continue
		}
		return i
	}
	return n
}

@(private = "file")
check_next_stop_modes :: proc(t: ^testing.T, data: []u8, label: string) {
	p := Parser{s = raw_data(data), n = len(data)}
	for start in ([]int{0, min(1, len(data)), len(data) / 2, len(data)}) {
		g1 := next_stop(&p, start, '"', true)
		w1 := ref_next_stop(data, start, '"', true)
		testing.expectf(t, g1 == w1, "%s basic start=%d len=%d: got %d want %d", label, start, len(data), g1, w1)

		g2 := next_stop(&p, start, '\'', false)
		w2 := ref_next_stop(data, start, '\'', false)
		testing.expectf(t, g2 == w2, "%s literal start=%d len=%d: got %d want %d", label, start, len(data), g2, w2)

		g3 := next_stop(&p, start, 0, false)
		w3 := ref_next_stop(data, start, 0, false)
		testing.expectf(t, g3 == w3, "%s comment start=%d len=%d: got %d want %d", label, start, len(data), g3, w3)
	}
}

@(test)
test_scan_random_lengths_and_utf8 :: proc(t: ^testing.T) {
	rng_state := rand.create(12345)
	rng := rand.default_random_generator(&rng_state)
	buf: [256]u8
	for length in 0 ..= 200 {
		for align in 0 ..< 8 {
			slice := buf[align : align + length]
			for j := 0; j < length; {
				r := rand.int_max(10, rng)
				if r < 4 {
					slice[j] = u8(rand.int_max(128, rng))
					j += 1
				} else if r < 8 && j + 3 <= length {
					// Valid 3-byte Japanese (U+3041..)
					slice[j] = 0xE3
					slice[j + 1] = 0x81
					slice[j + 2] = u8(0x81 + rand.int_max(40, rng))
					j += 3
				} else {
					slice[j] = u8(rand.int_max(256, rng))
					j += 1
				}
			}
			check_next_stop_modes(t, slice, "rand")
		}
	}
}

@(test)
test_scan_bad_utf8_and_controls :: proc(t: ^testing.T) {
	// Cut-off sequences and bad UTF-8 forms at the end of input and embedded inside strings/comments.
	bad_forms := [?][]u8{
		{0xC2},
		{0xE3},
		{0xE3, 0x81},
		{0xF0},
		{0xF0, 0x9F},
		{0xF0, 0x9F, 0x98},
		{0x80},
		{0xBF},
		{0xC0, 0xAF},
		{0xC1, 0x80},
		{0xC2, 'a'},
		{0xE0, 0x9F, 0x80}, // overlong 3-byte
		{0xED, 0xA0, 0x80}, // surrogate
		{0xE3, 0x81, 'a'},
		{0xF0, 0x8F, 0x80, 0x80}, // overlong 4-byte
		{0xF4, 0x90, 0x80, 0x80}, // > U+10FFFF
		{0xF5, 0x80, 0x80, 0x80},
		{0xFF},
	}

	for form in bad_forms {
		buf := make([]u8, 16 + len(form))
		defer delete(buf)
		for i in 0 ..< 16 {
			buf[i] = 'a'
		}
		copy(buf[16:], form)
		check_next_stop_modes(t, buf, "bad_tail")

		// Verify full parse reports Invalid_UTF8 inside string and comment.
		sbuf := make([]u8, 5 + len(form) + 1)
		defer delete(sbuf)
		copy(sbuf, "k = \"")
		copy(sbuf[5:], form)
		sbuf[5 + len(form)] = '"'
		doc, errs := parse(sbuf)
		testing.expectf(t, len(errs) == 1 && errs[0].kind == .Invalid_UTF8, "expected Invalid_UTF8 for form %v, got %v", form, errs)
		destroy(&doc)

		cbuf := make([]u8, 2 + len(form))
		defer delete(cbuf)
		cbuf[0] = '#'
		cbuf[1] = ' '
		copy(cbuf[2:], form)
		cdoc, cerrs := parse(cbuf)
		testing.expectf(t, len(cerrs) == 1 && cerrs[0].kind == .Invalid_UTF8, "expected Invalid_UTF8 in comment for form %v, got %v", form, cerrs)
		destroy(&cdoc)
	}

	// Control characters: 0x00..0x08, 0x0B..0x1F, 0x7F rejected; 0x09 (tab) allowed.
	for c in 0 ..= 0x7F {
		if c == '\t' || c == '\n' || c == '\r' || c == '"' || c == '\\' || (c >= 0x20 && c < 0x7F) {
			continue
		}
		s := [7]u8{'k', ' ', '=', ' ', '"', u8(c), '"'}
		doc, errs := parse(s[:])
		testing.expectf(t, len(errs) == 1 && errs[0].kind == .Control_Character_In_String, "ctrl 0x%02x got %v", c, errs)
		destroy(&doc)
	}
	{
		s := "k = \"a\tb\" # ok\ttab\n"
		doc, errs := parse(transmute([]u8)s)
		testing.expect_value(t, len(errs), 0)
		v, ok := get_string(root(&doc), "k")
		testing.expect(t, ok && v == "a\tb")
		destroy(&doc)
	}
}

@(test)
test_count_structural_and_newlines :: proc(t: ^testing.T) {
	src := "a = [1, 2, 3]\n[b.c]\nd = \"x=y.z[0],\"\n"
	all, keys := count_structural(raw_data(src), 0, len(src))
	want_all, want_keys := 0, 0
	for i in 0 ..< len(src) {
		switch src[i] {
		case '=', '[', '.':
			want_all += 1
			want_keys += 1
		case ',':
			want_all += 1
		}
	}
	testing.expect_value(t, all, want_all)
	testing.expect_value(t, keys, want_keys)

	nl, last_nl := count_newlines(raw_data(src), 0, len(src))
	testing.expect_value(t, nl, 3)
	testing.expect_value(t, last_nl, len(src) - 1)
}

@(test)
test_scan_guard_page :: proc(t: ^testing.T) {
	when ODIN_OS == .Darwin || ODIN_OS == .Linux {
		page_size := uint(posix.sysconf(._PAGESIZE))
		if page_size == 0 {
			page_size = 16384
		}
		total := page_size * 2
		base := posix.mmap(nil, total, {.READ, .WRITE}, {.PRIVATE, .ANONYMOUS}, -1, 0)
		testing.expect(t, base != posix.MAP_FAILED, "mmap failed")
		if base == posix.MAP_FAILED {
			return
		}
		defer posix.munmap(base, total)

		guard := rawptr(uintptr(base) + uintptr(page_size))
		rc := posix.mprotect(guard, page_size, {})
		testing.expect_value(t, rc, posix.result.OK)

		page := ([^]u8)(base)[:page_size]
		test_lens := [?]int{0, 1, 2, 3, 7, 15, 16, 17, 31, 32, 63, 64, 65, 127, 128, 129, 200, 4095, 4096, 4097}
		for length in test_lens {
			if uint(length) > page_size {
				continue
			}
			start := int(page_size) - length
			slice := page[start : int(page_size)]
			for i in 0 ..< length {
				slice[i] = '"' if i % 17 == 0 else 'a'
			}
			check_next_stop_modes(t, slice, "guard_page")
			_, _ = count_structural(raw_data(slice), 0, len(slice))
			_, _ = count_newlines(raw_data(slice), 0, len(slice))

			// Truncated 3-byte Japanese lead at very end of page must not read past page_size.
			if length >= 6 {
				copy(slice, "a = \"")
				for i in 5 ..< length - 1 {
					slice[i] = 'x'
				}
				slice[length - 1] = 0xE3
				doc, errs := parse(slice)
				testing.expect(t, len(errs) == 1 && errs[0].kind == .Invalid_UTF8)
				destroy(&doc)
			}

			// Valid parse ending directly at guard page.
			if length >= 7 {
				copy(slice, "a = \"x\"")
				for i in 7 ..< length {
					slice[i] = ' '
				}
				doc, errs := parse(slice)
				testing.expect_value(t, len(errs), 0)
				destroy(&doc)
			}
		}
	}
}
