package toml_probe

Slot :: struct {
	tag:  u32,
	node: u32,
}

// Slots for `keys` keys: the smallest power of two that is at least 64 and at least twice the keys.
// 0 if that is above 2^31, which a source below 2 GiB cannot need.
slots_for :: proc(keys: u64) -> u64 {
	for k in u64(6) ..< u64(32) {
		if u64(1) << k >= 2 * keys {
			return u64(1) << k
		}
	}
	return 0
}

// A slot ends a search if it is empty or has the tag.
ends :: #force_inline proc(s: Slot, tag: u32) -> bool {
	return s.node == 0 || s.tag == tag
}

next_slot :: #force_inline proc(idx, mask: u32) -> u32 {
	return (idx + 1) & mask
}

// First slot from `start` on (cyclic) that ends a search for `tag`; len(slots) if there is none.
seek :: proc(slots: []Slot, start, tag: u32) -> u32 {
	n := u32(len(slots))
	for k in u32(0) ..< n {
		idx := (start + k) & (n - 1)
		if ends(slots[idx], tag) {
			return idx
		}
	}
	return n
}

// Puts an entry into the first empty slot from its own on; gives the slots passed, or len(slots) if all are full.
put :: proc(slots: []Slot, tag, node: u32) -> u32 {
	n := u32(len(slots))
	for k in u32(0) ..< n {
		idx := (tag + k) & (n - 1)
		if slots[idx].node == 0 {
			slots[idx] = Slot{tag = tag, node = node}
			return k
		}
	}
	return n
}
