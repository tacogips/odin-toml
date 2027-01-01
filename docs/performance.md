# Performance

## Environment

- Machine: Apple M6 (`arm64`), macOS (`Darwin arm64`)
- Compiler: Odin `dev-2026-12-nightly:709b1cf`
- Shipped flags: `-o:speed` (bounds checks **on**, pure scalar byte-table scanner, no SIMD)
- Separate comparison build: `-o:speed -no-bounds-check`
- Command: `sh scripts/bench.sh [OUT_DIR]` (passing `OUT_DIR` writes every generated `.toml` benchmark file to `OUT_DIR`)

## Measurement Method

Every input is generated deterministically (`bench/gen.odin`, seed `42` for single-file inputs, seeds `1042` and `2042` for varied dictionary batches) and held in memory before timing starts. A brief warmup runs before the first short timed case so CPU clock frequency is settled.

- **Same input repeated vs different input each time (`*_diff`):**
  - The 12 single-file cases (`dict_50`, `dict_2000`, `dict_100000`, `config_*`, etc.) parse the same bytes in every run (and repeat small inputs `reps = max(1, 2000 / entries)` times per sample). For small files this lets the CPU branch predictor learn that one file's branches.
  - The two varied-dictionary cases (`dict_50_diff`: 610 distinct 50-line dictionaries, 10 per sample across 61 runs; `dict_2000_diff`: 61 distinct 2,000-line dictionaries, 1 per sample across 61 runs) parse a **different** dictionary on every single call so the branch predictor cannot memorize one file. These figures reflect reading a dictionary once.
  - Passing `OUT_DIR` to `sh scripts/bench.sh OUT_DIR` writes each single-file input as `OUT_DIR/<name>.toml` and the varied batches as `OUT_DIR/dict_50_diff/0000.toml`..`0609.toml` and `OUT_DIR/dict_2000_diff/0000.toml`..`0060.toml`.
- **Timed region:** `parse(data)` + reading the root entry count (preventing dead-code elimination) + `destroy(&doc)`.
- **Samples:** 61 runs for inputs with `<= 5,000` entries and both `*_diff` cases, 31 runs for larger inputs. Both **median** and **p95** are reported.
- **Allocations, peak memory, and bytes copied:** measured in a separate pass with a counting allocator wrapping the default allocator (`Counting_Allocator`; using the first file for `*_diff`). Bytes copied reports `doc.esc_len` (0 whenever no escapes are decoded).
- **Correctness check:** before timing, `bench` verifies that `odin-toml` and the simple baseline parser produce equal values on inputs up to 20,000 entries and on the first file of each `*_diff` batch.

## Shipped Results (`-o:speed`, bounds checks ON)

From a single `sh scripts/bench.sh` run of the current shipped code (`out/bench_r6fix_2.log`, median of three standalone runs `out/bench_r6fix_1..3.log`):

| Input | Size | Median | p95 | Throughput | ns / entry | Allocs | Peak | Copied |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| `dict_50` (same input) | 2,174 B | 1.2 us | 1.3 us | 1,769 MB/s | 24.6 ns | 2 | 10 KB | 0 B |
| `dict_50_diff` (different each run) | 1,869 B avg | 1.9 us | 2.0 us | 971 MB/s | 38.5 ns | 2 | 10 KB | 0 B |
| `dict_2000` (same input) | 76,695 B | **37.6 us** | 40.1 us | 2,038 MB/s | 18.8 ns | 2 | 328 KB | 0 B |
| `dict_2000_diff` (different each run) | 76,960 B avg | **69.6 us** | 73.3 us | 1,105 MB/s | 34.8 ns | 2 | 331 KB | 0 B |
| `dict_100000` | 3,985,704 B | 3.38 ms | 4.95 ms | **1,181 MB/s** | 33.8 ns | 2 | 18,572 KB | 0 B |
| `config_30` | 3,411 B | 2.8 us | 2.9 us | 1,214 MB/s | 93.7 ns | 2 | 17 KB | 0 B |
| `config_5000` | 609,913 B | 446.6 us | 486.0 us | 1,366 MB/s | 89.3 ns | 2 | 2,613 KB | 0 B |
| `tables_20000` | 1,301,905 B | 848.9 us | 932.0 us | 1,534 MB/s | 42.4 ns | 2 | 5,439 KB | 0 B |
| `aot_20000` | 1,369,445 B | 1,059.7 us | 1,080.0 us | 1,292 MB/s | 53.0 ns | 1 | 3,567 KB | 0 B |
| `ints_200000` | 1,398,756 B | 1,437.8 us | 1,521.8 us | 973 MB/s | 7.2 ns | 3 | 12,068 KB | 0 B |
| `floats_100000` | 998,798 B | 789.5 us | 813.2 us | 1,265 MB/s | 7.9 ns | 3 | 8,868 KB | 0 B |
| `long_5000` | 1,011,668 B | 308.8 us | 317.7 us | 3,276 MB/s | 61.8 ns | 2 | 4,683 KB | 0 B |
| `long_esc_5000` | 1,042,434 B | 508.0 us | 518.9 us | 2,052 MB/s | 101.6 ns | 3 | 5,781 KB | 946,541 B |
| `comments` | 1,153,390 B | 472.2 us | 488.9 us | 2,442 MB/s | 23.6 ns | 2 | 5,052 KB | 0 B |

**Multi-run ranges:**
- **Present shipped code (step 16, no upfront count pass):** across three consecutive `scripts/bench.sh` runs (`out/bench_r6fix_1..3.log`), `dict_2000` measured **36.9–38.5 us**, `dict_2000_diff` measured **69.6–70.5 us** (p95 73.1–74.8 us), and `dict_100000` measured **1,178–1,197 MB/s** (3.33–3.38 ms). In two interleaved comparison runs against the pre-step-16 build (`out/review/r6/log/ab_noct2.log`), removing the count pass reduced `dict_2000_diff` by 15.7–15.8% (from 80.3–81.3 us down to **67.7–68.5 us**) and `dict_2000` by 21.4–22.7% (from 47.4–48.9 us down to **37.2–37.8 us**).
- **Run-to-run spread note:** on this machine, standalone runs before step 16 varied widely across invocations — `dict_2000` ranged from **47.4 to 71.5 us** and `dict_2000_diff` ranged from **80.3 to 161.1 us** — without a consistent correlation to reported host load average (for example, `dict_2000_diff` ran in 80–81 us at load 20–25 in `out/review/r6/log/ab_noct2.log` while some standalone runs at load 7–11 took 108–161 us). The cause of that wider spread was not established; step 16 adds ~15% headroom below 100 us, though extreme host variance could still push an individual run higher.

**Targets check:**
- `dict_2000 <= 100 us`: **36.9–38.5 us** repeated and **69.6–70.5 us** (`dict_2000_diff`, different dictionary each call; **67.7–68.5 us** interleaved) across all runs of the present code (**met**; prior to step 16, `dict_2000_diff` varied from 80.3 to 161.1 us across runs and missed 100 us on some runs).
- `dict_100000 >= 500 MB/s`: **1,178–1,197 MB/s** (3.33–3.38 ms; **met** by >2.3x).
- `<= 3` allocations without escapes: **1–3 allocations** across all 13 non-escape inputs (**met**).
- `0 B` copied without escapes: **0 B** across all 13 non-escape inputs (**met**).
- 1,000,000 keys + trailing duplicate (`tests/flood`, `-o:speed`): **38–61 ms** normal, **41–64 ms** equal hashes triggering SipHash-1-3 rebuild (both well under 1 s, **met**).

## Separate `-no-bounds-check` Figures (Interleaved in One Program)

Bounds checks stay **enabled** as shipped. Running two separate benchmark binaries sequentially (as `scripts/bench.sh` does) mixes run-to-run drift into the delta; in `out/bench_r6fix_2.log` on the present code, `-no-bounds-check` measured 1.2 us on `dict_50`, 1.9 us on `dict_50_diff`, 36.8 us on `dict_2000`, 68.4 us on `dict_2000_diff`, and 3.25 ms on `dict_100000` (~1–7% faster). To isolate the real cost of bounds checks without sequential drift, we compiled three shared libraries from the pre-step-16 no-SIMD code — `bc_on` (`-o:speed`), `ctrl_on` (an identical `-o:speed` control copy), and `no_bc` (`-o:speed -no-bounds-check`) — and called them in rotating interleaved turns inside one process (`out/measure_bc/`, using distinct input files per variant for `dict_50_diff` and `dict_2000_diff`).

Representative clean interleaved run (`out/measure_bc/clean_bc1.log`, pre-step-16 no-SIMD build, all control deltas within ±2.1%):

| Input | Bounds-check ON | Control ON (identical) | ON vs Control | `-no-bounds-check` | OFF vs ON |
|---|---:|---:|---:|---:|---:|
| `dict_50` | 1.48 us | 1.48 us | -0.3% | 1.42 us | -3.5% |
| `dict_50_diff` | 2.24 us | 2.26 us | -0.7% | 2.22 us | -0.9% |
| `dict_2000` | 48.42 us | 48.83 us | -0.9% | 47.29 us | -2.3% |
| `dict_2000_diff` | 81.17 us | 82.50 us | -1.6% | 80.38 us | -1.0% |
| `dict_100000` | 4,063.7 us | 4,134.3 us | -1.7% | 3,987.5 us | -1.9% |
| `config_30` | 3.34 us | 3.35 us | -0.4% | 3.18 us | -4.8% |
| `config_5000` | 525.8 us | 531.3 us | -1.1% | 508.6 us | -3.3% |
| `tables_20000` | 1,076.6 us | 1,054.4 us | +2.1% | 1,024.3 us | -4.9% |
| `aot_20000` | 1,051.4 us | 1,058.4 us | -0.7% | 999.8 us | -4.9% |
| `ints_200000` | 1,576.8 us | 1,557.5 us | +1.2% | 1,496.1 us | -5.1% |
| `floats_100000` | 911.5 us | 894.0 us | +2.0% | 865.5 us | -5.0% |
| `long_5000` | 463.5 us | 464.1 us | -0.1% | 464.8 us | +0.3% |
| `long_esc_5000` | 665.3 us | 665.1 us | +0.0% | 660.2 us | -0.8% |
| `comments` | 665.0 us | 663.5 us | +0.2% | 666.5 us | +0.2% |

Across interleaved runs, disabling bounds checks saves **0–5%** (about 1–4% on dictionaries, 0–1% on strings and comments, and 3–5% on configs, tables, and number arrays) — not worth giving up bounds safety.

## Comparison: Simple Baseline and `core:encoding/json`

From the same `scripts/bench.sh` run of the current shipped code (`out/bench_r6fix_2.log`):

| Input | `odin-toml` | Simple baseline | `core:encoding/json` | `odin-toml` allocs | Baseline / JSON allocs |
|---|---:|---:|---:|---:|---:|
| `dict_50` (same input) | 1.2 us (1,769 MB/s) | 10.8 us (201 MB/s) | 8.5 us (248 MB/s) | 2 | 430 / 184 |
| `dict_50_diff` (different) | 1.9 us (971 MB/s) | 11.2 us (167 MB/s) | 9.6 us (187 MB/s) | 2 | 400 / 167 |
| `dict_2000` (same input) | 37.6 us (2,038 MB/s) | 411.5 us (186 MB/s) | 339.9 us (220 MB/s) | 2 | 14,577 / 5,795 |
| `dict_2000_diff` (different) | 69.6 us (1,105 MB/s) | 449.5 us (171 MB/s) | 391.5 us (191 MB/s) | 2 | 14,803 / 5,918 |
| `dict_100000` | 3.38 ms (1,181 MB/s) | 24.81 ms (161 MB/s) | 24.21 ms (161 MB/s) | 2 | 729,975 / 290,059 |
| `config_5000` | 446.6 us (1,366 MB/s) | 2,392.9 us (255 MB/s) | — | 2 | 89,926 |
| `tables_20000` | 848.9 us (1,534 MB/s) | 5,891.7 us (221 MB/s) | — | 2 | 199,027 |
| `aot_20000` | 1,059.7 us (1,292 MB/s) | 6,825.0 us (201 MB/s) | — | 1 | 286,006 |
| `ints_200000` | 1,437.8 us (973 MB/s) | 3,861.0 us (362 MB/s) | — | 3 | 12,020 |
| `floats_100000` | 789.5 us (1,265 MB/s) | 1,962.5 us (509 MB/s) | — | 3 | 6,018 |
| `long_5000` | 308.8 us (3,276 MB/s) | 2,313.9 us (437 MB/s) | — | 2 | 39,433 |
| `long_esc_5000` | 508.0 us (2,052 MB/s) | 2,207.6 us (472 MB/s) | — | 3 | 39,480 |
| `comments` | 472.2 us (2,442 MB/s) | 818.2 us (1,410 MB/s) | — | 2 | 6,691 |

## Why No SIMD (Measured Comparison)

The library previously used a 4 KB SIMD structural window with Keiser-Lemire SIMD UTF-8 validation and SIMD structural/newline counting. Owner's decision (2027-01-01) replaced it with a plain byte-by-byte table scanner:

- On a 2,000-line Japanese dictionary (`dict_2000_diff`), SIMD took **49.9 us** versus **83.8 us** for the plain byte-table scanner in interleaved runs before step 16 — a difference of **0.034 ms**, unnoticeable in real use (and step 16 further reduced the no-SIMD time to **68–71 us**, ~0.02 ms from SIMD). On `dict_100000`, SIMD reached 1,526 MB/s (2.61 ms) versus **1,181 MB/s** (3.38 ms) now without SIMD — well above the 500 MB/s target.
- Removing SIMD eliminates processor-specific code paths (NEON / SSE2 / SSSE3), nibble lookup tables, and 17 KB of window state on the stack. Plain scalar byte loops can also be brought into Raven's extractable fragment (by switching `[^]u8` parameters to slices) if formal proofs are ever wanted, whereas SIMD cannot be proved with Raven at all.

## Ideas Studied and Scalar Scanner Alternatives

Ideas evaluated from published fast parsers and hash designs (read-only research; no code copied):

- **Flat contiguous node block** (adapted from [yyjson](https://github.com/ibireme/yyjson)) — **kept** (32-byte `Node` with parent id, links, spans, no SIMD).
- **Late number/date conversion** (adapted from [simdjson On-Demand](https://github.com/simdjson/simdjson/blob/master/doc/ondemand_design.md)) — **kept** for numbers and dates.
- **Linear key search for small tables, hash index only above threshold 8** (adapted from [tomlc17](https://github.com/cktan/tomlc17/blob/main/DESIGN.md)) — **kept**.
- **Folded 64x64->128-bit multiply key hash (`fast_hash`)** (adapted from [wyhash](https://github.com/wangyi-fudan/wyhash), including its secret constant `0xe7037ed1a0b428db` and short-key mixing, with a branchless 8–24 byte path) — **kept**.
- **Keyed flood-resistant fallback hash (`siphash_1_3`)** ([SipHash](https://cr.yp.to/siphash/siphash-20120918.pdf), Jean-Philippe Aumasson & Daniel J. Bernstein, 2012) — **kept** (SipHash-1-3 rebuilt once after 128 probes).
- **On-demand source-line diagnostics** (inspired by [go-toml v2](https://pkg.go.dev/github.com/pelletier/go-toml/v2/unstable)) — **kept**.
- **Two-stage SIMD bitmask window** ([simdjson](https://arxiv.org/abs/1902.08318)), **three-table SIMD UTF-8** ([Keiser & Lemire](https://arxiv.org/abs/2010.03090)), **SIMD per string** ([sonic-rs](https://github.com/cloudwego/sonic-rs)), **NEON narrowing shift** ([Arm blog](https://developer.arm.com/community/arm-community-blogs/b/servers-and-cloud-computing-blog/posts/porting-x86-vector-bitmask-optimizations-to-arm-neon)) — measured earlier, then **removed** by the 2027-01-01 no-SIMD decision.
- **In-situ string mutation** ([RapidJSON](https://rapidjson.org/md_doc_dom.html)), **carry-less quote prefix XOR** (simdjson), **separate token/event lists** ([toml-rs 0.9](https://epage.github.io/blog/2025/07/toml-09/)) — **refused** (incompatible with zero-copy read-only input, TOML's four string forms and comments, or memory/allocation limits).

To pick the simplest fast scalar architecture, we compared five real-parser variants in rotating interleaved runs (`-o:speed`, bounds checks ON; logs `out/compare_scalar.log` and `out/compare_scalar2.log`):

- **`win_scalar`:** 4 KB window filled by the byte-table loop.
- **`nowin_table` (shipped):** no window; `next_stop` scans directly using per-mode `[256]u8` stop tables with a 3-byte fast path for common UTF-8 leads (`E1..EC`, `EE..EF`), and `count_structural` uses a branchless `[256]u8` table.
- **`twostep`:** no window; scan to stop byte first recording non-ASCII flag, then validate UTF-8 in a second pass.
- **`u64_cnt`:** `nowin_table` plus 8-byte plain `u64` SWAR arithmetic in `count_structural` (31-iteration chunks in `compare_scalar2.log`).
- **`u64_all`:** `u64_cnt` plus an 8-byte plain `u64` ASCII fast path in `next_stop` (`compare_scalar.log`).

| Input | SIMD ref | `win_scalar` | `nowin_table` (shipped) | `nowin` vs `win` | `twostep` | `u64_cnt` | `u64_all` |
|---|---:|---:|---:|---:|---:|---:|---:|
| `dict_50` | 1.4 us | 2.0 us | **1.5–1.6 us** | -25.7% | 2.1 us | 1.4 us | 1.9 us |
| `dict_50_diff` | 1.6 us | 2.8 us | **2.2–2.3 us** | -18.8% | 2.6 us | 2.2 us | 2.5 us |
| `dict_2000` | 46.7 us | 74.7 us | **58.5–60.8 us** | -18.6% | 79.7 us | 52.0 us | 79.3 us |
| `dict_2000_diff` | 49.9 us | 100.2 us | **82.8–83.8 us** | -16.3% | 98.7 us | 78.0 us | 96.3 us |
| `dict_100000` | 2,611.6 us | 5,062.8 us | **4,277–4,291 us** | -15.5% | 5,285.9 us | 4,050.4 us | 4,967.6 us |
| `config_30` | 3.1 us | 4.5 us | **3.3–3.4 us** | -26.1% | 3.6 us | 3.2 us | 3.3 us |
| `config_5000` | 501.5 us | 710.5 us | **537–572 us** | -24.4% | 576.6 us | 521.1 us | 520.2 us |
| `tables_20000` | 973.8 us | 1,449.7 us | **1,076–1,143 us** | -25.8% | 1,126.7 us | 1,036.3 us | 967.5 us |
| `aot_20000` | 933.0 us | 1,305.9 us | **1,044–1,096 us** | -20.0% | 1,268.8 us | 1,106.5 us | 1,269.8 us |
| `ints_200000` | 1,303.3 us | 1,542.9 us | **1,541–1,598 us** | -0.1% | 1,591.0 us | 1,469.0 us | 5,441.8 us* |
| `floats_100000` | 768.0 us | 905.5 us | **896–911 us** | -1.1% | 924.0 us | 808.7 us | 982.0 us |
| `long_5000` | 127.2 us | 510.1 us | **466–472 us** | -8.7% | 463.0 us | 402.6 us | 277.6 us |
| `long_esc_5000` | 371.5 us | 780.5 us | **660–677 us** | -13.3% | 666.6 us | 581.3 us | 568.2 us |
| `comments` | 204.2 us | 763.7 us | **673–677 us** | -11.4% | 658.9 us | 596.8 us | 455.8 us |

(\*In `compare_scalar.log`, the earlier `u64_all` build lacked the 31-iteration chunking fix used for `u64_cnt` in `compare_scalar2.log`.)

**Scalar design conclusions:**
- **`nowin_table` vs `win_scalar`:** removing the window is both simpler and **0–26% faster across all 14 inputs** (**16–26% on dictionaries and configs**: `dict_2000_diff` 83.8 vs 100.2 us, -16.3%; `dict_50_diff` 2.3 vs 2.8 us, -18.8%; `config_5000` -24.4%; `tables_20000` -25.8%; and never slower on any input: -0.1% on integers, -1.1% on floats, -8.7% on long strings, -11.4% on comments, -13.3% on escaped long strings).
- **`nowin_table` vs `twostep`:** validating 3-byte Japanese characters inline via table class `2` advances 3 bytes per step and beats two-pass string scanning by **19% on `dict_2000_diff`** (82.8 vs 98.7 us) and **23% on `dict_100000`**.
- **8-byte `u64` SWAR (`u64_cnt` and `u64_all`):** `u64_cnt` gains only **5.7% on `dict_2000_diff`** (78.0 vs 82.8 us) and **2.8% on `dict_50_diff`**, below the 10% threshold required for `u64` word arithmetic; `u64_all` is **15% slower** on `dict_2000_diff` (96.3 vs 83.8 us) because Japanese strings break out of the ASCII loop immediately. Both were dropped.
- **Eliminating the upfront structural count pass (shipped at step 16) vs `u8` 255-byte-block counter (`count.patch`, dropped):** previously, `alloc_slots` ran `count_structural` over the entire input (~16% of `dict_2000_diff`). Replacing the table lookup with four byte compares summed into `u8` counters per 255-byte block (`out/review/r5/count.patch`) gained 11–28% via compiler auto-vectorization. Removing the upfront count pass altogether — sizing the initial hash index directly from `len(nodes)` and resizing both `nodes` and `slots` in one combined block inside `grow_nodes` only when the initial node block fills up — beats `count.patch` on every dictionary, config, table, string, and comment input in interleaved runs (`out/review/r6/log/ab_noct2.log`: `0.842–0.843x` on `dict_2000_diff`, `0.861–0.874x` on `dict_50_diff`, `0.773–0.786x` on `dict_2000`/`dict_50`, `0.821–0.836x` on `dict_100000`, `0.667–0.764x` on long strings and comments; `0.906–0.954x` on ints/floats; `1.015–1.028x` on `aot_20000`) with zero SIMD and zero compiler auto-vectorization, keeping at most 3 allocations and load `<= 0.5`. The price is higher peak index memory (`dict_2000` 264 -> 328 KB, `dict_100000` 12.4 -> 18.6 MB, `long_5000` 2.8 -> 4.7 MB, `comments` 3.1 -> 5.1 MB; `config_5000` and `tables_20000` unchanged). Because `count_structural` now runs only inside `grow_nodes` (of the benchmark inputs, only `ints_200000` and `floats_100000`), `count.patch` was closed and dropped.

## Key Hashing (`fast_hash` for 8–24 Byte Keys)

In `index.odin`, `fast_hash` follows [wyhash](https://github.com/wangyi-fudan/wyhash)'s folded 64x64->128-bit multiplication and short-key mixing (including wyhash's secret constant `HASH_B = 0xe7037ed1a0b428db`), with three overlapping 8-byte reads (start, middle `(n-8)>>1`, end `n-8`) for keys of 8 to 24 bytes instead of branching on `m > 16` / `m >= 8`. On hash flooding (>128 probes), the index rebuilds once with [SipHash-1-3](https://cr.yp.to/siphash/siphash-20120918.pdf) (Aumasson & Bernstein).

- **With SIMD (where hashing was a larger share of runtime):** gained **8.4–8.7%** on `dict_2000_diff`, **6.6–7.2%** on `dict_50_diff`, and **8.8–9.6%** on `dict_100000`, at the cost of **8.1–9.9% slower** on `dict_2000` when the exact same 2,000-line file was parsed repeatedly without interruption (loss disappeared as soon as other work ran between reads).
- **Without SIMD (interleaved 3-way run: `new` vs identical `ctrl` vs `old`):** gains **2.7%** on `dict_2000_diff` (83.9 vs 86.2 us; control 1.006), **1.5%** on `dict_50_diff` (2.2 vs 2.3 us), and **3.8%** on `config_5000` (612 vs 637 us), while `dict_2000` repeated shows essentially no loss (**+0.2%**, 53.8 vs 53.8 us).

## Cost of Detailed Errors and Recovery on Valid Input (No-SIMD Build)

We measured three builds of the **no-SIMD library** (pre-step-16; the step 16 index-sizing change does not touch error paths) in one binary running in rotating interleaved turns (61 runs for `<= 5,000` entries and `*_diff` with distinct files per variant, 31 runs for larger inputs, `-o:speed`, bounds checks ON; logs `out/measure_err_nosimd/clean_run1.log` and `clean_run2.log`):

- **Shipped:** the current no-SIMD library as shipped.
- **Control (identical):** an exact copy of the shipped library under a second package name, to show code-layout and run-to-run variation.
- **Stripped:** a copy of the shipped library with `recover` dispatch, `resync`, `error_details`, `error_path`, and `format_error` removed.

1. **Earlier hot-path cleanup (done at step 10 on the prior SIMD build, kept here):** moving `line_start_of`, bracket/multi-line detection (`stmt_has_bracket_or_multiline`), and `Duplicate_Key` source-range reconstruction (`key_source_range`) into cold error paths (`fail` / `fail_duplicate_key`), and specializing `parse_document_loop(p, $Recover)` on `recover`, removed a +1.4% to +4.2% overhead without dropping any diagnostic detail.
2. **Comment inlining fix on the no-SIMD build (step 15):** initial re-measurement on the no-SIMD build showed a +3.6% to +6.7% gap on `comments` because instantiating both `parse_document_loop(false)` and `parse_document_loop(true)` gave `skip_comment(p, true)` two callers and prevented LLVM from inlining it into the non-recover loop (whereas `Stripped` had one caller). Specializing `skip_comment` and `skip_ws_newlines_comments` on `$Recover` eliminated that gap completely (`+0.6% / -1.1%` vs Stripped, and `comments` in `scripts/bench.sh` improved from 725.9 us to 678.8 us).
3. **Current shipped no-SIMD build** (two runs of rotating Shipped / Control / Stripped turns):

| Input | Shipped (run 1 / 2) | Control (run 1 / 2) | Shipped vs Control | Stripped (run 1 / 2) | Shipped vs Stripped |
|---|---:|---:|---:|---:|---:|
| `dict_50` | 1.61 / 1.47 us | 1.61 / 1.44 us | +0.1% / +2.6% | 1.59 / 1.49 us | +0.8% / -1.3% |
| `dict_50_diff` | 2.26 / 2.40 us | 2.23 / 2.40 us | +1.3% / +0.4% | 2.24 / 2.39 us | +0.9% / +0.5% |
| `dict_2000` | 54.3 / 49.8 us | 53.8 / 50.0 us | +0.9% / -0.4% | 54.1 / 49.6 us | +0.5% / +0.3% |
| `dict_2000_diff` | 81.6 / 83.5 us | 81.3 / 83.2 us | +0.4% / +0.3% | 81.2 / 82.9 us | +0.5% / +0.7% |
| `dict_100000` | 4,682 / 4,181 us | 4,612 / 4,193 us | +1.5% / -0.3% | 4,631 / 4,140 us | +1.1% / +1.0% |
| `config_30` | 3.47 / 3.18 us | 3.50 / 3.20 us | -0.8% / -0.8% | 3.55 / 3.27 us | -2.3% / -2.8% |
| `config_5000` | 586.5 / 522.1 us | 582.7 / 529.7 us | +0.7% / -1.4% | 597.3 / 541.6 us | -1.8% / -3.6% |
| `tables_20000` | 1,191 / 1,072 us | 1,198 / 1,088 us | -0.6% / -1.5% | 1,165 / 1,096 us | +2.3% / -2.2% |
| `aot_20000` | 1,116 / 1,133 us | 1,117 / 1,091 us | -0.1% / +3.9% | 1,152 / 1,079 us | -3.1% / +5.0% |
| `ints_200000` | 1,663 / 1,684 us | 1,656 / 1,671 us | +0.5% / +0.8% | 1,663 / 1,695 us | -0.0% / -0.7% |
| `floats_100000` | 979.1 / 922.0 us | 973.7 / 928.2 us | +0.6% / -0.7% | 988.6 / 924.8 us | -1.0% / -0.3% |
| `long_5000` | 484.3 / 469.9 us | 488.1 / 470.8 us | -0.8% / -0.2% | 485.7 / 468.5 us | -0.3% / +0.3% |
| `long_esc_5000` | 667.2 / 693.5 us | 665.7 / 671.7 us | +0.2% / +3.2% | 658.0 / 662.6 us | +1.4% / +4.7% |
| `comments` | 658.4 / 659.3 us | 659.8 / 664.3 us | -0.2% / -0.8% | 654.8 / 666.5 us | +0.6% / -1.1% |

Across all 14 inputs, Shipped vs Stripped stays within ~1% (or within the identical-Control spread). No error diagnostic detail had to be dropped.

## Optimization Log

Each step was measured on the full benchmark suite before and after:

| Step | Change | `dict_50` | `dict_2000` | `dict_100000` | `config_5000` | `floats_100000` | `long_5000` | Decision |
|---|---|---:|---:|---:|---:|---:|---:|---|
| 2 | Simple baseline (map + dyn array + cloned strings) | 20.4 us | 537.2 us | 25.50 ms | 2,416 us | 2,012 us | 2,243 us | baseline |
| 4a | Flat 32 B nodes + hash index + scalar window (with 20 KB dotted-key return copy bug) | 35.4 us | 1,319.3 us | 67.18 ms | 19,574 us | 2,702 us | 4,060 us | caught by measuring |
| 4b | Remove per-key 20 KB stack zero/copy in dotted key parsing | 7.2 us | 213.4 us | 8.44 ms | 1,458 us | 2,093 us | 1,093 us | **kept** (6–13x faster) |
| 5 | 4 KB SIMD window + Keiser-Lemire UTF-8 + SIMD structural/newline counts | 2.0 us | 67.8 us | 4.30 ms | 744 us | 1,666 us | 188 us | superseded by step 14 |
| 6–7 | Add `recover`, `Locator`, limits, `error_details`, `error_path`, `format_error` | — | — | — | — | — | — | **kept** (measured in interleaved turns at steps 10 & 15) |
| 9a | `Alloc_Non_Zeroed` for nodes/escapes + plain float fast path + hot-path split | 2.3 us | 70.2 us | 4.23 ms | 828 us | 776 us | 233 us | **kept** (2.15x faster floats) |
| 9b | Shrink `Parser` stack frame, inline `find_key_slot`, non-dotted key fast path, initial nodes `len/12 + 32` | 1.5 us | 43.6 us | 3.40 ms | 502 us | 740 us | 148 us | **kept** (all inputs faster; `config` drops 3 -> 2 allocs) |
| 9c | Prefetch hash slot (`intrinsics.prefetch_read_data`) while reading value | 1.5 us | 44.9 us | 3.40 ms | 535 us | 790 us | 156 us | **dropped** (within noise on 100k; slower on smaller inputs) |
| 10 | Bare-key plain locals + single-store string/number nodes + move error bookkeeping off hot path + specialize `parse_document_loop` on `recover` | 1.4 us | 41.9 us | 3.31 ms | 520 us | 776 us | 146 us | **kept** (-4% on `dict_2000`, -3% on `dict_100000`) |
| 11 | Two-table nibble shuffle for `stopset_16` | 1.4 us | 39.1 us | 3.38 ms | 488 us | 744 us | 126 us | superseded by step 14 |
| 12 | Tiered unrolling in `emit_mask_64` | 1.3 us (1.7 diff) | 39.5 us (54.5 diff) | 2.78 ms | 480 us | 736 us | 125 us | superseded by step 14 |
| 13 | Branchless 8–24 byte `fast_hash` (three overlapping 8-byte reads) | 1.4 us (1.6 diff) | 43.5 us (50.8–56.7 diff) | 2.73 ms | 518 us | 795 us | 138 us | **kept** (-8.5% on `dict_2000_diff` with SIMD; -2.7% scalar; repeated `dict_2000` +8–10% SIMD / +0.2% scalar) |
| 14 | **Owner's decision (no SIMD):** remove `core:simd`, 4 KB window, and processor-specific paths; one-pass per-mode `[256]u8` stop tables with 3-byte UTF-8 fast path + branchless byte-table `count_structural` | 1.7 us (2.9 diff) | 48.0 us (88.2 diff) | 4.43 ms (900 MB/s) | 579 us | 958 us | 468 us | **kept** (0–26% faster than scalar window, 16–26% on dicts/configs; meets 500 MB/s; `dict_2000_diff` 80.3–161.1 us across runs before step 16; no SIMD) |
| 14b | 8-byte plain `u64` SWAR in `count_structural` / `next_stop` | 1.4 us (2.2 diff) | 52.0 us (78.0 diff) | 4.05 ms | 521 us | 809 us | 403 us | **dropped** (+5.7% on `dict_2000_diff` for counts < 10% threshold; -15% slower in string scan) |
| 15 | Specialize `skip_comment` / `skip_ws_newlines_comments` on `$Recover` + remove unused `at` and `find_key` | — | — | — | — | — | — | **kept** (eliminates +4–6% `comments` overhead vs stripped build in interleaved turns) |
| 16 | Remove upfront `count_structural` pass in `alloc_slots` (size from `len(nodes)`; join `nodes + slots` in `grow_nodes` when needed) | 1.2 us (1.9 diff) | 37.6 us (69.6 diff) | 3.38 ms (1,181 MB/s) | 447 us | 790 us | 309 us | **kept** (-15.7% on `dict_2000_diff`, -17% on `dict_100000`, -24–33% on strings/comments; higher index peak memory; <= 3 allocs; closes `count.patch`) |
