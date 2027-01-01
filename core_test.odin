#+test
package toml

// The loops that the library keeps for speed give the same as their proved plain forms, for all short inputs.
import "core:fmt"
import "core:strings"
import "core:sys/posix"
import "core:testing"
import probe "core/probe"
import resume "core/resume"
import scan "core/scan"

@(private = "file", rodata)
ALPHABET := [?]u8{'"', '\'', '\\', '\t', '\n', '\r', 0x1F, 'a', 0x7F, 0x80, 0x8F, 0x90, 0x9F, 0xA0, 0xBF, 0xC1, 0xC2, 0xE0, 0xE1, 0xED, 0xF0, 0xF4, 0xF5}

// Room for a short input whose end is the end of a page that may be read; the next page may not.
@(private = "file")
guarded_alloc :: proc() -> (room: []u8, page_size: uint) {
	when ODIN_OS == .Darwin || ODIN_OS == .Linux {
		size := uint(posix.sysconf(._PAGESIZE))
		at := posix.mmap(nil, 2 * size, {.READ, .WRITE}, {.PRIVATE, .ANONYMOUS})
		if at == posix.MAP_FAILED || posix.mprotect(rawptr(uintptr(at) + uintptr(size)), size, {}) != .OK {
			if at != posix.MAP_FAILED {
				posix.munmap(at, 2 * size)
			}
			return nil, 0
		}
		return ([^]u8)(at)[:size], size
	} else {
		@(static) buf: [64]u8
		return buf[:], 0
	}
}

@(private = "file")
guarded_free :: proc(room: []u8, page_size: uint) {
	when ODIN_OS == .Darwin || ODIN_OS == .Linux {
		if room != nil && page_size > 0 {
			posix.munmap(raw_data(room), 2 * page_size)
		}
	}
}

@(private = "file")
same_as_plain :: proc(s: []u8) -> bool {
	n := len(s)
	p: Parser
	p.s, p.n = raw_data(s), n
	for i in 0 ..= n {
		if next_stop(&p, i, '"', true) != int(scan.next_stop(s, u64(i), .Basic)) ||
		   next_stop(&p, i, '\'', false) != int(scan.next_stop(s, u64(i), .Literal)) ||
		   next_stop(&p, i, 0, false) != int(scan.next_stop(s, u64(i), .Comment)) ||
		   utf8_seq_len(raw_data(s), i, n) != int(scan.seq_len(s, u64(i))) {
			return false
		}
	}
	for first in 0 ..= n { // one Locator for two offsets, as for the errors of a document
		l: Locator
		for off in ([2]int{first, n}) {
			got := locate_offset(&l, s, off)
			start := scan.Place{0, 1, 1}
			at := scan.advance(s, scan.skip_lines(s, start, u64(off)), u64(off))
			if got.line != int(at.line) || got.column != int(at.column) + off - int(at.at) || at != scan.advance(s, start, u64(off)) {
				return false
			}
		}
	}
	return true
}

@(test)
test_core_scan_tables :: proc(t: ^testing.T) {
	for b in 0 ..< 256 {
		c := u8(b)
		testing.expect_value(t, STOP_BASIC[b], scan.stop_class(c, .Basic))
		testing.expect_value(t, STOP_LITERAL[b], scan.stop_class(c, .Literal))
		testing.expect_value(t, STOP_COMMENT[b], scan.stop_class(c, .Comment))
	}
}

@(test)
test_core_scan_plain :: proc(t: ^testing.T) {
	room, page_size := guarded_alloc()
	defer guarded_free(room, page_size)
	testing.expect(t, room != nil)
	A :: len(ALPHABET)
	count := 0
	for n in 0 ..= 4 {
		s := room[len(room) - n:]
		total := 1
		for _ in 0 ..< n {
			total *= A
		}
		for c in 0 ..< total {
			x := c
			for &b in s {
				b = ALPHABET[x % A]
				x /= A
			}
			count += 1
			if !same_as_plain(s) {
				testing.expectf(t, false, "%v", s)
				return
			}
		}
	}
	// Length 5: a sequence of three or four bytes with neighbours on either side.
	s := room[len(room) - 5:]
	for lead in ([?]u8{0xE0, 0xE1, 0xED, 0xEF, 0xF0, 0xF1, 0xF4}) {
		for c in 0 ..< A * A * A * A {
			x := c
			for i in 1 ..< 5 {
				s[i] = ALPHABET[x % A]
				x /= A
			}
			s[0] = lead
			if x = c % 7; x == 0 {
				s[0], s[1] = 'a', lead
			}
			count += 1
			if !same_as_plain(s) {
				testing.expectf(t, false, "%v", s)
				return
			}
		}
	}
	testing.expect(t, count > 2_000_000)
}

// Reference search built strictly from probe.seek + probe.next_slot.
@(private = "file")
seek_key_ref :: proc(slots: []Slot, nodes: []Node, src: []u8, table_id: u32, key: []u8, tag: u32) -> (node_id: u32, slot_idx: u32) {
	mask := u32(len(slots) - 1)
	start := tag & mask
	for {
		idx := probe.seek(slots, start, tag)
		if idx >= u32(len(slots)) {
			return 0, idx
		}
		s := slots[idx]
		if s.node == 0 {
			return 0, idx
		}
		n := &nodes[s.node]
		if n.parent == table_id && bytes_equal(src[n.key_off : n.key_off + n.key_len], key) {
			return s.node, idx
		}
		start = probe.next_slot(idx, mask)
	}
}

@(test)
test_core_probe_plain :: proc(t: ^testing.T) {
	// 1. slot_put vs probe.put across 2,000 random 64-slot tables with forced equal tags and wrap-around.
	state := u64(1)
	next :: proc(x: ^u64) -> u32 {
		x^ = x^ * 6364136223846793005 + 1442695040888963407
		return u32(x^ >> 33)
	}
	for _ in 0 ..< 2000 {
		a, b: [64]Slot
		p: Parser
		p.slots, p.smask = a[:], 63
		for node in u32(1) ..= 40 {
			tag := next(&state) % 5 + 60 + (next(&state) % 2) * 64
			passed := slot_put(&p, tag, node)
			testing.expect(t, u32(passed) == probe.put(b[:], tag, node) && a == b)
		}
	}

	// 2. Actual find_key_slot and lookup_in_doc against probe.seek under BOTH hashes
	// (fast_hash and SipHash-1-3), with 64 slots, forced equal tags, and wrap-around past slot 63 -> 0.
	sip_key := [2]u64{0x0706050403020100, 0x0f0e0d0c0b0a0908}
	// Build a contiguous key buffer holding 64 distinct keys "k00".."k63".
	key_buf: [64 * 3]u8
	for i in 0 ..< 64 {
		key_buf[i * 3 + 0] = 'k'
		key_buf[i * 3 + 1] = u8('0' + (i / 10))
		key_buf[i * 3 + 2] = u8('0' + (i % 10))
	}
	key_of :: proc(buf: []u8, idx: int) -> []u8 {
		return buf[idx * 3 : idx * 3 + 3]
	}

	for use_sip in ([2]bool{false, true}) {
		// Pick keys whose home slot (h & 63) is >= 60 so probe chains wrap around slot 63 -> 0.
		wrap_keys: [8]int
		wrap_n := 0
		for k in 0 ..< 64 {
			h := hash_key(use_sip, sip_key, 0, key_of(key_buf[:], k))
			if (h & 63) >= 60 {
				wrap_keys[wrap_n] = k
				wrap_n += 1
				if wrap_n == len(wrap_keys) {
					break
				}
			}
		}
		testing.expect(t, wrap_n >= 4)

		for trial in 0 ..< 200 {
			slots_lib: [64]Slot
			slots_ref: [64]Slot
			nodes: [64]Node
			// Node 0 is the indexed table under test; node 1 is a foreign table for forced equal-tag collisions.
			nodes[0] = Node{parent = NIL, kind = .Table, def = .Header}
			nodes[0].list.count = INDEX_THRESHOLD + 1
			nodes[1] = Node{parent = NIL, kind = .Table, def = .Header}
			nodes[1].list.count = INDEX_THRESHOLD + 1

			p: Parser
			p.s = raw_data(key_buf[:])
			p.n = len(key_buf)
			p.nodes = nodes[:]
			p.node_len = 2
			p.slots = slots_lib[:]
			p.smask = 63
			p.sip = use_sip
			p.sip_key = sip_key

			// Insert decoy foreign entries with forced equal tags (same tag as target wrap keys!)
			// and non-equal tags around slots 60..63 and 0..4 to force wrap-around and tag collisions.
			target_k := wrap_keys[trial % wrap_n]
			target_key := key_of(key_buf[:], target_k)
			target_tag := hash_key(use_sip, sip_key, 0, target_key)

			next_nid: u32 = 2
			// Insert 6 foreign nodes into table 1 whose slots have the exact target_tag or nearby tags.
			for f in 0 ..< 6 {
				nid := next_nid
				next_nid += 1
				fk := (target_k + f + 1) % 64
				nodes[nid] = Node{
					key_off = u32(fk * 3),
					key_len = 3,
					parent  = 1,
					kind    = .Integer,
				}
				tag := target_tag if (f % 2 == 0) else (u32(60 + (next(&state) % 4)))
				passed := slot_put(&p, tag, nid)
				testing.expect(t, u32(passed) == probe.put(slots_ref[:], tag, nid) && slots_lib == slots_ref)
			}

			// Also insert several real keys into table 0 (excluding target_k for now).
			inserted: [16]int
			ins_n := 0
			for _ in 0 ..< 12 {
				k := int(next(&state) % 64)
				if k == target_k {
					continue
				}
				dup := false
				for m in 0 ..< ins_n {
					if inserted[m] == k {
						dup = true
						break
					}
				}
				if dup {
					continue
				}
				nid := next_nid
				next_nid += 1
				nodes[nid] = Node{
					key_off = u32(k * 3),
					key_len = 3,
					parent  = 0,
					kind    = .Integer,
				}
				h := hash_key(use_sip, sip_key, 0, key_of(key_buf[:], k))
				passed := slot_put(&p, h, nid)
				testing.expect(t, u32(passed) == probe.put(slots_ref[:], h, nid) && slots_lib == slots_ref)
				inserted[ins_n] = k
				ins_n += 1
			}
			p.node_len = next_nid

			doc := Document{
				source  = key_buf[:],
				nodes   = nodes[:],
				slots   = slots_lib[:],
				sip_key = sip_key,
				sip     = use_sip,
			}

			// Query absent target_k (must step over forced equal-tag foreign entries and wrap around).
			got_id, got_slot, got_tag := find_key_slot(&p, 0, target_key)
			ref_id, ref_slot := seek_key_ref(slots_ref[:], nodes[:], key_buf[:], 0, target_key, target_tag)
			doc_id := lookup_in_doc(&doc, 0, target_key)
			testing.expect(t, got_id == 0 && ref_id == 0 && doc_id == 0 && got_tag == target_tag && got_slot == ref_slot)

			// Now insert target_k and verify both find_key_slot and lookup_in_doc find it at the exact seek slot.
			target_nid := next_nid
			next_nid += 1
			nodes[target_nid] = Node{
				key_off = u32(target_k * 3),
				key_len = 3,
				parent  = 0,
				kind    = .Integer,
			}
			p.node_len = next_nid
			passed := slot_put(&p, target_tag, target_nid)
			testing.expect(t, u32(passed) == probe.put(slots_ref[:], target_tag, target_nid) && slots_lib == slots_ref)

			got_id2, got_slot2, got_tag2 := find_key_slot(&p, 0, target_key)
			ref_id2, ref_slot2 := seek_key_ref(slots_ref[:], nodes[:], key_buf[:], 0, target_key, target_tag)
			doc_id2 := lookup_in_doc(&doc, 0, target_key)
			testing.expect(t, got_id2 == target_nid && ref_id2 == target_nid && doc_id2 == target_nid && got_tag2 == target_tag && got_slot2 == ref_slot2)

			// Query all inserted keys and several absent keys.
			for m in 0 ..< ins_n {
				k := key_of(key_buf[:], inserted[m])
				h := hash_key(use_sip, sip_key, 0, k)
				id_f, sl_f, _ := find_key_slot(&p, 0, k)
				id_r, sl_r := seek_key_ref(slots_ref[:], nodes[:], key_buf[:], 0, k, h)
				id_d := lookup_in_doc(&doc, 0, k)
				testing.expect(t, id_f == id_r && id_d == id_r && sl_f == sl_r && id_f != 0)
			}
		}
	}
}

// check_index verifies all hash-index invariants on a live Parser:
// - chains are whole (no empty slot between a slot's home and its position);
// - load is at most 1/2 (occupied * 2 <= len(slots));
// - exactly one slot entry per child of every live indexed table;
// - no slot points to a dropped node (>= node_len) or an unindexed/detached node.
@(private)
check_index :: proc(p: ^Parser) -> bool {
	if p.slots == nil {
		for id: u32 = 0; id < p.node_len; id += 1 {
			nd := &p.nodes[id]
			if nd.kind == .Table && nd.list.count > INDEX_THRESHOLD {
				return false
			}
		}
		return true
	}

	n_slots := len(p.slots)
	if n_slots < 64 || (n_slots & (n_slots - 1)) != 0 || p.smask != u32(n_slots - 1) {
		return false
	}

	seen := make([]bool, int(p.node_len), context.temp_allocator)
	src := p.s[:p.n]
	occupied := 0
	for slot, idx in p.slots {
		if slot.node == 0 {
			continue
		}
		occupied += 1
		if slot.node >= p.node_len {
			return false // dropped node still in index
		}
		if seen[slot.node] {
			return false // duplicate node in index
		}
		seen[slot.node] = true

		nd := &p.nodes[slot.node]
		if nd.parent == NIL || nd.parent >= p.node_len {
			return false
		}
		par := &p.nodes[nd.parent]
		if par.kind != .Table || par.list.count <= INDEX_THRESHOLD {
			return false
		}
		want_tag := hash_key(p.sip, p.sip_key, nd.parent, node_key_slice(src, p.escapes, nd))
		if slot.tag != want_tag {
			return false
		}
		// Chain whole: walk from home slot (want_tag & smask) to idx without hitting an empty slot.
		cur := want_tag & p.smask
		reached := false
		for _ in 0 ..< n_slots {
			if cur == u32(idx) {
				reached = true
				break
			}
			if p.slots[cur].node == 0 {
				return false // broken probe chain
			}
			cur = probe.next_slot(cur, p.smask)
		}
		if !reached {
			return false
		}
	}

	if occupied * 2 > n_slots {
		return false // load above 1/2
	}

	// Count children of every live indexed table and verify each one is in `seen` and found by find_key_slot.
	expected := 0
	for id: u32 = 0; id < p.node_len; id += 1 {
		nd := &p.nodes[id]
		if nd.kind != .Table || nd.list.count <= INDEX_THRESHOLD {
			continue
		}
		// Skip detached bad-header tables if they have no parent (id == 0 is root; others with parent == NIL are detached).
		if id != 0 && nd.parent == NIL && .Bad_Header not_in nd.flags {
			continue
		}
		last := nd.list.last
		cur := p.nodes[last].next
		cnt: u32 = 0
		for {
			if cur == 0 || cur >= p.node_len {
				return false
			}
			if !seen[cur] {
				return false
			}
			child := &p.nodes[cur]
			if child.parent != id {
				return false
			}
			found, _, _ := find_key_slot(p, id, node_key_slice(src, p.escapes, child))
			if found != cur {
				return false
			}
			cnt += 1
			expected += 1
			if cur == last {
				break
			}
			cur = child.next
		}
		if cnt != nd.list.count {
			return false
		}
	}
	return occupied == expected
}

@(test)
test_core_index_invariants :: proc(t: ^testing.T) {
	// Build a document with indexed tables (>8 keys), dotted keys, headers, arrays of tables,
	// failing statements (duplicate keys, invalid values, bad headers, dotted-into-defined),
	// and node growth so check_index runs after every single statement.
	sb := strings.builder_make()
	defer strings.builder_destroy(&sb)
	for i in 0 ..< 16 {
		fmt.sbprintf(&sb, "k%d = %d\n", i, i)
	}
	strings.write_string(&sb, "k0 = 999\n")              // duplicate key -> rollback
	strings.write_string(&sb, "bad_val = [1, 2\n")       // unclosed array -> rollback
	strings.write_string(&sb, "a.b.c = 1\n")             // dotted tables
	strings.write_string(&sb, "a.b.c = 2\n")             // duplicate dotted key -> rollback
	strings.write_string(&sb, "[t]\n")
	for i in 0 ..< 24 {
		fmt.sbprintf(&sb, "x%d = \"v%d\"\n", i, i)
	}
	strings.write_string(&sb, "x5 = \"dup\"\n")          // duplicate in indexed table -> rollback
	strings.write_string(&sb, "sub.p.q = 1\n")
	strings.write_string(&sb, "sub.p.q = 2\n")           // rollback multi-node dotted statement
	strings.write_string(&sb, "[t]\n")                   // duplicate table header -> rollback + silent dup mode
	strings.write_string(&sb, "x5 = \"silent\"\n")       // silent duplicate
	strings.write_string(&sb, "x99 = \"kept\"\n")        // kept entry in dup table
	strings.write_string(&sb, "[broken header\n")        // bad header -> rollback + bad header table
	strings.write_string(&sb, "lost = 1\n")
	strings.write_string(&sb, "[[arr]]\n")
	for i in 0 ..< 14 {
		fmt.sbprintf(&sb, "f%d = %d\n", i, i)
	}
	strings.write_string(&sb, "f3 = 0\n")                // duplicate in aot table -> rollback
	strings.write_string(&sb, "[[arr]]\n")
	for i in 0 ..< 14 {
		fmt.sbprintf(&sb, "g%d = %d\n", i, i)
	}
	strings.write_string(&sb, "t.y = 1\n")               // valid under arr[1]
	strings.write_string(&sb, "[a]\n")                   // Table_Defined_By_Dotted_Key -> rollback
	strings.write_string(&sb, "[big]\n")
	for i in 0 ..< 80 {
		fmt.sbprintf(&sb, "n%d = %d\n", i, i)            // forces grow_nodes + reindex
		if i % 10 == 9 {
			fmt.sbprintf(&sb, "n%d = bad\n", i)          // failing statement after growth
		}
	}

	source := sb.buf[:]
	opts := normalize_options(Options{recover = true, max_errors = 200})
	init_cap := len(source) / 12 + 32
	nodes, alloc_err := alloc_slice_non_zeroed(Node, init_cap, context.allocator)
	testing.expect(t, alloc_err == nil)

	p: Parser
	p.s = raw_data(source)
	p.n = len(source)
	p.nodes = nodes
	p.node_len = 1
	p.nodes[0] = Node{parent = NIL, kind = .Table, def = .Header}
	p.allocator = context.allocator
	p.opts = opts
	p.stmt_nodes = 1
	defer {
		if p.nodes != nil {
			free_nodes(p.nodes, p.slots, p.joined, p.allocator)
		}
		if p.slots != nil && !p.joined {
			delete(p.slots, p.allocator)
		}
		if p.escapes != nil {
			delete(p.escapes, p.allocator)
		}
		if p.errors != nil {
			delete(p.errors, p.allocator)
		}
	}

	in_dup_table := false
	work_limit := int(resume.work_limit(u64(p.n)))
	stmts := 0
	errs_seen := 0

	for {
		free_all(context.temp_allocator)
		if !skip_ws_newlines_comments(&p, true, true) {
			testing.expect(t, !p.oom)
			if !recover_after_error(&p, work_limit) {
				break
			}
			testing.expect(t, check_index(&p))
			continue
		}
		if p.i >= p.n {
			break
		}

		p.stmt_start = p.i
		p.stmt_nodes = p.node_len
		p.stmt_esc = p.esc_len
		p.dup_stmt_key = false
		p.resync_done = false
		stmts += 1

		if p.s[p.i] == '[' {
			open_pos := p.i
			new_tbl, is_dup, ok := read_header(&p)
			if ok {
				p.cur_table = new_tbl
				p.cur_depth = table_depth(&p, new_tbl)
				in_dup_table = false
				p.max_reached = max(p.max_reached, p.i)
			} else {
				testing.expect(t, !p.oom)
				errs_seen += 1
				rollback_statement(&p)
				if is_dup {
					p.cur_table = new_tbl
					p.cur_depth = table_depth(&p, new_tbl)
					in_dup_table = true
				} else {
					bad_tbl := make_bad_header_table(&p, open_pos)
					testing.expect(t, !p.oom)
					p.cur_table = bad_tbl
					p.cur_depth = 1
					in_dup_table = false
				}
				testing.expectf(t, check_index(&p), "check_index failed after bad header stmt %d", stmts)
				if !recover_after_error(&p, work_limit) {
					break
				}
				continue
			}
			testing.expectf(t, check_index(&p), "check_index failed after header stmt %d", stmts)
			continue
		}

		err_before := p.err_len
		if read_key_value_into(&p, p.cur_table, p.cur_depth, false) {
			p.max_reached = max(p.max_reached, p.i)
		} else {
			testing.expect(t, !p.oom)
			errs_seen += 1
			if in_dup_table && p.dup_stmt_key && p.err_len > err_before && p.errors[p.err_len - 1].kind == .Duplicate_Key {
				p.err_len = err_before
				rollback_statement(&p)
				p.max_reached = max(p.max_reached, p.i)
			} else {
				rollback_statement(&p)
				testing.expectf(t, check_index(&p), "check_index failed after bad kv stmt %d", stmts)
				if !recover_after_error(&p, work_limit) {
					break
				}
				continue
			}
		}
		testing.expectf(t, check_index(&p), "check_index failed after kv stmt %d", stmts)
	}
	free_all(context.temp_allocator)
	testing.expect(t, stmts > 150 && errs_seen >= 15 && p.slots != nil)
	testing.expect(t, check_index(&p))
}
