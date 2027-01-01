package toml

import "base:intrinsics"
import "base:runtime"
import probe "core/probe"

@(private)
HASH_A :: u64(0x6c6d6f746e69646f) // "odintoml" little-endian
@(private)
HASH_B :: u64(0xe7037ed1a0b428db) // wyhash secret constant (wangyi-fudan/wyhash)
@(private)
MAX_PROBES_BEFORE_SIP :: 128

@(private)
ld8 :: #force_inline proc "contextless" (p: [^]u8) -> u64 {
	return intrinsics.unaligned_load((^u64)(p))
}

@(private)
ld4 :: #force_inline proc "contextless" (p: [^]u8) -> u32 {
	return intrinsics.unaligned_load((^u32)(p))
}

@(private)
mum :: #force_inline proc "contextless" (a, b: u64) -> u64 {
	r := u128(a) * u128(b)
	return u64(r) ~ u64(r >> 64)
}

// fast_hash follows the wyhash construction (folded 64x64->128-bit multiplication
// and short-key mixing, wangyi-fudan/wyhash) with a branchless 8..24 byte path.
@(private)
fast_hash :: #force_inline proc "contextless" (parent: u32, key: []u8) -> u32 {
	n := len(key)
	h := u64(parent) * 0x9e3779b97f4a7c15 ~ u64(n)
	k := raw_data(key)
	if n >= 8 && n <= 24 {
		// Three overlapping 8-byte reads cover 8..24 bytes without branching on exact length.
		y := mum(ld8(k) ~ HASH_A, ld8(k[n - 8:]) ~ (ld8(k[(n - 8) >> 1:]) * 0x9e3779b97f4a7c15) ~ h ~ HASH_B)
		return u32(y ~ (y >> 32))
	}
	m := n
	for m > 16 {
		h = mum(ld8(k) ~ HASH_A, ld8(k[8:]) ~ h ~ HASH_B)
		k = k[16:]
		m -= 16
	}
	a, b: u64
	if m >= 8 {
		a = ld8(k)
		b = ld8(k[m - 8:])
	} else if m >= 4 {
		a = u64(ld4(k))
		b = u64(ld4(k[m - 4:]))
	} else if m > 0 {
		a = u64(k[0]) | (u64(k[m >> 1]) << 8) | (u64(k[m - 1]) << 16)
	}
	x := mum(a ~ HASH_A, b ~ h ~ HASH_B)
	return u32(x ~ (x >> 32))
}

@(private)
rotl64 :: #force_inline proc "contextless" (x: u64, b: uint) -> u64 {
	return (x << b) | (x >> (64 - b))
}

@(private)
sipround :: #force_inline proc "contextless" (v0, v1, v2, v3: ^u64) {
	v0^ += v1^
	v1^ = rotl64(v1^, 13)
	v1^ ~= v0^
	v0^ = rotl64(v0^, 32)
	v2^ += v3^
	v3^ = rotl64(v3^, 16)
	v3^ ~= v2^
	v0^ += v3^
	v3^ = rotl64(v3^, 21)
	v3^ ~= v0^
	v2^ += v1^
	v1^ = rotl64(v1^, 17)
	v1^ ~= v2^
	v2^ = rotl64(v2^, 32)
}

// siphash_1_3 computes SipHash-1-3 (Aumasson & Bernstein) over parent id + key bytes.
@(private)
siphash_1_3 :: proc "contextless" (sip_key: [2]u64, parent: u32, key: []u8) -> u32 {
	k0 := sip_key[0]
	k1 := sip_key[1]
	v0 := k0 ~ 0x736f6d6570736575
	v1 := k1 ~ 0x646f72616e646f6d
	v2 := k0 ~ 0x6c7967656e657261
	v3 := k1 ~ 0x7465646279746573

	// Mix parent id as first 8-byte block.
	mp := u64(parent) | (u64(len(key)) << 32)
	v3 ~= mp
	sipround(&v0, &v1, &v2, &v3)
	v0 ~= mp

	n := len(key)
	p := raw_data(key)
	i := 0
	for i + 8 <= n {
		m := ld8(p[i:])
		v3 ~= m
		sipround(&v0, &v1, &v2, &v3)
		v0 ~= m
		i += 8
	}

	b := u64(n & 0xff) << 56
	rem := n - i
	if rem >= 7 { b |= u64(p[i + 6]) << 48 }
	if rem >= 6 { b |= u64(p[i + 5]) << 40 }
	if rem >= 5 { b |= u64(p[i + 4]) << 32 }
	if rem >= 4 { b |= u64(p[i + 3]) << 24 }
	if rem >= 3 { b |= u64(p[i + 2]) << 16 }
	if rem >= 2 { b |= u64(p[i + 1]) << 8 }
	if rem >= 1 { b |= u64(p[i]) }

	v3 ~= b
	sipround(&v0, &v1, &v2, &v3)
	v0 ~= b

	v2 ~= 0xff
	sipround(&v0, &v1, &v2, &v3)
	sipround(&v0, &v1, &v2, &v3)
	sipround(&v0, &v1, &v2, &v3)

	h := v0 ~ v1 ~ v2 ~ v3
	return u32(h ~ (h >> 32))
}

@(private)
hash_key :: #force_inline proc "contextless" (sip: bool, sip_key: [2]u64, parent: u32, key: []u8) -> u32 {
	if intrinsics.expect(sip, false) {
		return siphash_1_3(sip_key, parent, key)
	}
	return fast_hash(parent, key)
}

@(private)
alloc_slice_non_zeroed :: proc($T: typeid, count: int, allocator: runtime.Allocator) -> ([]T, runtime.Allocator_Error) {
	if count <= 0 {
		return nil, nil
	}
	if count > max(int) / size_of(T) {
		return nil, .Out_Of_Memory
	}
	raw, err := allocator.procedure(allocator.data, .Alloc_Non_Zeroed, count * size_of(T), align_of(T), nil, 0)
	if err != nil {
		return nil, err
	}
	return ([^]T)(raw_data(raw))[:count], nil
}

@(private)
alloc_node :: #force_inline proc(p: ^Parser) -> (u32, bool) {
	if intrinsics.expect(int(p.node_len) >= len(p.nodes), false) {
		if !grow_nodes(p) {
			return 0, false
		}
	}
	id := p.node_len
	p.node_len += 1
	p.nodes[id] = Node{parent = NIL}
	return id, true
}

@(private)
free_nodes :: proc(nodes: []Node, slots: []Slot, joined: bool, allocator: runtime.Allocator) {
	size := len(nodes) * size_of(Node)
	if joined {
		size += len(slots) * size_of(Slot)
	}
	_ = runtime.mem_free_with_size(raw_data(nodes), size, allocator)
}

@(private)
slots_for :: proc "contextless" (keys: int) -> int {
	context = {} // for core/, which never uses it
	return int(probe.slots_for(u64(keys)))
}

// Runs at most once: the counts from the start of the statement are true upper bounds.
@(private, cold)
grow_nodes :: #force_no_inline proc(p: ^Parser) -> bool {
	all, keys := count_structural(p.s, p.stmt_start, p.n)
	count := max(int(p.stmt_nodes) + all + 1, int(p.node_len) + 16)
	key_bound := keys
	for &nd in p.nodes[1:p.stmt_nodes] {
		key_bound += int((nd.key_off | nd.key_len) != 0) // an element of an array has no key
	}
	if key_bound > p.n / 2 {
		key_bound = p.n / 2
	}
	p.key_bound = max(key_bound, 1)
	slot_count := slots_for(p.key_bound) if p.slots != nil else 0
	#assert(align_of(Node) >= align_of(Slot))
	#assert(size_of(Node) % align_of(Slot) == 0)
	if count > max(int) / size_of(Node) || slot_count > (max(int) - count * size_of(Node)) / size_of(Slot) {
		p.oom = true
		return false
	}
	raw, err := p.allocator.procedure(
		p.allocator.data,
		.Alloc_Non_Zeroed,
		count * size_of(Node) + slot_count * size_of(Slot),
		align_of(Node),
		nil,
		0,
	)
	if err != nil {
		p.oom = true
		return false
	}
	nodes := ([^]Node)(raw_data(raw))[:count]
	copy(nodes, p.nodes[:p.node_len])
	old_nodes := p.nodes
	old_slots := p.slots
	was_joined := p.joined
	free_nodes(old_nodes, old_slots, was_joined, p.allocator)
	p.nodes = nodes
	if slot_count > 0 {
		if !was_joined {
			delete(old_slots, p.allocator)
		}
		p.slots = ([^]Slot)(raw_data(raw[count * size_of(Node):]))[:slot_count]
		p.smask = u32(slot_count - 1)
		p.joined = true
		reindex(p)
	} else {
		p.joined = false
	}
	return true
}

// Before a search whose slot is used after further nodes are made.
@(private)
reserve_nodes :: #force_inline proc(p: ^Parser, n: int) -> bool {
	return int(p.node_len) + n <= len(p.nodes) || grow_nodes(p)
}

@(private, cold)
ensure_escapes :: #force_no_inline proc(p: ^Parser) -> bool {
	if p.escapes != nil {
		return true
	}
	cap_bytes := (p.n - p.stmt_start) + 4
	if cap_bytes < 16 {
		cap_bytes = 16
	}
	buf, err := alloc_slice_non_zeroed(u8, cap_bytes, p.allocator)
	if err != nil {
		p.oom = true
		return false
	}
	p.escapes = buf
	return true
}

@(private)
esc_append_byte :: #force_inline proc(p: ^Parser, b: u8) -> bool {
	if p.escapes == nil {
		if !ensure_escapes(p) {
			return false
		}
	}
	assert(int(p.esc_len) < len(p.escapes))
	p.escapes[p.esc_len] = b
	p.esc_len += 1
	return true
}

@(private)
esc_append_bytes :: #force_inline proc(p: ^Parser, data: []u8) -> bool {
	if len(data) == 0 {
		return true
	}
	if p.escapes == nil {
		if !ensure_escapes(p) {
			return false
		}
	}
	assert(int(p.esc_len) + len(data) <= len(p.escapes))
	copy(p.escapes[p.esc_len:], data)
	p.esc_len += u32(len(data))
	return true
}

@(private)
esc_append_u32 :: #force_inline proc(p: ^Parser, v: u32) -> bool {
	if p.escapes == nil {
		if !ensure_escapes(p) {
			return false
		}
	}
	assert(int(p.esc_len) + 4 <= len(p.escapes))
	intrinsics.unaligned_store((^u32)(&p.escapes[p.esc_len]), v)
	p.esc_len += 4
	return true
}

@(private)
node_key_slice :: #force_inline proc "contextless" (source: []u8, escapes: []u8, n: ^Node) -> []u8 {
	if .Key_Escaped in n.flags {
		return escapes[n.key_off : n.key_off + n.key_len]
	}
	return source[n.key_off : n.key_off + n.key_len]
}

@(private)
bytes_equal :: #force_inline proc "contextless" (a, b: []u8) -> bool {
	n := len(a)
	if n != len(b) {
		return false
	}
	if n == 0 {
		return true
	}
	pa := raw_data(a)
	pb := raw_data(b)
	i := 0
	for i + 8 <= n {
		if ld8(pa[i:]) != ld8(pb[i:]) {
			return false
		}
		i += 8
	}
	for i < n {
		if pa[i] != pb[i] {
			return false
		}
		i += 1
	}
	return true
}

@(private)
link_child :: #force_inline proc "contextless" (p: ^Parser, parent_id, child_id: u32) {
	parent := &p.nodes[parent_id]
	child := &p.nodes[child_id]
	child.parent = parent_id
	if parent.list.count == 0 {
		child.next = child_id
	} else {
		last := &p.nodes[parent.list.last]
		child.next = last.next
		last.next = child_id
	}
	parent.list.last = child_id
	parent.list.count += 1
}

@(private, cold)
alloc_slots :: #force_no_inline proc(p: ^Parser) -> bool {
	keys := p.key_bound
	if keys == 0 {
		keys = len(p.nodes) // each key has a node; if the nodes do not suffice, grow_nodes counts
	}
	cap_slots := slots_for(keys)
	slots, err := make([]Slot, cap_slots, p.allocator)
	if err != nil {
		p.oom = true
		return false
	}
	p.slots = slots
	p.smask = u32(cap_slots - 1)
	return true
}

@(private)
slot_put :: #force_inline proc(p: ^Parser, h: u32, node_id: u32) -> int {
	mask := p.smask
	idx := h & mask
	probes := 0
	for p.slots[idx].node != 0 {
		idx = probe.next_slot(idx, mask)
		probes += 1
	}
	p.slots[idx] = Slot{tag = h, node = node_id}
	return probes
}

@(private, cold)
rebuild_with_siphash :: #force_no_inline proc(p: ^Parser) {
	key_bytes: [16]u8
	when runtime.HAS_RAND_BYTES {
		runtime.rand_bytes(key_bytes[:])
	} else {
		t := u64(intrinsics.read_cycle_counter())
		a := u64(uintptr(raw_data(p.nodes)))
		b := u64(uintptr(raw_data(p.slots)))
		k0 := mum(t ~ HASH_A, a ~ HASH_B)
		k1 := mum(b ~ HASH_B, (t + 1) ~ HASH_A)
		intrinsics.unaligned_store((^u64)(&key_bytes[0]), k0)
		intrinsics.unaligned_store((^u64)(&key_bytes[8]), k1)
	}
	p.sip_key[0] = intrinsics.unaligned_load((^u64)(&key_bytes[0]))
	p.sip_key[1] = intrinsics.unaligned_load((^u64)(&key_bytes[8]))
	p.sip = true
	reindex(p)
}

@(private)
reindex :: proc(p: ^Parser) {
	intrinsics.mem_zero(raw_data(p.slots), len(p.slots) * size_of(Slot))
	src := p.s[:p.n]
	// Re-insert in ascending order of node id so older entries always precede newer ones.
	for id: u32 = 1; id < p.node_len; id += 1 {
		n := &p.nodes[id]
		if n.parent != NIL && p.nodes[n.parent].kind == .Table && p.nodes[n.parent].list.count > INDEX_THRESHOLD {
			h := hash_key(p.sip, p.sip_key, n.parent, node_key_slice(src, p.escapes, n))
			probes := slot_put(p, h, id)
			if !p.sip && probes > MAX_PROBES_BEFORE_SIP {
				rebuild_with_siphash(p)
				return
			}
		}
	}
}

@(private, cold)
build_table_index :: #force_no_inline proc(p: ^Parser, table_id: u32) -> bool {
	if p.slots == nil {
		if !alloc_slots(p) {
			return false
		}
	}
	t := &p.nodes[table_id]
	last := t.list.last
	cur := p.nodes[last].next
	src := p.s[:p.n]
	for {
		n := &p.nodes[cur]
		h := hash_key(p.sip, p.sip_key, table_id, node_key_slice(src, p.escapes, n))
		probes := slot_put(p, h, cur)
		if !p.sip && probes > MAX_PROBES_BEFORE_SIP {
			rebuild_with_siphash(p)
			return true
		}
		if cur == last {
			break
		}
		cur = n.next
	}
	return true
}

// find_key_slot searches table_id for a child whose key bytes equal key.
// Returns (existing_id, empty_slot_idx, tag). If table_id is indexed and not found,
// empty_slot_idx != NIL and tag holds the computed hash so add_child_node can insert directly.
@(private)
find_key_slot :: #force_inline proc(p: ^Parser, table_id: u32, key: []u8) -> (existing: u32, slot_idx: u32, tag: u32) {
	t := &p.nodes[table_id]
	src := p.s[:p.n]
	if t.list.count > INDEX_THRESHOLD {
		h := hash_key(p.sip, p.sip_key, table_id, key)
		mask := p.smask
		idx := h & mask
		probes := 0
		for {
			s := p.slots[idx]
			if s.node == 0 {
				if !p.sip && probes > MAX_PROBES_BEFORE_SIP {
					rebuild_with_siphash(p)
					h = siphash_1_3(p.sip_key, table_id, key)
					idx = h & mask
					for p.slots[idx].node != 0 {
						idx = probe.next_slot(idx, mask)
					}
				}
				return 0, idx, h
			}
			if probe.ends(s, h) {
				n := &p.nodes[s.node]
				if n.parent == table_id && bytes_equal(node_key_slice(src, p.escapes, n), key) {
					return s.node, idx, h
				}
			}
			idx = probe.next_slot(idx, mask)
			probes += 1
		}
	}
	if t.list.count == 0 {
		return 0, NIL, 0
	}
	last := t.list.last
	cur := p.nodes[last].next
	for {
		n := &p.nodes[cur]
		if bytes_equal(node_key_slice(src, p.escapes, n), key) {
			return cur, NIL, 0
		}
		if cur == last {
			break
		}
		cur = n.next
	}
	return 0, NIL, 0
}

@(private)
add_child_node :: #force_inline proc(p: ^Parser, parent_id, child_id: u32, slot_idx: u32 = NIL, tag: u32 = 0) -> bool {
	link_child(p, parent_id, child_id)
	if slot_idx != NIL {
		p.slots[slot_idx] = Slot{tag = tag, node = child_id}
		return true
	}
	count := p.nodes[parent_id].list.count
	if count == INDEX_THRESHOLD + 1 {
		return build_table_index(p, parent_id)
	}
	if count > INDEX_THRESHOLD + 1 {
		// Fallback when caller did not supply slot_idx (e.g. creating new intermediate table never hits this,
		// because count starts at 1, but handle defensively).
		src := p.s[:p.n]
		h := hash_key(p.sip, p.sip_key, parent_id, node_key_slice(src, p.escapes, &p.nodes[child_id]))
		probes := slot_put(p, h, child_id)
		if !p.sip && probes > MAX_PROBES_BEFORE_SIP {
			rebuild_with_siphash(p)
		}
	}
	return true
}

// lookup_in_doc searches table_id inside a finished Document.
@(private)
lookup_in_doc :: proc "contextless" (doc: ^Document, table_id: u32, key: []u8) -> u32 {
	context = {} // for core/, which never uses it
	t := &doc.nodes[table_id]
	if t.list.count > INDEX_THRESHOLD && len(doc.slots) > 0 {
		h := hash_key(doc.sip, doc.sip_key, table_id, key)
		mask := u32(len(doc.slots) - 1)
		idx := h & mask
		for {
			s := doc.slots[idx]
			if !probe.ends(s, h) {
				idx = probe.next_slot(idx, mask)
				continue
			}
			if s.node == 0 {
				return 0
			}
			n := &doc.nodes[s.node]
			if n.parent == table_id && bytes_equal(node_key_slice(doc.source, doc.escapes, n), key) {
				return s.node
			}
			idx = probe.next_slot(idx, mask)
		}
	}
	if t.list.count == 0 {
		return 0
	}
	last := t.list.last
	cur := doc.nodes[last].next
	for {
		n := &doc.nodes[cur]
		if bytes_equal(node_key_slice(doc.source, doc.escapes, n), key) {
			return cur
		}
		if cur == last {
			break
		}
		cur = n.next
	}
	return 0
}

// rollback_statement discards all nodes and escapes allocated since the current statement began,
// removing any dropped indexed table entries from p.slots in two passes so probe chains stay valid.
@(private)
rollback_statement :: proc(p: ^Parser) {
	if p.slots != nil && p.node_len > p.stmt_nodes {
		src := p.s[:p.n]
		mask := p.smask
		// Pass 1: locate each dropped indexed node's slot while all probe chains remain intact.
		for id := p.stmt_nodes; id < p.node_len; id += 1 {
			n := &p.nodes[id]
			if n.parent != NIL && p.nodes[n.parent].kind == .Table && p.nodes[n.parent].list.count > INDEX_THRESHOLD {
				h := hash_key(p.sip, p.sip_key, n.parent, node_key_slice(src, p.escapes, n))
				idx := h & mask
				found_slot: u32 = NIL
				for p.slots[idx].node != 0 {
					if p.slots[idx].node == id {
						found_slot = idx
						break
					}
					idx = probe.next_slot(idx, mask)
				}
				n.next = found_slot
			}
		}
		// Pass 2: clear the recorded slots.
		for id := p.stmt_nodes; id < p.node_len; id += 1 {
			n := &p.nodes[id]
			if n.parent != NIL && p.nodes[n.parent].kind == .Table && p.nodes[n.parent].list.count > INDEX_THRESHOLD {
				if n.next != NIL {
					p.slots[n.next] = Slot{}
				}
			}
		}
	}
	p.node_len = p.stmt_nodes
	p.esc_len = p.stmt_esc
}
