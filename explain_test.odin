#+test
package toml

import "base:runtime"
import "core:strings"
import "core:testing"
import "core:time"
import "core:unicode/utf8"

@(private = "file")
no_alloc_proc :: proc(
	allocator_data: rawptr,
	mode: runtime.Allocator_Mode,
	size, alignment: int,
	old_memory: rawptr,
	old_size: int,
	location := #caller_location,
) -> ([]byte, runtime.Allocator_Error) {
	panic("unexpected allocation in zero-alloc error procedure")
}

@(private = "file")
no_alloc :: proc() -> runtime.Allocator {
	return runtime.Allocator{procedure = no_alloc_proc, data = nil}
}

@(test)
test_format_error_japanese_golden_and_hints :: proc(t: ^testing.T) {
	// Golden format for Japanese bare key with two-cell-wide caret alignment.
	src := "a = 1\nb = 2\nよろ = \"...\"\n"
	doc, errs := parse(transmute([]u8)src)
	defer destroy(&doc)
	testing.expect_value(t, len(errs), 1)

	buf: [1024]u8
	context.allocator = no_alloc()
	formatted := format_error(buf[:], &doc, errs[0])
	want := "3:1: error: invalid character in bare key; quote keys that are not ASCII letters, digits, \"-\" or \"_\"\n  3 | よろ = \"...\"\n    | ^^^^ help: write \"よろ\" = \"...\""
	testing.expectf(t, formatted == want, "golden mismatch:\nGOT:\n%s\nWANT:\n%s", formatted, want)

	// With file name and related note (Duplicate_Key points to first key, not value)
	src2 := "k = 1\nk = 2\n"
	doc2, errs2 := parse(transmute([]u8)src2, allocator = runtime.default_allocator())
	defer destroy(&doc2)
	testing.expect_value(t, len(errs2), 1)
	f2 := format_error(buf[:], &doc2, errs2[0], "config.toml")
	testing.expect(t, strings.has_prefix(f2, "config.toml:2:1: error: duplicate key"))
	testing.expect(t, strings.contains(f2, "note: first defined at 1:1"))
	testing.expect_value(t, error_path(buf[:], &doc2, errs2[0]), "k")

	// Duplicate key in table: path includes key, related points to key at 2:1
	src_dup := "[server]\nport = 1\nport = 2\n"
	doc_dup, errs_dup := parse(transmute([]u8)src_dup, allocator = runtime.default_allocator())
	defer destroy(&doc_dup)
	testing.expect_value(t, len(errs_dup), 1)
	testing.expect_value(t, error_path(buf[:], &doc_dup, errs_dup[0]), "server.port")
	f_dup := format_error(buf[:], &doc_dup, errs_dup[0])
	testing.expect(t, strings.contains(f_dup, "note: first defined at 2:1"))

	// Duplicate key inside inline table and duplicate table header
	src_inl := "[server]\nx = { a = 1, a = 2 }\n"
	doc_inl, errs_inl := parse(transmute([]u8)src_inl, allocator = runtime.default_allocator())
	defer destroy(&doc_inl)
	testing.expect_value(t, len(errs_inl), 1)
	testing.expect_value(t, error_path(buf[:], &doc_inl, errs_inl[0]), "server.x.a")
	det_inl := error_details(&doc_inl, errs_inl[0])
	testing.expect(t, det_inl.has_related && det_inl.related.line == 2 && det_inl.related.column == 7)

	src_dt := "[server]\n[server]\n"
	doc_dt, errs_dt := parse(transmute([]u8)src_dt, allocator = runtime.default_allocator())
	defer destroy(&doc_dt)
	testing.expect_value(t, len(errs_dt), 1)
	testing.expect_value(t, error_path(buf[:], &doc_dt, errs_dt[0]), "server")

	// Unclosed array: expected/found/opened-at note
	src3 := "a = [1, 2\nb = 3\n"
	doc3, errs3 := parse(transmute([]u8)src3, allocator = runtime.default_allocator())
	defer destroy(&doc3)
	testing.expect_value(t, len(errs3), 1)
	det3 := error_details(&doc3, errs3[0])
	testing.expect_value(t, det3.expected, "\",\" or \"]\"")
	testing.expect_value(t, det3.found, "b")
	testing.expect(t, det3.has_related && det3.related.line == 1 && det3.related.column == 5)
	f3 := format_error(buf[:], &doc3, errs3[0])
	testing.expect(t, strings.contains(f3, "note: opened at 1:5"))
}

@(test)
test_format_error_hints_matrix :: proc(t: ^testing.T) {
	Case :: struct {
		src:          string,
		ver:          Version,
		want_contain: string,
	}
	cases := [?]Case{
		{"key: 1\n",             .V1_1, "help: use \"=\" instead of \":\""},
		{"key ＝ 1\n",           .V1_1, "help: use ASCII \"=\" instead of full-width \"＝\""},
		{"d：1\n",               .V1_1, "help: use ASCII \"=\" instead of full-width \"：\""},
		{"key　= 1\n",           .V1_1, "help: replace full-width space with a regular space"},
		{"my key = 1\n",         .V1_1, "help: write \"my key\" = 1"},
		{"{\n",                  .V1_1, "help: TOML documents do not start with \"{\""},
		{"“key” = 1\n",          .V1_1, "help: use straight quotes"},
		{"a = “hi”\n",           .V1_1, "help: use straight quotes"},
		{"a = [1 2]\n",          .V1_1, "help: put \",\" between elements"},
		{"a = [1，2]\n",         .V1_1, "help: use ASCII \",\" instead of full-width comma"},
		{"a = hello\n",          .V1_1, "help: write \"hello\""},
		{"c = C:\\x\n",          .V1_1, "help: write 'C:\\x'"},
		{"a = True\n",           .V1_1, "help: write true"},
		{"a = \"\\q\"\n",        .V1_1, "help: use a literal string '...'"},
		{"a = \"\\e\"\n",        .V1_0, "help: enable TOML 1.1 with Options{version = .V1_1}"},
		{"a = 07:32\n",          .V1_0, "help: enable TOML 1.1 with Options{version = .V1_1}"},
		{"a = {x = 1,}\n",       .V1_0, "help: enable TOML 1.1 with Options{version = .V1_1}"},
		{"a = {\nx = 1\n}\n",    .V1_0, "help: enable TOML 1.1 with Options{version = .V1_1}"},
	}
	buf: [1024]u8
	for c in cases {
		doc, errs := parse(transmute([]u8)c.src, Options{version = c.ver})
		testing.expectf(t, len(errs) == 1, "%q: expected 1 error, got %d", c.src, len(errs))
		if len(errs) == 1 {
			out := format_error(buf[:], &doc, errs[0])
			testing.expectf(t, strings.contains(out, c.want_contain), "%q:\nGOT:\n%s\nWANT substring: %s", c.src, out, c.want_contain)
		}
		destroy(&doc)
	}
}

@(test)
test_format_error_wide_tabs_long_badutf8_and_buf_truncation :: proc(t: ^testing.T) {
	// Wide chars + tab + bad UTF-8 before the mark
	src := "\tあいう\xffよろ = 1\n"
	doc, errs := parse(transmute([]u8)src)
	defer destroy(&doc)
	testing.expect(t, len(errs) == 1)

	buf: [1024]u8
	full := format_error(buf[:], &doc, errs[0])
	testing.expect(t, utf8.valid_string(full))
	testing.expect(t, strings.contains(full, "\xef\xbf\xbd"))

	// Every buffer length from 0 up to len(full)+2: must never panic, never allocate, always valid UTF-8!
	{
		prev_alloc := context.allocator
		context.allocator = no_alloc()
		defer context.allocator = prev_alloc
		for sz in 0 ..= len(full) + 2 {
			out := format_error(buf[:sz], &doc, errs[0])
			testing.expectf(t, len(out) <= sz, "exceeded buffer size %d", sz)
			testing.expectf(t, utf8.valid_string(out), "invalid UTF-8 after truncation at size %d", sz)
		}
	}

	// Long line (> 100 cells) cut around mark with "..."
	b: strings.Builder
	strings.builder_init(&b)
	defer strings.builder_destroy(&b)
	strings.write_string(&b, "a = [")
	for _ in 0 ..< 40 {
		strings.write_string(&b, "123, ")
	}
	strings.write_string(&b, "BAD")
	for _ in 0 ..< 40 {
		strings.write_string(&b, ", 456")
	}
	strings.write_string(&b, "]\n")
	doc_long, errs_long := parse(b.buf[:])
	defer destroy(&doc_long)
	testing.expect(t, len(errs_long) == 1)
	out_long := format_error(buf[:], &doc_long, errs_long[0])
	testing.expect(t, strings.contains(out_long, "..."))
	testing.expect(t, strings.contains(out_long, "BAD"))
}

@(test)
test_error_path_and_zero_doc_and_key_offsets :: proc(t: ^testing.T) {
	// Nested error path: server.ports[2]
	src := "[server]\nports = [80, 443, BAD]\n"
	doc, errs := parse(transmute([]u8)src)
	defer destroy(&doc)
	testing.expect_value(t, len(errs), 1)
	buf: [256]u8
	{
		prev_alloc := context.allocator
		context.allocator = no_alloc()
		defer context.allocator = prev_alloc
		p := error_path(buf[:], &doc, errs[0])
		testing.expect_value(t, p, "server.ports[2]")
	}

	// Inline table inside array of tables
	src2 := "[[items]]\nmeta = { tags = [\"ok\", 01] }\n"
	doc2, errs2 := parse(transmute([]u8)src2)
	defer destroy(&doc2)
	testing.expect_value(t, len(errs2), 1)
	testing.expect_value(t, error_path(buf[:], &doc2, errs2[0]), "items[0].meta.tags[1]")

	// Bad header path under recover
	src3 := "[bad header\nx = 01\n"
	doc3, errs3 := parse(transmute([]u8)src3, Options{recover = true})
	defer destroy(&doc3)
	testing.expect_value(t, len(errs3), 2)
	testing.expect_value(t, error_path(buf[:], &doc3, errs3[1]), "bad header.x")

	// Errors between statements (bad comment or bare CR after a key or array) must report
	// the current table path, not the previous entry, both with and without recover.
	between_cases := [?]struct {
		name:     string,
		src:      string,
		kind:     Error_Kind,
		want_pat: string,
	}{
		{"comment after key",      "[srv]\nport = 1\n\n# bad \x01\nnext = 2\n",       .Control_Character_In_Comment, "srv"},
		{"bare CR after key",      "[srv]\nport = 1\n\r \nnext = 2\n",                .Bare_Carriage_Return,         "srv"},
		{"comment after array",    "[srv]\narr = [1, 2]\n# bad \x01\nnext = 2\n",     .Control_Character_In_Comment, "srv"},
		{"bare CR after array",    "[srv]\narr = [1, 2]\n\rnext = 2\n",               .Bare_Carriage_Return,         "srv"},
		{"bad utf8 comment root",  "port = 1\n# bad \xff\nnext = 2\n",                .Invalid_UTF8,                 ""},
		{"bracket in bad comment", "[srv]\nport = 1\n# bad [ \x01\nnext = 2\n",       .Control_Character_In_Comment, "srv"},
	}
	for bc in between_cases {
		for rec in ([2]bool{false, true}) {
			d, es := parse(transmute([]u8)bc.src, Options{recover = rec})
			testing.expectf(t, len(es) == 1, "%s (recover=%v): expected 1 error, got %d", bc.name, rec, len(es))
			if len(es) == 1 {
				testing.expectf(t, es[0].kind == bc.kind, "%s (recover=%v): got %v, want %v", bc.name, rec, es[0].kind, bc.kind)
				got_p := error_path(buf[:], &d, es[0])
				testing.expectf(t, got_p == bc.want_pat, "%s (recover=%v): path=%q, want %q", bc.name, rec, got_p, bc.want_pat)
				testing.expectf(t, es[0].statement <= es[0].start, "%s: statement %d > start %d", bc.name, es[0].statement, es[0].start)
				// Statement must start on the failing line, not on an earlier entry.
				fail_line_start := strings.last_index_byte(bc.src[:es[0].start], '\n') + 1
				testing.expectf(t, es[0].statement == fail_line_start, "%s (recover=%v): statement=%d, want line start %d", bc.name, rec, es[0].statement, fail_line_start)
			}
			destroy(&d)
		}
	}

	// Zero document & static errors
	zero_doc: Document
	e_file := STATIC_FILE_ERROR[0]
	testing.expect_value(t, error_details(&zero_doc, e_file), Details{})
	testing.expect_value(t, error_path(buf[:], &zero_doc, e_file), "")
	testing.expect_value(t, format_error(buf[:], &zero_doc, e_file, "config.toml"), "config.toml: error: file cannot be read")
	testing.expect_value(t, format_error(buf[:], &zero_doc, e_file), "error: file cannot be read")
	// Out-of-bounds synthetic Error on a real document
	bad_err := Error{kind = .Duplicate_Key, start = 99999, end = 100000, table = 99999}
	testing.expect_value(t, error_details(&doc, bad_err), Details{})
	testing.expect_value(t, error_path(buf[:], &doc, bad_err), "")

	// key_offset of bare, quoted, escaped, empty keys, root, array element, zero Value
	src4 := "bare = 1\n\"quoted\" = 2\n\"esc\\nkey\" = 3\n\"\" = 4\narr = [10]\n"
	doc4, errs4 := parse(transmute([]u8)src4)
	defer destroy(&doc4)
	testing.expect_value(t, len(errs4), 0)
	r4 := root(&doc4)
	testing.expect_value(t, key_offset(r4), -1)
	testing.expect_value(t, value_offset(r4), 0)
	testing.expect_value(t, key_offset(Value{}), -1)
	testing.expect_value(t, value_offset(Value{}), -1)

	v_bare, _ := lookup(r4, "bare")
	testing.expect_value(t, key_offset(v_bare), 0)
	v_quoted, _ := lookup(r4, "quoted")
	testing.expect_value(t, key_offset(v_quoted), strings.index(src4, "\"quoted\""))
	v_esc, _ := lookup(r4, "esc\nkey")
	testing.expect_value(t, key_offset(v_esc), strings.index(src4, "\"esc\\nkey\""))
	v_empty, _ := lookup(r4, "")
	testing.expect_value(t, key_offset(v_empty), strings.index(src4, "\"\" = 4"))
	v_elem, _ := lookup(r4, "arr", 0)
	testing.expect_value(t, key_offset(v_elem), -1)
	testing.expect_value(t, value_offset(v_elem), strings.index(src4, "10"))
}

@(test)
test_format_decomposed_grapheme_and_path_utf8_and_depth :: proc(t: ^testing.T) {
	// Decomposed character (か + U+3099) must measure 2 cells, not 4.
	src_dec := "か\u3099 = 1\n"
	doc_dec, errs_dec := parse(transmute([]u8)src_dec)
	defer destroy(&doc_dec)
	testing.expect_value(t, len(errs_dec), 1)
	buf: [1024]u8
	out_dec := format_error(buf[:], &doc_dec, errs_dec[0])
	testing.expectf(t, strings.contains(out_dec, "    | ^^ help:"), "expected 2-cell mark for か+U+3099:\n%s", out_dec)

	// error_path must always return valid UTF-8 at every buffer length and on bad UTF-8 headers.
	src_jp := "[\"あいう\"]\n\"えおか\" = 01\n"
	doc_jp, errs_jp := parse(transmute([]u8)src_jp)
	defer destroy(&doc_jp)
	testing.expect_value(t, len(errs_jp), 1)
	for sz in 0 ..= 32 {
		p := error_path(buf[:sz], &doc_jp, errs_jp[0])
		testing.expectf(t, len(p) <= sz && utf8.valid_string(p), "invalid UTF-8 from error_path at size %d: %q", sz, p)
	}

	src_bad_hdr := "[\xff]\nx = 01\n"
	doc_bh, errs_bh := parse(transmute([]u8)src_bad_hdr, Options{recover = true})
	defer destroy(&doc_bh)
	testing.expect_value(t, len(errs_bh), 2)
	p_bh := error_path(buf[:], &doc_bh, errs_bh[1])
	testing.expect(t, utf8.valid_string(p_bh) && strings.contains(p_bh, "\xef\xbf\xbd"))

	// error_path with > 64 nested brackets (e.g. 90 nested arrays) must produce exact path.
	b: strings.Builder
	strings.builder_init(&b)
	defer strings.builder_destroy(&b)
	strings.write_string(&b, "a = ")
	for _ in 0 ..< 90 {
		strings.write_byte(&b, '[')
	}
	strings.write_string(&b, "01")
	for _ in 0 ..< 90 {
		strings.write_byte(&b, ']')
	}
	doc_deep, errs_deep := parse(b.buf[:])
	defer destroy(&doc_deep)
	testing.expect_value(t, len(errs_deep), 1)
	p_deep := error_path(buf[:], &doc_deep, errs_deep[0])
	want_b: strings.Builder
	strings.builder_init(&want_b)
	defer strings.builder_destroy(&want_b)
	strings.write_byte(&want_b, 'a')
	for _ in 0 ..< 90 {
		strings.write_string(&want_b, "[0]")
	}
	testing.expect_value(t, p_deep, strings.to_string(want_b))
}

@(test)
test_locator_linear_on_long_line_and_exact :: proc(t: ^testing.T) {
	// Byte-by-byte equivalence against a fresh Locator across BOM, Japanese, CRLF, and bad UTF-8.
	sample := "\xef\xbb\xbf\"あ\" = \"日本\xff\"\r\nb = [1, 2, 3]\n"
	doc_s, _ := parse(transmute([]u8)sample)
	defer destroy(&doc_s)
	reuse: Locator
	for off in 0 ..= len(sample) {
		fresh: Locator
		a := locate(&reuse, &doc_s, off)
		b := locate(&fresh, &doc_s, off)
		testing.expectf(t, a == b, "offset %d: reuse=%v fresh=%v", off, a, b)
	}

	// 40,000 elements on a single line must be O(N), not quadratic.
	b: strings.Builder
	strings.builder_init(&b)
	defer strings.builder_destroy(&b)
	strings.write_string(&b, "a = [")
	for i in 0 ..< 40_000 {
		if i > 0 {
			strings.write_byte(&b, ',')
		}
		strings.write_byte(&b, '1')
	}
	strings.write_string(&b, "]\n")
	doc, errs := parse(b.buf[:])
	defer destroy(&doc)
	testing.expect_value(t, len(errs), 0)

	arr, ok := get_array(root(&doc), "a")
	testing.expect(t, ok)
	start := time.tick_now()
	l: Locator
	it := iterate(arr)
	last_col := 0
	for e in next(&it) {
		loc := locate(&l, &doc, value_offset(e.value))
		testing.expect(t, loc.line == 1 && loc.column > last_col)
		last_col = loc.column
	}
	elapsed := time.tick_since(start)
	testing.expectf(t, time.duration_seconds(elapsed) < 0.25, "Locator on 40k elements took too long: %v", elapsed)
}

@(test)
test_bad_bytes_in_error_positions :: proc(t: ^testing.T) {
	Case :: struct {
		name: string,
		src:  string,
		kind: Error_Kind,
	}
	cases := [?]Case{
		// Control_Character (0x01)
		{"ctrl after bare key space",      "a \x01= 1",             .Control_Character},
		{"ctrl after dotted key space",    "a.b \x01= 1",           .Control_Character},
		{"ctrl after quoted key",          "\"a\"\x01= 1",          .Control_Character},
		{"ctrl after quoted key space",    "\"a\" \x01= 1",         .Control_Character},
		{"ctrl in array after int",        "a = [1 \x01, 2]",       .Control_Character},
		{"ctrl in array after string",     "a = [\"x\" \x01, 2]",   .Control_Character},
		{"ctrl in inline after int",       "a = {b = 1 \x01}",      .Control_Character},
		{"ctrl in inline after string",    "a = {b = \"x\"\x01}",   .Control_Character},
		{"ctrl in inline after key",       "a = {b \x01= 1}",       .Control_Character},
		{"ctrl in header after key",       "[a \x01]",              .Control_Character},
		{"ctrl in header after quoted",    "[\"a\"\x01]",           .Control_Character},
		{"ctrl in aot between brackets",   "[[a]\x01]",             .Control_Character},
		{"ctrl after hex int",             "a = 0x1\x01",           .Control_Character},
		{"ctrl after true",                "a = true\x01",          .Control_Character},
		{"ctrl after +inf",                "a = +inf\x01",          .Control_Character},
		{"ctrl after date",                "a = 2024-01-01\x01",    .Control_Character},
		{"ctrl after datetime",            "a = 2024-01-01T07:30:00\x01", .Control_Character},
		{"ctrl after time",                "a = 07:30\x01",         .Control_Character},
		{"ctrl after word",                "a = x\x01",             .Control_Character},

		// Invalid_UTF8 (0xFF)
		{"utf8 after bare key space",      "a \xff= 1",             .Invalid_UTF8},
		{"utf8 after dotted key space",    "a.b \xff= 1",           .Invalid_UTF8},
		{"utf8 after quoted key",          "\"a\"\xff= 1",          .Invalid_UTF8},
		{"utf8 after quoted key space",    "\"a\" \xff= 1",         .Invalid_UTF8},
		{"utf8 in array after int",        "a = [1 \xff, 2]",       .Invalid_UTF8},
		{"utf8 in array after string",     "a = [\"x\" \xff, 2]",   .Invalid_UTF8},
		{"utf8 in inline after int",       "a = {b = 1 \xff}",      .Invalid_UTF8},
		{"utf8 in inline after string",    "a = {b = \"x\"\xff}",   .Invalid_UTF8},
		{"utf8 in inline after key",       "a = {b \xff= 1}",       .Invalid_UTF8},
		{"utf8 in header after key",       "[a \xff]",              .Invalid_UTF8},
		{"utf8 in header after quoted",    "[\"a\"\xff]",           .Invalid_UTF8},
		{"utf8 in aot between brackets",   "[[a]\xff]",             .Invalid_UTF8},
		{"utf8 after hex int",             "a = 0x1\xff",           .Invalid_UTF8},
		{"utf8 after true",                "a = true\xff",          .Invalid_UTF8},
		{"utf8 after date",                "a = 2024-01-01\xff",    .Invalid_UTF8},
		{"utf8 after time",                "a = 07:30\xff",         .Invalid_UTF8},
		{"utf8 after word",                "a = x\xff",             .Invalid_UTF8},

		// Misplaced_BOM (EF BB BF)
		{"bom after bare key space",       "a \xef\xbb\xbf= 1",           .Misplaced_BOM},
		{"bom attached to bare key",       "a\xef\xbb\xbf = 1",           .Misplaced_BOM},
		{"bom after dotted key space",     "a.b \xef\xbb\xbf= 1",         .Misplaced_BOM},
		{"bom after quoted key",           "\"a\"\xef\xbb\xbf= 1",        .Misplaced_BOM},
		{"bom after quoted key space",     "\"a\" \xef\xbb\xbf= 1",       .Misplaced_BOM},
		{"bom in array after int space",   "a = [1 \xef\xbb\xbf, 2]",     .Misplaced_BOM},
		{"bom in array after int",         "a = [1\xef\xbb\xbf, 2]",      .Misplaced_BOM},
		{"bom in array after string",      "a = [\"x\" \xef\xbb\xbf, 2]", .Misplaced_BOM},
		{"bom in inline after int",        "a = {b = 1 \xef\xbb\xbf}",    .Misplaced_BOM},
		{"bom in inline after string",     "a = {b = \"x\"\xef\xbb\xbf}", .Misplaced_BOM},
		{"bom in inline after key",        "a = {b \xef\xbb\xbf= 1}",     .Misplaced_BOM},
		{"bom in header after key space",  "[a \xef\xbb\xbf]",            .Misplaced_BOM},
		{"bom in header after key",        "[a\xef\xbb\xbf]",             .Misplaced_BOM},
		{"bom in header after quoted",     "[\"a\"\xef\xbb\xbf]",         .Misplaced_BOM},
		{"bom in aot between brackets",    "[[a]\xef\xbb\xbf]",           .Misplaced_BOM},
		{"bom after int",                  "a = 1\xef\xbb\xbf",           .Misplaced_BOM},
		{"bom after hex int",              "a = 0x1\xef\xbb\xbf",         .Misplaced_BOM},
		{"bom after float",                "a = 1.5\xef\xbb\xbf",         .Misplaced_BOM},
		{"bom after true",                 "a = true\xef\xbb\xbf",        .Misplaced_BOM},
		{"bom after date",                 "a = 2024-01-01\xef\xbb\xbf",  .Misplaced_BOM},
		{"bom after time",                 "a = 07:30\xef\xbb\xbf",       .Misplaced_BOM},
		{"bom after word",                 "a = x\xef\xbb\xbf",           .Misplaced_BOM},

		// Bare_Carriage_Return (\r without \n)
		{"cr after bare key space",        "a \r= 1",               .Bare_Carriage_Return},
		{"cr attached to bare key",        "a\r = 1",               .Bare_Carriage_Return},
		{"cr after dotted key space",      "a.b \r= 1",             .Bare_Carriage_Return},
		{"cr after quoted key",            "\"a\"\r= 1",            .Bare_Carriage_Return},
		{"cr after quoted key space",      "\"a\" \r= 1",           .Bare_Carriage_Return},
		{"cr in inline after key",         "a = {b \r= 1}",         .Bare_Carriage_Return},
		{"cr in header after key space",   "[a \r]",                .Bare_Carriage_Return},
		{"cr in header after key",         "[a\r]",                 .Bare_Carriage_Return},
		{"cr in header after quoted",      "[\"a\"\r]",             .Bare_Carriage_Return},
		{"cr in aot between brackets",     "[[a]\r]",               .Bare_Carriage_Return},
		{"cr after word",                  "a = x\r",               .Bare_Carriage_Return},

		// Normal CRLF must NOT be misclassified as Bare_Carriage_Return
		{"crlf after key",                 "a\r\n= 1",              .Missing_Equals},
		{"crlf unclosed header",           "[a\r\n",                .Unclosed_Header},
		{"crlf unquoted value",            "a = x\r\n",             .Unquoted_Value},

		// Bad bytes inside numbers, dates, times, offsets, and escapes (review round 7 L1)
		{"ctrl after minus",               "a = -\x011",                      .Control_Character},
		{"utf8 after minus inf",           "a = -\xffinf",                    .Invalid_UTF8},
		{"bom in signed inf",              "a = -i\xef\xbb\xbfnf",            .Misplaced_BOM},
		{"cr in signed inf",               "a = -in\rf",                      .Bare_Carriage_Return},
		{"ctrl after 0x",                  "a = 0x\x011f",                    .Control_Character},
		{"utf8 after 0x",                  "a = 0x\xff1f",                    .Invalid_UTF8},
		{"bom after 0x",                   "a = 0x\xef\xbb\xbf1f",            .Misplaced_BOM},
		{"cr after 0x",                    "a = 0x\r1f",                      .Bare_Carriage_Return},
		{"ctrl after underscore",          "a = 1_\x01000",                   .Control_Character},
		{"utf8 after fraction dot",        "a = 1.\xff5",                     .Invalid_UTF8},
		{"bom after exponent e",           "a = 1e\xef\xbb\xbf5",             .Misplaced_BOM},
		{"cr after leading zero time",     "a = 07\r:30",                     .Bare_Carriage_Return},
		{"ctrl in date month",             "a = 2024-\x0101-01",              .Control_Character},
		{"utf8 in date day",               "a = 2024-01-\xff01",              .Invalid_UTF8},
		{"bom in time hour",               "a = 2024-01-01T\xef\xbb\xbf07:30:00Z", .Misplaced_BOM},
		{"cr in time minute",              "a = 07:\r30",                     .Bare_Carriage_Return},
		{"ctrl in time second",            "a = 07:30:\x0115",                .Control_Character},
		{"utf8 in time fraction",          "a = 07:30:15.\xff5",              .Invalid_UTF8},
		{"ctrl in offset hour",            "a = 2024-01-01T07:30:00+\x0109:00", .Control_Character},
		{"utf8 in offset minute",          "a = 2024-01-01T07:30:00+09:\xff00", .Invalid_UTF8},
		{"ctrl in escape",                 "\"k\\\x01n\" = 1",                .Control_Character_In_String},
		{"del in escape",                  "\"k\\\x7fn\" = 1",                .Control_Character_In_String},
		{"cr in escape",                   "\"k\\\rn\" = 1",                  .Bare_Carriage_Return},
		{"utf8 in escape",                 "\"k\\\xffn\" = 1",                .Invalid_UTF8},
		{"bom in escape stays unknown",    "\"k\\\xef\xbb\xbfn\" = 1",        .Unknown_Escape},
		{"crlf in escape stays unknown",   "\"k\\\r\nn\" = 1",                .Unknown_Escape},
	}

	buf: [512]u8
	for c in cases {
		doc, errs := parse(transmute([]u8)c.src)
		testing.expectf(t, len(errs) == 1, "%s: expected 1 error, got %d", c.name, len(errs))
		if len(errs) == 1 {
			testing.expectf(t, errs[0].kind == c.kind, "%s: got %v, want %v", c.name, errs[0].kind, c.kind)
			out := format_error(buf[:], &doc, errs[0])
			testing.expectf(t, utf8.valid_string(out), "%s: invalid UTF-8 in formatted error", c.name)
			if c.kind != .Unknown_Escape {
				testing.expectf(t, !strings.contains(out, "\xef\xbb\xbf"), "%s: invisible BOM leaked into formatted error", c.name)
			}
		}
		destroy(&doc)
	}

	// Verify exact byte ranges for bad bytes in escapes (at esc_pos + 1).
	{
		src := "\"k\\\x01n\" = 1"
		doc, errs := parse(transmute([]u8)src)
		defer destroy(&doc)
		testing.expect(t, len(errs) == 1 && errs[0].kind == .Control_Character_In_String)
		testing.expect(t, errs[0].start == 3 && errs[0].end == 4)
	}
	{
		src := "\"k\\\rn\" = 1"
		doc, errs := parse(transmute([]u8)src)
		defer destroy(&doc)
		testing.expect(t, len(errs) == 1 && errs[0].kind == .Bare_Carriage_Return)
		testing.expect(t, errs[0].start == 3 && errs[0].end == 4)
	}

	// Quoted key followed by extra token before '=' should not suggest quoting spaces.
	{
		src := "\"a\" b = 1\n"
		doc, errs := parse(transmute([]u8)src)
		defer destroy(&doc)
		testing.expect(t, len(errs) == 1 && errs[0].kind == .Missing_Equals)
		out := format_error(buf[:], &doc, errs[0])
		testing.expectf(t, !strings.contains(out, "quote keys that contain spaces"), "unexpected hint for already-quoted key:\n%s", out)
	}
}
