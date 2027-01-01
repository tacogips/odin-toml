package toml

// Statement parser, table rules, dotted keys, headers, and comments.

import "base:intrinsics"

@(private)
skip_comment :: proc(p: ^Parser, $Between_Stmts: bool, $Recover: bool) -> bool {
	// p.s[p.i] == '#'
	stop := next_stop(p, p.i + 1, 0, false)
	if stop == p.n {
		p.i = p.n
		return true
	}
	c := p.s[stop]
	if c == '\n' {
		p.i = stop
		return true
	}
	if c == '\r' {
		if stop + 1 < p.n && p.s[stop + 1] == '\n' {
			p.i = stop
			return true
		}
		when Between_Stmts {
			p.stmt_start = p.i
			p.resync_done = false
			p.dup_stmt_key = false
		}
		fail(p, .Bare_Carriage_Return, stop, stop + 1)
		return false
	}
	when Between_Stmts {
		p.stmt_start = p.i
		p.resync_done = false
		p.dup_stmt_key = false
	}
	if c >= 0x80 {
		fail(p, .Invalid_UTF8, stop, bad_utf8_end(p.s, stop, p.n))
		return false
	}
	fail(p, .Control_Character_In_Comment, stop, stop + 1)
	return false
}

@(private)
skip_ws_newlines_comments :: #force_inline proc(p: ^Parser, $Between_Stmts: bool, $Recover: bool) -> bool {
	for p.i < p.n {
		c := p.s[p.i]
		if c == ' ' || c == '\t' || c == '\n' {
			p.i += 1
		} else if c == '#' {
			if !skip_comment(p, Between_Stmts, Recover) {
				return false
			}
		} else if c == '\r' {
			if p.i + 1 < p.n && p.s[p.i + 1] == '\n' {
				p.i += 2
			} else {
				when Between_Stmts {
					p.stmt_start = p.i
					p.resync_done = false
					p.dup_stmt_key = false
				}
				fail(p, .Bare_Carriage_Return, p.i, p.i + 1)
				return false
			}
		} else {
			return true
		}
	}
	return true
}

@(private)
check_eol :: #force_inline proc(p: ^Parser, is_header: bool) -> bool {
	for p.i < p.n && (p.s[p.i] == ' ' || p.s[p.i] == '\t') {
		p.i += 1
	}
	if p.i >= p.n {
		return true
	}
	c := p.s[p.i]
	if c == '\n' {
		p.i += 1
		return true
	}
	return check_eol_slow(p, is_header)
}

@(private)
check_eol_slow :: #force_no_inline proc(p: ^Parser, is_header: bool) -> bool {
	c := p.s[p.i]
	if c == '#' {
		if !skip_comment(p, false, false) {
			return false
		}
		if p.i >= p.n {
			return true
		}
		c = p.s[p.i]
	}
	if c == '\n' {
		p.i += 1
		return true
	}
	if c == '\r' {
		if p.i + 1 < p.n && p.s[p.i + 1] == '\n' {
			p.i += 2
			return true
		}
		fail(p, .Bare_Carriage_Return, p.i, p.i + 1)
		return false
	}
	if c < 0x20 || c == 0x7F {
		fail(p, .Control_Character, p.i, p.i + 1)
		return false
	}
	if c >= 0x80 {
		if is_utf8_at(p.s, p.i, p.n, 0xEF, 0xBB, 0xBF) {
			fail(p, .Misplaced_BOM, p.i, p.i + 3)
			return false
		}
		if utf8_seq_len(p.s, p.i, p.n) == 0 {
			fail(p, .Invalid_UTF8, p.i, bad_utf8_end(p.s, p.i, p.n))
			return false
		}
	}
	end := scan_unquoted_end(p.s, p.i, p.n)
	if end == p.i {
		end = p.i + 1
	}
	fail(p, .Text_After_Header if is_header else .Text_After_Value, p.i, end)
	return false
}

@(private)
part_key_slice :: #force_inline proc "contextless" (p: ^Parser, part: Key_Part) -> []u8 {
	if part.escaped {
		return p.escapes[part.off : part.off + part.len]
	}
	return p.s[part.off : part.off + part.len]
}

// read_dotted_key_value_slow handles key-value statements whose key contains '.'.
// Prefix nodes are linked through Node.next (with part.end stored temporarily in text.off)
// so recursive calls inside inline tables keep no large arrays on the stack.
@(private, cold)
read_dotted_key_value_slow :: #force_no_inline proc(
	p: ^Parser,
	base_table: u32,
	depth_base: int,
	in_inline: bool,
	first_part: Key_Part,
) -> bool {
	prefix_head: u32 = NIL
	prefix_tail: u32 = NIL
	prefix_count := 0
	part := first_part

	for {
		if depth_base + prefix_count + 1 > p.opts.max_depth {
			fail(p, .Too_Deep, p.i, p.i + 1)
			return false
		}
		id, aok := alloc_node(p)
		if !aok {
			return false
		}
		flags: Flags = {.Key_Escaped} if part.escaped else {}
		nd := Node{
			key_off = part.off,
			key_len = part.len,
			val_pos = u32(part.start),
			next    = NIL,
			parent  = NIL,
			kind    = .None,
			flags   = flags,
		}
		nd.text.off = u32(part.end)
		p.nodes[id] = nd
		if prefix_head == NIL {
			prefix_head = id
		} else {
			p.nodes[prefix_tail].next = id
		}
		prefix_tail = id
		prefix_count += 1

		p.i += 1 // consume '.'
		skip_ws(p)
		pok: bool
		part, pok = read_key_part(p, .Empty_Key_Part)
		if !pok {
			return false
		}
		skip_ws(p)
		if p.i >= p.n || p.s[p.i] != '.' {
			break
		}
	}

	if p.i >= p.n || p.s[p.i] != '=' {
		fail_missing_equals(p)
		return false
	}
	p.i += 1
	skip_ws(p)

	val_id, aok := alloc_node(p)
	if !aok {
		return false
	}
	if !read_value(p, val_id, depth_base + prefix_count) {
		return false
	}
	if !in_inline {
		if !check_eol(p, false) {
			return false
		}
	}

	target, _, fok := follow_prefix_parts(
		p,
		base_table,
		depth_base,
		prefix_head,
		prefix_count,
		0,
		false,
	)
	if !fok {
		return false
	}

	last_key := part_key_slice(p, part)
	existing, slot_idx, tag := find_key_slot(p, target, last_key)
	if existing != 0 {
		p.dup_stmt_key = !in_inline
		fail(p, .Duplicate_Key, part.start, part.end, node_key_offset_raw(p.s[:p.n], p.escapes, &p.nodes[existing]))
		return false
	}
	p.nodes[val_id].key_off = part.off
	p.nodes[val_id].key_len = part.len
	if part.escaped {
		p.nodes[val_id].flags += {.Key_Escaped}
	}
	if !add_child_node(p, target, val_id, slot_idx, tag) {
		return false
	}
	mark_dotted_ancestors(p, target, base_table)
	return true
}

// fail_bad_byte reports Control_Character, Bare_Carriage_Return, Misplaced_BOM, or Invalid_UTF8
// when pos points to one of those disallowed bytes outside strings and comments.
@(private, cold)
fail_bad_byte :: #force_no_inline proc(p: ^Parser, pos: int) -> bool {
	if pos >= p.n {
		return false
	}
	c := p.s[pos]
	if c == '\r' {
		if pos + 1 < p.n && p.s[pos + 1] == '\n' {
			return false
		}
		fail(p, .Bare_Carriage_Return, pos, pos + 1)
		return true
	}
	if (c < 0x20 && c != '\t' && c != '\n') || c == 0x7F {
		fail(p, .Control_Character, pos, pos + 1)
		return true
	}
	if c >= 0x80 {
		if is_utf8_at(p.s, pos, p.n, 0xEF, 0xBB, 0xBF) {
			fail(p, .Misplaced_BOM, pos, pos + 3)
			return true
		}
		if utf8_seq_len(p.s, pos, p.n) == 0 {
			fail(p, .Invalid_UTF8, pos, bad_utf8_end(p.s, pos, p.n))
			return true
		}
	}
	return false
}

@(private, cold)
fail_missing_equals :: #force_no_inline proc(p: ^Parser) {
	pos := p.i
	if fail_bad_byte(p, pos) {
		return
	}
	end := pos
	if pos < p.n {
		c := p.s[pos]
		if c == ':' {
			end = pos + 1
		} else if is_fullwidth_sep(p.s, pos, p.n) {
			end = pos + 3
		}
	}
	fail(p, .Missing_Equals, pos, end)
}

@(private)
table_depth :: proc "contextless" (p: ^Parser, table_id: u32) -> int {
	d := 0
	cur := table_id
	for cur != 0 && cur != NIL {
		cur = p.nodes[cur].parent
		d += 1
	}
	return d
}

// follow_prefix_parts walks or creates intermediate tables according to TOML table definition rules.
// Checks real nesting depth (including array-of-tables levels) before linking any new node.
@(private)
follow_prefix_parts :: proc(
	p: ^Parser,
	start_table: u32,
	start_depth: int,
	prefix_head: u32,
	prefix_count: int,
	extra_depth: int,
	is_header: bool,
) -> (target: u32, target_depth: int, ok: bool) {
	cur := start_table
	depth := start_depth
	creating := false
	idx := 0
	nid := prefix_head

	for nid != NIL {
		next_nid := p.nodes[nid].next
		part_start := int(p.nodes[nid].val_pos)
		part_end := int(p.nodes[nid].text.off)

		if !creating {
			key_bytes := node_key_slice(p.s[:p.n], p.escapes, &p.nodes[nid])
			existing, slot_idx, tag := find_key_slot(p, cur, key_bytes)
			if existing != 0 {
				ex := &p.nodes[existing]
				if is_header {
					if ex.kind == .Table {
						if ex.def == .Inline {
							fail(p, .Inline_Table_Extended, part_start, part_end, node_key_offset_raw(p.s[:p.n], p.escapes, ex))
							return 0, 0, false
						}
						depth += 1
						if depth > p.opts.max_depth {
							fail(p, .Too_Deep, part_start, part_end)
							return 0, 0, false
						}
						// Implicit, Dotted, or Header: enter.
						cur = existing
						nid = next_nid
						idx += 1
						continue
					}
					if ex.kind == .Array {
						if ex.def == .Array_Of_Tables {
							// Enter the array and its last element table (+2 depth levels).
							depth += 2
							if depth > p.opts.max_depth {
								fail(p, .Too_Deep, part_start, part_end)
								return 0, 0, false
							}
							cur = ex.list.last
							nid = next_nid
							idx += 1
							continue
						}
						fail(p, .Static_Array_Extended, part_start, part_end, node_key_offset_raw(p.s[:p.n], p.escapes, ex))
						return 0, 0, false
					}
					fail(p, .Key_Is_Not_Table, part_start, part_end, node_key_offset_raw(p.s[:p.n], p.escapes, ex))
					return 0, 0, false
				} else {
					// Dotted key
					if ex.kind == .Table {
						switch ex.def {
						case .Implicit, .Dotted:
							depth += 1
							if depth > p.opts.max_depth {
								fail(p, .Too_Deep, part_start, part_end)
								return 0, 0, false
							}
							cur = existing
							nid = next_nid
							idx += 1
							continue
						case .Header:
							fail(p, .Dotted_Key_Into_Defined_Table, part_start, part_end, int(ex.val_pos))
							return 0, 0, false
						case .Inline:
							fail(p, .Inline_Table_Extended, part_start, part_end, node_key_offset_raw(p.s[:p.n], p.escapes, ex))
							return 0, 0, false
						case .Array_Of_Tables, .Static:
							fail(p, .Key_Is_Not_Table, part_start, part_end, node_key_offset_raw(p.s[:p.n], p.escapes, ex))
							return 0, 0, false
						}
					}
					if ex.kind == .Array && ex.def == .Array_Of_Tables {
						fail(p, .Key_Is_Array_Of_Tables, part_start, part_end, int(ex.val_pos))
						return 0, 0, false
					}
					fail(p, .Key_Is_Not_Table, part_start, part_end, node_key_offset_raw(p.s[:p.n], p.escapes, ex))
					return 0, 0, false
				}
			}
			// Check final depth before linking any new intermediate table.
			rem := prefix_count - idx
			if depth + rem + extra_depth > p.opts.max_depth {
				fail(p, .Too_Deep, part_start, part_end)
				return 0, 0, false
			}
			creating = true
			p.nodes[nid].next = 0
			p.nodes[nid].list = {}
			p.nodes[nid].kind = .Table
			p.nodes[nid].def = .Implicit if is_header else .Dotted
			if !add_child_node(p, cur, nid, slot_idx, tag) {
				return 0, 0, false
			}
			cur = nid
			depth += 1
			nid = next_nid
			idx += 1
			continue
		}

		// Create new intermediate table using scratch node nid.
		p.nodes[nid].next = 0
		p.nodes[nid].list = {}
		p.nodes[nid].kind = .Table
		p.nodes[nid].def = .Implicit if is_header else .Dotted
		if !add_child_node(p, cur, nid) {
			return 0, 0, false
		}
		cur = nid
		depth += 1
		nid = next_nid
		idx += 1
	}
	return cur, depth, true
}

@(private)
mark_dotted_ancestors :: proc "contextless" (p: ^Parser, leaf_table: u32, stop_table: u32) {
	cur := leaf_table
	for cur != stop_table && cur != 0 && cur != NIL {
		if p.nodes[cur].kind == .Table && p.nodes[cur].def == .Implicit {
			p.nodes[cur].def = .Dotted
		}
		cur = p.nodes[cur].parent
	}
}

@(private, cold)
key_source_range :: proc(p: ^Parser, k_off, k_len: u32, k_esc: bool) -> (k_start, k_end: int) {
	if k_esc {
		k_start = int(intrinsics.unaligned_load((^u32)(&p.escapes[k_off - 4])))
		j := k_start + 1
		for j < p.n && p.s[j] != '"' {
			if p.s[j] == '\\' && j + 1 < p.n {
				j += 2
			} else {
				j += 1
			}
		}
		k_end = (j + 1) if j < p.n else p.n
		return
	}
	off := int(k_off)
	if off > 0 && (p.s[off - 1] == '"' || p.s[off - 1] == '\'') {
		return off - 1, off + int(k_len) + 1
	}
	return off, off + int(k_len)
}

@(private, cold)
fail_duplicate_key :: #force_no_inline proc(p: ^Parser, k_off, k_len: u32, k_esc: bool, existing: u32, is_stmt_key: bool) {
	k_start, k_end := key_source_range(p, k_off, k_len, k_esc)
	p.dup_stmt_key = is_stmt_key
	fail(p, .Duplicate_Key, k_start, k_end, node_key_offset_raw(p.s[:p.n], p.escapes, &p.nodes[existing]))
}

@(private)
read_key_value_into :: #force_inline proc(p: ^Parser, base_table: u32, depth_base: int, in_inline: bool) -> bool {
	k_off, k_len: u32
	k_esc := false
	fast: {
		st := p.i
		if st < p.n && BARE_KEY[p.s[st]] {
			j := st + 1
			for j < p.n && BARE_KEY[p.s[j]] {
				j += 1
			}
			if j < p.n && (p.s[j] == ' ' || p.s[j] == '=') {
				k_off, k_len = u32(st), u32(j - st)
				p.i = j
				break fast
			}
		}
		pt, pok := read_key_part(p, .Missing_Key)
		if !pok {
			return false
		}
		k_off, k_len, k_esc = pt.off, pt.len, pt.escaped
	}
	if p.i < p.n && p.s[p.i] == ' ' {
		p.i += 1
	}
	skip_ws(p)
	if p.i < p.n && p.s[p.i] == '.' {
		k_start, k_end := key_source_range(p, k_off, k_len, k_esc)
		return read_dotted_key_value_slow(p, base_table, depth_base, in_inline, Key_Part{k_off, k_len, k_esc, k_start, k_end})
	}
	if p.i >= p.n || p.s[p.i] != '=' {
		fail_missing_equals(p)
		return false
	}
	p.i += 1
	if p.i < p.n && p.s[p.i] == ' ' {
		p.i += 1
	}
	skip_ws(p)

	val_id, aok := alloc_node(p)
	if !aok {
		return false
	}
	if !read_value(p, val_id, depth_base) {
		return false
	}
	if !in_inline {
		if !check_eol(p, false) {
			return false
		}
	}

	last_key := p.escapes[k_off : k_off + k_len] if k_esc else p.s[k_off : k_off + k_len]
	existing, slot_idx, tag := find_key_slot(p, base_table, last_key)
	if existing != 0 {
		fail_duplicate_key(p, k_off, k_len, k_esc, existing, !in_inline)
		return false
	}

	vn := &p.nodes[val_id]
	vn.key_off = k_off
	vn.key_len = k_len
	if k_esc {
		vn.flags += {.Key_Escaped}
	}
	if !add_child_node(p, base_table, val_id, slot_idx, tag) {
		return false
	}
	return true
}

@(private)
read_header :: #force_no_inline proc(p: ^Parser) -> (new_table: u32, is_dup_header: bool, ok: bool) {
	open_pos := p.i
	aot := false
	if open_pos + 1 < p.n && p.s[open_pos + 1] == '[' {
		aot = true
		p.i = open_pos + 2
	} else {
		p.i = open_pos + 1
		ws_end := p.i
		for ws_end < p.n && (p.s[ws_end] == ' ' || p.s[ws_end] == '\t') {
			ws_end += 1
		}
		if ws_end > p.i && ws_end < p.n && p.s[ws_end] == '[' {
			fail(p, .Split_Header_Brackets, open_pos, ws_end + 1)
			return 0, false, false
		}
	}

	skip_ws(p)
	if p.i < p.n && p.s[p.i] == ']' {
		fail(p, .Empty_Header, open_pos, p.i + (2 if aot && p.i + 1 < p.n && p.s[p.i + 1] == ']' else 1))
		return 0, false, false
	}
	if p.i < p.n && p.s[p.i] == '.' {
		fail(p, .Empty_Key_Part, p.i, p.i)
		return 0, false, false
	}

	prefix_head: u32 = NIL
	prefix_tail: u32 = NIL
	prefix_count := 0
	last_part, kok := read_key_part(p, .Empty_Header)
	if !kok {
		return 0, false, false
	}
	for {
		skip_ws(p)
		if p.i >= p.n || p.s[p.i] != '.' {
			break
		}
		if prefix_count + 1 > p.opts.max_depth {
			fail(p, .Too_Deep, p.i, p.i + 1)
			return 0, false, false
		}
		id, aok := alloc_node(p)
		if !aok {
			return 0, false, false
		}
		flags: Flags = {.Key_Escaped} if last_part.escaped else {}
		nd := Node{
			key_off = last_part.off,
			key_len = last_part.len,
			val_pos = u32(last_part.start),
			next    = NIL,
			parent  = NIL,
			kind    = .None,
			flags   = flags,
		}
		nd.text.off = u32(last_part.end)
		p.nodes[id] = nd
		if prefix_head == NIL {
			prefix_head = id
		} else {
			p.nodes[prefix_tail].next = id
		}
		prefix_tail = id
		prefix_count += 1

		p.i += 1
		skip_ws(p)
		last_part, kok = read_key_part(p, .Empty_Key_Part)
		if !kok {
			return 0, false, false
		}
	}

	extra_depth := 2 if aot else 1
	if prefix_count + extra_depth > p.opts.max_depth {
		fail(p, .Too_Deep, last_part.start, last_part.end)
		return 0, false, false
	}

	skip_ws(p)
	if aot {
		if p.i >= p.n || p.s[p.i] != ']' {
			if fail_bad_byte(p, p.i) {
				return 0, false, false
			}
			end_pos := header_eol_pos(p)
			fail(p, .Unclosed_Header, end_pos, end_pos, open_pos)
			return 0, false, false
		}
		if p.i + 1 >= p.n || p.s[p.i + 1] != ']' {
			ws_end := p.i + 1
			for ws_end < p.n && (p.s[ws_end] == ' ' || p.s[ws_end] == '\t') {
				ws_end += 1
			}
			if ws_end < p.n && p.s[ws_end] == ']' {
				fail(p, .Split_Header_Brackets, p.i, ws_end + 1)
				return 0, false, false
			}
			if fail_bad_byte(p, ws_end) {
				return 0, false, false
			}
			end_pos := header_eol_pos(p)
			fail(p, .Unclosed_Header, end_pos, end_pos, open_pos)
			return 0, false, false
		}
		p.i += 2
	} else {
		if p.i >= p.n || p.s[p.i] != ']' {
			if fail_bad_byte(p, p.i) {
				return 0, false, false
			}
			end_pos := header_eol_pos(p)
			fail(p, .Unclosed_Header, end_pos, end_pos, open_pos)
			return 0, false, false
		}
		p.i += 1
	}

	if !check_eol(p, true) {
		return 0, false, false
	}

	// Follow prefix parts from root (node 0), tracking real depth including array levels.
	target: u32 = 0
	target_depth := 0
	if prefix_count > 0 {
		fok: bool
		target, target_depth, fok = follow_prefix_parts(
			p,
			0,
			0,
			prefix_head,
			prefix_count,
			extra_depth,
			true,
		)
		if !fok {
			return 0, false, false
		}
	}

	if target_depth + extra_depth > p.opts.max_depth {
		fail(p, .Too_Deep, last_part.start, last_part.end)
		return 0, false, false
	}

	if !reserve_nodes(p, 2 if aot else 1) {
		return 0, false, false
	}
	last_key := part_key_slice(p, last_part)
	existing, slot_idx, tag := find_key_slot(p, target, last_key)

	if aot {
		if existing != 0 {
			ex := &p.nodes[existing]
			if ex.kind == .Array && ex.def == .Array_Of_Tables {
				elem_id, aok := alloc_node(p)
				if !aok {
					return 0, false, false
				}
				p.nodes[elem_id] = Node{
					val_pos = u32(open_pos),
					parent  = NIL,
					kind    = .Table,
					def     = .Header,
				}
				link_child(p, existing, elem_id)
				return elem_id, false, true
			}
			if ex.kind == .Table {
				fail(p, .Key_Is_Table, last_part.start, last_part.end, int(ex.val_pos))
				return 0, false, false
			}
			if ex.kind == .Array {
				fail(p, .Static_Array_Extended, last_part.start, last_part.end, node_key_offset_raw(p.s[:p.n], p.escapes, ex))
				return 0, false, false
			}
			fail(p, .Key_Is_Not_Table, last_part.start, last_part.end, node_key_offset_raw(p.s[:p.n], p.escapes, ex))
			return 0, false, false
		}
		// New array of tables + first element.
		arr_id, aok1 := alloc_node(p)
		if !aok1 {
			return 0, false, false
		}
		elem_id, aok2 := alloc_node(p)
		if !aok2 {
			return 0, false, false
		}
		flags: Flags = {.Key_Escaped} if last_part.escaped else {}
		p.nodes[arr_id] = Node{
			key_off = last_part.off,
			key_len = last_part.len,
			val_pos = u32(open_pos),
			parent  = NIL,
			kind    = .Array,
			def     = .Array_Of_Tables,
			flags   = flags,
		}
		if !add_child_node(p, target, arr_id, slot_idx, tag) {
			return 0, false, false
		}
		p.nodes[elem_id] = Node{
			val_pos = u32(open_pos),
			parent  = NIL,
			kind    = .Table,
			def     = .Header,
		}
		link_child(p, arr_id, elem_id)
		return elem_id, false, true
	}

	// Standard table header [t].
	if existing != 0 {
		ex := &p.nodes[existing]
		if ex.kind == .Table {
			switch ex.def {
			case .Implicit:
				ex.def = .Header
				ex.val_pos = u32(open_pos)
				return existing, false, true
			case .Header:
				fail(p, .Duplicate_Table, last_part.start, last_part.end, int(ex.val_pos))
				return existing, true, false
			case .Dotted:
				fail(p, .Table_Defined_By_Dotted_Key, last_part.start, last_part.end, int(ex.val_pos))
				return 0, false, false
			case .Inline:
				fail(p, .Inline_Table_Extended, last_part.start, last_part.end, node_key_offset_raw(p.s[:p.n], p.escapes, ex))
				return 0, false, false
			case .Array_Of_Tables, .Static:
				fail(p, .Key_Is_Not_Table, last_part.start, last_part.end, node_key_offset_raw(p.s[:p.n], p.escapes, ex))
				return 0, false, false
			}
		}
		if ex.kind == .Array && ex.def == .Array_Of_Tables {
			fail(p, .Key_Is_Array_Of_Tables, last_part.start, last_part.end, int(ex.val_pos))
			return 0, false, false
		}
		fail(p, .Key_Is_Not_Table, last_part.start, last_part.end, node_key_offset_raw(p.s[:p.n], p.escapes, ex))
		return 0, false, false
	}

	tbl_id, aok := alloc_node(p)
	if !aok {
		return 0, false, false
	}
	flags: Flags = {.Key_Escaped} if last_part.escaped else {}
	p.nodes[tbl_id] = Node{
		key_off = last_part.off,
		key_len = last_part.len,
		val_pos = u32(open_pos),
		parent  = NIL,
		kind    = .Table,
		def     = .Header,
		flags   = flags,
	}
	if !add_child_node(p, target, tbl_id, slot_idx, tag) {
		return 0, false, false
	}
	return tbl_id, false, true
}

@(private)
header_eol_pos :: proc "contextless" (p: ^Parser) -> int {
	j := p.i
	for j < p.n && p.s[j] != '\n' && p.s[j] != '\r' {
		j += 1
	}
	return j
}

@(private)
make_bad_header_table :: proc(p: ^Parser, open_pos: int) -> u32 {
	id, ok := alloc_node(p)
	if !ok {
		return 0
	}
	// Extract text between outer brackets without leading/trailing blanks.
	start := open_pos + 1
	aot := start < p.n && p.s[start] == '['
	if aot {
		start += 1
	}
	end := start
	in_q: u8 = 0
	for end < p.n {
		c := p.s[end]
		if c == '\n' || c == '\r' {
			break
		}
		if in_q != 0 {
			if in_q == '"' && c == '\\' && end + 1 < p.n {
				end += 2
				continue
			}
			if c == in_q {
				in_q = 0
			}
			end += 1
			continue
		}
		if c == '"' || c == '\'' {
			in_q = c
			end += 1
			continue
		}
		if c == '#' || c == ']' {
			break
		}
		end += 1
	}
	for start < end && (p.s[start] == ' ' || p.s[start] == '\t') {
		start += 1
	}
	for end > start && (p.s[end - 1] == ' ' || p.s[end - 1] == '\t') {
		end -= 1
	}
	p.nodes[id] = Node{
		key_off = u32(start),
		key_len = u32(end - start),
		val_pos = u32(open_pos),
		parent  = NIL,
		kind    = .Table,
		def     = .Header,
		flags   = {.Bad_Header},
	}
	return id
}

@(private)
line_start_of :: #force_inline proc "contextless" (p: ^Parser, pos: int) -> int {
	min_pos := 3 if p.has_bom else 0
	if pos <= min_pos || p.s[pos - 1] == '\n' {
		return pos
	}
	j := pos - 1
	for j > min_pos && p.s[j - 1] != '\n' {
		j -= 1
	}
	return j
}

@(private)
parse_document :: proc(p: ^Parser) {
	// Skip optional UTF-8 BOM at offset 0.
	if p.n >= 3 && p.s[0] == 0xEF && p.s[1] == 0xBB && p.s[2] == 0xBF {
		p.i = 3
		p.has_bom = true
	}

	if p.opts.recover {
		parse_document_loop(p, true)
	} else {
		parse_document_loop(p, false)
	}
}

@(private)
parse_document_loop :: proc(p: ^Parser, $Recover: bool) {
	when Recover {
		in_dup_table := false
		work_limit := 32 * p.n + 1024 * 1024
	}

	for {
		if !skip_ws_newlines_comments(p, true, Recover) {
			when Recover {
				if p.oom {
					return
				}
				if !recover_after_error(p, work_limit) {
					return
				}
				continue
			} else {
				return
			}
		}
		if p.i >= p.n {
			return
		}

		p.stmt_start = p.i
		p.stmt_nodes = p.node_len
		when Recover {
			p.stmt_esc = p.esc_len
			p.dup_stmt_key = false
			p.resync_done = false
		}

		if p.s[p.i] == '[' {
			when Recover {
				open_pos := p.i
				new_tbl, is_dup, ok := read_header(p)
			} else {
				new_tbl, _, ok := read_header(p)
			}
			if ok {
				p.cur_table = new_tbl
				p.cur_depth = table_depth(p, new_tbl)
				when Recover {
					in_dup_table = false
					if p.i > p.max_reached {
						p.max_reached = p.i
					}
				}
				continue
			}
			when Recover {
				if p.oom {
					return
				}
				rollback_statement(p)
				if is_dup {
					p.cur_table = new_tbl
					p.cur_depth = table_depth(p, new_tbl)
					in_dup_table = true
				} else {
					bad_tbl := make_bad_header_table(p, open_pos)
					if p.oom {
						return
					}
					p.cur_table = bad_tbl
					p.cur_depth = 1
					in_dup_table = false
				}
				if !recover_after_error(p, work_limit) {
					return
				}
				continue
			} else {
				return
			}
		}

		// Key-value statement.
		when Recover {
			err_before := p.err_len
		}
		ok := read_key_value_into(p, p.cur_table, p.cur_depth, false)
		if ok {
			when Recover {
				if p.i > p.max_reached {
					p.max_reached = p.i
				}
			}
			continue
		}
		when Recover {
			if p.oom {
				return
			}
			// In a recovered Duplicate_Table section, drop silently only if the duplicate is
			// the statement's own key in the current table (not inside an inline table).
			if in_dup_table && p.dup_stmt_key && p.err_len > err_before && p.errors[p.err_len - 1].kind == .Duplicate_Key {
				p.err_len = err_before
				rollback_statement(p)
				if p.i > p.max_reached {
					p.max_reached = p.i
				}
				if p.reread_bytes > work_limit {
					p.incomplete = true
					return
				}
				continue
			}
			rollback_statement(p)
			if !recover_after_error(p, work_limit) {
				return
			}
		} else {
			return
		}
	}
}


