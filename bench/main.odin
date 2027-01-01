package bench

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:time"
import toml ".."

Counting_Allocator :: struct {
	backing:   runtime.Allocator,
	allocs:    int,
	current:   int,
	peak:      int,
	total_req: int,
}

counting_allocator_proc :: proc(
	allocator_data: rawptr,
	mode: runtime.Allocator_Mode,
	size, alignment: int,
	old_memory: rawptr,
	old_size: int,
	location := #caller_location,
) -> ([]byte, runtime.Allocator_Error) {
	c := (^Counting_Allocator)(allocator_data)
	switch mode {
	case .Alloc, .Alloc_Non_Zeroed:
		c.allocs += 1
		c.total_req += size
		c.current += size
		if c.current > c.peak {
			c.peak = c.current
		}
	case .Free:
		c.current -= old_size
	case .Resize, .Resize_Non_Zeroed:
		c.allocs += 1
		c.total_req += size
		c.current += size - old_size
		if c.current > c.peak {
			c.peak = c.current
		}
	case .Free_All:
		c.current = 0
	case .Query_Features, .Query_Info:
	}
	return c.backing.procedure(c.backing.data, mode, size, alignment, old_memory, old_size, location)
}

make_counting_allocator :: proc(c: ^Counting_Allocator, backing: runtime.Allocator) -> runtime.Allocator {
	c^ = Counting_Allocator{backing = backing}
	return runtime.Allocator{procedure = counting_allocator_proc, data = c}
}

values_equal :: proc(tv: toml.Value, sv: ^Simple_Value) -> bool {
	switch sv.kind {
	case .Table:
		if toml.kind(tv) != .Table || toml.length(tv) != len(sv.table.entries) {
			return false
		}
		it := toml.iterate(tv)
		idx := 0
		for e in toml.next(&it) {
			se := &sv.table.entries[idx]
			if e.key != se.key || !values_equal(e.value, &se.value) {
				return false
			}
			idx += 1
		}
		return idx == len(sv.table.entries)
	case .Array:
		if toml.kind(tv) != .Array || toml.length(tv) != len(sv.array) {
			return false
		}
		it := toml.iterate(tv)
		idx := 0
		for e in toml.next(&it) {
			if !values_equal(e.value, &sv.array[idx]) {
				return false
			}
			idx += 1
		}
		return idx == len(sv.array)
	case .String:
		s, ok := toml.get_string(tv)
		return ok && s == sv.str
	case .Int:
		iv, ok := toml.get_int(tv)
		return ok && iv == sv.i
	case .Float:
		fv, ok := toml.get_float(tv)
		if !ok {
			return false
		}
		if math.is_nan(fv) && math.is_nan(sv.f) {
			return true
		}
		return fv == sv.f
	case .Bool:
		bv, ok := toml.get_bool(tv)
		return ok && bv == sv.b
	}
	return false
}

verify_equal_to_simple :: proc(data: []u8, name: string) {
	sdoc, sok := simple_parse(data)
	assert(sok)
	defer simple_destroy(&sdoc)

	tdoc, terrs := toml.parse(data)
	assert(len(terrs) == 0)
	defer toml.destroy(&tdoc)

	sv := Simple_Value{kind = .Table, table = sdoc.root}
	if !values_equal(toml.root(&tdoc), &sv) {
		fmt.eprintf("MISMATCH between odin-toml and simple parser on %s!\n", name)
		os.exit(1)
	}
}

run_odin_toml_bench :: proc(out_dir: string) {
	label := "odin-toml (-no-bounds-check)" when ODIN_NO_BOUNDS_CHECK else "odin-toml (bounds-check ON)"
	fmt.printf("=== %s ===\n", label)
	for c in BENCH_CASES {
		data := generate_input(c.kind, c.entries)
		defer delete(data)

		// Verify equality with simple baseline (once, outside timing).
		when !ODIN_NO_BOUNDS_CHECK {
			if c.entries <= 20000 {
				verify_equal_to_simple(data, c.name)
			}
		}

		runs := 61 if c.entries <= 5000 else 31
		reps := max(1, 2000 / c.entries)
		times := make([dynamic]f64, 0, runs)
		defer delete(times)

		sink := 0
		for _ in 0 ..< runs {
			t := time.tick_now()
			for _ in 0 ..< reps {
				doc, errs := toml.parse(data)
				assert(len(errs) == 0)
				sink += toml.length(toml.root(&doc))
				toml.destroy(&doc)
			}
			append(&times, f64(time.duration_nanoseconds(time.tick_since(t))) / f64(reps))
		}
		slice.sort(times[:])
		med := times[len(times) / 2]
		p95 := times[len(times) * 95 / 100]
		mbs := f64(len(data)) / med * 1000.0

		ca: Counting_Allocator
		alloc := make_counting_allocator(&ca, context.allocator)
		doc, errs := toml.parse(data, allocator = alloc)
		assert(len(errs) == 0)
		copied := int(doc.esc_len)
		toml.destroy(&doc)

		fmt.printf(
			"%-14s %8d B | med %9.1f us  p95 %9.1f us | %6.1f MB/s | %6.1f ns/entry | allocs %2d  peak %6d KB  copied %6d B (s=%d)\n",
			c.name, len(data), med / 1000.0, p95 / 1000.0, mbs, med / f64(c.entries), ca.allocs, ca.peak / 1024, copied, sink % 7,
		)

		if out_dir != "" {
			path, perr := filepath.join({out_dir, fmt.tprintf("%s.toml", c.name)}, context.allocator)
			assert(perr == nil)
			err := os.write_entire_file(path, data)
			if err != nil {
				fmt.eprintf("failed to write %s: %v\n", path, err)
				os.exit(1)
			}
			delete(path)
		}
	}

	// Varied dictionaries: each parse reads a different file so the CPU cannot learn one input's branches.
	for vc in VARIED_DICT_CASES {
		total_files := vc.runs * vc.reps
		batch := generate_dict_batch(vc.entries, total_files, vc.seed)
		defer destroy_dict_batch(batch)

		when !ODIN_NO_BOUNDS_CHECK {
			verify_equal_to_simple(batch[0], vc.name)
		}

		total_bytes := 0
		for d in batch {
			total_bytes += len(d)
		}
		avg_bytes := total_bytes / total_files

		times := make([dynamic]f64, 0, vc.runs)
		defer delete(times)

		sink := 0
		for r in 0 ..< vc.runs {
			base := r * vc.reps
			t := time.tick_now()
			for j in 0 ..< vc.reps {
				doc, errs := toml.parse(batch[base + j])
				assert(len(errs) == 0)
				sink += toml.length(toml.root(&doc))
				toml.destroy(&doc)
			}
			append(&times, f64(time.duration_nanoseconds(time.tick_since(t))) / f64(vc.reps))
		}
		slice.sort(times[:])
		med := times[len(times) / 2]
		p95 := times[len(times) * 95 / 100]
		mbs := f64(avg_bytes) / med * 1000.0

		ca: Counting_Allocator
		alloc := make_counting_allocator(&ca, context.allocator)
		doc, errs := toml.parse(batch[0], allocator = alloc)
		assert(len(errs) == 0)
		copied := int(doc.esc_len)
		toml.destroy(&doc)

		fmt.printf(
			"%-14s %8d B | med %9.1f us  p95 %9.1f us | %6.1f MB/s | %6.1f ns/entry | allocs %2d  peak %6d KB  copied %6d B (s=%d)\n",
			vc.name, avg_bytes, med / 1000.0, p95 / 1000.0, mbs, med / f64(vc.entries), ca.allocs, ca.peak / 1024, copied, sink % 7,
		)

		if out_dir != "" {
			sub_dir, serr := filepath.join({out_dir, vc.name}, context.allocator)
			assert(serr == nil)
			if !os.exists(sub_dir) {
				err := os.make_directory(sub_dir)
				if err != nil {
					fmt.eprintf("cannot create directory %s: %v\n", sub_dir, err)
					os.exit(1)
				}
			}
			for d, idx in batch {
				path, perr := filepath.join({sub_dir, fmt.tprintf("%04d.toml", idx)}, context.allocator)
				assert(perr == nil)
				err := os.write_entire_file(path, d)
				if err != nil {
					fmt.eprintf("failed to write %s: %v\n", path, err)
					os.exit(1)
				}
				delete(path)
			}
			delete(sub_dir)
		}
	}
}

run_json_bench :: proc() {
	fmt.println("\n=== core:encoding/json (dictionary as JSON) ===")
	for n in ([]int{50, 2000, 100000}) {
		toml_in := generate_input("dict", n)
		defer delete(toml_in)
		json_in := dict_to_json(toml_in)
		defer delete(json_in)

		runs := 61 if n <= 2000 else 31
		reps := max(1, 500 / n)
		times := make([dynamic]f64, 0, runs)
		defer delete(times)

		sink := 0
		for _ in 0 ..< runs {
			t := time.tick_now()
			for _ in 0 ..< reps {
				v, err := json.parse(json_in)
				assert(err == nil)
				if obj, ok := v.(json.Object); ok {
					sink += len(obj)
				}
				json.destroy_value(v)
			}
			append(&times, f64(time.duration_nanoseconds(time.tick_since(t))) / f64(reps))
		}
		slice.sort(times[:])
		med := times[len(times) / 2]
		p95 := times[len(times) * 95 / 100]
		mbs := f64(len(json_in)) / med * 1000.0

		ca: Counting_Allocator
		alloc := make_counting_allocator(&ca, context.allocator)
		v, err := json.parse(json_in, allocator = alloc)
		assert(err == nil)
		json.destroy_value(v, alloc)

		fmt.printf(
			"json_dict_%-6d %8d B | med %9.1f us  p95 %9.1f us | %6.1f MB/s | %6.1f ns/entry | allocs %6d  peak %7d KB (s=%d)\n",
			n, len(json_in), med / 1000.0, p95 / 1000.0, mbs, med / f64(n), ca.allocs, ca.peak / 1024, sink % 7,
		)
	}

	for vc in VARIED_DICT_CASES {
		total_files := vc.runs * vc.reps
		toml_batch := generate_dict_batch(vc.entries, total_files, vc.seed)
		defer destroy_dict_batch(toml_batch)
		json_batch := make([][]u8, total_files)
		total_bytes := 0
		for d, idx in toml_batch {
			json_batch[idx] = dict_to_json(d)
			total_bytes += len(json_batch[idx])
		}
		defer destroy_dict_batch(json_batch)
		avg_bytes := total_bytes / total_files

		times := make([dynamic]f64, 0, vc.runs)
		defer delete(times)

		sink := 0
		for r in 0 ..< vc.runs {
			base := r * vc.reps
			t := time.tick_now()
			for j in 0 ..< vc.reps {
				v, err := json.parse(json_batch[base + j])
				assert(err == nil)
				if obj, ok := v.(json.Object); ok {
					sink += len(obj)
				}
				json.destroy_value(v)
			}
			append(&times, f64(time.duration_nanoseconds(time.tick_since(t))) / f64(vc.reps))
		}
		slice.sort(times[:])
		med := times[len(times) / 2]
		p95 := times[len(times) * 95 / 100]
		mbs := f64(avg_bytes) / med * 1000.0

		ca: Counting_Allocator
		alloc := make_counting_allocator(&ca, context.allocator)
		v, err := json.parse(json_batch[0], allocator = alloc)
		assert(err == nil)
		json.destroy_value(v, alloc)

		fmt.printf(
			"json_%-11s %8d B | med %9.1f us  p95 %9.1f us | %6.1f MB/s | %6.1f ns/entry | allocs %6d  peak %7d KB (s=%d)\n",
			vc.name, avg_bytes, med / 1000.0, p95 / 1000.0, mbs, med / f64(vc.entries), ca.allocs, ca.peak / 1024, sink % 7,
		)
	}
}

run_simple_bench :: proc() {
	fmt.println("\n=== simple baseline parser ===")
	for c in BENCH_CASES {
		data := generate_input(c.kind, c.entries)
		defer delete(data)

		runs := 61 if c.entries <= 5000 else 31
		reps := max(1, 500 / c.entries)
		times := make([dynamic]f64, 0, runs)
		defer delete(times)

		sink := 0
		for _ in 0 ..< runs {
			t := time.tick_now()
			for _ in 0 ..< reps {
				doc, ok := simple_parse(data)
				assert(ok)
				sink += len(doc.root.entries)
				simple_destroy(&doc)
			}
			append(&times, f64(time.duration_nanoseconds(time.tick_since(t))) / f64(reps))
		}
		slice.sort(times[:])
		med := times[len(times) / 2]
		p95 := times[len(times) * 95 / 100]
		mbs := f64(len(data)) / med * 1000.0

		ca: Counting_Allocator
		alloc := make_counting_allocator(&ca, context.allocator)
		doc, ok := simple_parse(data, alloc)
		assert(ok)
		simple_destroy(&doc)

		fmt.printf(
			"%-14s %8d B | med %9.1f us  p95 %9.1f us | %6.1f MB/s | %6.1f ns/entry | allocs %7d  peak %7d KB (s=%d)\n",
			c.name, len(data), med / 1000.0, p95 / 1000.0, mbs, med / f64(c.entries), ca.allocs, ca.peak / 1024, sink % 7,
		)
	}

	for vc in VARIED_DICT_CASES {
		total_files := vc.runs * vc.reps
		batch := generate_dict_batch(vc.entries, total_files, vc.seed)
		defer destroy_dict_batch(batch)
		total_bytes := 0
		for d in batch {
			total_bytes += len(d)
		}
		avg_bytes := total_bytes / total_files

		times := make([dynamic]f64, 0, vc.runs)
		defer delete(times)

		sink := 0
		for r in 0 ..< vc.runs {
			base := r * vc.reps
			t := time.tick_now()
			for j in 0 ..< vc.reps {
				doc, ok := simple_parse(batch[base + j])
				assert(ok)
				sink += len(doc.root.entries)
				simple_destroy(&doc)
			}
			append(&times, f64(time.duration_nanoseconds(time.tick_since(t))) / f64(vc.reps))
		}
		slice.sort(times[:])
		med := times[len(times) / 2]
		p95 := times[len(times) * 95 / 100]
		mbs := f64(avg_bytes) / med * 1000.0

		ca: Counting_Allocator
		alloc := make_counting_allocator(&ca, context.allocator)
		doc, ok := simple_parse(batch[0], alloc)
		assert(ok)
		simple_destroy(&doc)

		fmt.printf(
			"%-14s %8d B | med %9.1f us  p95 %9.1f us | %6.1f MB/s | %6.1f ns/entry | allocs %7d  peak %7d KB (s=%d)\n",
			vc.name, avg_bytes, med / 1000.0, p95 / 1000.0, mbs, med / f64(vc.entries), ca.allocs, ca.peak / 1024, sink % 7,
		)
	}
}

main :: proc() {
	out_dir := ""
	if len(os.args) > 1 {
		out_dir = os.args[1]
		if !os.exists(out_dir) {
			err := os.make_directory(out_dir)
			if err != nil {
				fmt.eprintf("cannot create directory %s: %v\n", out_dir, err)
				os.exit(1)
			}
		}
	}
	// Brief warmup so CPU frequency is settled before the first short timed case.
	{
		warm := generate_input("dict", 2000)
		defer delete(warm)
		wsink := 0
		for _ in 0 ..< 200 {
			doc, errs := toml.parse(warm)
			assert(len(errs) == 0)
			wsink += toml.length(toml.root(&doc))
			toml.destroy(&doc)
		}
		if wsink == -1 {
			fmt.println(wsink)
		}
	}
	run_odin_toml_bench(out_dir)
	when !ODIN_NO_BOUNDS_CHECK && #config(BENCH_ALL, true) {
		run_simple_bench()
		run_json_bench()
	}
}
