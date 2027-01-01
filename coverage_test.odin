#+test
package toml

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"
import "core:testing"
import "core:unicode/utf8"

@(private = "file")
Cov_Fail_Allocator :: struct {
	backing:  runtime.Allocator,
	fail_at:  int,
	count:    int,
	did_fail: bool,
}

@(private = "file")
cov_fail_alloc_proc :: proc(
	allocator_data: rawptr,
	mode: runtime.Allocator_Mode,
	size, alignment: int,
	old_memory: rawptr,
	old_size: int,
	location := #caller_location,
) -> ([]byte, runtime.Allocator_Error) {
	f := (^Cov_Fail_Allocator)(allocator_data)
	switch mode {
	case .Alloc, .Alloc_Non_Zeroed, .Resize, .Resize_Non_Zeroed:
		f.count += 1
		if f.fail_at > 0 && f.count == f.fail_at {
			f.did_fail = true
			return nil, .Out_Of_Memory
		}
	case .Free, .Free_All, .Query_Features, .Query_Info:
	}
	return f.backing.procedure(f.backing.data, mode, size, alignment, old_memory, old_size, location)
}

@(test)
test_access_and_options_edge_cases :: proc(t: ^testing.T) {
	// Options clamping at hard caps, empty parse_copy, Too_Large in parse_copy/parse_owned, nil guards.
	opts := normalize_options(Options{
		max_size   = HARD_MAX_SIZE + 999,
		max_depth  = HARD_MAX_DEPTH + 999,
		max_errors = HARD_MAX_ERRORS + 999,
	})
	testing.expect_value(t, opts.max_size, HARD_MAX_SIZE)
	testing.expect_value(t, opts.max_depth, HARD_MAX_DEPTH)
	testing.expect_value(t, opts.max_errors, HARD_MAX_ERRORS)

	testing.expect_value(t, incomplete(nil), false)
	destroy(nil)

	{
		doc, errs := parse_copy(nil)
		defer destroy(&doc)
		testing.expect_value(t, len(errs), 0)
		testing.expect_value(t, length(root(&doc)), 0)
	}
	{
		s := "a = 12345"
		doc, errs := parse_copy(transmute([]u8)s, Options{max_size = 2})
		defer destroy(&doc)
		testing.expect(t, len(errs) == 1 && errs[0].kind == .Too_Large)
	}
	{
		buf, _ := make([]u8, 8)
		copy(buf, "a = 1234")
		doc, errs := parse_owned(buf, Options{max_size = 2})
		defer destroy(&doc)
		testing.expect(t, len(errs) == 1 && errs[0].kind == .Too_Large)
	}

	// Accessors: wrong types, missing keys, invalid indices, scalar length, number_text, iterate/next, locate bounds.
	src := "s = \"hi\"\ni = 42\nf = 1.5\nb = false\nd = 2024-01-01\narr = [1, 2]\nempty_a = []\nempty_t = {}\n"
	doc, errs := parse(transmute([]u8)src)
	defer destroy(&doc)
	testing.expect_value(t, len(errs), 0)

	r := root(&doc)
	z := Value{}
	_, ok_lz := lookup(z, "s")
	testing.expect(t, !ok_lz)
	_, ok_str_on_arr := lookup(r, "arr", "key")
	testing.expect(t, !ok_str_on_arr)
	_, ok_int_on_tbl := lookup(r, 0)
	testing.expect(t, !ok_int_on_tbl)
	_, ok_neg := lookup(r, "arr", -1)
	testing.expect(t, !ok_neg)
	_, ok_oob := lookup(r, "arr", 99)
	testing.expect(t, !ok_oob)

	vi, _ := lookup(r, "i")
	testing.expect_value(t, length(vi), 0)
	testing.expect(t, key_location(vi).line == 2)
	testing.expect(t, value_location(vi).line == 2)

	_, ok_gs1 := get_string(r, "missing")
	_, ok_gs2 := get_string(r, "i")
	testing.expect(t, !ok_gs1 && !ok_gs2)

	_, ok_gi1 := get_int(r, "missing")
	_, ok_gi2 := get_int(r, "s")
	testing.expect(t, !ok_gi1 && !ok_gi2)

	_, ok_gf1 := get_float(r, "missing")
	testing.expect(t, !ok_gf1)

	_, ok_gb1 := get_bool(r, "missing")
	_, ok_gb2 := get_bool(r, "s")
	testing.expect(t, !ok_gb1 && !ok_gb2)

	_, ok_gd1 := get_date_time(r, "missing")
	_, ok_gd2 := get_date_time(r, "s")
	testing.expect(t, !ok_gd1 && !ok_gd2)

	_, ok_gt := get_table(r, "s")
	_, ok_ga := get_array(r, "s")
	testing.expect(t, !ok_gt && !ok_ga)

	nt_i, ok_nti := number_text(vi)
	testing.expect(t, ok_nti && nt_i == "42")
	vs, _ := lookup(r, "s")
	_, ok_nts := number_text(vs)
	_, ok_ntz := number_text(z)
	testing.expect(t, !ok_nts && !ok_ntz)

	it_z := iterate(z)
	_, ok_nz := next(&it_z)
	_, ok_nn := next(nil)
	it_s := iterate(vs)
	_, ok_ns := next(&it_s)
	ea, _ := lookup(r, "empty_a")
	it_ea := iterate(ea)
	_, ok_nea := next(&it_ea)
	testing.expect(t, !ok_nz && !ok_nn && !ok_ns && !ok_nea)

	l: Locator
	testing.expect_value(t, locate(&l, nil, 0), Location{})
	testing.expect_value(t, locate(&l, &doc, -1), Location{})
	testing.expect_value(t, locate(&l, &doc, len(src) + 1), Location{})
	testing.expect_value(t, locate_offset(&l, transmute([]u8)src, -5).offset, 0)
	testing.expect_value(t, locate_offset(&l, transmute([]u8)src, len(src) + 5).offset, len(src))
}

@(test)
test_parse_file_edge_cases :: proc(t: ^testing.T) {
	tmp_dir, dir_err := os.make_directory_temp("", "odin-toml-file-*", context.temp_allocator)
	testing.expect(t, dir_err == nil)
	defer os.remove_all(tmp_dir)

	// 1. Empty file
	empty_path := fmt.tprintf("%s/empty.toml", tmp_dir)
	testing.expect(t, os.write_entire_file(empty_path, "") == nil)
	{
		doc, errs := parse_file(empty_path)
		defer destroy(&doc)
		testing.expect_value(t, len(errs), 0)
		testing.expect_value(t, length(root(&doc)), 0)
	}

	// 2. File larger than max_size -> Too_Large
	normal_path := fmt.tprintf("%s/normal.toml", tmp_dir)
	testing.expect(t, os.write_entire_file(normal_path, "a = 123456\n") == nil)
	{
		doc, errs := parse_file(normal_path, Options{max_size = 4})
		defer destroy(&doc)
		testing.expect(t, len(errs) == 1 && errs[0].kind == .Too_Large)
	}

	// 3. Reading a directory fails os.read with non-EOF error and frees buffer cleanly
	{
		doc, errs := parse_file(tmp_dir)
		defer destroy(&doc)
		testing.expect(t, len(errs) == 1 && errs[0].kind == .File_Unreadable)
	}

	// 4. Seeked file handle: file_size > remaining readable bytes -> hits io.Error.EOF break cleanly
	{
		f, oerr := os.open(normal_path)
		testing.expect(t, oerr == nil)
		_, serr := os.seek(f, 4, .Start) // skips "a = ", leaves "123456\n"
		testing.expect(t, serr == nil)
		doc, errs := parse_open_file(f, Options{}, context.allocator)
		defer destroy(&doc)
		testing.expect(t, len(errs) == 1)
	}

	// 5. Nil file handle -> os.file_size fails cleanly without UAF -> File_Unreadable
	{
		doc, errs := parse_open_file(nil, Options{}, context.allocator)
		defer destroy(&doc)
		testing.expect(t, len(errs) == 1 && errs[0].kind == .File_Unreadable)
	}
}

@(test)
test_format_hints_and_error_paths_comprehensive :: proc(t: ^testing.T) {
	Hint_Case :: struct {
		src:          string,
		ver:          Version,
		want_contain: string,
	}
	hint_cases := [?]Hint_Case{
		// Invalid_Bare_Key_Character hints
		{"「k」 = 1\n",                        .V1_1, "use straight quotes"},
		{"＂k＂ = 1\n",                        .V1_1, "use straight quotes"},
		{"　k = 1\n",                          .V1_1, "replace full-width space"},
		{"：k = 1\n",                          .V1_1, "full-width \"：\""},
		{"k\"x = 1\n",                         .V1_1, "write 'k\"x' = 1"},
		{"k\"'x = 1\n",                        .V1_1, "wrap the key in quotes"},
		{"abcdefghijklmnopqrstuvwxyz01234567! = 1\n", .V1_1, "wrap the key in quotes"},
		{"! = 1\n",                            .V1_1, "write \"!\" = 1"},
		{"!\n",                                .V1_1, "wrap the key in quotes"},
		{"k\"x = " + "123456789012345678901234567890123456789012345\n", .V1_1, "write 'k\"x'"},
		{"よろ = " + "123456789012345678901234567890123456789012345\n", .V1_1, "write \"よろ\""},

		// Missing_Equals hints (including inline table, long key, key with quote, comment before =)
		{"a = { my key = 1 }\n",               .V1_1, "write \"my key\" = 1"},
		{"a = { x = 1, my key = 2 }\n",        .V1_1, "write \"my key\" = 2"},
		{"my very very very long unquoted key name = 1\n", .V1_1, "quote keys that contain spaces"},
		{"my \\ key = 1\n",                    .V1_1, "quote keys that contain spaces"},
		{"a b # = 1\n",                        .V1_1, "error: expected \"=\""},

		// Unquoted_Value hints
		{"a = 　hi\n",                         .V1_1, "replace full-width space"},
		{"a = ，1\n",                          .V1_1, "full-width comma"},
		{"a = x\"'y\n",                        .V1_1, "wrap string values in quotes"},
		{"a = abcdefghijklmnopqrstuvwxyz0123456789\n", .V1_1, "wrap string values in quotes"},

		// Wrong_Case_Keyword hints
		{"a = False\n",                        .V1_1, "write false"},
		{"a = Inf\n",                          .V1_1, "write inf"},
		{"a = +Inf\n",                         .V1_1, "write inf"},
		{"a = -Inf\n",                         .V1_1, "write -inf"},
		{"a = NaN\n",                          .V1_1, "write nan"},
		{"a = +NaN\n",                         .V1_1, "write nan"},
		{"a = -NaN\n",                         .V1_1, "write -nan"},

		// Missing_Comma / Invalid_Digit / Text_After_Value hints
		{"a = [1、2]\n",                       .V1_1, "full-width comma"},
		{"a = 1，2\n",                         .V1_1, "full-width comma"},
		{"a = \"x\"　2\n",                     .V1_1, "replace full-width space"},
		{"a = \"x\"，2\n",                     .V1_1, "full-width comma"},
		{"a = 1abc\n",                         .V1_1, "error: invalid digit"},
	}

	buf: [1024]u8
	for c in hint_cases {
		doc, errs := parse(transmute([]u8)c.src, Options{version = c.ver})
		testing.expectf(t, len(errs) == 1, "%q: expected 1 error, got %d", c.src, len(errs))
		if len(errs) == 1 {
			out := format_error(buf[:], &doc, errs[0])
			testing.expectf(t, strings.contains(out, c.want_contain), "%q:\nGOT:\n%s\nWANT: %s", c.src, out, c.want_contain)
		}
		destroy(&doc)
	}

	// format_error: 2-digit line number (int_digits >= 10), BOM on line 1, CRLF, synthetic line=0,
	// long line with mark near start (right cut only) and near end (left cut only).
	{
		src := "\n\n\n\n\n\n\n\n\n\n\n\na = 01\r\n"
		doc, errs := parse(transmute([]u8)src)
		defer destroy(&doc)
		testing.expect(t, len(errs) == 1 && errs[0].line == 13)
		out := format_error(buf[:], &doc, errs[0])
		testing.expect(t, strings.contains(out, "13:5: error:"))
		e0 := errs[0]
		e0.line = 0
		e0.column = 0
		out0 := format_error(buf[:], &doc, e0)
		testing.expect(t, out0 == out)
	}
	{
		src := "\xef\xbb\xbfa = 01\n"
		doc, errs := parse(transmute([]u8)src)
		defer destroy(&doc)
		testing.expect(t, len(errs) == 1)
		out := format_error(buf[:], &doc, errs[0])
		testing.expect(t, strings.contains(out, "1:5: error:"))
	}
	{
		// Long line, mark near start (right_cut only)
		sb := strings.builder_make()
		defer strings.builder_destroy(&sb)
		strings.write_string(&sb, "a = [BAD")
		for _ in 0 ..< 40 {
			strings.write_string(&sb, ", 12345")
		}
		strings.write_string(&sb, "]\n")
		doc, errs := parse(sb.buf[:])
		defer destroy(&doc)
		testing.expect_value(t, len(errs), 1)
		out := format_error(buf[:], &doc, errs[0])
		testing.expect(t, strings.contains(out, "..."))
	}
	{
		// Long line, mark near end (left_cut only)
		sb := strings.builder_make()
		defer strings.builder_destroy(&sb)
		strings.write_string(&sb, "a = [")
		for _ in 0 ..< 40 {
			strings.write_string(&sb, "12345, ")
		}
		strings.write_string(&sb, "BAD]\n")
		doc, errs := parse(sb.buf[:])
		defer destroy(&doc)
		testing.expect_value(t, len(errs), 1)
		out := format_error(buf[:], &doc, errs[0])
		testing.expect(t, strings.contains(out, "...") && strings.contains(out, "BAD"))
	}

	// error_path: header dotted keys, AOT second element, escaped special key chars, empty key,
	// inline table with comments, multiline strings, nested arrays/inline tables, closing brackets.
	Path_Case :: struct {
		src:  string,
		want: string,
	}
	path_cases := [?]Path_Case{
		{"[a.b.c\n",                                                 "a.b.c"},
		{"[[a.b]\n",                                                 "a.b"},
		{"[[items]]\nx = 1\n[[items]]\ny = 01\n",                    "items[1].y"},
		{"\"\" = 01\n",                                              "\"\""},
		{"[\"a\\\"b\\\\c\\nd\\re\\tf\"]\nx = 01\n",                  "\"a\\\"b\\\\c\\nd\\re\\tf\".x"},
		{"a = {\n  # c\n  \"k\\\"1\".b = [\"s\\\"t\", '''ml\n''', \"\"\"m\\\"l\n\"\"\", { p = 1 }, 01]\n}\n", "a.\"k\\\\\\\"1\".b[4]"},
		{"a = [{x = 1}, {y = [1, 2], z = 01}]\n",                    "a[1].z"},
		{"a = 'x'\n\"b\" = 1\n",                                     ""},
	}
	pbuf: [256]u8
	for pc in path_cases {
		doc, errs := parse(transmute([]u8)pc.src)
		if pc.want != "" {
			testing.expectf(t, len(errs) == 1, "%q: expected 1 error", pc.src)
			if len(errs) == 1 {
				got := error_path(pbuf[:], &doc, errs[0])
				testing.expectf(t, got == pc.want, "%q: path=%q want=%q", pc.src, got, pc.want)
				_ = error_details(&doc, errs[0])
			}
		}
		destroy(&doc)
	}

	// found_slice edge cases (empty range at EOF, LF, CRLF, UTF-8, bad UTF-8, delimiter)
	testing.expect_value(t, found_slice(transmute([]u8)string("abc"), 3, 3), "end of file")
	testing.expect_value(t, found_slice(transmute([]u8)string("a\n"), 1, 1), "end of line")
	testing.expect_value(t, found_slice(transmute([]u8)string("a\r\n"), 1, 1), "end of line")
	testing.expect_value(t, found_slice(transmute([]u8)string("あ="), 0, 0), "あ")
	testing.expect_value(t, found_slice(transmute([]u8)string("a\xff"), 0, 0), "a")
	testing.expect_value(t, found_slice(transmute([]u8)string("\xff"), 0, 0), "\xff")
	testing.expect_value(t, found_slice(transmute([]u8)string("=1"), 0, 0), "=")
	testing.expect_value(t, found_slice(transmute([]u8)string("aあ=1"), 0, 0), "aあ")
}

@(test)
test_text_header_resync_edge_branches :: proc(t: ^testing.T) {
	// 1. OOM inside every decode_escape arm and multiline basic string escape buffer.
	esc_inputs := [?]string{
		"a = \"\\b\"\n",
		"a = \"\\t\"\n",
		"a = \"\\n\"\n",
		"a = \"\\f\"\n",
		"a = \"\\r\"\n",
		"a = \"\\\"\"\n",
		"a = \"\\\\\"\n",
		"a = \"\\e\"\n",
		"a = \"\\x41\"\n",
		"a = \"\\u0041\"\n",
		"a = \"\\U00000041\"\n",
		"a = \"x\\n\"\n",
		"a = \"\"\"x\\ny\"\"\"\n",
		"\"k\\n\" = 1\n",
		"a = \"\\x41\" + 1\n",
	}
	for src in esc_inputs {
		track: mem.Tracking_Allocator
		mem.tracking_allocator_init(&track, runtime.default_allocator())
		fa := Cov_Fail_Allocator{backing = mem.tracking_allocator(&track), fail_at = 2}
		alloc := runtime.Allocator{procedure = cov_fail_alloc_proc, data = &fa}
		doc, errs := parse(transmute([]u8)src, Options{}, alloc)
		testing.expect(t, fa.did_fail && len(errs) == 1 && errs[0].kind == .Out_Of_Memory)
		destroy(&doc)
		testing.expect_value(t, len(track.allocation_map), 0)
		mem.tracking_allocator_destroy(&track)
	}

	// 2. Multiline basic & literal string edge cases, key part bad tails, read_hex_escape EOF.
	str_cases := [?]struct {
		src:  string,
		kind: Error_Kind,
	}{
		{"a = \"\"\"\r\nx\ry\"\"\"\n",         .Bare_Carriage_Return},
		{"a = \"\"\"x\\\r\n \r\n\ry\"\"\"\n",  .Bare_Carriage_Return},
		{"a = \"\"\"x\\ \ry\"\"\"\n",          .Bare_Carriage_Return},
		{"a = \"\"\"x\\ \xff\"\"\"\n",         .Invalid_UTF8},
		{"a = \"\"\"x\\ あ\"\"\"\n",           .Text_After_Line_Ending_Backslash},
		{"a = \"\"\"x\\ ",                     .Unclosed_Multiline_Basic_String},
		{"a = \"\"\"x\\\ry\"\"\"\n",           .Bare_Carriage_Return},
		{"a = \"\"\"x\xff\"\"\"\n",            .Invalid_UTF8},
		{"a = \"\"\"x\x01\"\"\"\n",            .Control_Character_In_String},
		{"a = '''\r\nx\ry'''\n",               .Bare_Carriage_Return},
		{"a = '''x\xff'''\n",                  .Invalid_UTF8},
		{"a = '''x\x01'''\n",                  .Control_Character_In_String},
		{"a = \"\\u12",                        .Short_Hex_Escape},
		{"a = \"x\r\n",                        .Unclosed_Basic_String},
		{"a = \"x\ry\"\n",                     .Bare_Carriage_Return},
		{"a = \"x\\n\xff\"\n",                 .Invalid_UTF8},
		{"a = \"x\\n",                         .Unclosed_Basic_String},
		{"'''k''' = 1\n",                      .Multiline_String_As_Key},
		{"a\x01 = 1\n",                        .Control_Character},
		{"a\r = 1\n",                          .Bare_Carriage_Return},
		{"a\xff = 1\n",                        .Invalid_UTF8},
		{"aよろ = 1\n",                        .Invalid_Bare_Key_Character},
		{"\r\n= 1\n",                          .Missing_Key},
		{"\r = 1\n",                           .Bare_Carriage_Return},
		{"\xff = 1\n",                         .Invalid_UTF8},
		{"＝ = 1\n",                           .Invalid_Bare_Key_Character},
		{"aよろ\xff = 1\n",                    .Invalid_Bare_Key_Character},
		{"aよろ\x01 = 1\n",                    .Invalid_Bare_Key_Character},
	}
	for sc in str_cases {
		doc, errs := parse(transmute([]u8)sc.src)
		testing.expectf(t, len(errs) == 1 && errs[0].kind == sc.kind, "%q: got %v want %v", sc.src, errs, sc.kind)
		destroy(&doc)
	}
	// Valid CRLF multiline strings
	for valid_ml in ([2]string{"a = \"\"\"\r\nhello\\\r\n  world\"\"\"\n", "a = '''\r\nhello'''\n"}) {
		doc, errs := parse(transmute([]u8)valid_ml)
		testing.expect_value(t, len(errs), 0)
		destroy(&doc)
	}

	// 3. Header depth, unclosed AOT, OOM in header, and make_bad_header_table edge cases.
	hdr_cases := [?]struct {
		src:       string,
		max_depth: int,
		kind:      Error_Kind,
	}{
		{"[a.b.c]\n",          2, .Too_Deep},
		{"[a.b.c.d]\n",        2, .Too_Deep},
		{"[[a.b]]\n",          2, .Too_Deep},
		{"[[a]]\n[[a.b]]\n",   3, .Too_Deep},
		{"[[a]]\n[a.b.c]\n",   3, .Too_Deep},
		{"[[a\n",              0, .Unclosed_Header},
		{"[[a \x01",           0, .Control_Character},
		{"[[a]\n",             0, .Unclosed_Header},
		{"a = 1\n[[a]]\n",     0, .Key_Is_Not_Table},
	}
	for hc in hdr_cases {
		doc, errs := parse(transmute([]u8)hc.src, Options{max_depth = hc.max_depth})
		testing.expectf(t, len(errs) == 1 && errs[0].kind == hc.kind, "%q: got %v want %v", hc.src, errs, hc.kind)
		destroy(&doc)
	}

	// OOM during header allocation (prefix grow_nodes, reserve_nodes, add_child_node build_table_index, bad_header).
	{
		sb_tbl := strings.builder_make()
		defer strings.builder_destroy(&sb_tbl)
		sb_aot := strings.builder_make()
		defer strings.builder_destroy(&sb_aot)
		for i in 0 ..< 40 {
			fmt.sbprintf(&sb_tbl, "[t%d]\n", i)
			fmt.sbprintf(&sb_aot, "[[a%d]]\n", i)
		}
		sb_bad := strings.builder_make()
		defer strings.builder_destroy(&sb_bad)
		for i in 0 ..< 40 {
			fmt.sbprintf(&sb_bad, "k%d=1\n", i)
		}
		strings.write_string(&sb_bad, "[bad\n")
		for hdr_src in ([5]string{
			"[a.b.c.d.e]\n",
			"[[arr]]\n[[arr]]\n",
			strings.to_string(sb_tbl),
			strings.to_string(sb_aot),
			strings.to_string(sb_bad),
		}) {
			for fail_at in 1 ..= 4 {
				track: mem.Tracking_Allocator
				mem.tracking_allocator_init(&track, runtime.default_allocator())
				fa := Cov_Fail_Allocator{backing = mem.tracking_allocator(&track), fail_at = fail_at}
				alloc := runtime.Allocator{procedure = cov_fail_alloc_proc, data = &fa}
				doc, errs := parse(transmute([]u8)hdr_src, Options{recover = true}, alloc)
				if fa.did_fail {
					testing.expect(t, len(errs) == 1 && errs[0].kind == .Out_Of_Memory)
				}
				destroy(&doc)
				testing.expect_value(t, len(track.allocation_map), 0)
				mem.tracking_allocator_destroy(&track)
				if !fa.did_fail {
					break
				}
			}
		}
	}

	// 4. Recovery: bad header variants (AOT, quoted escape, literal quote, comment, CR, EOF) + resync quoted/header lines.
	rec_docs := [?]string{
		"[[bad header\nx = 1\n[ok]\ny = 2\n",
		"[\"q\\\"k\" bad\nx = 1\n[ok]\ny = 2\n",
		"['lit' bad # c\nx = 1\n[ok]\ny = 2\n",
		"[  bad  \r\nx = 1\n[ok]\ny = 2\n",
		"[bad_eof",
		"a = [\n  \"q\\\"k\" = 1\n",
		"a = [\n  'lk' = 1\n",
		"a = [\n  [[ \"h1\" . 'h2' ]] # comment\nx = 1\n",
		"a = [\n  [ \"val\" ]\n  k = 1\n",
		"a = [\n  [ 1, 2 ]\n  k = 1\n",
		"a = {\n  \"k1\" = 1\n  [sec]\n  b = 2\n",
	}
	pbuf: [256]u8
	for rd in rec_docs {
		doc, errs := parse(transmute([]u8)rd, Options{recover = true})
		testing.expectf(t, len(errs) >= 1, "expected errors for %q", rd)
		for e in errs {
			out := format_error(pbuf[:], &doc, e)
			testing.expect(t, utf8.valid_string(out))
			_ = error_path(pbuf[:], &doc, e)
		}
		destroy(&doc)
	}
}

@(test)
test_review_reachable_branches :: proc(t: ^testing.T) {
	// 1. Valid CRLF inside multiline literal string (text.odin:444).
	{
		src := "a = '''hello\r\nworld'''\nb = '''\r\nline1\r\nline2'''\n"
		doc, errs := parse(transmute([]u8)src)
		defer destroy(&doc)
		testing.expect_value(t, len(errs), 0)
		va, oka := get_string(root(&doc), "a")
		vb, okb := get_string(root(&doc), "b")
		testing.expect(t, oka && va == "hello\r\nworld")
		testing.expect(t, okb && vb == "line1\r\nline2")
	}

	// 2. Overflow of 0x/0o/0b prefixed integers above 64 bits (value.odin:583,603).
	for bad_pref in ([4]string{
		"a = 0x8000000000000000\n",
		"a = 0xFFFFFFFFFFFFFFFFF\n",
		"a = 0o10000000000000000000000\n",
		"a = 0b100000000000000000000000000000000000000000000000000000000000000000\n",
	}) {
		doc, errs := parse(transmute([]u8)bad_pref)
		testing.expectf(t, len(errs) == 1 && errs[0].kind == .Integer_Overflow, "%q: got %v", bad_pref, errs)
		destroy(&doc)
	}

	// 3. Text after a dotted key's value (read.odin:220).
	{
		src := "a.b = 1 x\n"
		doc, errs := parse(transmute([]u8)src)
		defer destroy(&doc)
		testing.expect(t, len(errs) == 1 && errs[0].kind == .Text_After_Value)
	}

	// 4. Escaped last key part in a dotted key (read.odin:247).
	{
		src := "a.\"\\u0062\" = 1\na.\"\\n\" = 2\n"
		doc, errs := parse(transmute([]u8)src)
		defer destroy(&doc)
		testing.expect_value(t, len(errs), 0)
		v1, ok1 := get_int(root(&doc), "a", "b")
		v2, ok2 := get_int(root(&doc), "a", "\n")
		_, bad_raw := lookup(root(&doc), "a", "\\u0062")
		testing.expect(t, ok1 && v1 == 1)
		testing.expect(t, ok2 && v2 == 2)
		testing.expect(t, !bad_raw)
	}

	// 5. '}' inside an array (value.odin:641,674).
	for bad_arr in ([2]string{"a = [}\n", "a = [1 }\n"}) {
		doc, errs := parse(transmute([]u8)bad_arr)
		testing.expectf(t, len(errs) == 1 && errs[0].kind == .Unclosed_Array, "%q: got %v", bad_arr, errs)
		destroy(&doc)
	}

	// 6. Valid local date and local date-time at exact EOF (datetime.odin:144,178).
	{
		src := "d = 2024-01-02"
		doc, errs := parse(transmute([]u8)src)
		defer destroy(&doc)
		testing.expect_value(t, len(errs), 0)
		dt, ok := get_date_time(root(&doc), "d")
		testing.expect(t, ok && dt.year == 2024 && dt.month == 1 && dt.day == 2)
	}
	{
		src := "d = 2024-01-02T03:04:05"
		doc, errs := parse(transmute([]u8)src)
		defer destroy(&doc)
		testing.expect_value(t, len(errs), 0)
		dt, ok := get_date_time(root(&doc), "d")
		testing.expect(t, ok && dt.year == 2024 && dt.month == 1 && dt.day == 2 && dt.hour == 3 && dt.minute == 4 && dt.second == 5)
	}

	// 7. Implicit table becomes dotted via mark_dotted_ancestors (read.odin:403, L3).
	{
		src := "[a.a.a]\n[a]\na.b = 1\n[a.a]\n"
		doc, errs := parse(transmute([]u8)src)
		defer destroy(&doc)
		testing.expect(t, len(errs) == 1 && errs[0].kind == .Table_Defined_By_Dotted_Key)
	}
	{
		src := "[a.a.a]\n[a]\na.b = 1\n"
		doc, errs := parse(transmute([]u8)src)
		defer destroy(&doc)
		testing.expect_value(t, len(errs), 0)
		v, ok := get_int(root(&doc), "a", "a", "b")
		testing.expect(t, ok && v == 1)
	}

	// A dotted key marks every implicit table on its way, not only the last one.
	{
		src := "[a.b.c.d]\n[a]\nb.c.x = 1\n[a.b]\n"
		for version in Version {
			doc, errs := parse(transmute([]u8)src, Options{version = version})
			defer destroy(&doc)
			testing.expect(t, len(errs) == 1 && errs[0].kind == .Table_Defined_By_Dotted_Key)
		}
	}

	// 8. Duplicate-table silent mode where p.i <= p.max_reached (read.odin:640).
	{
		src := "[t]\nk = 1\n[t]\na = \"\"\"\nk = 2\nb = \"\"\"hello\"\"\"\n"
		doc, errs := parse(transmute([]u8)src, Options{recover = true})
		defer destroy(&doc)
		testing.expect(t, len(errs) >= 2 && errs[0].kind == .Duplicate_Table)
		vk, okk := get_int(root(&doc), "t", "k")
		vb, okb := get_string(root(&doc), "t", "b")
		testing.expect(t, okk && vk == 1)
		testing.expect(t, okb && vb == "hello")
	}

	// 9. Valid CRLF inside multiline basic string (text.odin:307) and TOML 1.1 inline table (value.odin:698-700),
	//    plus comment at exact EOF (read.odin:100).
	{
		src := "a = \"\"\"hello\r\nworld\"\"\"\nb = {\r\n  x = 1,\r\n}\nc = 42 # comment at eof"
		doc, errs := parse(transmute([]u8)src)
		defer destroy(&doc)
		testing.expect_value(t, len(errs), 0)
		va, oka := get_string(root(&doc), "a")
		vx, okx := get_int(root(&doc), "b", "x")
		vc, okc := get_int(root(&doc), "c")
		testing.expect(t, oka && va == "hello\r\nworld")
		testing.expect(t, okx && vx == 1)
		testing.expect(t, okc && vc == 42)
	}

	// 10. Additional reachable grammar/error branches found during the full branch audit.
	Err_Case :: struct {
		src:       string,
		ver:       Version,
		max_depth: int,
		kind:      Error_Kind,
	}
	extra_cases := [?]Err_Case{
		// datetime.odin:211,215, validate_time_part:50
		{"d = 2024-01-02T03:04:05!\n",    .V1_1, 0, .Invalid_Time_Format},
		{"d = 2024-01-02T03:04:05Z!\n",   .V1_1, 0, .Invalid_Offset_Format},
		{"t = 12:xx:00\n",                .V1_1, 0, .Invalid_Time_Format},
		// read.odin:122,132,164
		{"a = 1 \xef\xbb\xbf\n",          .V1_1, 0, .Misplaced_BOM},
		{"a = 1, 2\n",                    .V1_1, 0, .Text_After_Value},
		{"a.b.c.d = 1\n",                 .V1_1, 2, .Too_Deep},
		// text.odin:55,531,621,622,494,503
		{"a = \"\\",                      .V1_1, 0, .Unclosed_Basic_String},
		{"a = \"\"\"\\",                  .V1_1, 0, .Unclosed_Multiline_Basic_String},
		{"a.",                            .V1_1, 0, .Empty_Key_Part},
		{"a.\r\n = 1\n",                  .V1_1, 0, .Empty_Key_Part},
		{"a.\r = 1\n",                    .V1_1, 0, .Bare_Carriage_Return},
		{"a!",                            .V1_1, 0, .Invalid_Bare_Key_Character},
		{"よろ＝1\n",                     .V1_1, 0, .Invalid_Bare_Key_Character},
		// value.odin: read_array, read_inline_table, read_number_or_date, read_value, skip_inline_space, validate_prefixed_int
		{"a = [\r1]\n",                   .V1_1, 0, .Bare_Carriage_Return},
		{"a = [1\r]\n",                   .V1_1, 0, .Bare_Carriage_Return},
		{"a = {\rx = 1}\n",               .V1_1, 0, .Bare_Carriage_Return},
		{"a = {x = 1\r}\n",               .V1_1, 0, .Bare_Carriage_Return},
		{"a = {]\n",                      .V1_1, 0, .Unclosed_Inline_Table},
		{"a = {\r\n x = 1}\n",            .V1_0, 0, .Newline_Needs_TOML_1_1},
		{"a = {#\x01\n}\n",               .V1_1, 0, .Control_Character_In_Comment},
		{"a = +",                         .V1_1, 0, .Missing_Digits},
		{"a = -",                         .V1_1, 0, .Missing_Digits},
		{"a = +_1\n",                     .V1_1, 0, .Misplaced_Underscore},
		{"a = 1.2_\n",                    .V1_1, 0, .Misplaced_Underscore},
		{"a = 1.2__3\n",                  .V1_1, 0, .Misplaced_Underscore},
		{"a = 1e2_\n",                    .V1_1, 0, .Misplaced_Underscore},
		{"a = 1e2__3\n",                  .V1_1, 0, .Misplaced_Underscore},
		{"a = .\n",                       .V1_1, 0, .Missing_Value},
		{"a = _foo\n",                    .V1_1, 0, .Unquoted_Value},
		{"a = \r\n",                      .V1_1, 0, .Missing_Value},
		{"a = \r",                        .V1_1, 0, .Bare_Carriage_Return},
		{"a = \xff\n",                    .V1_1, 0, .Invalid_UTF8},
		{"a = 0x1__2\n",                  .V1_1, 0, .Misplaced_Underscore},
		{"a = 0x1!\n",                    .V1_1, 0, .Invalid_Digit},
	}
	for ec in extra_cases {
		doc, errs := parse(transmute([]u8)ec.src, Options{version = ec.ver, max_depth = ec.max_depth})
		testing.expectf(t, len(errs) == 1 && errs[0].kind == ec.kind, "%q: got %v want %v", ec.src, errs, ec.kind)
		destroy(&doc)
	}

	// 11. format.odin:291 (full-width comma in Missing_Comma), resync.odin:241 (CRLF header in resync),
	//     index.odin:114-117 (siphash_1_3 all tail lengths 0..7) and fast_hash empty key (index.odin:55).
	{
		src := "a = [\"x\"、\"y\"]\n"
		doc, errs := parse(transmute([]u8)src)
		defer destroy(&doc)
		testing.expect(t, len(errs) == 1 && errs[0].kind == .Missing_Comma)
		buf: [512]u8
		out := format_error(buf[:], &doc, errs[0])
		testing.expect(t, strings.contains(out, "full-width comma"))
	}
	{
		src := "a = [\n[ok]\r\nx = 1\n"
		doc, errs := parse(transmute([]u8)src, Options{recover = true})
		defer destroy(&doc)
		testing.expect(t, len(errs) == 1 && errs[0].kind == .Unclosed_Array)
		vx, okx := get_int(root(&doc), "ok", "x")
		testing.expect(t, okx && vx == 1)
	}
	{
		sip_key := [2]u64{0x0706050403020100, 0x0f0e0d0c0b0a0908}
		sample := "0123456789abcdef"
		// Values of an independent program, which was checked against the published vectors of SipHash.
		want := [2][17]u32{
			{
				0x35400578, 0x5423c258, 0xd69bbd31, 0x29d57b7b, 0xd6609b22, 0xac7a451d, 0xccbbe054, 0x1f81845e, 0xdccfc629,
				0x90da3e73, 0x9548c7fb, 0x33b2446b, 0x90b92f96, 0x27289bb1, 0xcd183f53, 0x925cafb5, 0x0471fe44,
			},
			{
				0x2e56a79a, 0xec3d32c1, 0x3d910845, 0x234ff691, 0x707f9ca2, 0x313781fa, 0xc6400240, 0xa839095b, 0xb0d88f10,
				0xeac24f8f, 0xb30fba8f, 0x37144882, 0x3e894804, 0x89a3a69e, 0xece1a1fc, 0x54ea815b, 0xeb372b8a,
			},
		}
		for parent, i in ([2]u32{0, 0x89abcdef}) {
			for n in 0 ..= len(sample) {
				testing.expect_value(t, siphash_1_3(sip_key, parent, transmute([]u8)sample[:n]), want[i][n])
			}
		}
		// Empty key inside an indexed (>8 keys) table exercises fast_hash with len == 0.
		src := "k1=1\nk2=2\nk3=3\nk4=4\nk5=5\nk6=6\nk7=7\nk8=8\nk9=9\n\"\"=10\n"
		doc, errs := parse(transmute([]u8)src)
		defer destroy(&doc)
		testing.expect_value(t, len(errs), 0)
		v0, ok0 := get_int(root(&doc), "")
		testing.expect(t, ok0 && v0 == 10)
	}

	// 12. Deterministically cover find_key_slot secondary probe after rebuild_with_siphash (index.odin:470).
	{
		N_KEYS :: 130
		N_SLOTS :: 256
		src_b := strings.builder_make()
		defer strings.builder_destroy(&src_b)
		nodes := make([]Node, N_KEYS + 1)
		defer delete(nodes)
		slots := make([]Slot, N_SLOTS)
		defer delete(slots)
		nodes[0] = Node{parent = NIL, kind = .Table, def = .Header, list = {last = N_KEYS, count = N_KEYS}}
		for k in 1 ..= N_KEYS {
			off := u32(strings.builder_len(src_b))
			fmt.sbprintf(&src_b, "key_%03d", k)
			end := u32(strings.builder_len(src_b))
			nxt := u32(1) if k == N_KEYS else u32(k + 1)
			nodes[k] = Node{key_off = off, key_len = end - off, next = nxt, parent = 0, kind = .Integer}
		}
		target_key := transmute([]u8)string("probe_after_sip")
		home := fast_hash(0, target_key) & u32(N_SLOTS - 1)
		saw_secondary_probe := false
		for _ in 0 ..< 1000 {
			for &sl in slots {
				sl = {}
			}
			// Fill 130 consecutive slots starting at home so find_key_slot hits probes > MAX_PROBES_BEFORE_SIP (128).
			for j in 0 ..< N_KEYS {
				slots[(home + u32(j)) & u32(N_SLOTS - 1)] = Slot{tag = fast_hash(0, target_key), node = u32(j + 1)}
			}
			p := Parser{
				s        = raw_data(src_b.buf),
				n        = len(src_b.buf),
				nodes    = nodes,
				node_len = u32(len(nodes)),
				slots    = slots,
				smask    = u32(N_SLOTS - 1),
			}
			existing, idx, tag := find_key_slot(&p, 0, target_key)
			testing.expect_value(t, existing, u32(0))
			testing.expect(t, p.sip)
			testing.expect_value(t, p.slots[idx].node, u32(0))
			sip_home := tag & p.smask
			if idx != sip_home {
				saw_secondary_probe = true
				break
			}
		}
		testing.expect(t, saw_secondary_probe)
	}
}

// One fault in each of these places went unnoticed before (REVIEW-PROOF, L3).
@(test)
test_review_library_details :: proc(t: ^testing.T) {
	// recover_after_error counts the bytes looked at and the bytes read ahead of the restart.
	{
		src := "a = [\nb = 1\nc = 2\n"
		p: Parser
		p.s = raw_data(src)
		p.n = len(src)
		p.opts = normalize_options(Options{recover = true})
		p.i = 15 // the parser got here
		p.resync_done = true
		p.resync_pos = 6 // start of `b = 1`
		p.resync_bytes = 7
		testing.expect(t, recover_after_error(&p, 1000))
		testing.expect_value(t, p.i, 6)
		testing.expect_value(t, p.reread_bytes, 7 + (15 - 6))

		// The same error with one byte less to spend stops.
		p.i, p.reread_bytes, p.max_reached, p.resync_bytes = 15, 0, 0, 7
		testing.expect(t, !recover_after_error(&p, 15))
		testing.expect(t, p.incomplete)
	}

	// An entry of another table with an equal tag and an equal key is not a duplicate.
	{
		N :: INDEX_THRESHOLD + 1
		src := "same"
		key := transmute([]u8)src
		nodes: [4]Node
		nodes[0] = Node{parent = NIL, kind = .Table}
		nodes[1] = Node{parent = 0, kind = .Table, list = {count = N}}
		nodes[2] = Node{parent = 0, kind = .Table, list = {count = N}}
		nodes[3] = Node{parent = 1, kind = .Integer, key_off = 0, key_len = 4}
		slots: [64]Slot
		tag := fast_hash(2, key)
		home := tag & 63
		slots[home] = Slot{tag = tag, node = 3}
		p := Parser{s = raw_data(src), n = len(src), nodes = nodes[:], node_len = 4, slots = slots[:], smask = 63}
		existing, idx, _ := find_key_slot(&p, 2, key)
		testing.expect_value(t, existing, 0)
		testing.expect_value(t, idx, (home + 1) & 63)
		doc := Document{source = key, nodes = nodes[:], slots = slots[:]}
		testing.expect_value(t, lookup_in_doc(&doc, 2, key), 0)
		nodes[3].parent = 2
		existing, _, _ = find_key_slot(&p, 2, key)
		testing.expect_value(t, existing, 3)
		testing.expect_value(t, lookup_in_doc(&doc, 2, key), 3)
	}

	// A bad run is the bad byte and up to three continuation bytes.
	for tail in 0 ..= 5 {
		buf := [?]u8{'a', '=', '"', 0xF0, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80}
		buf[4 + tail] = '"'
		doc, errs := parse(buf[:5 + tail])
		defer destroy(&doc)
		testing.expect(t, len(errs) == 1 && errs[0].kind == .Invalid_UTF8)
		testing.expect_value(t, errs[0].start, 3)
		testing.expect_value(t, errs[0].end, 4 + min(tail, 3))
	}
}

// What decode_escape promises: no escape decodes to more bytes than its raw text has, so a decoded
// string may be written over its raw form.
@(test)
test_decoded_never_longer_than_raw :: proc(t: ^testing.T) {
	raw: [10]u8
	out: [16]u8
	p := Parser{s = raw_data(raw[:]), escapes = out[:], opts = normalize_options(Options{version = .V1_1}), allocator = context.allocator}

	// Every scalar value in each form that can hold it.
	hex := "0123456789abcdef"
	bad := 0
	for form in ([3]struct{letter: u8, digits: int}{{'x', 2}, {'u', 4}, {'U', 8}}) {
		last := min(1 << uint(4 * form.digits) - 1, 0x10FFFF)
		p.n = form.digits + 2
		raw[0], raw[1] = '\\', form.letter
		for cp in 0 ..= last {
			if cp >= 0xD800 && cp <= 0xDFFF {
				continue
			}
			for k in 0 ..< form.digits {
				raw[p.n - 1 - k] = hex[(cp >> uint(4 * k)) & 15]
			}
			p.esc_len = 0
			next, ok := decode_escape(&p, 0, 0, false, false)
			want, size := utf8.encode_rune(rune(cp))
			if !ok || next != p.n || int(p.esc_len) > next || string(out[:p.esc_len]) != string(want[:size]) {
				bad += 1
			}
		}
	}
	testing.expect_value(t, bad, 0)

	// Every other byte behind the backslash: one byte, or an error.
	short := 0
	for c in 0 ..= 255 {
		if c == 'x' || c == 'u' || c == 'U' {
			continue
		}
		raw[0], raw[1] = '\\', u8(c)
		p.n, p.esc_len, p.err_len = 2, 0, 0
		next, ok := decode_escape(&p, 0, 0, false, false)
		if ok {
			short += 1
			testing.expect(t, next == 2 && p.esc_len == 1)
		} else {
			testing.expect_value(t, p.esc_len, 0)
			testing.expect_value(t, p.err_len, 1)
		}
	}
	testing.expect_value(t, short, 8) // b t n f r e " \
	delete(p.errors)

	// The line-ending backslash gives nothing; what stands before and behind it stays.
	for gap in ([?]string{"\\\n", "\\\r\n", "\\ \t\n", "\\ \r\n", "\\\n\n \t\r\n  ", "\\\n\\\n", "\\\n \\\r\n"}) {
		for ends in ([?][2]string{{"", ""}, {"a", ""}, {"", "b"}, {"a", "b"}, {"\\u00e9", "\\U0001F600"}}) {
			text := strings.concatenate({"k = \"\"\"", ends[0], gap, ends[1], "\"\"\""})
			defer delete(text)
			doc, errs := parse(transmute([]u8)text)
			defer destroy(&doc)
			testing.expect_value(t, len(errs), 0)
			v, ok := get_string(root(&doc), "k")
			want := [2]string{ends[0], ends[1]}
			if len(ends[0]) > 1 {
				want = {"\u00e9", "\U0001F600"}
			}
			testing.expect(t, ok && len(v) == len(want[0]) + len(want[1]))
			testing.expect(t, strings.has_prefix(v, want[0]) && strings.has_suffix(v, want[1]))
			testing.expect(t, len(v) < len(ends[0]) + len(gap) + len(ends[1]))
		}
	}
}
