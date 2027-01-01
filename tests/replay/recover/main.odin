package main

// Each statement of a trace is added to one document, which runs through toml.parse(recover = true) in TOML 1.0 and 1.1.
import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"
import toml "../../.."
import q "../../../quint-odin"

Replay_State :: struct {
	text:    string,
	most:    i64,
	id:      i64,
	table:   i64,
	first:   map[i64]string, // first entry of each table
	entries: [dynamic]i64, // every well-formed entry written, as the model numbers them
	kept:    [dynamic]i64, // those which the library gives back
	lines:   [dynamic]i64, // lines of the errors
	same:    bool,         // earlier errors unchanged, both versions alike
	stopped: bool,
}

apply_init :: proc(s: ^Replay_State, a: Action) -> bool {
	v, ok := a.(Action_Init)
	s^ = {most = v.value, table = -1, same = true}
	return ok
}

apply_step :: proc(s: ^Replay_State, a: Action) -> bool {
	context.allocator = runtime.heap_allocator() // short-lived process
	add, is_add := a.(Action_Add)
	if !is_add {
		return false
	}
	id := s.id
	line: string
	switch add.value {
	case 0:
		line = fmt.aprintf("k%d = 1\n", id)
	case 1:
		line = fmt.aprintf("k%d = [\n  1,\n  2,\n]\n", id)
	case 2:
		line = fmt.aprintf("[t%d]\n", id)
		s.table = id
	case 3:
		line = fmt.aprintf("[t%d]\n", s.table)
	case 4:
		line = fmt.aprintf("%s = 0\n", s.first[s.table])
	case 5:
		line = fmt.aprintf("k%d = yes\n", id)
	case 6:
		line = fmt.aprintf("k%d = [1 2]\n", id)
	case 7:
		line = fmt.aprintf("k%d = [\n  1 2\n]\n", id)
	case 8:
		line = fmt.aprintf("k%d = \"ab\n", id)
	case 9:
		line = fmt.aprintf("k%d = [1, 2\n", id)
	case 10:
		line = fmt.aprintf("k%d = {{a = 1\n", id)
	case 11:
		line = fmt.aprintf("k%d = \"\"\"ab\n", id)
	case 12:
		line = fmt.aprintf("[u%d\n", id)
	case:
		return false
	}
	if add.value <= 1 {
		append(&s.entries, id * 100 + s.table + 1)
	}
	s.text = strings.concatenate({s.text, line})
	s.id += 1
	before := s.lines
	for version, i in ([2]toml.Version{.V1_0, .V1_1}) {
		doc, errs := toml.parse(transmute([]u8)s.text, {recover = true, max_errors = int(s.most), version = version})
		defer toml.destroy(&doc)
		lines, kept: [dynamic]i64
		for e in errs {
			append(&lines, i64(e.line))
		}
		for e in s.entries {
			key := fmt.tprintf("k%d", e / 100)
			v: toml.Value
			ok: bool
			if e % 100 == 0 {
				v, ok = toml.lookup(toml.root(&doc), key)
			} else {
				v, ok = toml.lookup(toml.root(&doc), fmt.tprintf("t%d", e % 100 - 1), key)
			}
			if ok {
				append(&kept, e)
			}
		}
		if i == 0 {
			s.lines, s.kept, s.stopped = lines, kept, toml.incomplete(&doc)
			if len(lines) < len(before) {
				s.same = false
			} else {
				for l, k in before {
					s.same &&= lines[k] == l
				}
			}
		} else {
			s.same &&= fmt.tprint(lines[:], kept[:], toml.incomplete(&doc)) == fmt.tprint(s.lines[:], s.kept[:], s.stopped)
		}
	}
	if add.value <= 1 && s.table not_in s.first {
		for e in s.kept {
			if e / 100 == id {
				s.first[s.table] = fmt.aprintf("k%d", id)
			}
		}
	}
	return true
}

compare :: proc(s: ^Replay_State, expected: Expected, diffs: ^[dynamic]q.Field_Diff) -> bool {
	ok := q.check_field(diffs, "errors", expected.broken, i64(len(s.lines)))
	if len(s.lines) > 0 {
		ok = q.check_field(diffs, "line of the last error", expected.error_line, s.lines[len(s.lines) - 1]) && ok
	}
	ok = q.check_field(diffs, "incomplete", expected.s.stopped, s.stopped) && ok
	ok = q.check_field(diffs, "earlier errors unchanged, versions alike", true, s.same) && ok
	ok = q.check_field(diffs, "number of entries kept", len(expected.due), len(s.kept)) && ok
	for e in expected.due {
		found := false
		for k in s.kept {
			found ||= k == e
		}
		ok = q.check_field(diffs, "entry kept", true, found) && ok
	}
	return ok
}

action_name :: proc(a: Action) -> string {
	return fmt.tprint(a)
}

main :: proc() {
	os.exit(q.run_cli(q.Driver(Replay_State, Expected, Action){
		name = "recover", decode_action = decode_action, decode_expected = decode_expected,
		apply_init = apply_init, apply_step = apply_step, compare = compare, action_name = action_name,
	}))
}
