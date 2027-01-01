package bench

// Simple baseline TOML parser: byte loop, a map and a dynamic array per table,
// cloned strings. Implements the subset needed by all benchmark inputs.

import "base:runtime"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"

Simple_Kind :: enum {
	Table,
	Array,
	String,
	Int,
	Float,
	Bool,
}

Simple_Value :: struct {
	kind:  Simple_Kind,
	table: ^Simple_Table,
	array: [dynamic]Simple_Value,
	str:   string,
	i:     i64,
	f:     f64,
	b:     bool,
}

Simple_Entry :: struct {
	key:   string,
	value: Simple_Value,
}

Simple_Table :: struct {
	index:   map[string]int,
	entries: [dynamic]Simple_Entry,
}

Simple_Doc :: struct {
	root:      ^Simple_Table,
	allocator: runtime.Allocator,
}

Simple_Parser :: struct {
	s:         []u8,
	i:         int,
	allocator: runtime.Allocator,
}

simple_destroy_value :: proc(v: ^Simple_Value, allocator: runtime.Allocator) {
	switch v.kind {
	case .Table:
		if v.table != nil {
			simple_destroy_table(v.table, allocator)
		}
	case .Array:
		for &elem in v.array {
			simple_destroy_value(&elem, allocator)
		}
		delete(v.array)
	case .String:
		delete(v.str, allocator)
	case .Int, .Float, .Bool:
	}
}

simple_destroy_table :: proc(t: ^Simple_Table, allocator: runtime.Allocator) {
	for &e in t.entries {
		delete(e.key, allocator)
		simple_destroy_value(&e.value, allocator)
	}
	delete(t.entries)
	delete(t.index)
	free(t, allocator)
}

simple_destroy :: proc(doc: ^Simple_Doc) {
	if doc.root != nil {
		simple_destroy_table(doc.root, doc.allocator)
		doc.root = nil
	}
}

simple_new_table :: proc(allocator: runtime.Allocator) -> ^Simple_Table {
	t := new(Simple_Table, allocator)
	t.index = make(map[string]int, 0, allocator)
	t.entries = make([dynamic]Simple_Entry, 0, 0, allocator)
	return t
}

simple_at :: proc(p: ^Simple_Parser, idx: int) -> u8 {
	if idx < len(p.s) {
		return p.s[idx]
	}
	return 0
}

simple_ws :: proc(p: ^Simple_Parser) {
	for p.i < len(p.s) && (p.s[p.i] == ' ' || p.s[p.i] == '\t') {
		p.i += 1
	}
}

simple_skip :: proc(p: ^Simple_Parser) -> bool {
	for p.i < len(p.s) {
		c := p.s[p.i]
		if c == ' ' || c == '\t' || c == '\n' || c == '\r' {
			p.i += 1
		} else if c == '#' {
			p.i += 1
			for p.i < len(p.s) && p.s[p.i] != '\n' {
				p.i += 1
			}
		} else {
			return true
		}
	}
	return true
}

simple_read_string :: proc(p: ^Simple_Parser) -> (string, bool) {
	if simple_at(p, p.i) != '"' {
		return "", false
	}
	p.i += 1
	b: strings.Builder
	strings.builder_init(&b, p.allocator)
	for p.i < len(p.s) {
		c := p.s[p.i]
		if c == '"' {
			p.i += 1
			out := strings.clone(strings.to_string(b), p.allocator)
			strings.builder_destroy(&b)
			return out, true
		}
		if c == '\\' {
			p.i += 1
			if p.i >= len(p.s) {
				strings.builder_destroy(&b)
				return "", false
			}
			esc := p.s[p.i]
			p.i += 1
			switch esc {
			case '"':  strings.write_byte(&b, '"')
			case '\\': strings.write_byte(&b, '\\')
			case 'n':  strings.write_byte(&b, '\n')
			case 't':  strings.write_byte(&b, '\t')
			case 'r':  strings.write_byte(&b, '\r')
			case 'b':  strings.write_byte(&b, '\b')
			case 'f':  strings.write_byte(&b, '\f')
			case:
				strings.builder_destroy(&b)
				return "", false
			}
			continue
		}
		if c < 0x20 && c != '\t' {
			strings.builder_destroy(&b)
			return "", false
		}
		if c >= 0x80 {
			r, w := utf8.decode_rune_in_bytes(p.s[p.i:])
			if r == utf8.RUNE_ERROR && w == 1 {
				strings.builder_destroy(&b)
				return "", false
			}
			strings.write_bytes(&b, p.s[p.i:p.i + w])
			p.i += w
			continue
		}
		strings.write_byte(&b, c)
		p.i += 1
	}
	strings.builder_destroy(&b)
	return "", false
}

simple_is_bare :: proc(c: u8) -> bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-' || c == '_'
}

simple_read_key_part :: proc(p: ^Simple_Parser) -> (string, bool) {
	if simple_at(p, p.i) == '"' {
		return simple_read_string(p)
	}
	start := p.i
	for p.i < len(p.s) && simple_is_bare(p.s[p.i]) {
		p.i += 1
	}
	if p.i == start {
		return "", false
	}
	return strings.clone(string(p.s[start:p.i]), p.allocator), true
}

simple_add_entry :: proc(t: ^Simple_Table, key: string, val: Simple_Value) -> bool {
	if key in t.index {
		return false
	}
	idx := len(t.entries)
	append(&t.entries, Simple_Entry{key = key, value = val})
	t.index[key] = idx
	return true
}

simple_read_value :: proc(p: ^Simple_Parser) -> (Simple_Value, bool) {
	c := simple_at(p, p.i)
	switch c {
	case '"':
		s, ok := simple_read_string(p)
		if !ok {
			return {}, false
		}
		return Simple_Value{kind = .String, str = s}, true
	case '[':
		p.i += 1
		arr := make([dynamic]Simple_Value, 0, 0, p.allocator)
		for {
			simple_skip(p)
			if simple_at(p, p.i) == ']' {
				p.i += 1
				return Simple_Value{kind = .Array, array = arr}, true
			}
			elem, ok := simple_read_value(p)
			if !ok {
				for &e in arr {
					simple_destroy_value(&e, p.allocator)
				}
				delete(arr)
				return {}, false
			}
			append(&arr, elem)
			simple_skip(p)
			if simple_at(p, p.i) == ',' {
				p.i += 1
			} else if simple_at(p, p.i) != ']' {
				for &e in arr {
					simple_destroy_value(&e, p.allocator)
				}
				delete(arr)
				return {}, false
			}
		}
	case 't':
		if p.i + 4 <= len(p.s) && string(p.s[p.i:p.i + 4]) == "true" {
			p.i += 4
			return Simple_Value{kind = .Bool, b = true}, true
		}
		return {}, false
	case 'f':
		if p.i + 5 <= len(p.s) && string(p.s[p.i:p.i + 5]) == "false" {
			p.i += 5
			return Simple_Value{kind = .Bool, b = false}, true
		}
		return {}, false
	case '+', '-', '0' ..= '9':
		start := p.i
		if c == '+' || c == '-' {
			p.i += 1
		}
		is_float := false
		for p.i < len(p.s) {
			ch := p.s[p.i]
			if (ch >= '0' && ch <= '9') || ch == '_' {
				p.i += 1
			} else if ch == '.' || ch == 'e' || ch == 'E' {
				is_float = true
				p.i += 1
				if (ch == 'e' || ch == 'E') && p.i < len(p.s) && (p.s[p.i] == '+' || p.s[p.i] == '-') {
					p.i += 1
				}
			} else {
				break
			}
		}
		tok := string(p.s[start:p.i])
		if is_float {
			fv, ok := strconv.parse_f64(tok)
			if !ok {
				return {}, false
			}
			return Simple_Value{kind = .Float, f = fv}, true
		}
		iv, ok := strconv.parse_i64(tok)
		if !ok {
			return {}, false
		}
		return Simple_Value{kind = .Int, i = iv}, true
	}
	return {}, false
}

simple_parse :: proc(data: []u8, allocator := context.allocator) -> (Simple_Doc, bool) {
	p := Simple_Parser{s = data, i = 0, allocator = allocator}
	root := simple_new_table(allocator)
	cur := root
	doc := Simple_Doc{root = root, allocator = allocator}

	for {
		simple_skip(&p)
		if p.i >= len(p.s) {
			return doc, true
		}
		if p.s[p.i] == '[' {
			aot := simple_at(&p, p.i + 1) == '['
			p.i += 2 if aot else 1
			t := root
			for {
				simple_ws(&p)
				part, ok := simple_read_key_part(&p)
				if !ok {
					simple_destroy(&doc)
					return {}, false
				}
				simple_ws(&p)
				if simple_at(&p, p.i) == '.' {
					p.i += 1
					if idx, exists := t.index[part]; exists {
						delete(part, allocator)
						entry := &t.entries[idx]
						if entry.value.kind == .Table {
							t = entry.value.table
						} else if entry.value.kind == .Array && len(entry.value.array) > 0 {
							t = entry.value.array[len(entry.value.array) - 1].table
						} else {
							simple_destroy(&doc)
							return {}, false
						}
					} else {
						nt := simple_new_table(allocator)
						simple_add_entry(t, part, Simple_Value{kind = .Table, table = nt})
						t = nt
					}
					continue
				}
				if aot {
					if simple_at(&p, p.i) != ']' || simple_at(&p, p.i + 1) != ']' {
						delete(part, allocator)
						simple_destroy(&doc)
						return {}, false
					}
					p.i += 2
					nt := simple_new_table(allocator)
					if idx, exists := t.index[part]; exists {
						delete(part, allocator)
						append(&t.entries[idx].value.array, Simple_Value{kind = .Table, table = nt})
					} else {
						arr := make([dynamic]Simple_Value, 0, 1, allocator)
						append(&arr, Simple_Value{kind = .Table, table = nt})
						simple_add_entry(t, part, Simple_Value{kind = .Array, array = arr})
					}
					cur = nt
				} else {
					if simple_at(&p, p.i) != ']' {
						delete(part, allocator)
						simple_destroy(&doc)
						return {}, false
					}
					p.i += 1
					if idx, exists := t.index[part]; exists {
						delete(part, allocator)
						cur = t.entries[idx].value.table
					} else {
						nt := simple_new_table(allocator)
						simple_add_entry(t, part, Simple_Value{kind = .Table, table = nt})
						cur = nt
					}
				}
				break
			}
		} else {
			key, ok := simple_read_key_part(&p)
			if !ok {
				simple_destroy(&doc)
				return {}, false
			}
			simple_ws(&p)
			if simple_at(&p, p.i) != '=' {
				delete(key, allocator)
				simple_destroy(&doc)
				return {}, false
			}
			p.i += 1
			simple_ws(&p)
			val, vok := simple_read_value(&p)
			if !vok {
				delete(key, allocator)
				simple_destroy(&doc)
				return {}, false
			}
			if !simple_add_entry(cur, key, val) {
				delete(key, allocator)
				simple_destroy_value(&val, allocator)
				simple_destroy(&doc)
				return {}, false
			}
		}
		simple_ws(&p)
		if p.i < len(p.s) && p.s[p.i] == '#' {
			for p.i < len(p.s) && p.s[p.i] != '\n' {
				p.i += 1
			}
		}
		if p.i < len(p.s) && p.s[p.i] == '\r' {
			p.i += 1
		}
		if p.i < len(p.s) && p.s[p.i] == '\n' {
			p.i += 1
		}
	}
}

simple_count_nodes :: proc(t: ^Simple_Table) -> int {
	n := 1
	for &e in t.entries {
		n += simple_count_value(&e.value)
	}
	return n
}

simple_count_value :: proc(v: ^Simple_Value) -> int {
	switch v.kind {
	case .Table:
		return simple_count_nodes(v.table)
	case .Array:
		n := 1
		for &elem in v.array {
			n += simple_count_value(&elem)
		}
		return n
	case .String, .Int, .Float, .Bool:
		return 1
	}
	return 0
}
