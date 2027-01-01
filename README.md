# odin-toml

A fast, zero-copy TOML 1.1 and 1.0 reader for Odin with no external dependencies beyond `base` and `core`.

- **Zero copy end to end:** keys, unescaped strings, and raw number/date tokens are slices of the caller's input. Only escaped strings are decoded into one side buffer.
- **Portable pure scalar scanner:** one pass byte-by-byte with lookup tables (no SIMD, no architecture-specific code).
- **TOML 1.1 by default**, with `Options{version = .V1_0}` for strict TOML 1.0.
- **Compact flat memory:** one contiguous block of 32-byte nodes plus one lazy hash index when a table exceeds 8 keys (at most 3 allocations per document without escapes).
- **Detailed diagnostics & recovery:** 69 distinct `Error_Kind` values, exact byte ranges, 1-based Unicode line/column, key paths, hints, and `recover` mode.
- **Thread-safe reads:** no global state; a finished `Document` is immutable and can be read concurrently from multiple threads.

## Example

```odin
package main

import "core:fmt"
import toml "path/to/odin-toml"

main :: proc() {
	src := `
title = "Example"

[[servers]]
name = "alpha"
ports = [8001, 8002]
`
	doc, errs := toml.parse(transmute([]u8)src)
	defer toml.destroy(&doc)

	if len(errs) > 0 {
		buf: [512]u8
		fmt.eprintln(toml.format_error(buf[:], &doc, errs[0], "config.toml"))
		return
	}

	r := toml.root(&doc)
	if title, ok := toml.get_string(r, "title"); ok {
		fmt.println("title:", title)
	}
	if port, ok := toml.get_int(r, "servers", 0, "ports", 1); ok {
		fmt.println("port:", port)
	}

	it := toml.iterate(r)
	for entry in toml.next(&it) {
		fmt.println(entry.key, toml.kind(entry.value))
	}
}
```

## Ownership and String Lifetime

- `parse(data, options, allocator)` **borrows** `data`. Keep `data` alive and unchanged until `destroy(&doc)`.
- `parse_owned(data, options, allocator)` **takes ownership** of `data` (must be the full slice allocated with `allocator`); `destroy(&doc)` frees it, also when parsing fails.
- `parse_copy(data, options, allocator)` copies `data` and owns the copy.
- `parse_file(path, options, allocator)` reads the file in a single allocation (no `mmap`) and owns the buffer.

Keys, strings, `number_text`, `error_details.found`, and the returned `errors` slice remain valid until `destroy(&doc)`. Do not move or copy a `Document` while `Value` handles point to it. Call `destroy(&doc)` in every case (it is safe on zero, failed, or already destroyed documents).

For many line/column lookups in ascending offset order, reuse a single `Locator` with `locate(&loc, &doc, offset)` (O(1) amortized per call on the same line); calling `key_location` / `value_location` individually on every key of a large file scans from the start each time. Lookup by array index (`lookup(v, 0)` or `get_*(v, "arr", i)`) follows sibling links in O(index) time; use `iterate` when looping over array elements.

## Errors and `recover`

Without `recover`, parsing stops at the first error and `root(&doc)` returns the zero `Value` (nodes and source stay available for `error_details`, `error_path`, and `format_error` until `destroy`).

With `Options{recover = true}`, a broken statement is rolled back whole and parsing resumes at the next line that can start a statement, keeping valid entries around it:

- Unclosed `"` or `'`: resumes at the next line.
- Unclosed `[`: resumes at the first key or header line after it.
- Unclosed `{`: resumes at the first key line that cannot belong to it, or the next header.
- Unclosed `"""` or `'''`: resumes at the first key or header line after it.

Example formatted error:

```text
3:1: error: invalid character in bare key; quote keys that are not ASCII letters, digits, "-" or "_"
  3 | よろ = "..."
    | ^^^^ help: write "よろ" = "..."
```

See [docs/errors.md](docs/errors.md) for all 69 `Error_Kind` values.

**Known `recover` limits:**
1. A line inside an unclosed multi-line string that looks like `key = value` is parsed as an entry.
2. If a later string supplies closing triple quotes at the end of its line, the text up to there is valid TOML and the error appears only after it.
3. After an unclosed inline table ending with `{` or `,` (such as `x = {` at the end of a line or `x = { y = 1,`), the next entry is consumed as part of that table.
4. A missing opening bracket on a multi-line value can produce more than one error.
5. A header that looks like a value (such as `["a"]`) immediately after an unclosed array ending with `,` is treated as an array element.

## Performance

Measured on Apple M6 (`arm64`), Odin `dev-2026-12`, `-o:speed` with bounds checks **on** (`parse` + `destroy`, median of 31–61 runs from one `scripts/bench.sh` run, pure scalar byte-table scanner without SIMD). For small dictionaries, **same input** parses one file repeatedly (allowing CPU branch predictors to learn that file), while **different each run** parses a fresh dictionary on every call (reflecting one-shot file loading):

| Input | Size | Median | Throughput | Allocs | Copied |
|---|---:|---:|---:|---:|---:|
| Dictionary, 50 lines (same input) | 2.2 KB | 1.2 us | 1,769 MB/s | 2 | 0 B |
| Dictionary, 50 lines (different each run) | 1.9 KB avg | 1.9 us | 971 MB/s | 2 | 0 B |
| Dictionary, 2,000 lines (same input) | 76.7 KB | 37.6 us (36.9–38.5 us) | 2,038 MB/s | 2 | 0 B |
| Dictionary, 2,000 lines (different each run) | 77.0 KB avg | 69.6 us (69.6–70.5 us) | 1,105 MB/s | 2 | 0 B |
| Dictionary, 100,000 lines (Japanese) | 3.99 MB | 3.38 ms | 1,181 MB/s | 2 | 0 B |
| Configuration, 5,000 sections | 610 KB | 446.6 us | 1,366 MB/s | 2 | 0 B |
| 200,000 integers | 1.40 MB | 1.44 ms | 973 MB/s | 3 | 0 B |
| 5,000 long strings (no escapes) | 1.01 MB | 308.8 us | 3,276 MB/s | 2 | 0 B |

Across three standalone runs of the current code, `dict_2000` measured 36.9–38.5 us, `dict_2000_diff` measured 69.6–70.5 us (67.7–68.5 us interleaved), and `dict_100000` measured 1,178–1,197 MB/s — meeting both the 100 us and 500 MB/s targets. (Earlier runs on this machine before step 16 showed wider run-to-run variance without an established cause; see [docs/performance.md](docs/performance.md) for the full history.)

See [docs/performance.md](docs/performance.md) for the full benchmark methodology, all 14 benchmark cases, interleaved bounds-check and error-cost comparisons, the measured comparison with the prior SIMD build, scalar scanner alternatives, and the optimization log.

## Limits

Defaults (0 or negative in `Options` uses the default; larger values are clamped to the hard cap):

- `max_size`: 256 MiB default, hard cap `2 GiB - 64` (offsets are `u32`).
- `max_depth`: 128 levels default, hard cap 1,000 (arrays of tables count both the array and element table levels). On an explicit 512 KB thread stack, the default 128 levels are safe in `-o:speed`, `-o:minimal` (compiler default), and `-o:none`; the full 1,000 levels fit on 512 KB only in `-o:speed`, while `-o:minimal` needs a 2 MB stack for depth 1,000 (and fits up to ~225–474 levels on 512 KB depending on nesting shape) and `-o:none` needs a 3 MB stack for depth 1,000.
- `max_errors`: 100 default, hard cap 10,000 (`incomplete(&doc)` is true if recovery stops at `max_errors` or the `32 * len + 1 MiB` re-read work limit).
- **Array index lookup:** `lookup(v, index)` and `get_*(v, ..., index)` walk sibling links in `O(index)` time; use `iterate` for sequential scans.
- **Index memory:** when any table exceeds 8 keys, one hash index is allocated with `2 * len(nodes)` slots rounded up to a power of two (minimum 64, load `<= 0.5`), avoiding an upfront counting pass over the input. If the initial node block (`len/12 + 32` nodes) fills up, `grow_nodes` counts once and allocates the final nodes and final index together in one block so total allocations stay at most 3. Files with long strings or comments and few keys can allocate more index slots than strictly needed (for example, peak memory on a 3.99 MB dictionary is ~18.6 MB, and ~4.7–5.1 MB on 1 MB of long strings or comments).

## Running Tests and Benchmarks

Clone the official `toml-test` suite at commit `96fd088448ec0f4d9f061c730ed7854399c46faf`:

```sh
git clone https://github.com/toml-lang/toml-test.git ../toml-test
git -C ../toml-test checkout 96fd088448ec0f4d9f061c730ed7854399c46faf
```

Run tests and benchmarks (works with or without `mise`, using `${ODIN:-odin}`):

```sh
TOML_TEST_DIR=../toml-test sh scripts/test.sh
sh scripts/bench.sh
```

Or with `mise`:

```sh
TOML_TEST_DIR=../toml-test mise run test
mise run bench
```

## License

MIT. Copyright (c) 2027 tacogips. See [LICENSE](LICENSE).
