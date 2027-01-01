#+test
package toml

import "core:testing"

// Details around core/ which no other test would notice when they break.

@(test)
test_offset_keeps_its_minutes :: proc(t: ^testing.T) {
	src := "a = 2024-01-02T03:04:05+05:30\nb = 2024-01-02T03:04:05-00:45\n"
	doc, errs := parse(transmute([]u8)src)
	defer destroy(&doc)
	testing.expect_value(t, len(errs), 0)
	a, ok_a := get_date_time(root(&doc), "a")
	b, ok_b := get_date_time(root(&doc), "b")
	testing.expect(t, ok_a && ok_b)
	testing.expect_value(t, a.offset_minutes, 330)
	testing.expect_value(t, b.offset_minutes, -45)
}

@(test)
test_escaped_key_before_a_dot_is_decoded :: proc(t: ^testing.T) {
	for src in ([2]string{"\"\\u0061x\".b = 1\n", "[\"\\u0061x\".b]\nc = 1\n"}) {
		doc, errs := parse(transmute([]u8)src)
		defer destroy(&doc)
		testing.expectf(t, len(errs) == 0, "%q: %v", src, errs)
		testing.expect_value(t, length(root(&doc)), 1)
		_, ok := get_table(root(&doc), "ax")
		testing.expectf(t, ok, "%q: no table ax", src)
	}
}

@(test)
test_duplicate_table_mode_ends_at_the_next_header :: proc(t: ^testing.T) {
	src := "[a]\nx = 1\n[a]\nx = 2\n[b]\ny = 1\ny = 2\n"
	doc, errs := parse(transmute([]u8)src, Options{recover = true})
	defer destroy(&doc)
	testing.expect(t, len(errs) >= 2)
	if len(errs) < 2 { return }
	testing.expect_value(t, errs[0].kind, Error_Kind.Duplicate_Table)
	last := errs[len(errs) - 1]
	testing.expect_value(t, last.kind, Error_Kind.Duplicate_Key)
	testing.expect_value(t, last.line, 7)
}

@(test)
test_duplicate_of_an_opened_implicit_table_names_its_header :: proc(t: ^testing.T) {
	src := "[a.b]\n[a]\n[a]\n"
	doc, errs := parse(transmute([]u8)src)
	defer destroy(&doc)
	testing.expect_value(t, len(errs), 1)
	if len(errs) != 1 { return }
	testing.expect_value(t, errs[0].kind, Error_Kind.Duplicate_Table)
	det := error_details(&doc, errs[0])
	testing.expect(t, det.has_related)
	testing.expect_value(t, det.related.line, 2)
}

@(test)
test_del_after_a_value_is_named :: proc(t: ^testing.T) {
	src := "a = 1 \x7f\n"
	doc, errs := parse(transmute([]u8)src)
	defer destroy(&doc)
	testing.expect_value(t, len(errs), 1)
	if len(errs) == 1 { testing.expect_value(t, errs[0].kind, Error_Kind.Control_Character) }
}
