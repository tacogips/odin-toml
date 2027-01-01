package main

// Replays each statement of a trace through toml.parse, in TOML 1.0 and 1.1.
import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"
import toml "../../.."
import q "../../../quint-odin"

PATHS := [7]string{"", "a", "b", "a.a", "a.b", "a.a.a", "a.a.b"}

Replay_State :: struct {
	text:    string, // accepted statements
	section: i64,
	verdict: string,
	shape:   [7]toml.Kind,
}

kind_at :: proc(doc: ^toml.Document, p: i64) -> toml.Kind {
	parts := strings.split(PATHS[p], ".")
	v := toml.root(doc)
	for part in parts {
		if toml.kind(v) == .Array {
			v, _ = toml.lookup(v, toml.length(v) - 1)
		}
		ok: bool
		if v, ok = toml.lookup(v, part); !ok {
			return .None
		}
	}
	return toml.kind(v)
}

apply_init :: proc(s: ^Replay_State, a: Action) -> bool {
	s^ = {verdict = "Create"}
	return true
}

apply_step :: proc(s: ^Replay_State, a: Action) -> bool {
	context.allocator = runtime.heap_allocator() // short-lived process
	line: string
	section := s.section
	key :: proc(s: ^Replay_State, p: i64) -> string {
		return PATHS[p][len(PATHS[s.section]) + 1:] if s.section != 0 else PATHS[p]
	}
	switch v in a {
	case Action_Init:
		return false
	case Action_Header:
		line, section = fmt.tprintf("[%s]\n", PATHS[v.value]), v.value
	case Action_Element:
		line, section = fmt.tprintf("[[%s]]\n", PATHS[v.value]), v.value
	case Action_Pair:
		line = fmt.tprintf("%s = 1\n", key(s, v.value))
	case Action_Braces:
		line = fmt.tprintf("%s = {{}}\n", key(s, v.value))
	case Action_Brackets:
		line = fmt.tprintf("%s = [{{}}]\n", key(s, v.value))
	}
	text := strings.concatenate({s.text, line})
	kinds: [2]string
	for version, i in ([2]toml.Version{.V1_0, .V1_1}) {
		doc, errs := toml.parse(transmute([]u8)text, {version = version})
		defer toml.destroy(&doc)
		kinds[i] = "" if len(errs) == 0 else fmt.aprint(errs[0].kind)
		if len(errs) == 0 {
			for p in 1 ..= i64(6) {
				s.shape[p] = kind_at(&doc, p)
			}
		}
	}
	s.verdict = kinds[0] if kinds[0] == kinds[1] else "versions differ"
	if s.verdict == "" {
		s.text, s.section = text, section
	}
	return true
}

compare :: proc(s: ^Replay_State, expected: Expected, diffs: ^[dynamic]q.Field_Diff) -> bool {
	want := fmt.tprint(expected.verdict)
	want = strings.trim_suffix(strings.trim_prefix(want, "Verdict_Verdict_"), "{}")
	switch want {
	case "Create", "Enter", "Enter_Last", "Open", "Append":
		want = ""
	}
	got := "" if s.verdict == "Create" else s.verdict
	ok := q.check_field(diffs, "verdict", want, got)
	ok = q.check_field(diffs, "section", expected.section, s.section) && ok
	for e in expected.made {
		k: toml.Kind
		switch _ in e.value {
		case Found_Found_Nothing:
			k = .None
		case Found_Found_Implicit, Found_Found_Header, Found_Found_Dotted, Found_Found_Inline:
			k = .Table
		case Found_Found_Tables, Found_Found_Static:
			k = .Array
		case Found_Found_Scalar:
			k = .Integer
		}
		ok = q.check_field(diffs, PATHS[e.key], k, s.shape[e.key]) && ok
	}
	return ok
}

action_name :: proc(a: Action) -> string {
	return fmt.tprint(a)
}

main :: proc() {
	os.exit(q.run_cli(q.Driver(Replay_State, Expected, Action){
		name = "table", decode_action = decode_action, decode_expected = decode_expected,
		apply_init = apply_init, apply_step = apply_step, compare = compare, action_name = action_name,
	}))
}
