#+test
package toml

import "core:math"
import "core:testing"

@(test)
test_access_and_iteration :: proc(t: ^testing.T) {
	src := `
# comment
title = "TOML Example"
count = 42
ratio = 3.5
flag = true
dt = 1979-05-27T07:32:00-08:00
ldt = 1979-05-27 07:32:00.5
ld = 1979-05-27
lt = 07:32:00.123456789123

[[servers]]
name = "alpha"
ports = [8001, 8002]

[[servers]]
name = "beta"
ports = [9001]
`
	doc, errs := parse(transmute([]u8)src)
	defer destroy(&doc)
	testing.expect_value(t, len(errs), 0)

	r := root(&doc)
	testing.expect_value(t, kind(r), Kind.Table)
	testing.expect_value(t, length(r), 9)

	title, ok_t := get_string(r, "title")
	testing.expect(t, ok_t && title == "TOML Example")

	cnt, ok_c := get_int(r, "count")
	testing.expect(t, ok_c && cnt == 42)
	// Never converts int to float
	_, ok_cf := get_float(r, "count")
	testing.expect(t, !ok_cf)

	rat, ok_r := get_float(r, "ratio")
	testing.expect(t, ok_r && rat == 3.5)

	fl, ok_fl := get_bool(r, "flag")
	testing.expect(t, ok_fl && fl == true)

	dt, ok_dt := get_date_time(r, "dt")
	testing.expect(t, ok_dt && dt.year == 1979 && dt.month == 5 && dt.day == 27 && dt.hour == 7 && dt.minute == 32 && dt.second == 0 && dt.offset_minutes == -480)

	ldt, ok_ldt := get_date_time(r, "ldt")
	testing.expect(t, ok_ldt && ldt.nanosecond == 500_000_000)

	ld, ok_ld := get_date_time(r, "ld")
	testing.expect(t, ok_ld && ld.year == 1979 && ld.month == 5 && ld.day == 27)

	lt, ok_lt := get_date_time(r, "lt")
	testing.expect(t, ok_lt && lt.nanosecond == 123_456_789)

	s0_name, ok_s0 := get_string(r, "servers", 0, "name")
	testing.expect(t, ok_s0 && s0_name == "alpha")

	p1, ok_p1 := get_int(r, "servers", 0, "ports", 1)
	testing.expect(t, ok_p1 && p1 == 8002)

	s1_tbl, ok_tbl := get_table(r, "servers", 1)
	testing.expect(t, ok_tbl && kind(s1_tbl) == .Table)

	arr, ok_arr := get_array(r, "servers", 0, "ports")
	testing.expect(t, ok_arr && length(arr) == 2)

	// Iteration preserves file order
	it := iterate(r)
	expected_keys := [?]string{"title", "count", "ratio", "flag", "dt", "ldt", "ld", "lt", "servers"}
	idx := 0
	for e in next(&it) {
		testing.expect(t, idx < len(expected_keys) && e.key == expected_keys[idx])
		idx += 1
	}
	testing.expect_value(t, idx, len(expected_keys))

	// Zero Value / missing key safety
	z := Value{}
	testing.expect_value(t, kind(z), Kind.None)
	testing.expect_value(t, length(z), 0)
	testing.expect_value(t, key_offset(z), -1)
	testing.expect_value(t, value_offset(z), -1)
	testing.expect_value(t, key_location(z), Location{})
	testing.expect_value(t, value_location(z), Location{})
	_, ok_m := lookup(r, "nonexistent")
	testing.expect(t, !ok_m)
}

@(test)
test_special_floats_and_ints :: proc(t: ^testing.T) {
	src := `
min_i = -9223372036854775808
max_i = 9223372036854775807
hex_i = 0x7fff_ffff_ffff_ffff
oct_i = 0o755
bin_i = 0b1010_0101
pos_inf = +inf
neg_inf = -inf
nan_v = nan
ovf_f = 1e1000
neg_ovf_f = -1e1000
`
	doc, errs := parse(transmute([]u8)src)
	defer destroy(&doc)
	testing.expect_value(t, len(errs), 0)

	r := root(&doc)
	v1, ok1 := get_int(r, "min_i")
	testing.expect(t, ok1 && v1 == min(i64))
	v2, ok2 := get_int(r, "max_i")
	testing.expect(t, ok2 && v2 == max(i64))
	v3, ok3 := get_int(r, "hex_i")
	testing.expect(t, ok3 && v3 == max(i64))
	v4, ok4 := get_int(r, "oct_i")
	testing.expect(t, ok4 && v4 == 0o755)
	v5, ok5 := get_int(r, "bin_i")
	testing.expect(t, ok5 && v5 == 0b10100101)

	f1, _ := get_float(r, "pos_inf")
	testing.expect(t, math.is_inf(f1, 1))
	f2, _ := get_float(r, "neg_inf")
	testing.expect(t, math.is_inf(f2, -1))
	f3, _ := get_float(r, "nan_v")
	testing.expect(t, math.is_nan(f3))
	f4, _ := get_float(r, "ovf_f")
	testing.expect(t, math.is_inf(f4, 1))
	f5, _ := get_float(r, "neg_ovf_f")
	testing.expect(t, math.is_inf(f5, -1))
}

@(test)
test_all_error_kinds :: proc(t: ^testing.T) {
	Case :: struct {
		name:    string,
		src:     string,
		ver:     Version,
		kind:    Error_Kind,
		related: bool,
	}
	cases := [?]Case{
		// Characters
		{"invalid_utf8",             "a = \"\xff\"",                  .V1_1, .Invalid_UTF8, false},
		{"misplaced_bom",            "a = 1\n\xef\xbb\xbfb = 2",      .V1_1, .Misplaced_BOM, false},
		{"bare_cr",                  "a = 1\rb = 2",                  .V1_1, .Bare_Carriage_Return, false},
		{"control_char",             "\x01a = 1",                     .V1_1, .Control_Character, false},
		{"control_in_comment",       "# bad \x00 comment\n",          .V1_1, .Control_Character_In_Comment, false},
		{"control_in_string",        "a = \"bad\x01\"",               .V1_1, .Control_Character_In_String, false},

		// Keys
		{"missing_key",              "= 1",                           .V1_1, .Missing_Key, false},
		{"empty_key_part",           "a..b = 1",                      .V1_1, .Empty_Key_Part, false},
		{"empty_key_part_header",    "[.a]",                          .V1_1, .Empty_Key_Part, false},
		{"empty_key_part_aot",       "[[.a]]",                        .V1_1, .Empty_Key_Part, false},
		{"invalid_bare_key",         "よろ = \"hi\"",                 .V1_1, .Invalid_Bare_Key_Character, false},
		{"multiline_key",            "\"\"\"a\"\"\" = 1",             .V1_1, .Multiline_String_As_Key, false},
		{"unclosed_quoted_key",      "\"abc\n= 1",                    .V1_1, .Unclosed_Quoted_Key, true},
		{"missing_equals",           "a: 1",                          .V1_1, .Missing_Equals, false},

		// Headers
		{"empty_header",             "[]",                            .V1_1, .Empty_Header, false},
		{"unclosed_header",          "[server\n",                     .V1_1, .Unclosed_Header, true},
		{"split_header_open",        "[ [a]]",                        .V1_1, .Split_Header_Brackets, false},
		{"split_header_close",       "[[a] ]",                        .V1_1, .Split_Header_Brackets, false},
		{"text_after_header",        "[a] extra",                     .V1_1, .Text_After_Header, false},

		// Statements
		{"missing_value",            "a =",                           .V1_1, .Missing_Value, false},
		{"missing_value_eq",         "a = = 1",                       .V1_1, .Missing_Value, false},
		{"text_after_value",         "a = 1 2",                       .V1_1, .Text_After_Value, false},
		{"unquoted_value",           "a = hello",                     .V1_1, .Unquoted_Value, false},
		{"wrong_case_keyword",       "a = True",                      .V1_1, .Wrong_Case_Keyword, false},

		// Strings
		{"unclosed_basic",           "a = \"abc\n",                   .V1_1, .Unclosed_Basic_String, true},
		{"unclosed_literal",         "a = 'abc\n",                    .V1_1, .Unclosed_Literal_String, true},
		{"unclosed_ml_basic",        "a = \"\"\"abc",                 .V1_1, .Unclosed_Multiline_Basic_String, true},
		{"unclosed_ml_literal",      "a = '''abc",                    .V1_1, .Unclosed_Multiline_Literal_String, true},
		{"too_many_quotes",          "a = \"\"\"x\"\"\"\"\"\"\"\"\"", .V1_1, .Too_Many_Quotes, true},
		{"unknown_escape",           "a = \"\\q\"",                   .V1_1, .Unknown_Escape, false},
		{"short_hex_escape",         "a = \"\\u12\"",                 .V1_1, .Short_Hex_Escape, false},
		{"invalid_code_point",       "a = \"\\uD800\"",               .V1_1, .Invalid_Code_Point, false},
		{"escape_needs_1_1",         "a = \"\\e\"",                   .V1_0, .Escape_Needs_TOML_1_1, false},
		{"text_after_le_bs",         "a = \"\"\"\\\t x\n\"\"\"",      .V1_1, .Text_After_Line_Ending_Backslash, false},

		// Numbers
		{"missing_digits",           "a = 0x",                        .V1_1, .Missing_Digits, false},
		{"leading_zero",             "a = 01",                        .V1_1, .Leading_Zero, false},
		{"misplaced_underscore",     "a = 1__2",                      .V1_1, .Misplaced_Underscore, false},
		{"invalid_digit",            "a = 0b102",                     .V1_1, .Invalid_Digit, false},
		{"uppercase_prefix",         "a = 0X10",                      .V1_1, .Uppercase_Prefix, false},
		{"signed_prefixed_int",      "a = +0x10",                     .V1_1, .Signed_Prefixed_Integer, false},
		{"integer_overflow",         "a = 99999999999999999999",      .V1_1, .Integer_Overflow, false},
		{"missing_integer_part",     "a = .5",                        .V1_1, .Missing_Integer_Part, false},
		{"missing_fraction",         "a = 1.",                        .V1_1, .Missing_Fraction, false},
		{"missing_exponent",         "a = 1e+",                       .V1_1, .Missing_Exponent, false},

		// Dates
		{"invalid_date_format",      "a = 1979-5-27",                 .V1_1, .Invalid_Date_Format, false},
		{"invalid_time_format",      "a = 07:32.5",                   .V1_1, .Invalid_Time_Format, false},
		{"invalid_offset_format",    "a = 1979-05-27T07:32:00+1:00",  .V1_1, .Invalid_Offset_Format, false},
		{"month_out_of_range",       "a = 1979-13-01",                .V1_1, .Month_Out_Of_Range, false},
		{"day_out_of_range",         "a = 2023-02-29",                .V1_1, .Day_Out_Of_Range, false},
		{"hour_out_of_range",        "a = 24:00:00",                  .V1_1, .Hour_Out_Of_Range, false},
		{"minute_out_of_range",      "a = 07:60:00",                  .V1_1, .Minute_Out_Of_Range, false},
		{"second_out_of_range",      "a = 07:32:61",                  .V1_1, .Second_Out_Of_Range, false},
		{"offset_out_of_range",      "a = 1979-05-27T07:32:00+24:00", .V1_1, .Offset_Out_Of_Range, false},
		{"seconds_need_1_1",         "a = 07:32",                     .V1_0, .Seconds_Need_TOML_1_1, false},

		// Arrays and inline tables
		{"unclosed_array",           "a = [1, 2",                     .V1_1, .Unclosed_Array, true},
		{"unclosed_inline_table",    "a = {x = 1",                    .V1_1, .Unclosed_Inline_Table, true},
		{"missing_comma",            "a = [1 2]",                     .V1_1, .Missing_Comma, true},
		{"extra_comma",              "a = [, 1]",                     .V1_1, .Extra_Comma, false},
		{"trailing_comma_1_1",       "a = {x = 1,}",                  .V1_0, .Trailing_Comma_Needs_TOML_1_1, false},
		{"newline_inline_1_1",       "a = {\nx = 1\n}",               .V1_0, .Newline_Needs_TOML_1_1, true},

		// Definitions
		{"duplicate_key",            "a = 1\na = 2",                  .V1_1, .Duplicate_Key, true},
		{"duplicate_table",          "[a]\n[a]",                      .V1_1, .Duplicate_Table, true},
		{"table_by_dotted",          "a.b = 1\n[a]",                  .V1_1, .Table_Defined_By_Dotted_Key, true},
		{"dotted_into_defined",      "[a.b]\nx = 1\n[a]\nb.y = 2",    .V1_1, .Dotted_Key_Into_Defined_Table, true},
		{"inline_extended",          "a = {b = 1}\na.c = 2",          .V1_1, .Inline_Table_Extended, true},
		{"static_array_extended",    "a = [1]\n[[a]]",                .V1_1, .Static_Array_Extended, true},
		{"key_is_aot",               "[[a]]\n[a]",                    .V1_1, .Key_Is_Array_Of_Tables, true},
		{"key_is_table",             "[a]\n[[a]]",                    .V1_1, .Key_Is_Table, true},
		{"key_is_not_table",         "a = 1\n[a.b]",                  .V1_1, .Key_Is_Not_Table, true},
	}

	seen: [Error_Kind]bool
	fmt_buf: [512]u8
	path_buf: [128]u8
	for c in cases {
		doc, errs := parse(transmute([]u8)c.src, Options{version = c.ver})
		testing.expectf(t, len(errs) == 1, "%s: expected 1 error, got %d", c.name, len(errs))
		if len(errs) == 1 {
			testing.expectf(t, errs[0].kind == c.kind, "%s: got %v, want %v", c.name, errs[0].kind, c.kind)
			testing.expectf(t, errs[0].line >= 1 && errs[0].column >= 1, "%s: bad location %d:%d", c.name, errs[0].line, errs[0].column)
			testing.expectf(t, errs[0].start >= 0 && errs[0].end >= errs[0].start && errs[0].end <= len(c.src), "%s: bad range %d..%d", c.name, errs[0].start, errs[0].end)
			if c.related {
				testing.expectf(t, errs[0].related >= 0, "%s: expected related >= 0", c.name)
			}
			det := error_details(&doc, errs[0])
			testing.expectf(t, len(det.expected) > 0, "%s: empty expected text", c.name)
			testing.expectf(t, len(error_message(errs[0].kind)) > 0, "%s: empty error message", c.name)
			_ = error_path(path_buf[:], &doc, errs[0])
			formatted := format_error(fmt_buf[:], &doc, errs[0])
			testing.expectf(t, len(formatted) > 0, "%s: empty formatted error", c.name)
			seen[errs[0].kind] = true
		}
		destroy(&doc)
	}

	// Verify static error messages and expected texts directly as well.
	for sk in ([3]Error_Kind{.Out_Of_Memory, .File_Unreadable, .Too_Large}) {
		testing.expect(t, len(error_message(sk)) > 0)
		testing.expect_value(t, expected_text(sk), "")
	}

	// Test General error kinds separately: Too_Large, Too_Deep, File_Unreadable
	{
		s := "a = 1"
		doc, errs := parse(transmute([]u8)s, Options{max_size = 2})
		testing.expect(t, len(errs) == 1 && errs[0].kind == .Too_Large)
		seen[.Too_Large] = true
		destroy(&doc)
	}
	{
		s := "a = [[[1]]]"
		doc, errs := parse(transmute([]u8)s, Options{max_depth = 2})
		testing.expect(t, len(errs) == 1 && errs[0].kind == .Too_Deep)
		if len(errs) == 1 {
			det := error_details(&doc, errs[0])
			testing.expect_value(t, det.expected, "shallower nesting")
			testing.expect_value(t, error_message(errs[0].kind), "nesting exceeds maximum depth")
			_ = error_path(path_buf[:], &doc, errs[0])
			formatted := format_error(fmt_buf[:], &doc, errs[0])
			testing.expect(t, len(formatted) > 0)
		}
		seen[.Too_Deep] = true
		destroy(&doc)
	}
	{
		doc, errs := parse_file("/nonexistent/path/that/cannot/exist/file.toml")
		testing.expect(t, len(errs) == 1 && errs[0].kind == .File_Unreadable)
		seen[.File_Unreadable] = true
		destroy(&doc)
	}

	// Verify all kinds except Out_Of_Memory (tested in allocation failure tests) were covered.
	for k in Error_Kind {
		if k == .Out_Of_Memory {
			continue
		}
		testing.expectf(t, seen[k], "Error_Kind %v was not tested", k)
	}
}
