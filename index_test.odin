#+test
package toml

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:strings"
import "core:testing"
import "core:time"

@(test)
test_forced_rebuild_and_rollback :: proc(t: ^testing.T) {
	b: strings.Builder
	strings.builder_init(&b)
	defer strings.builder_destroy(&b)

	// Older indexed table (> 8 keys)
	strings.write_string(&b, "[keep]\n")
	for i in 0 ..< 20 {
		fmt.sbprintf(&b, "k%d = %d\n", i, i)
	}

	// Broken statement with > 128 colliding 16-byte keys starting with "odintoml"
	// (fast_hash gives 0 for all of them), forcing SipHash rebuild inside the statement,
	// followed by a syntax error so the statement is rolled back.
	strings.write_string(&b, "[other]\nbad = {\n")
	for i in 0 ..< 140 {
		fmt.sbprintf(&b, "  \"odintoml%08d\" = %d,\n", i, i)
	}
	strings.write_string(&b, "  broken = ???\n}\n")

	// Also a dropped array with > 8 elements (must not be looked up in table hash slots).
	strings.write_string(&b, "bad_arr = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, BAD]\n")

	// Good statement after recovery
	strings.write_string(&b, "after = 99\n")

	src := b.buf[:]
	doc, errs := parse(src, Options{recover = true})
	defer destroy(&doc)

	testing.expect(t, doc.sip, "expected SipHash rebuild to trigger on >128 colliding keys")
	testing.expect_value(t, len(errs), 2)

	r := root(&doc)
	for i in 0 ..< 20 {
		key := fmt.tprintf("k%d", i)
		v, ok := get_int(r, "keep", key)
		testing.expectf(t, ok && v == i64(i), "older key keep.%s missing or wrong after rollback", key)
	}
	_, bad_exists := lookup(r, "other", "bad")
	testing.expect(t, !bad_exists, "rolled-back statement should not exist")
	_, bad_arr_exists := lookup(r, "other", "bad_arr")
	testing.expect(t, !bad_arr_exists, "rolled-back array statement should not exist")
	after_v, after_ok := get_int(r, "other", "after")
	testing.expect(t, after_ok && after_v == 99)

	// Verify no slot in doc.slots points to a dropped node (>= doc.node_count).
	for s in doc.slots {
		if s.node != 0 {
			testing.expect(t, s.node < doc.node_count, "dangling node id left in slots after rollback")
		}
	}
}

@(test)
test_hash_collision_flooding :: proc(t: ^testing.T) {
	// Test 2,000 colliding 16-byte keys (fast in -o:none unit tests; full 1M test runs in bench/flood test).
	b: strings.Builder
	strings.builder_init(&b)
	defer strings.builder_destroy(&b)

	n := 2000
	for i in 0 ..< n {
		fmt.sbprintf(&b, "odintoml%08d = %d\n", i, i)
	}
	// Verify valid parse triggers siphash and finds all keys
	{
		doc, errs := parse(b.buf[:])
		defer destroy(&doc)
		testing.expect_value(t, len(errs), 0)
		testing.expect(t, doc.sip, "expected SipHash rebuild")
		r := root(&doc)
		v0, ok0 := get_int(r, "odintoml00000000")
		testing.expect(t, ok0 && v0 == 0)
		vn, okn := get_int(r, "odintoml00001999")
		testing.expect(t, okn && vn == 1999)
	}
	// Append duplicate of key 0 at the end
	strings.write_string(&b, "odintoml00000000 = 1\n")
	{
		doc, errs := parse(b.buf[:])
		defer destroy(&doc)
		testing.expect(t, len(errs) == 1 && errs[0].kind == .Duplicate_Key)
		testing.expect(t, doc.sip)
	}
}

@(test)
test_many_keys_perf_smoke :: proc(t: ^testing.T) {
	// Verify 50,000 normal keys + duplicate at end is linear even in -o:none.
	b: strings.Builder
	strings.builder_init(&b)
	defer strings.builder_destroy(&b)
	for i in 0 ..< 50_000 {
		fmt.sbprintf(&b, "key_%d = %d\n", i, i)
	}
	strings.write_string(&b, "key_0 = 1\n")
	start := time.tick_now()
	doc, errs := parse(b.buf[:])
	elapsed := time.tick_since(start)
	defer destroy(&doc)
	testing.expect(t, len(errs) == 1 && errs[0].kind == .Duplicate_Key)
	testing.expect(t, !doc.sip)
	testing.expectf(t, time.duration_seconds(elapsed) < 2.0, "50k keys took too long: %v", elapsed)
}

@(test)
test_fast_hash_coverage :: proc(t: ^testing.T) {
	// Verify every byte position affects fast_hash for lengths 1..32 (especially 8..24)
	// and that keys of length 8..24 starting with "odintoml" collide at 0 for flood tests.
	for length in 1 ..= 32 {
		buf := make([]u8, length)
		defer delete(buf)
		for i in 0 ..< length {
			buf[i] = u8('a' + (i % 26))
		}
		base := fast_hash(1, buf)
		for pos in 0 ..< length {
			orig := buf[pos]
			buf[pos] = orig ~ 0x01
			changed := fast_hash(1, buf)
			buf[pos] = orig
			testing.expectf(t, changed != base, "fast_hash missed byte %d in key of length %d", pos, length)
		}
	}
	for length in 8 ..= 24 {
		buf := make([]u8, length)
		defer delete(buf)
		copy(buf[:8], "odintoml")
		for i in 8 ..< length {
			buf[i] = u8('0' + (i % 10))
		}
		testing.expect_value(t, fast_hash(1, buf), u32(0))
	}
}

@(test)
test_grow_nodes_joined_slots_allocs_and_load :: proc(t: ^testing.T) {
	// 1. Indexed table (>8 keys) created first, then dense array triggers grow_nodes -> joined nodes+slots.
	//    Verify <= 3 allocations, load <= 0.5, all keys intact, and 0 leaks/bad frees.
	{
		b: strings.Builder
		strings.builder_init(&b)
		defer strings.builder_destroy(&b)
		for i in 0 ..< 15 {
			fmt.sbprintf(&b, "k%d = %d\n", i, i)
		}
		strings.write_string(&b, "arr = [")
		for i in 0 ..< 200 {
			if i > 0 {
				strings.write_byte(&b, ',')
			}
			strings.write_byte(&b, '1')
		}
		strings.write_string(&b, "]\n")
		for i in 15 ..< 40 {
			fmt.sbprintf(&b, "k%d = %d\n", i, i)
		}

		track: mem.Tracking_Allocator
		mem.tracking_allocator_init(&track, runtime.default_allocator())
		defer mem.tracking_allocator_destroy(&track)

		doc, errs := parse(b.buf[:], Options{}, mem.tracking_allocator(&track))
		testing.expect_value(t, len(errs), 0)
		testing.expect(t, doc.joined, "expected grow_nodes to join nodes and slots into one block")
		testing.expectf(t, track.total_allocation_count <= 3, "expected <= 3 allocs, got %d", track.total_allocation_count)

		used := 0
		for s in doc.slots {
			if s.node != 0 {
				used += 1
			}
		}
		testing.expectf(t, used * 2 <= len(doc.slots), "load exceeded 0.5: %d / %d", used, len(doc.slots))

		r := root(&doc)
		for i in 0 ..< 40 {
			v, ok := get_int(r, fmt.tprintf("k%d", i))
			testing.expectf(t, ok && v == i64(i), "key k%d missing after joined grow_nodes", i)
		}
		arr, aok := get_array(r, "arr")
		testing.expect(t, aok && length(arr) == 200)

		destroy(&doc)
		testing.expect_value(t, len(track.allocation_map), 0)
		testing.expect_value(t, len(track.bad_free_array), 0)
	}

	// 2. Dense array triggers grow_nodes BEFORE any table exceeds 8 keys, then >8 keys trigger alloc_slots.
	//    Verify <= 3 allocations, !doc.joined, load <= 0.5, and 0 leaks.
	{
		b: strings.Builder
		strings.builder_init(&b)
		defer strings.builder_destroy(&b)
		strings.write_string(&b, "arr = [")
		for i in 0 ..< 200 {
			if i > 0 {
				strings.write_byte(&b, ',')
			}
			strings.write_byte(&b, '2')
		}
		strings.write_string(&b, "]\n")
		for i in 0 ..< 30 {
			fmt.sbprintf(&b, "m%d = %d\n", i, i)
		}

		track: mem.Tracking_Allocator
		mem.tracking_allocator_init(&track, runtime.default_allocator())
		defer mem.tracking_allocator_destroy(&track)

		doc, errs := parse(b.buf[:], Options{}, mem.tracking_allocator(&track))
		testing.expect_value(t, len(errs), 0)
		testing.expect(t, !doc.joined, "expected separate slots allocation when grow_nodes ran first")
		testing.expectf(t, track.total_allocation_count <= 3, "expected <= 3 allocs, got %d", track.total_allocation_count)

		used := 0
		for s in doc.slots {
			if s.node != 0 {
				used += 1
			}
		}
		testing.expectf(t, used * 2 <= len(doc.slots), "load exceeded 0.5: %d / %d", used, len(doc.slots))

		r := root(&doc)
		for i in 0 ..< 30 {
			v, ok := get_int(r, fmt.tprintf("m%d", i))
			testing.expectf(t, ok && v == i64(i), "key m%d missing", i)
		}
		destroy(&doc)
		testing.expect_value(t, len(track.allocation_map), 0)
		testing.expect_value(t, len(track.bad_free_array), 0)
	}

	// 3. Headers and [[aot]] crossing exact initial node capacity with an active root index:
	//    verifies reserve_nodes in read_header keeps slot_idx valid across grow_nodes.
	for pad in 0 ..< 16 {
		b: strings.Builder
		strings.builder_init(&b)
		defer strings.builder_destroy(&b)
		for i in 0 ..< 12 + pad {
			fmt.sbprintf(&b, "x%d=1\n", i)
		}
		for i in 0 ..< 30 {
			fmt.sbprintf(&b, "[[a%d]]\n[t%d]\n", i, i)
		}

		track: mem.Tracking_Allocator
		mem.tracking_allocator_init(&track, runtime.default_allocator())
		defer mem.tracking_allocator_destroy(&track)

		doc, errs := parse(b.buf[:], Options{}, mem.tracking_allocator(&track))
		testing.expectf(t, len(errs) == 0, "pad=%d: unexpected errors %v", pad, errs)
		testing.expectf(t, track.total_allocation_count <= 3, "pad=%d: expected <= 3 allocs, got %d", pad, track.total_allocation_count)
		r := root(&doc)
		for i in 0 ..< 30 {
			_, ok1 := get_array(r, fmt.tprintf("a%d", i))
			_, ok2 := get_table(r, fmt.tprintf("t%d", i))
			testing.expectf(t, ok1 && ok2, "pad=%d: header/aot %d missing", pad, i)
		}
		destroy(&doc)
		testing.expect_value(t, len(track.allocation_map), 0)
		testing.expect_value(t, len(track.bad_free_array), 0)
	}
}
