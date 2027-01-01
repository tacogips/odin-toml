# Odin development

Use the odin-coding skill for package changes. Implement the smallest change
that satisfies the specification and verify in the stages below.

Commands:
- `mise run verify:safety` (safety checker, vet check on `.` and `core/*`, safety example tests)
- `mise run verify:packages` (portable import check, package dependency & `core/` purity check, manifest test)
- `mise run test` (runs `verify:packages`, `verify:safety`, and `sh scripts/test.sh`; needs no Raven/Lean/Quint)
- `mise run verify:formal` (runs `raven init` and `raven verify --jobs 1` with 180 s per-part hard timeout via `scripts/formal.py`)
- `mise run coverage` / `mise run coverage:full` (cached / cold: formal verification, Lean audit, `core/` mutation testing, and branch coverage)
- `sh scripts/test.sh [TOML_TEST_DIR]` (runs unit tests, official suite, fuzzer; uses `${ODIN:-odin}`)
- `sh scripts/bench.sh [OUT_DIR]` (runs benchmarks; uses `${ODIN:-odin}`)

## When to verify

Check the idea early and the whole project once. Do not run the complete
`mise run test` after every change.

1. **While coding.** Run `odin check . -no-entry-point -vet -vet-nil-deref -vet-uninitialized -vet-atomic-access`,
   the relevant package tests, and `mise run verify:safety` or `mise run verify:packages`
   when they apply.
2. **When `core/`, `proofs/`, or `specs/` changes.** Re-extract changed `core/` packages (`MISE_ENV=formal mise exec -- "${RAVEN_BIN:-raven}" ir extract-lean --all` and `extract-quint --all`) and run `mise run verify:formal`.
3. **When a part is finished.** Run the tests for that part and measure with
   `sh scripts/bench.sh` when performance may be affected.
4. **Final version, before a merge or release.** Run `mise run test`, `mise run verify:formal`,
   and `mise run coverage` (or `mise run coverage:full` cold) once. Repeat if anything they
   check changes afterwards; a change to prose alone needs no repeat.

An intermediate review runs the checks of the change, not the complete test. Name
the checks left for the final run in the report.

## Formal verification rules

- `verify:formal` and `coverage` resolve `raven` from `RAVEN_BIN` or `PATH`, run `raven init` via `scripts/formal.py` (preparing `.raven` and the gitignored `quint-odin/` replay import directory on clean checkouts), and load Lean 4.36.0 and Quint 0.35.0 via `MISE_ENV=formal` (`mise.formal.toml`). Users of the library need none of these tools.
- Run with `--jobs 1` and respect the shared `RAVEN_VERIFY_SLOT_DIR` (`~/.cache/raven/verify-slots` by default).
- Each search has a 180 s hard limit (`scripts/formal.py`). A timeout is **no verdict** (exit 3), never a pass or a mutant kill, and is not repeated with the same bounds.
- Never clean, move, or reinstall the shared Veil installation. Java/Apalache is not used.
- Never weaken a test, theorem, threshold (`coverage/thresholds.json`), or target to pass.

## Time budget

A slow check is a defect of the check. On an otherwise idle machine `sh scripts/test.sh`
takes at most 3 minutes. When a check exceeds this, measure what its time is spent on
and remove work before running more of it in parallel. State the cause in the report.

- After a failure repeat only the checks that failed or whose inputs changed.
- Compile a package once for each set of compile-time flags and select its tests
  at run time.
- Count whole test runs, builds and agents of all checkouts together when choosing
  how many run at once. A large Odin build uses every core and several gigabytes.

## Safety and builds

Threads, `defer` cleanup, allocations and foreign callbacks follow the memory
safety rules of the odin-coding skill, with details in `.agents/odin-safety/GUIDE.md`.
Run `mise run verify:safety` after changing Odin code.

Compile checks and tests with `-o:none`. Use `-o:speed` only for benchmarks and shipped builds.

For Odin package boundaries and dependency checks, use the
[odin-package-design skill](.agents/skills/odin-package-design/SKILL.md).
Run `mise run verify:packages` after changing imports.
