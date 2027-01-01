package toml

import table "core/table"

// Table header parsing ([table] and [[array.of.tables]]) and bad-header recovery helpers.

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
		verdict := table.array_key(found_at(p, existing))
		if verdict == .Append {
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
		if verdict != .Create {
			fail_definition(p, verdict, last_part.start, last_part.end, &p.nodes[existing])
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

	verdict := table.table_key(found_at(p, existing))
	if verdict == .Open {
		p.nodes[existing].def = .Header
		p.nodes[existing].val_pos = u32(open_pos)
		return existing, false, true
	}
	if verdict != .Create {
		fail_definition(p, verdict, last_part.start, last_part.end, &p.nodes[existing])
		return existing, verdict == .Duplicate_Table, false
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
