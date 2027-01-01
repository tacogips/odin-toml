#+test
package toml

import "core:fmt"
import "core:math/rand"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"

@(test)
test_resync_25_fixed_cases :: proc(t: ^testing.T) {
	Case :: struct {
		name:     string,
		src:      string,
		want:     string,
		unclosed: bool,
	}
	cases := [?]Case{
		{"missing comma {",        "a = {\n  x = 1\n  y = 2\n}\nb = 3\n",                                   "b =",       false},
		{"same, no indent",        "a = {\nx = 1\ny = 2\n}\nb = 3\n",                                       "b =",       false},
		{"nested string",          "a = [\n  BAD,\n  [\"hello\"]\n]\nb = 1\n",                              "b =",       false},
		{"nested [[s]]",           "a = [\n  BAD,\n  [[\"hello\"]]\n]\nb = 1\n",                            "b =",       false},
		{"open [, comment",        "a = [1, 2\nb = \"ok\" # a, b,\n",                                       "b =",       true},
		{"open [, multi",          "a = [1,\nb = [1,\n2]\nc = 1\n",                                         "b =",       true},
		{"open {, multi",          "a = { x = 1\nb = { x = 1,\ny = 2 }\n",                                  "b =",       true},
		{"open [, header",         "a = [\n \"x\",\n \"y\",\n[server]\nport = 1\n",                         "[server]",  true},
		{"open [, quoted header",  "a = [1, 2\n[\"日本\"]\nb = 1\n",                                         "[\"日本\"]", true},
		{"inner [ open",           "a = [\n  [\"x\", \"y\",\n  [\"z\"]\n]\nb = 1\n",                        "b =",       true},
		{"bare in array",          "a = [\n  [\"x\"],\n  [bar]\n]\nb = 1\n",                                "b =",       false},
		{"inner } missing",        "a = {\n  x = { p = 1,\n  y = 2\n}\nb = 3\n",                            "b =",       true},
		{"[ in {",                 "a = {\n  x = [1, 2\n  y = 3\n}\nb = 3\n",                               "b =",       false},
		{"open {, commas",         "a = {\nx = 1,\ny = 2\nb = 3\n",                                         "b =",       true},
		{"open \"\"\"",            "a = \"\"\"abc\nb = 1\nd = 2\n",                                         "b =",       true},
		{"open \"\"\", later str", "a = \"\"\"abc\nb = 1\nc = \"\"\"def\"\"\"\nd = 2\n",                    "b =",       true},
		{"open \"\"\", later ml",  "a = \"\"\"abc\nb = 1\nc = \"\"\"def\nghi\"\"\"\nd = 2\n",               "b =",       true},
		{"\"\" open",              "a = \"x\nb = 1\n",                                                      "b =",       false},
		{"quote in array",         "a = [\"x, \"y\"]\nb = 1\n",                                             "b =",       true},
		{"number header",          "a = [1, 2\n[2024]\nx = 1\n",                                            "[2024]",    true},
		{"two far apart",          "a = [1, 2\nb = 1\nc = 3]\nd = 1\n",                                     "b =",       true},
		{"opener missing",         "a = 1, 2\n]\nb = 1\n",                                                  "b =",       false},
		{"opener missing 2",       "a = \n  1,\n  2\n]\nb = 1\n",                                           "b =",       false},
		{"two bad lines",          "a = BAD!\nよろ = 1\nb = 1\n",                                           "よろ",       false},
		{"EOF",                    "a = [1, 2",                                                             "",          true},
		// Indented broken statement S passed at key offset compares from start of S's line.
		{"indented S",             "  a = {\n    x = 1\n  b = 2\n",                                         "  b =",     true},
	}

	for c in cases {
		s := strings.index(c.src, "a =")
		if s < 0 {
			s = 0
		}
		want := len(c.src)
		if c.want != "" {
			want = strings.index(c.src, c.want)
		}
		got, unclosed, _, _ := resync(transmute([]u8)c.src, s)
		testing.expectf(t, got == want && unclosed == c.unclosed, "%s: got (%d, %v), want (%d, %v)", c.name, got, unclosed, want, c.unclosed)
	}
}

@(private = "file")
gen_resync_val :: proc(b: ^strings.Builder, rng: ^rand.Default_Random_State, d: int) {
	r := rand.default_random_generator(rng)
	k := rand.float64(r)
	if d > 2 || k < 0.35 {
		atoms := [?]string{"1", "2.5", "true", "\"x\"", "\"日, 本\"", "'[a'", "\"}\"", "1979-05-27"}
		strings.write_string(b, atoms[rand.int_max(len(atoms), r)])
		return
	}
	if k < 0.45 && d == 0 {
		mls := [?]string{"\"\"\"\nfoo\nbar\"\"\"", "'''a\nb'''", "\"\"\"one\"\"\""}
		strings.write_string(b, mls[rand.int_max(len(mls), r)])
		return
	}
	n := 1 + rand.int_max(4, r)
	ml := rand.float64(r) < 0.5
	use_pad := rand.float64(r) < 0.85
	is_arr := k < 0.75
	strings.write_byte(b, '[' if is_arr else '{')
	if ml {
		strings.write_byte(b, '\n')
	}
	for j in 0 ..< n {
		if j > 0 {
			if ml {
				strings.write_string(b, ",\n")
			} else {
				strings.write_string(b, ", ")
			}
		}
		if ml && use_pad {
			for _ in 0 ..< d + 1 {
				strings.write_string(b, "  ")
			}
		}
		if !is_arr {
			fmt.sbprintf(b, "k%d = ", j)
		}
		gen_resync_val(b, rng, d + 1)
	}
	if ml {
		if rand.float64(r) < 0.4 {
			strings.write_byte(b, ',')
		}
		strings.write_byte(b, '\n')
		for _ in 0 ..< d {
			strings.write_string(b, "  ")
		}
	}
	strings.write_byte(b, ']' if is_arr else '}')
}

@(test)
test_resync_random_shares :: proc(t: ^testing.T) {
	// Random single-mutation test across nested multi-line statements: verify resync
	// restarts at the exact next statement at or above the target share per mutation kind.
	rng_state := rand.create(5)
	r := rand.default_random_generator(&rng_state)

	Mut :: enum { Quote, Comma, RBracket, RBrace, LBracket, LBrace, BadWord }
	tot: [Mut]int
	good: [Mut]int

	stmts: [8]string
	sb: strings.Builder
	strings.builder_init(&sb)
	defer strings.builder_destroy(&sb)

	doc_b: strings.Builder
	strings.builder_init(&doc_b)
	defer strings.builder_destroy(&doc_b)

	// 4,000 iterations (~200-500 cases per mutation kind) keeps unit test under 100ms while validating shares.
	for _ in 0 ..< 4000 {
		free_all(context.temp_allocator)
		for i in 0 ..< 8 {
			strings.builder_reset(&sb)
			p := rand.float64(r)
			if p < 0.15 {
				fmt.sbprintf(&sb, "[t%d]\n", i)
			} else if p < 0.20 {
				fmt.sbprintf(&sb, "[\"q%d\"]\n", i)
			} else {
				fmt.sbprintf(&sb, "v%d = ", i)
				gen_resync_val(&sb, &rng_state, 0)
				if rand.int_max(3, r) == 0 {
					strings.write_string(&sb, " # a, b,")
				}
				strings.write_byte(&sb, '\n')
			}
			stmts[i] = strings.clone(strings.to_string(sb), context.temp_allocator)
		}
		k := rand.int_max(7, r)
		if stmts[k][0] == '[' {
			continue
		}
		x := stmts[k]
		kind := Mut(rand.int_max(len(Mut), r))

		// Identify string/comment spans in x.
		Span :: struct { a, b: int, is_comment: bool }
		spans := make([dynamic]Span, 0, 16, context.temp_allocator)
		i := 0
		for i < len(x) {
			c := x[i]
			if c == '#' {
				j := i
				for j < len(x) && x[j] != '\n' { j += 1 }
				append(&spans, Span{i, j, true})
				i = j
			} else if c == '"' || c == '\'' {
				if i + 2 < len(x) && x[i + 1] == c && x[i + 2] == c {
					j := i + 3
					for j + 2 < len(x) && !(x[j] == c && x[j + 1] == c && x[j + 2] == c) { j += 1 }
					j = min(j + 3, len(x))
					append(&spans, Span{i, j, false})
					i = j
				} else {
					j := i + 1
					for j < len(x) && x[j] != c && x[j] != '\n' { j += 1 }
					j = min(j + 1, len(x))
					append(&spans, Span{i, j, false})
					i = j
				}
			} else {
				i += 1
			}
		}

		in_span :: proc(spans: []Span, pos: int) -> bool {
			for sp in spans {
				if pos >= sp.a && pos < sp.b { return true }
			}
			return false
		}

		eq_idx := strings.index_byte(x, '=')
		cand_pos := make([dynamic]int, 0, 16, context.temp_allocator)
		switch kind {
		case .Quote:
			for sp in spans {
				if !sp.is_comment {
					append(&cand_pos, sp.b)
				}
			}
		case .BadWord:
			for j in 0 ..< len(x) {
				if !in_span(spans[:], j) && (x[j] == '[' || x[j] == ',' || x[j] == '{') {
					append(&cand_pos, j)
				}
			}
		case .Comma:
			for j in 0 ..< len(x) {
				if !in_span(spans[:], j) && x[j] == ',' {
					rest := strings.trim_left_space(x[j + 1:])
					if len(rest) == 0 || (rest[0] != ']' && rest[0] != '}') {
						append(&cand_pos, j)
					}
				}
			}
		case .RBracket, .RBrace, .LBracket, .LBrace:
			target: u8 = ']' if kind == .RBracket else ('}' if kind == .RBrace else ('[' if kind == .LBracket else '{'))
			for j in eq_idx + 1 ..< len(x) {
				if !in_span(spans[:], j) && x[j] == target {
					append(&cand_pos, j)
				}
			}
		}
		if len(cand_pos) == 0 {
			continue
		}
		pos := cand_pos[rand.int_max(len(cand_pos), r)]
		mutated: string
		switch kind {
		case .Quote:
			del_n := 3 if (pos >= 3 && (x[pos - 3 : pos] == "\"\"\"" || x[pos - 3 : pos] == "'''")) else 1
			mutated = fmt.tprintf("%s%s", x[:pos - del_n], x[pos:])
		case .BadWord:
			mutated = fmt.tprintf("%s BAD! %s", x[:pos + 1], x[pos + 1:])
		case .Comma, .RBracket, .RBrace, .LBracket, .LBrace:
			mutated = fmt.tprintf("%s%s", x[:pos], x[pos + 1:])
		}

		strings.builder_reset(&doc_b)
		for idx in 0 ..< k {
			strings.write_string(&doc_b, stmts[idx])
		}
		stmt_off := len(doc_b.buf)
		strings.write_string(&doc_b, mutated)
		want := len(doc_b.buf)
		for idx in k + 1 ..< 8 {
			strings.write_string(&doc_b, stmts[idx])
		}
		got, _, _, _ := resync(doc_b.buf[:], stmt_off)
		tot[kind] += 1
		if got == want {
			good[kind] += 1
		}
	}

	min_share := [Mut]f64{
		.Comma    = 0.99,
		.BadWord  = 0.99,
		.RBracket = 0.98,
		.Quote    = 0.95,
		.RBrace   = 0.90,
		.LBracket = 0.82,
		.LBrace   = 0.40,
	}
	for k in Mut {
		testing.expectf(t, tot[k] > 50, "too few samples for %v: %d", k, tot[k])
		share := f64(good[k]) / f64(tot[k])
		testing.expectf(t, share >= min_share[k], "resync share for %v too low: %.2f%% < %.2f%% (%d/%d)", k, share * 100, min_share[k] * 100, good[k], tot[k])
	}
}

@(test)
test_recover_keeps_good_lines_and_one_error_per_mistake :: proc(t: ^testing.T) {
	bad_lines := [?]struct{ name: string, line: string, kind: Error_Kind }{
		{"invalid_bare_key",   "よろ = \"x\"",            .Invalid_Bare_Key_Character},
		{"missing_equals",     "bad: 1",                 .Missing_Equals},
		{"missing_value",      "bad =",                  .Missing_Value},
		{"unquoted_value",     "bad = hello",            .Unquoted_Value},
		{"wrong_case",         "bad = True",             .Wrong_Case_Keyword},
		{"unclosed_basic",     "bad = \"abc",            .Unclosed_Basic_String},
		{"unclosed_literal",   "bad = 'abc",             .Unclosed_Literal_String},
		{"unclosed_ml_basic",  "bad = \"\"\"abc",        .Unclosed_Multiline_Basic_String},
		{"unclosed_array",     "bad = [1, 2",            .Unclosed_Array},
		{"unclosed_inline",    "bad = {x = 1",           .Unclosed_Inline_Table},
		{"missing_comma",      "bad = [1 2]",            .Missing_Comma},
		{"extra_comma",        "bad = [, 1]",            .Extra_Comma},
		{"leading_zero",       "bad = 01",               .Leading_Zero},
		{"overflow",           "bad = 99999999999999999999", .Integer_Overflow},
		{"bad_date",           "bad = 2023-02-29",       .Day_Out_Of_Range},
		{"unknown_escape",     "bad = \"\\q\"",          .Unknown_Escape},
		{"duplicate_key",      "before = 99",            .Duplicate_Key},
		{"bad_header",         "[bad\nignored = 1",      .Unclosed_Header},
	}

	for c in bad_lines {
		src := fmt.tprintf("before = 1\n%s\n[after_sec]\nafter = 2\n", c.line)
		doc, errs := parse(transmute([]u8)src, Options{recover = true})
		testing.expectf(t, len(errs) == 1, "%s: expected 1 error, got %d", c.name, len(errs))
		if len(errs) == 1 {
			testing.expectf(t, errs[0].kind == c.kind, "%s: got %v, want %v", c.name, errs[0].kind, c.kind)
		}
		r := root(&doc)
		v1, ok1 := get_int(r, "before")
		v2, ok2 := get_int(r, "after_sec", "after")
		testing.expectf(t, ok1 && v1 == 1, "%s: before lost", c.name)
		testing.expectf(t, ok2 && v2 == 2, "%s: after lost", c.name)
		_, bad_ok := lookup(r, "bad")
		testing.expectf(t, !bad_ok, "%s: bad entry leaked into document", c.name)
		_, ign_ok := lookup(r, "ignored")
		testing.expectf(t, !ign_ok, "%s: entry under bad header leaked into root", c.name)
		destroy(&doc)
	}
}

@(test)
test_recover_duplicate_table_and_crlf_japanese :: proc(t: ^testing.T) {
	// Duplicate table keeps existing table, drops duplicate keys silently, keeps new keys.
	src := "[t]\r\na = \"日本\"\r\n[t]\r\na = \"ignored\"\r\nb = \"東京\"\r\n"
	doc, errs := parse(transmute([]u8)src, Options{recover = true})
	defer destroy(&doc)
	testing.expect_value(t, len(errs), 1)
	if len(errs) == 1 {
		testing.expect_value(t, errs[0].kind, Error_Kind.Duplicate_Table)
		testing.expect_value(t, errs[0].line, 3)
	}
	r := root(&doc)
	va, oka := get_string(r, "t", "a")
	vb, okb := get_string(r, "t", "b")
	testing.expect(t, oka && va == "日本")
	testing.expect(t, okb && vb == "東京")

	// Closed multi-line inline table in TOML 1.0 must report Newline_Needs_TOML_1_1 (not Unclosed_Inline_Table).
	ml_inline := "a = {\n  x = 1\n}\nb = 2\n"
	doc2, errs2 := parse(transmute([]u8)ml_inline, Options{version = .V1_0, recover = true})
	defer destroy(&doc2)
	testing.expect_value(t, len(errs2), 1)
	if len(errs2) == 1 {
		testing.expect_value(t, errs2[0].kind, Error_Kind.Newline_Needs_TOML_1_1)
	}
	vb2, okb2 := get_int(root(&doc2), "b")
	testing.expect(t, okb2 && vb2 == 2)

	// Duplicate key inside an inline table under a repeated [t] must NOT be silently dropped.
	src3 := "[t]\nx = 1\n[t]\ny = {\n a = 1,\n a = 2,\n b = 3\n}\nz = 3\n"
	doc3, errs3 := parse(transmute([]u8)src3, Options{recover = true})
	defer destroy(&doc3)
	testing.expect_value(t, len(errs3), 2)
	if len(errs3) == 2 {
		testing.expect_value(t, errs3[0].kind, Error_Kind.Duplicate_Table)
		testing.expect_value(t, errs3[1].kind, Error_Kind.Duplicate_Key)
	}
	r3 := root(&doc3)
	vx3, okx3 := get_int(r3, "t", "x")
	vz3, okz3 := get_int(r3, "t", "z")
	testing.expect(t, okx3 && vx3 == 1)
	testing.expect(t, okz3 && vz3 == 3)
	_, oky3 := lookup(r3, "t", "y")
	_, okb3 := lookup(r3, "t", "b")
	testing.expect(t, !oky3 && !okb3)
}

@(test)
test_limits_work_budget_and_depth :: proc(t: ^testing.T) {
	// 20,000 lines of `k = """` / `k = """a` and `k = {` / `k = { x = 1` with max_errors = 10,000 in under 1 s!
	for pat in ([]struct{ line: string, expect_inc: bool }{
		{"k = \"\"\"a\n", true},
		{"k = \"\"\"\n",  false}, // pairs up as valid multiline strings then hits Duplicate_Key (9999 errs)
		{"k = { x = 1\n", true},
		{"k = {\n",       false}, // all prev=='{', resync jumps straight to EOF in 1 error
	}) {
		b: strings.Builder
		strings.builder_init(&b)
		defer strings.builder_destroy(&b)
		for _ in 0 ..< 20_000 {
			strings.write_string(&b, pat.line)
		}
		start := time.tick_now()
		doc, errs := parse(b.buf[:], Options{recover = true, max_errors = 10_000})
		elapsed := time.tick_since(start)
		defer destroy(&doc)
		testing.expectf(t, len(errs) > 0, "pattern %q expected errors", pat.line)
		if pat.expect_inc {
			testing.expectf(t, incomplete(&doc), "pattern %q expected incomplete", pat.line)
		}
		testing.expectf(t, time.duration_seconds(elapsed) < 1.0, "20k %q took too long: %v", pat.line, elapsed)
	}

	// 100,000 '[' bytes -> Too_Deep, no panic, no extra allocation in resync.
	{
		buf := make([]u8, 100_004)
		defer delete(buf)
		buf[0] = 'a'; buf[1] = ' '; buf[2] = '='; buf[3] = ' '
		for i in 4 ..< len(buf) {
			buf[i] = '['
		}
		doc, errs := parse(buf)
		defer destroy(&doc)
		testing.expect(t, len(errs) == 1 && errs[0].kind == .Too_Deep)
	}

	// Many multi-line strings on one line + one error must stay linear (not quadratic).
	{
		b: strings.Builder
		strings.builder_init(&b)
		defer strings.builder_destroy(&b)
		strings.write_string(&b, "a = [")
		for _ in 0 ..< 25_000 { // ~200 KB on one line
			strings.write_string(&b, "\"\"\"x\"\"\",")
		}
		strings.write_string(&b, "BAD]\n")
		start := time.tick_now()
		doc, errs := parse(b.buf[:])
		elapsed := time.tick_since(start)
		defer destroy(&doc)
		testing.expect_value(t, len(errs), 1)
		testing.expectf(t, time.duration_seconds(elapsed) < 0.5, "200KB single-line multiline strings took too long: %v", elapsed)
	}

	// Repeated table with broken inline tables containing duplicate keys must obey work limit.
	{
		b: strings.Builder
		strings.builder_init(&b)
		defer strings.builder_destroy(&b)
		strings.write_string(&b, "[t]\na=1\n[t]\n")
		for _ in 0 ..< 10_000 { // ~110 KB
			strings.write_string(&b, "a={b=1,b=1\n")
		}
		start := time.tick_now()
		doc, errs := parse(b.buf[:], Options{recover = true, max_errors = 10_000})
		elapsed := time.tick_since(start)
		defer destroy(&doc)
		testing.expect(t, len(errs) > 0)
		testing.expectf(t, time.duration_seconds(elapsed) < 0.5, "repeated table duplicate-in-inline flood took too long: %v", elapsed)
	}

	// 1,000 '[' followed by 1 MB of '}' in resync must skip stack search when no '{' is open.
	{
		buf := make([]u8, 1_001_004)
		defer delete(buf)
		buf[0] = 'a'; buf[1] = '='; buf[2] = ' '; buf[3] = '['
		for i in 4 ..< 1004 {
			buf[i] = '['
		}
		for i in 1004 ..< len(buf) {
			buf[i] = '}'
		}
		start := time.tick_now()
		_, unclosed, _, _ := resync(buf, 0)
		elapsed := time.tick_since(start)
		testing.expect(t, unclosed)
		testing.expectf(t, time.duration_seconds(elapsed) < 0.25, "resync unmatched '}' took too long: %v", elapsed)
	}

	// Many broken lines before a header followed by many comment lines: look-ahead cache
	// avoids re-reading the comment block so recover stays linear AND keeps h.z without stopping early.
	{
		// Small file with default options: 90 broken lines, [h], 1,000 comment lines, z = 1.
		b: strings.Builder
		strings.builder_init(&b)
		defer strings.builder_destroy(&b)
		for _ in 0 ..< 90 {
			strings.write_string(&b, "=\n")
		}
		strings.write_string(&b, "[h]\n")
		for _ in 0 ..< 1_000 {
			strings.write_string(&b, "# comment line padding\n")
		}
		strings.write_string(&b, "z = 1\n")
		doc, errs := parse(b.buf[:], Options{recover = true})
		defer destroy(&doc)
		testing.expect_value(t, len(errs), 90)
		testing.expect(t, !incomplete(&doc))
		vz, okz := get_int(root(&doc), "h", "z")
		testing.expect(t, okz && vz == 1)
	}
	{
		// Large file with max_errors = 10,000: 5,000 broken lines, [h], 45,000 comment lines (~1.8 MB), z = 1.
		b: strings.Builder
		strings.builder_init(&b)
		defer strings.builder_destroy(&b)
		for _ in 0 ..< 5_000 {
			strings.write_string(&b, "=\n")
		}
		strings.write_string(&b, "[h]\n")
		for _ in 0 ..< 45_000 { // ~1.8 MB of comments
			strings.write_string(&b, "# comment padding line for resync test!\n")
		}
		strings.write_string(&b, "z = 1\n")
		start := time.tick_now()
		doc, errs := parse(b.buf[:], Options{recover = true, max_errors = 10_000})
		elapsed := time.tick_since(start)
		defer destroy(&doc)
		testing.expect_value(t, len(errs), 5_000)
		testing.expect(t, !incomplete(&doc))
		vz, okz := get_int(root(&doc), "h", "z")
		testing.expect(t, okz && vz == 1)
		testing.expectf(t, time.duration_seconds(elapsed) < 0.5, "header comment look-ahead took too long: %v", elapsed)
	}
	{
		// Verify resync_step8 cache matches uncached results across closer lines and headers.
		src := transmute([]u8)string("=\n]\n=\n}\n=\n[h]\n# c1\n# c2\nz = 1\n")
		cache: Resync_Cache
		off := 0
		for off < len(src) {
			r_uncached, _ := resync_step8(src, off, nil)
			r_cached, _ := resync_step8(src, off, &cache)
			testing.expect_value(t, r_cached, r_uncached)
			off = resync_eol(src, off)
		}
	}

	// Arrays of tables count both array and element levels toward max_depth.
	{
		b: strings.Builder
		strings.builder_init(&b)
		defer strings.builder_destroy(&b)
		// 50 nested [[a]], [[a.a]], ... = 100 levels deep -> passes max_depth = 100.
		for k in 1 ..= 50 {
			strings.write_string(&b, "[[")
			for j in 0 ..< k {
				if j > 0 { strings.write_byte(&b, '.') }
				strings.write_byte(&b, 'a')
			}
			strings.write_string(&b, "]]\n")
		}
		doc_ok, errs_ok := parse(b.buf[:], Options{max_depth = 100})
		defer destroy(&doc_ok)
		testing.expect_value(t, len(errs_ok), 0)

		// 51st level = 102 levels deep -> Too_Deep at max_depth = 100.
		strings.write_string(&b, "[[")
		for j in 0 ..< 51 {
			if j > 0 { strings.write_byte(&b, '.') }
			strings.write_byte(&b, 'a')
		}
		strings.write_string(&b, "]]\n")
		doc_bad, errs_bad := parse(b.buf[:], Options{max_depth = 100})
		defer destroy(&doc_bad)
		testing.expect(t, len(errs_bad) == 1 && errs_bad[0].kind == .Too_Deep)

		// max_depth = 1 rejects [[a]] (depth 2).
		doc_d1, errs_d1 := parse(transmute([]u8)string("[[a]]\n"), Options{max_depth = 1})
		defer destroy(&doc_d1)
		testing.expect(t, len(errs_d1) == 1 && errs_d1[0].kind == .Too_Deep)

		// Too_Deep header under recover must not leave half-linked intermediate tables.
		doc_rec, errs_rec := parse(transmute([]u8)string("[[a]]\n[[a.b.c]]\n[ok]\nx = 1\n"), Options{max_depth = 4, recover = true})
		defer destroy(&doc_rec)
		testing.expect(t, len(errs_rec) == 1 && errs_rec[0].kind == .Too_Deep)
		_, has_b := lookup(root(&doc_rec), "a", 0, "b")
		testing.expect(t, !has_b)
		vx, okx := get_int(root(&doc_rec), "ok", "x")
		testing.expect(t, okx && vx == 1)
	}

	// Deeply nested `{a.b={` must not overflow stack: test default depth (128) on an explicit
	// 512 KB thread stack (pthread_attr_setstacksize) and max_depth = 1000 on the main thread.
	{
		build_nested_dotted :: proc(levels: int) -> []u8 {
			b: strings.Builder
			strings.builder_init(&b)
			strings.write_string(&b, "x = ")
			for _ in 0 ..< levels {
				strings.write_string(&b, "{a.b=")
			}
			strings.write_byte(&b, '1')
			for _ in 0 ..< levels {
				strings.write_byte(&b, '}')
			}
			strings.write_byte(&b, '\n')
			return b.buf[:]
		}

		// Default max_depth = 128 on an explicit 512 KB thread stack (2 MB under ASan due to stack redzones).
		stack_sz := (2 * 1024 * 1024) if (.Address in ODIN_SANITIZER_FLAGS) else (512 * 1024)
		data_128 := build_nested_dotted(64)
		defer delete(data_128)
		cnt_128, _, ok_128 := run_parse_on_stack(data_128, 0, stack_sz)
		testing.expect(t, ok_128)
		testing.expect_value(t, cnt_128, 0)

		// 65 nested `{a.b=` = 130 levels -> Too_Deep on the same explicit thread stack.
		data_130 := build_nested_dotted(65)
		defer delete(data_130)
		cnt_130, kind_130, ok_130 := run_parse_on_stack(data_130, 0, stack_sz)
		testing.expect(t, ok_130)
		testing.expect(t, cnt_130 == 1 && kind_130 == .Too_Deep)

		// 128 nested `[` and `{a=` on the same explicit thread stack.
		{
			ba: strings.Builder
			strings.builder_init(&ba)
			defer strings.builder_destroy(&ba)
			strings.write_string(&ba, "x = ")
			for _ in 0 ..< 128 { strings.write_byte(&ba, '[') }
			strings.write_byte(&ba, '1')
			for _ in 0 ..< 128 { strings.write_byte(&ba, ']') }
			ca, _, oka := run_parse_on_stack(ba.buf[:], 0, stack_sz)
			testing.expect(t, oka && ca == 0)

			bi: strings.Builder
			strings.builder_init(&bi)
			defer strings.builder_destroy(&bi)
			strings.write_string(&bi, "x = ")
			for _ in 0 ..< 128 { strings.write_string(&bi, "{a=") }
			strings.write_byte(&bi, '1')
			for _ in 0 ..< 128 { strings.write_byte(&bi, '}') }
			ci, _, oki := run_parse_on_stack(bi.buf[:], 0, stack_sz)
			testing.expect(t, oki && ci == 0)
		}

		// 500 nested `{a.b=` = 1000 levels (hard max_depth) on main thread (or 512 KB thread in -o:speed).
		data_1000 := build_nested_dotted(500)
		defer delete(data_1000)
		when ODIN_OPTIMIZATION_MODE == .Speed && !(.Address in ODIN_SANITIZER_FLAGS) {
			cnt_1000, _, ok_1000 := run_parse_on_stack(data_1000, 1000, 512 * 1024)
			testing.expect(t, ok_1000 && cnt_1000 == 0)
		} else {
			doc_1000, errs_1000 := parse(data_1000, Options{max_depth = 1000})
			defer destroy(&doc_1000)
			testing.expect_value(t, len(errs_1000), 0)
		}
	}

	// Depth 128 passes, depth 129 fails with Too_Deep.
	{
		b: strings.Builder
		strings.builder_init(&b)
		defer strings.builder_destroy(&b)
		strings.write_string(&b, "a = ")
		for _ in 0 ..< 128 { strings.write_byte(&b, '[') }
		for _ in 0 ..< 128 { strings.write_byte(&b, ']') }
		doc, errs := parse(b.buf[:])
		defer destroy(&doc)
		testing.expect_value(t, len(errs), 0)
	}
	{
		b: strings.Builder
		strings.builder_init(&b)
		defer strings.builder_destroy(&b)
		strings.write_string(&b, "a = ")
		for _ in 0 ..< 129 { strings.write_byte(&b, '[') }
		for _ in 0 ..< 129 { strings.write_byte(&b, ']') }
		doc, errs := parse(b.buf[:])
		defer destroy(&doc)
		testing.expect(t, len(errs) == 1 && errs[0].kind == .Too_Deep)
	}

	// max_errors limit sets incomplete
	{
		src := "a = ?\nb = ?\nc = ?\nd = 1\n"
		doc, errs := parse(transmute([]u8)src, Options{recover = true, max_errors = 2})
		defer destroy(&doc)
		testing.expect_value(t, len(errs), 2)
		testing.expect(t, incomplete(&doc))
	}
}

@(test)
test_locator_and_ownership_and_files :: proc(t: ^testing.T) {
	// Locator with BOM, Japanese, CRLF, ascending & out-of-order lookups
	src := "\xef\xbb\xbf\"あ\" = \"日本\"\r\nb = 2\n"
	doc, errs := parse(transmute([]u8)src)
	defer destroy(&doc)
	testing.expect_value(t, len(errs), 0)

	l: Locator
	loc_q := locate(&l, &doc, 3) // '"' after BOM -> 1:1
	testing.expect(t, loc_q.line == 1 && loc_q.column == 1)
	loc_eq := locate(&l, &doc, strings.index_byte(src, '=')) // '=' after '"あ" ' -> 1:5
	testing.expect(t, loc_eq.line == 1 && loc_eq.column == 5)
	loc_b := locate(&l, &doc, strings.index_byte(src, 'b'))
	testing.expect(t, loc_b.line == 2 && loc_b.column == 1)
	// Backwards lookup resets cleanly
	loc_back := locate(&l, &doc, 3)
	testing.expect(t, loc_back.line == 1 && loc_back.column == 1)

	// parse_owned takes ownership also on failure (verified by ODIN_TEST_FAIL_ON_BAD_MEMORY=true!)
	{
		owned := make([]u8, 8)
		copy(owned, "a = ????")
		d, e := parse_owned(owned)
		testing.expect(t, len(e) == 1)
		destroy(&d)
	}
	{
		owned := make([]u8, 8)
		copy(owned, "a = 1234")
		d, e := parse_owned(owned, Options{max_size = 2})
		testing.expect(t, len(e) == 1 && e[0].kind == .Too_Large)
		destroy(&d)
	}

	// parse_copy copies and frees cleanly
	{
		orig := make([]u8, 8)
		copy(orig, "a = \"ok\"")
		d, e := parse_copy(orig)
		orig[5] = 'X' // mutate caller's buffer; doc must be unaffected
		delete(orig)
		testing.expect_value(t, len(e), 0)
		s, ok := get_string(root(&d), "a")
		testing.expect(t, ok && s == "ok")
		destroy(&d)
	}

	// parse_file: empty file, valid file, missing file
	tmp_dir, dir_err := os.make_directory_temp("", "odin-toml-test-*", context.temp_allocator)
	testing.expect(t, dir_err == nil)
	defer os.remove_all(tmp_dir)
	tmp_empty := fmt.tprintf("%s/empty.toml", tmp_dir)
	tmp_valid := fmt.tprintf("%s/valid.toml", tmp_dir)
	_ = os.write_entire_file(tmp_empty, "")
	_ = os.write_entire_file(tmp_valid, transmute([]u8)string("hello = \"world\"\n"))

	{
		d, e := parse_file(tmp_empty)
		defer destroy(&d)
		testing.expect_value(t, len(e), 0)
		testing.expect_value(t, length(root(&d)), 0)
	}
	{
		d, e := parse_file(tmp_valid)
		defer destroy(&d)
		testing.expect_value(t, len(e), 0)
		s, ok := get_string(root(&d), "hello")
		testing.expect(t, ok && s == "world")
	}
	{
		d, e := parse_file(fmt.tprintf("%s/missing.toml", tmp_dir))
		defer destroy(&d)
		testing.expect(t, len(e) == 1 && e[0].kind == .File_Unreadable)
	}
}
