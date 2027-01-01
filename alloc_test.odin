#+test
package toml

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"
import "core:testing"

@(private = "file")
Fail_Allocator :: struct {
	backing:    runtime.Allocator,
	fail_at:    int, // 1-based allocation index to fail (0 = never fail)
	count:      int,
	did_fail:   bool,
}

@(private = "file")
fail_allocator_proc :: proc(
	allocator_data: rawptr,
	mode: runtime.Allocator_Mode,
	size, alignment: int,
	old_memory: rawptr,
	old_size: int,
	location := #caller_location,
) -> ([]byte, runtime.Allocator_Error) {
	f := (^Fail_Allocator)(allocator_data)
	switch mode {
	case .Alloc, .Alloc_Non_Zeroed, .Resize, .Resize_Non_Zeroed:
		f.count += 1
		if f.fail_at > 0 && f.count == f.fail_at {
			f.did_fail = true
			return nil, .Out_Of_Memory
		}
	case .Free, .Free_All, .Query_Features, .Query_Info:
	}
	return f.backing.procedure(f.backing.data, mode, size, alignment, old_memory, old_size, location)
}

@(private = "file")
check_alloc_failures :: proc(t: ^testing.T, label: string, data: []u8, opts: Options, expect_valid: bool) {
	for fail_at in 1 ..= 32 {
		track: mem.Tracking_Allocator
		mem.tracking_allocator_init(&track, runtime.default_allocator())
		defer mem.tracking_allocator_destroy(&track)

		fa := Fail_Allocator{
			backing = mem.tracking_allocator(&track),
			fail_at = fail_at,
		}
		alloc := runtime.Allocator{procedure = fail_allocator_proc, data = &fa}

		doc, errs := parse(data, opts, alloc)
		if fa.did_fail {
			testing.expectf(t, len(errs) == 1 && errs[0].kind == .Out_Of_Memory, "%s fail_at=%d: expected Out_Of_Memory, got %v", label, fail_at, errs)
			testing.expectf(t, kind(root(&doc)) == .None, "%s fail_at=%d: expected zero doc on OOM", label, fail_at)
			buf: [128]u8
			testing.expect_value(t, format_error(buf[:], &doc, errs[0]), "error: out of memory")
		} else {
			if expect_valid {
				testing.expectf(t, len(errs) == 0, "%s: expected valid once allocs succeed", label)
			} else {
				testing.expectf(t, len(errs) > 0 && errs[0].kind != .Out_Of_Memory, "%s: expected non-OOM error once allocs succeed", label)
			}
		}
		destroy(&doc)

		testing.expectf(t, len(track.allocation_map) == 0, "%s fail_at=%d: leaked %d allocations", label, fail_at, len(track.allocation_map))
		testing.expectf(t, len(track.bad_free_array) == 0, "%s fail_at=%d: %d bad frees", label, fail_at, len(track.bad_free_array))
		if !fa.did_fail {
			break
		}
	}
}

@(test)
test_failing_allocator_all_paths :: proc(t: ^testing.T) {
	// 1. Valid document triggering: initial nodes, node growth, hash index (>8 keys), escapes buffer.
	b: strings.Builder
	strings.builder_init(&b)
	defer strings.builder_destroy(&b)
	strings.write_string(&b, "[t]\n")
	for i in 0 ..< 40 {
		fmt.sbprintf(&b, "\"k\\n%d\" = \"val\\t%d\"\n", i, i)
	}
	check_alloc_failures(t, "valid_with_growth_index_escapes", b.buf[:], Options{}, true)

	// 2. Invalid document with recover triggering error list allocation too.
	strings.write_string(&b, "bad = ???\nafter = 1\n")
	check_alloc_failures(t, "invalid_recover", b.buf[:], Options{recover = true}, false)

	// 3. Invalid document without recover.
	check_alloc_failures(t, "invalid_norecover", b.buf[:], Options{recover = false}, false)

	// 3b. Document where index is allocated BEFORE grow_nodes joins nodes+slots, then escapes + error.
	{
		b2: strings.Builder
		strings.builder_init(&b2)
		defer strings.builder_destroy(&b2)
		for i in 0 ..< 15 {
			fmt.sbprintf(&b2, "k%d=1\n", i)
		}
		strings.write_string(&b2, "a=[")
		for i in 0 ..< 150 {
			if i > 0 {
				strings.write_byte(&b2, ',')
			}
			strings.write_byte(&b2, '1')
		}
		strings.write_string(&b2, "]\ne=\"x\\ny\"\n")
		check_alloc_failures(t, "joined_grow_valid", b2.buf[:], Options{}, true)
		strings.write_string(&b2, "bad = ???\n")
		check_alloc_failures(t, "joined_grow_recover", b2.buf[:], Options{recover = true}, false)
	}

	// 4. parse_copy failing at every allocation.
	src := "a = \"hello\\nworld\"\n"
	for fail_at in 1 ..= 10 {
		track: mem.Tracking_Allocator
		mem.tracking_allocator_init(&track, runtime.default_allocator())
		defer mem.tracking_allocator_destroy(&track)
		fa := Fail_Allocator{backing = mem.tracking_allocator(&track), fail_at = fail_at}
		alloc := runtime.Allocator{procedure = fail_allocator_proc, data = &fa}
		doc, errs := parse_copy(transmute([]u8)src, Options{}, alloc)
		if fa.did_fail {
			testing.expect(t, len(errs) == 1 && errs[0].kind == .Out_Of_Memory)
		} else {
			testing.expect_value(t, len(errs), 0)
		}
		destroy(&doc)
		testing.expect_value(t, len(track.allocation_map), 0)
		testing.expect_value(t, len(track.bad_free_array), 0)
		if !fa.did_fail {
			break
		}
	}

	// 5. parse_owned frees owned buffer even when first internal allocation fails!
	{
		track: mem.Tracking_Allocator
		mem.tracking_allocator_init(&track, runtime.default_allocator())
		defer mem.tracking_allocator_destroy(&track)
		talloc := mem.tracking_allocator(&track)

		owned, oerr := make([]u8, 12, talloc)
		testing.expect(t, oerr == nil)
		copy(owned, "a = \"hi\\n!\"")

		fa := Fail_Allocator{backing = talloc, fail_at = 1}
		alloc := runtime.Allocator{procedure = fail_allocator_proc, data = &fa}
		doc, errs := parse_owned(owned, Options{}, alloc)
		testing.expect(t, len(errs) == 1 && errs[0].kind == .Out_Of_Memory)
		destroy(&doc)
		testing.expect_value(t, len(track.allocation_map), 0)
		testing.expect_value(t, len(track.bad_free_array), 0)
	}

	// 6. parse_file failing at every allocation.
	tmp_dir, dir_err := os.make_directory_temp("", "odin-toml-oom-*", context.temp_allocator)
	testing.expect(t, dir_err == nil)
	defer os.remove_all(tmp_dir)
	path := fmt.tprintf("%s/oom.toml", tmp_dir)
	_ = os.write_entire_file(path, "k = \"v\\n\"\n")
	for fail_at in 1 ..= 10 {
		track: mem.Tracking_Allocator
		mem.tracking_allocator_init(&track, runtime.default_allocator())
		defer mem.tracking_allocator_destroy(&track)
		fa := Fail_Allocator{backing = mem.tracking_allocator(&track), fail_at = fail_at}
		alloc := runtime.Allocator{procedure = fail_allocator_proc, data = &fa}
		doc, errs := parse_file(path, Options{}, alloc)
		if fa.did_fail {
			testing.expect(t, len(errs) == 1 && errs[0].kind == .Out_Of_Memory)
		} else {
			testing.expect_value(t, len(errs), 0)
		}
		destroy(&doc)
		testing.expect_value(t, len(track.allocation_map), 0)
		testing.expect_value(t, len(track.bad_free_array), 0)
		if !fa.did_fail {
			break
		}
	}
}

@(test)
test_escaped_keys_at_end_of_input :: proc(t: ^testing.T) {
	// Escapes buffer bound test: escaped key at very end of broken input without trailing '='.
	inputs := [?]string{
		"\"a\\n\"",
		"\"\\\\\"",
		"\"\\u0041\"",
		"\"\\n\"=1",
		"\"\\n\"",
		"a.\"\\n\"",
	}
	for s in inputs {
		doc, errs := parse(transmute([]u8)s)
		if s == "\"\\n\"=1" {
			testing.expect_value(t, len(errs), 0)
			v, ok := get_int(root(&doc), "\n")
			testing.expect(t, ok && v == 1)
		} else {
			testing.expect(t, len(errs) >= 1)
		}
		destroy(&doc)
	}
}
