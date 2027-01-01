package toml

import "base:intrinsics"

@(private)
is_valid_value :: #force_inline proc "contextless" (v: Value) -> bool {
	return v.doc != nil && !v.doc.failed && v.doc.node_count > 0 && v.id < v.doc.node_count && v.doc.nodes[v.id].kind != .None
}

root :: proc(doc: ^Document) -> Value {
	if doc == nil || doc.failed || doc.node_count == 0 {
		return Value{}
	}
	return Value{doc = doc, id = 0}
}

kind :: proc(v: Value) -> Kind {
	if !is_valid_value(v) {
		return .None
	}
	return v.doc.nodes[v.id].kind
}

length :: proc(v: Value) -> int {
	if !is_valid_value(v) {
		return 0
	}
	n := &v.doc.nodes[v.id]
	if n.kind == .Table || n.kind == .Array {
		return int(n.list.count)
	}
	return 0
}

lookup :: proc(v: Value, path: ..Path) -> (res: Value, ok: bool) #optional_ok {
	if !is_valid_value(v) {
		return Value{}, false
	}
	cur := v.id
	doc := v.doc
	for step in path {
		n := &doc.nodes[cur]
		switch s in step {
		case string:
			if n.kind != .Table {
				return Value{}, false
			}
			child := lookup_in_doc(doc, cur, transmute([]u8)s)
			if child == 0 {
				return Value{}, false
			}
			cur = child
		case int:
			if n.kind != .Array || s < 0 || u32(s) >= n.list.count {
				return Value{}, false
			}
			last := n.list.last
			elem := doc.nodes[last].next
			for _ in 0 ..< s {
				elem = doc.nodes[elem].next
			}
			cur = elem
		}
	}
	return Value{doc = doc, id = cur}, true
}

get_string :: proc(v: Value, path: ..Path) -> (res: string, ok: bool) #optional_ok {
	target, found := lookup(v, ..path)
	if !found {
		return "", false
	}
	n := &target.doc.nodes[target.id]
	if n.kind != .String {
		return "", false
	}
	if .Value_Escaped in n.flags {
		return string(target.doc.escapes[n.text.off : n.text.off + n.text.len]), true
	}
	return string(target.doc.source[n.text.off : n.text.off + n.text.len]), true
}

get_int :: proc(v: Value, path: ..Path) -> (res: i64, ok: bool) #optional_ok {
	target, found := lookup(v, ..path)
	if !found {
		return 0, false
	}
	n := &target.doc.nodes[target.id]
	if n.kind != .Integer {
		return 0, false
	}
	raw := target.doc.source[n.text.off : n.text.off + n.text.len]
	return parse_int_value(raw)
}

get_float :: proc(v: Value, path: ..Path) -> (res: f64, ok: bool) #optional_ok {
	target, found := lookup(v, ..path)
	if !found {
		return 0, false
	}
	n := &target.doc.nodes[target.id]
	if n.kind != .Float {
		return 0, false
	}
	raw := target.doc.source[n.text.off : n.text.off + n.text.len]
	return parse_float_value(raw)
}

get_bool :: proc(v: Value, path: ..Path) -> (res: bool, ok: bool) #optional_ok {
	target, found := lookup(v, ..path)
	if !found {
		return false, false
	}
	n := &target.doc.nodes[target.id]
	if n.kind != .Boolean {
		return false, false
	}
	return .True in n.flags, true
}

get_date_time :: proc(v: Value, path: ..Path) -> (res: Date_Time, ok: bool) #optional_ok {
	target, found := lookup(v, ..path)
	if !found {
		return Date_Time{}, false
	}
	n := &target.doc.nodes[target.id]
	#partial switch n.kind {
	case .Offset_Date_Time, .Local_Date_Time, .Local_Date, .Local_Time:
		raw := target.doc.source[n.text.off : n.text.off + n.text.len]
		return parse_datetime_value(raw, n.kind)
	}
	return Date_Time{}, false
}

get_table :: proc(v: Value, path: ..Path) -> (res: Value, ok: bool) #optional_ok {
	target, found := lookup(v, ..path)
	if !found || target.doc.nodes[target.id].kind != .Table {
		return Value{}, false
	}
	return target, true
}

get_array :: proc(v: Value, path: ..Path) -> (res: Value, ok: bool) #optional_ok {
	target, found := lookup(v, ..path)
	if !found || target.doc.nodes[target.id].kind != .Array {
		return Value{}, false
	}
	return target, true
}

number_text :: proc(v: Value) -> (res: string, ok: bool) #optional_ok {
	if !is_valid_value(v) {
		return "", false
	}
	n := &v.doc.nodes[v.id]
	#partial switch n.kind {
	case .Integer, .Float, .Offset_Date_Time, .Local_Date_Time, .Local_Date, .Local_Time:
		return string(v.doc.source[n.text.off : n.text.off + n.text.len]), true
	}
	return "", false
}

iterate :: proc(v: Value) -> Iterator {
	if !is_valid_value(v) {
		return Iterator{done = true}
	}
	n := &v.doc.nodes[v.id]
	if (n.kind != .Table && n.kind != .Array) || n.list.count == 0 {
		return Iterator{done = true}
	}
	last := n.list.last
	return Iterator{
		doc      = v.doc,
		cur      = v.doc.nodes[last].next,
		last     = last,
		is_array = n.kind == .Array,
		done     = false,
	}
}

next :: proc(it: ^Iterator) -> (entry: Entry, ok: bool) {
	if it == nil || it.done || it.doc == nil {
		return Entry{}, false
	}
	id := it.cur
	n := &it.doc.nodes[id]
	key_str := ""
	if !it.is_array {
		key_str = string(node_key_slice(it.doc.source, it.doc.escapes, n))
	}
	if id == it.last {
		it.done = true
	} else {
		it.cur = n.next
	}
	return Entry{key = key_str, value = Value{doc = it.doc, id = id}}, true
}

@(private)
node_key_offset_raw :: proc(source: []u8, escapes: []u8, n: ^Node) -> int {
	if .Key_Escaped in n.flags {
		assert(n.key_off >= 4 && int(n.key_off) <= len(escapes))
		return int(intrinsics.unaligned_load((^u32)(&escapes[n.key_off - 4])))
	}
	off := int(n.key_off)
	if off > 0 {
		prev := source[off - 1]
		if prev == '"' || prev == '\'' {
			return off - 1
		}
	}
	return off
}

key_offset :: proc(v: Value) -> int {
	if !is_valid_value(v) || v.id == 0 {
		return -1
	}
	n := &v.doc.nodes[v.id]
	if n.parent == NIL || v.doc.nodes[n.parent].kind != .Table {
		return -1
	}
	return node_key_offset_raw(v.doc.source, v.doc.escapes, n)
}

value_offset :: proc(v: Value) -> int {
	if !is_valid_value(v) {
		return -1
	}
	return int(v.doc.nodes[v.id].val_pos)
}

key_location :: proc(v: Value) -> Location {
	off := key_offset(v)
	if off < 0 {
		return Location{}
	}
	l: Locator
	return locate(&l, v.doc, off)
}

value_location :: proc(v: Value) -> Location {
	off := value_offset(v)
	if off < 0 {
		return Location{}
	}
	l: Locator
	return locate(&l, v.doc, off)
}

locate :: proc(l: ^Locator, doc: ^Document, offset: int) -> Location {
	if doc == nil || offset < 0 || offset > len(doc.source) {
		return Location{}
	}
	return locate_offset(l, doc.source, offset)
}
