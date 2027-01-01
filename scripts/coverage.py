#!/usr/bin/env python3
"""Formal verification, Lean audit, mutation testing, and branch coverage for odin-toml.

Adapted from Konbu's scripts/coverage.py (MIT License, Copyright (c) 2027 tacogips),
reduced to what odin-toml needs:
- 100% core/ procedure mapping + manifest consistency check
- raven verify (all Lean proofs, Quint models, Veil checks, witnesses, vectors, replays)
- Lean audit (theorem existence, non-tautology, consequences closure on statement & proof,
  no_fault obligations & witnesses, 0 sorry, only propext/Classical.choice/Quot.sound)
- Formal-only mutation testing of core/ (>= 95% killed; unit tests never count)
- Branch coverage of core/ (>= 95%) and every library .odin file (>= 90%), plus a
  separate non-counting fuzz column, written to docs/verification.md.
"""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import contextlib
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent
CACHE_DIR = REPO_ROOT / ".coverage-cache"

# Atomic, contextless branch coverage runtime inserted into instrumented builds.
COV_RUNTIME_ODIN = """package cov

import "base:intrinsics"
import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"

foreign import libc "system:c"
foreign libc {
	atexit :: proc(fn: proc "c" ()) -> i32 ---
}

MAX_COUNTERS :: 16384

@(private="file")
g_hits: [MAX_COUNTERS]u64
@(private="file")
g_flushed: bool = false

hit :: #force_inline proc "contextless" (id: int) {
	if id >= 0 && id < MAX_COUNTERS {
		intrinsics.atomic_add(&g_hits[id], 1)
	}
}

cond :: #force_inline proc "contextless" (id: int, v: bool) -> bool {
	if v {
		hit(id)
	} else {
		hit(id + 1)
	}
	return v
}

@(private="file")
flush_impl :: proc() {
	if g_flushed {
		return
	}
	g_flushed = true
	path := os.get_env_alloc("TOML_COV_OUT", context.allocator)
	if len(path) == 0 {
		return
	}
	defer delete(path)
	max_id := -1
	for i := MAX_COUNTERS - 1; i >= 0; i -= 1 {
		if intrinsics.atomic_load(&g_hits[i]) > 0 {
			max_id = i
			break
		}
	}
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	strings.write_string(&b, "[")
	for i := 0; i <= max_id; i += 1 {
		if i > 0 {
			strings.write_string(&b, ",")
		}
		fmt.sbprintf(&b, "%d", intrinsics.atomic_load(&g_hits[i]))
	}
	strings.write_string(&b, "]\\n")
	_ = os.write_entire_file(path, transmute([]byte)strings.to_string(b))
}

@(private="file")
flush_atexit :: proc "c" () {
	context = runtime.default_context()
	flush_impl()
}

@(init)
register_flush :: proc "contextless" () {
	_ = atexit(flush_atexit)
}

@(fini)
flush_coverage :: proc "contextless" () {
	context = runtime.default_context()
	flush_impl()
}
"""


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def sha256_tree(paths: list[Path]) -> str:
    h = hashlib.sha256()
    seen: set[Path] = set()
    for p in sorted(paths):
        rp = p.resolve()
        if rp in seen:
            continue
        seen.add(rp)
        if p.is_file():
            try:
                rel = str(p.relative_to(REPO_ROOT))
            except ValueError:
                rel = str(p)
            h.update(rel.encode("utf-8"))
            h.update(b"\0")
            h.update(p.read_bytes())
            h.update(b"\0")
    return h.hexdigest()


def get_tool_versions(odin_bin: str, raven_bin: str, lean_bin: str, quint_bin: str) -> dict[str, str]:
    def _ver(cmd: list[str]) -> str:
        rc, out, err, to = run_cmd(cmd, timeout=30)
        return (out or err).strip() if not to and rc == 0 else "unknown"

    versions: dict[str, str] = {
        "odin": _ver([odin_bin, "version"]),
        "script": sha256_file(Path(__file__).resolve())[:20],
    }
    if raven_bin:
        versions["raven"] = _ver([raven_bin, "--version"]) + "|" + sha256_file(Path(raven_bin).resolve())[:16]
    if lean_bin:
        versions["lean"] = _ver([lean_bin, "--version"])
    if quint_bin:
        versions["quint"] = _ver([quint_bin, "--version"])
    return versions


def load_replay_trace_configs(cov_map: dict) -> list[dict]:
    """Read trace-generation parameters for replay models directly from raven.json."""
    raven_cfg = json.loads((REPO_ROOT / "raven.json").read_text(encoding="utf-8"))
    models = raven_cfg.get("models", {})
    configs: list[dict] = []
    for pkg, cfg in sorted(cov_map["packages"].items()):
        if cfg["kind"] not in ("quint", "lean+quint"):
            continue
        spec_rel = cfg["spec"]
        mod_name = cfg["module"]
        entries = models.get(spec_rel, [])
        matched = next((e for e in entries if e.get("main") == mod_name), None)
        if matched is None:
            print(f"error: raven.json missing model entry {mod_name} in {spec_rel}", file=sys.stderr)
            sys.exit(1)
        configs.append({
            "package": pkg,
            "spec": spec_rel,
            "quint_extracted": cfg.get("quint_extracted") or cfg["extracted"],
            "module": mod_name,
            "replay": cfg["replay"],
            "invariant": matched.get("invariant", "safe"),
            "samples": int(matched.get("samples", 2000)),
            "traces": int(matched.get("traces", 300)),
            "steps": int(matched.get("steps", 20)),
            "seed": int(matched.get("seed", 42)),
        })
    return configs


def ensure_clean_traces(
    cov_map: dict,
    quint_bin: str,
    tool_versions: dict[str, str],
    *,
    no_cache: bool,
) -> dict[str, list[Path]]:
    """Generate (or reuse cached) Quint traces matching raven.json parameters."""
    clean_traces_dir = CACHE_DIR / "clean_traces"
    clean_traces_dir.mkdir(parents=True, exist_ok=True)
    replay_traces: dict[str, list[Path]] = {}
    for tc in load_replay_trace_configs(cov_map):
        pkg = tc["package"]
        key_payload = (
            sha256_tree([
                REPO_ROOT / tc["spec"],
                REPO_ROOT / tc["quint_extracted"],
                REPO_ROOT / "raven.json",
            ])
            + "|"
            + tool_versions.get("quint", "unknown")
            + "|"
            + tool_versions.get("script", "unknown")
            + "|"
            + json.dumps(tc, sort_keys=True)
        )
        spec_hash = sha256_bytes(key_payload.encode("utf-8"))[:20]
        tdir = clean_traces_dir / f"{pkg}_{spec_hash}"
        if no_cache and tdir.exists():
            shutil.rmtree(tdir)
        existing = sorted(tdir.glob("*.itf.json")) if tdir.is_dir() else []
        if len(existing) != tc["traces"]:
            if tdir.exists():
                shutil.rmtree(tdir)
            tdir.mkdir(parents=True, exist_ok=True)
            rc, out, err, timed_out = run_cmd(
                [
                    quint_bin,
                    "run",
                    str(REPO_ROOT / tc["spec"]),
                    "--main",
                    tc["module"],
                    "--invariant",
                    tc["invariant"],
                    "--max-samples",
                    str(tc["samples"]),
                    "--max-steps",
                    str(tc["steps"]),
                    "--n-traces",
                    str(tc["traces"]),
                    "--seed",
                    str(tc["seed"]),
                    "--out-itf",
                    "trace.itf.json",
                ],
                cwd=tdir,
                timeout=180,
            )
            if timed_out or rc != 0:
                print(f"error: failed to generate clean traces for {pkg}:\n{out}\n{err}", file=sys.stderr)
                sys.exit(1)
            existing = sorted(tdir.glob("*.itf.json"))
            if not existing:
                print(f"error: quint run generated no traces for {pkg}", file=sys.stderr)
                sys.exit(1)
        replay_traces[pkg] = existing
    return replay_traces


def resolve_tool(env_var: str, name: str, required: bool = True) -> str:
    val = os.environ.get(env_var, "").strip()
    if val:
        if os.path.isfile(val) and os.access(val, os.X_OK):
            return val
        if required:
            print(f"error: {env_var} is not an executable file: {val}", file=sys.stderr)
            sys.exit(2)
    found = shutil.which(name)
    if found:
        return found
    if required:
        print(f"error: {name} not found; set {env_var} or put {name} on PATH", file=sys.stderr)
        sys.exit(2)
    return ""


def descendants(pid: int) -> list[int]:
    res = subprocess.run(["ps", "-axo", "pid=,ppid="], capture_output=True, text=True)
    children: dict[int, list[int]] = {}
    for line in res.stdout.splitlines():
        parts = line.split()
        if len(parts) == 2 and parts[0].isdigit() and parts[1].isdigit():
            c, p = int(parts[0]), int(parts[1])
            children.setdefault(p, []).append(c)
    todo, seen = [pid], []
    while todo:
        cur = todo.pop()
        seen.append(cur)
        todo.extend(children.get(cur, ()))
    return seen


def kill_tree(pid: int) -> None:
    pids = descendants(pid)
    for p in pids:
        try:
            os.kill(p, signal.SIGKILL)
        except ProcessLookupError:
            pass
    try:
        os.killpg(pid, signal.SIGKILL)
    except (ProcessLookupError, PermissionError):
        pass


def run_cmd(
    argv: list[str],
    *,
    cwd: Path = REPO_ROOT,
    env: dict[str, str] | None = None,
    timeout: int = 180,
) -> tuple[int | None, str, str, bool]:
    """Run argv in its own session; returns (rc, stdout, stderr, timed_out)."""
    full_env = dict(os.environ)
    if env:
        full_env.update(env)
    with subprocess.Popen(
        argv,
        cwd=cwd,
        env=full_env,
        start_new_session=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    ) as child:
        try:
            out, err = child.communicate(timeout=timeout)
            return child.returncode, out or "", err or "", False
        except subprocess.TimeoutExpired:
            kill_tree(child.pid)
            out, err = child.communicate()
            return None, out or "", err or "", True


def _raven_slot_dir() -> Path:
    override = os.environ.get("RAVEN_VERIFY_SLOT_DIR", "").strip()
    if override:
        return Path(override).expanduser()
    return Path.home() / ".cache" / "raven" / "verify-slots"


def _raven_slot_count() -> int:
    raw = os.environ.get("RAVEN_VERIFY_SLOTS", "").strip()
    if raw:
        try:
            return max(1, min(1024, int(raw)))
        except ValueError:
            pass
    cores = os.cpu_count() or 4
    return max(2, min(64, (min(cores, 104) * 5) // 8))


@contextlib.contextmanager
def raven_verify_slot():
    slot_dir = _raven_slot_dir()
    count = _raven_slot_count()
    fd: int | None = None
    try:
        slot_dir.mkdir(parents=True, exist_ok=True)
        while fd is None:
            for idx in range(count):
                cand = slot_dir / f"slot.{idx}"
                cand_fd = os.open(str(cand), os.O_RDWR | os.O_CREAT | os.O_CLOEXEC, 0o600)
                try:
                    fcntl.flock(cand_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    fd = cand_fd
                    break
                except BlockingIOError:
                    os.close(cand_fd)
            if fd is None:
                time.sleep(0.05)
    except OSError:
        if fd is not None:
            try:
                os.close(fd)
            except OSError:
                pass
        fd = None
    try:
        yield
    finally:
        if fd is not None:
            try:
                fcntl.flock(fd, fcntl.LOCK_UN)
            except OSError:
                pass
            try:
                os.close(fd)
            except OSError:
                pass


def build_odin_scan(odin_bin: str) -> Path:
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    src = REPO_ROOT / "tools" / "odin_scan" / "main.odin"
    digest = sha256_file(src)[:16]
    bin_path = CACHE_DIR / f"odin_scan_{digest}"
    if bin_path.is_file() and os.access(bin_path, os.X_OK):
        return bin_path
    tmp = CACHE_DIR / f"odin_scan_{digest}.tmp.{os.getpid()}"
    rc, out, err, timed_out = run_cmd(
        [odin_bin, "build", str(REPO_ROOT / "tools" / "odin_scan"), "-o:none", f"-out:{tmp}"],
        timeout=120,
    )
    if timed_out or rc != 0:
        print(f"error: failed to build tools/odin_scan:\n{out}\n{err}", file=sys.stderr)
        sys.exit(1)
    os.replace(tmp, bin_path)
    return bin_path


# ============================================================================
# Lean audit (adapted from Konbu's generate_lean_checker + consequences check)
# ============================================================================

def generate_lean_checker(
    imports: list[str],
    checks: list[dict],
    consequences: list[str],
    out_json: Path,
) -> str:
    lines: list[str] = []
    for mod in imports:
        lines.append(f"import {mod}")
    indirect_list = ", ".join(f"`{c}" for c in consequences)
    lines.extend([
        "import Lean",
        "open Lean Meta",
        "",
        "partial def ravenClosure (env : Environment) (todo : List Name) (seen : NameSet := {}) : NameSet :=",
        "  match todo with",
        "  | [] => seen",
        "  | n :: rest =>",
        "    if seen.contains n then ravenClosure env rest seen else",
        "    let more := match env.find? n with",
        "      | some (.defnInfo d) => d.type.getUsedConstants.toList ++ d.value.getUsedConstants.toList",
        "      | some (.opaqueInfo d) => d.type.getUsedConstants.toList ++ d.value.getUsedConstants.toList",
        "      | some (.inductInfo d) => d.type.getUsedConstants.toList ++ d.ctors",
        "      | some c => c.type.getUsedConstants.toList",
        "      | none => []",
        "    ravenClosure env (more ++ rest) (seen.insert n)",
        "",
        "def ravenFaults (ns : Name) (env : Environment) (n : Name) : Bool :=",
        "  match env.find? n with",
        "  | some (.defnInfo d) => ns.isPrefixOf n && (d.type.getForallBody.isAppOf ``Except || d.type.getForallBody.isAppOf ``Option)",
        "  | _ => false",
        "",
        "def resolveProc (env : Environment) (ns : Name) (proc : String) : Name :=",
        "  let direct := ns ++ Name.mkSimple proc",
        "  if (env.find? direct).isSome then direct",
        "  else",
        "    let mangled := ns ++ Name.mkSimple (\"u_\" ++ proc)",
        "    if (env.find? mangled).isSome then mangled",
        "    else direct",
        "",
        "def isTautologicalForTarget (target : Name) (ty : Expr) : MetaM (Option String) := do",
        "  let env ← getEnv",
        "  let some cinfo := env.find? target | return none",
        "  if !cinfo.levelParams.isEmpty then return none",
        "  withLocalDeclD `target_abs cinfo.type fun fAbs => do",
        "    let absTy := ty.replace fun e =>",
        "      match e with",
        "      | .const n _ => if n == target then some fAbs else none",
        "      | _ => none",
        "    forallTelescope absTy fun xs concl => do",
        "      let c ← whnfR concl",
        "      if c.isConstOf ``True then",
        "        return some \"conclusion is trivially True\"",
        "      if let some (_, lhs, rhs) := c.eq? then",
        "        if ← isDefEq lhs rhs then",
        "          return some s!\"definitionally reflexive equality (holds for any implementation of {target})\"",
        "      if let some (a, b) := c.iff? then",
        "        if ← isDefEq a b then",
        "          return some s!\"definitionally reflexive equivalence (holds for any implementation of {target})\"",
        "      if c.isAppOfArity ``HEq 4 then",
        "        let a := c.getAppArgs[0]!",
        "        let lhs := c.getAppArgs[1]!",
        "        let b := c.getAppArgs[2]!",
        "        let rhs := c.getAppArgs[3]!",
        "        if (← isDefEq a b) && (← isDefEq lhs rhs) then",
        "          return some s!\"definitionally reflexive HEq (holds for any implementation of {target})\"",
        "      if c.isAppOfArity ``Exists 2 then",
        "        let body := c.getAppArgs[1]!",
        "        if let .lam _ _ b _ := body then",
        "          let bwh ← whnfR b",
        "          if let some (_, lhs, rhs) := bwh.eq? then",
        "            if (lhs == .bvar 0 && !rhs.hasLooseBVars) || (rhs == .bvar 0 && !lhs.hasLooseBVars) then",
        "              return some s!\"trivial existential equality (holds for any implementation of {target})\"",
        "      for x in xs do",
        "        let xty ← inferType x",
        "        if ← isDefEq xty c then",
        "          return some s!\"conclusion merely restates hypothesis (holds for any implementation of {target})\"",
        "      return none",
        "",
        "def checkTheorem (ns : Name) (proc : String) (thm : Name) : MetaM Json := do",
        "  let env ← getEnv",
        "  let target := resolveProc env ns proc",
        f"  let indirect : List Name := [{indirect_list}]",
        "  match env.find? thm with",
        "  | none => return Json.mkObj [(\"name\", Json.str thm.toString), (\"ok\", Json.bool false), (\"error\", Json.str s!\"missing theorem {thm}\")]",
        "  | some (.thmInfo t) =>",
        "    if indirect.contains thm then",
        "      if !(ravenClosure env t.type.getUsedConstants.toList).contains target then",
        "        return Json.mkObj [(\"name\", Json.str thm.toString), (\"ok\", Json.bool false), (\"error\", Json.str s!\"{thm} does not reach {target}\")]",
        "      if !(ravenClosure env t.value.getUsedConstants.toList).contains target then",
        "        return Json.mkObj [(\"name\", Json.str thm.toString), (\"ok\", Json.bool false), (\"error\", Json.str s!\"the proof of {thm} does not use {target}\")]",
        "      return Json.mkObj [(\"name\", Json.str thm.toString), (\"ok\", Json.bool true), (\"indirect\", Json.bool true)]",
        "    if !t.type.getUsedConstants.contains target then",
        "      return Json.mkObj [(\"name\", Json.str thm.toString), (\"ok\", Json.bool false), (\"error\", Json.str s!\"theorem {thm} statement does not mention {target}\")]",
        "    if let some reason ← isTautologicalForTarget target t.type then",
        "      return Json.mkObj [(\"name\", Json.str thm.toString), (\"ok\", Json.bool false), (\"error\", Json.str s!\"theorem {thm} is vacuous/reflexive: {reason}\")]",
        "    return Json.mkObj [(\"name\", Json.str thm.toString), (\"ok\", Json.bool true)]",
        "  | some _ =>",
        "    return Json.mkObj [(\"name\", Json.str thm.toString), (\"ok\", Json.bool false), (\"error\", Json.str s!\"{thm} is not a theorem\")]",
        "",
        "def checkNoFault (ns : Name) (proc : String) (thmOpt witnessOpt : Option Name) : MetaM Json := do",
        "  let env ← getEnv",
        "  let target := resolveProc env ns proc",
        "  let goal := target.appendAfter \"_no_fault\"",
        "  let hasDef := (env.find? goal).isSome",
        "  if !hasDef then",
        "    return Json.mkObj [(\"has_no_fault_def\", Json.bool false), (\"ok\", Json.bool true), (\"preconditions\", Json.arr #[])]",
        "  let some thm := thmOpt |",
        "    return Json.mkObj [(\"has_no_fault_def\", Json.bool true), (\"ok\", Json.bool false), (\"error\", Json.str s!\"missing no_fault entry for {target}\"), (\"preconditions\", Json.arr #[])]",
        "  let some (.thmInfo t) := env.find? thm |",
        "    return Json.mkObj [(\"has_no_fault_def\", Json.bool true), (\"ok\", Json.bool false), (\"error\", Json.str s!\"no_fault {thm} is not a theorem\"), (\"preconditions\", Json.arr #[])]",
        "  forallTelescope t.type fun xs concl => do",
        "    if !concl.isAppOf goal then",
        "      return Json.mkObj [(\"has_no_fault_def\", Json.bool true), (\"ok\", Json.bool false), (\"error\", Json.str s!\"no_fault {thm}: conclusion is not {goal}\"), (\"preconditions\", Json.arr #[])]",
        "    let args := concl.getAppArgs",
        "    if !(args.all (fun a => a.isFVar && xs.any (fun x => x.fvarId! == a.fvarId!))) || (args.toList.map (·.fvarId!)).eraseDups.length != args.size then",
        "      return Json.mkObj [(\"has_no_fault_def\", Json.bool true), (\"ok\", Json.bool false), (\"error\", Json.str s!\"no_fault {thm}: arguments are not distinct bound variables\"), (\"preconditions\", Json.arr #[])]",
        "    let argIds := args.toList.map (·.fvarId!)",
        "    let extra := xs.filter (fun x => !(argIds.contains x.fvarId!))",
        "    let badRaw := (ravenClosure env [target]).toList.filter (ravenFaults ns env)",
        "    let bad := target :: badRaw.filter (· != target)",
        "    let mut preconds : Array Json := #[]",
        "    for x in extra do",
        "      let ty ← inferType x",
        "      let fmt ← ppExpr ty",
        "      preconds := preconds.push (Json.str fmt.pretty)",
        "      let c := ravenClosure env ty.getUsedConstants.toList",
        "      for b in bad do",
        "        if c.contains b then",
        "          return Json.mkObj [(\"has_no_fault_def\", Json.bool true), (\"ok\", Json.bool false), (\"error\", Json.str s!\"no_fault {thm}: hypothesis assumes the result of {b}\"), (\"preconditions\", Json.arr preconds)]",
        "    for x in extra do",
        "      let ty ← inferType x",
        "      if !(← isProp ty) then",
        "        let fmt ← ppExpr ty",
        "        return Json.mkObj [(\"has_no_fault_def\", Json.bool true), (\"ok\", Json.bool false), (\"error\", Json.str s!\"no_fault {thm}: non-Prop extra binder {fmt.pretty}\"), (\"preconditions\", Json.arr preconds)]",
        "    if extra.size == 0 then",
        "      return Json.mkObj [(\"has_no_fault_def\", Json.bool true), (\"ok\", Json.bool true), (\"preconditions\", Json.arr preconds)]",
        "    let some w := witnessOpt |",
        "      return Json.mkObj [(\"has_no_fault_def\", Json.bool true), (\"ok\", Json.bool false), (\"error\", Json.str s!\"no_fault {thm}: hypotheses without a witness\"), (\"preconditions\", Json.arr preconds)]",
        "    let some (.thmInfo wt) := env.find? w |",
        "      return Json.mkObj [(\"has_no_fault_def\", Json.bool true), (\"ok\", Json.bool false), (\"error\", Json.str s!\"no_fault {thm}: witness {w} is not a theorem\"), (\"preconditions\", Json.arr preconds)]",
        "    let mut e := mkConst ``True",
        "    for x in xs.reverse do",
        "      e ← mkAppM ``Exists #[← mkLambdaFVars #[x] e]",
        "    if ← isDefEq wt.type e then",
        "      return Json.mkObj [(\"has_no_fault_def\", Json.bool true), (\"ok\", Json.bool true), (\"preconditions\", Json.arr preconds)]",
        "    else",
        "      return Json.mkObj [(\"has_no_fault_def\", Json.bool true), (\"ok\", Json.bool false), (\"error\", Json.str s!\"no_fault {thm}: witness {w} does not match hypotheses\"), (\"preconditions\", Json.arr preconds)]",
        "",
        "def checkEntry (key : String) (ns : Name) (proc : String) (thms : List Name) (nfOpt witOpt : Option Name) : MetaM Json := do",
        "  let mut thmRes : Array Json := #[]",
        "  for t in thms do",
        "    thmRes := thmRes.push (← checkTheorem ns proc t)",
        "  let nfRes ← checkNoFault ns proc nfOpt witOpt",
        "  return Json.mkObj [",
        "    (\"key\", Json.str key),",
        "    (\"theorems\", Json.arr thmRes),",
        "    (\"no_fault\", nfRes)",
        "  ]",
        "",
        "def runChecks : MetaM Json := do",
        "  let mut results : Array Json := #[]",
    ])
    for item in checks:
        key = item["key"]
        ns = item["namespace"]
        proc = item["proc"]
        thms = "[" + ", ".join(f"`{t}" for t in item["theorems"]) + "]"
        nf = item.get("no_fault")
        nf_thm = f"(some `{nf['theorem']})" if nf and nf.get("theorem") else "none"
        nf_wit = f"(some `{nf['witness']})" if nf and nf.get("witness") else "none"
        lines.append(
            f"  results := results.push (← checkEntry {json.dumps(key)} `{ns} {json.dumps(proc)} {thms} {nf_thm} {nf_wit})"
        )
    lines.extend([
        "  return Json.mkObj [(\"results\", Json.arr results)]",
        "",
        "partial def collectAxiomsMemo (env : Environment) (n : Name) (visited : NameSet) (axioms : NameSet) : NameSet × NameSet :=",
        "  if visited.contains n then (visited, axioms)",
        "  else",
        "    let visited := visited.insert n",
        "    match env.find? n with",
        "    | none => (visited, axioms)",
        "    | some (.axiomInfo _) => (visited, axioms.insert n)",
        "    | some info =>",
        "      info.getUsedConstantsAsSet.foldl (init := (visited, axioms)) fun (v, a) d => collectAxiomsMemo env d v a",
        "",
        "partial def usesConstant (env : Environment) (target : Name) (n : Name) (visited : NameSet) : Bool × NameSet :=",
        "  if n == target then (true, visited)",
        "  else if visited.contains n then (false, visited)",
        "  else",
        "    let visited := visited.insert n",
        "    match env.find? n with",
        "    | none => (false, visited)",
        "    | some info =>",
        "      info.getUsedConstantsAsSet.foldl (init := (false, visited)) fun (hit, v) d =>",
        "        if hit then (true, v) else usesConstant env target d v",
        "",
        "def auditModules (env : Environment) (topMods : Array Name) : IO Json := do",
        "  let lib ← IO.FS.realPath (← getLibDir (← findSysroot))",
        "  let allowed : List Name := [``propext, ``Classical.choice, ``Quot.sound]",
        "  let csimp := (Compiler.CSimp.ext.getState env).map.toList.map (·.2)",
        "  let mut problems : Array String := #[]",
        "  let mut checkedMods : Nat := 0",
        "  let mut checkedDecls : Nat := 0",
        "  let mut visited : NameSet := {}",
        "  let mut foundAxioms : NameSet := {}",
        "  let mut userDecls : Array (Name × ConstantInfo) := #[]",
        "  for idx in [0:env.header.moduleNames.size] do",
        "    let imported := env.header.moduleNames[idx]!",
        "    let file ← findOLean imported",
        "    let mut paths : Array System.FilePath := #[file]",
        "    for extra in #[OLeanLevel.server.adjustFileName file, OLeanLevel.private.adjustFileName file, file.withExtension \"ir.sig\", file.withExtension \"ir\"] do",
        "      if ← extra.pathExists then",
        "        paths := paths.push extra",
        "    let mut trusted := !(topMods.contains imported)",
        "    for p in paths do",
        "      let canonical ← IO.FS.realPath p",
        "      if !lib.components.isPrefixOf canonical.components then trusted := false",
        "    if trusted then continue",
        "    checkedMods := checkedMods + 1",
        "    let md := env.header.moduleData[idx]!",
        "    let mut modTheorems : Nat := 0",
        "    for i in [0:md.constNames.size] do",
        "      let name := md.constNames[i]!",
        "      let info := md.constants[i]!",
        "      checkedDecls := checkedDecls + 1",
        "      userDecls := userDecls.push (name, info)",
        "      if info matches .thmInfo _ then modTheorems := modTheorems + 1",
        "      let classifier := match name with",
        "        | .str (.str parent \"ctorIdx\") \"_impl\" =>",
        "          (Compiler.getImplementedBy? env (.str parent \"ctorIdx\") == some name) &&",
        "            (match env.find? parent with | some (.inductInfo _) => true | _ => false) &&",
        "            (getExportNameFor? env name).isNone",
        "        | _ => false",
        "      if info.isUnsafe && !classifier then",
        "        problems := problems.push s!\"{name} is unsafe\"",
        "      if info matches .axiomInfo _ then",
        "        problems := problems.push s!\"{name} is a custom axiom\"",
        "      for dep in info.getUsedConstantsAsSet do",
        "        let (v', a') := collectAxiomsMemo env dep visited foundAxioms",
        "        visited := v'",
        "        foundAxioms := a'",
        "      match Compiler.getImplementedBy? env name with",
        "      | some target =>",
        "        let generated := match name with",
        "          | .str p \"ctorIdx\" =>",
        "            target == .str name \"_impl\" && (match env.find? p with | some (.inductInfo _) => true | _ => false)",
        "          | _ => false",
        "        if !(info matches .opaqueInfo _) && !generated then",
        "          problems := problems.push s!\"{name} is marked @[implemented_by {target}]\"",
        "      | none => pure ()",
        "      if isExtern env name then",
        "        problems := problems.push s!\"{name} is marked @[extern]\"",
        "      for ent in csimp do",
        "        if ent.thmName == name || ent.fromDeclName == name || ent.toDeclName == name then",
        "          problems := problems.push s!\"{name} takes part in @[csimp] {ent.thmName}\"",
        "    if topMods.contains imported && modTheorems == 0 then",
        "      problems := problems.push s!\"{imported} declares no theorems; nothing is proved\"",
        "  for ax in foundAxioms do",
        "    if !allowed.contains ax then",
        "      let mut matched := false",
        "      for (name, info) in userDecls do",
        "        let mut hit := false",
        "        let mut v : NameSet := {}",
        "        for dep in info.getUsedConstantsAsSet do",
        "          if !hit then",
        "            let (h, v') := usesConstant env ax dep v",
        "            hit := h",
        "            v := v'",
        "        if hit then",
        "          matched := true",
        "          problems := problems.push s!\"{name} depends on {ax}\"",
        "      if !matched then",
        "        problems := problems.push s!\"disallowed axiom used: {ax}\"",
        "  let dedup := (problems.qsort (· < ·)).foldl (fun acc p => if acc.contains p then acc else acc.push p) #[]",
        "  let axList := (foundAxioms.toList.map (·.toString)).toArray.qsort (· < ·)",
        "  return Json.mkObj [",
        "    (\"checked_modules\", Json.num checkedMods),",
        "    (\"checked_declarations\", Json.num checkedDecls),",
        "    (\"axioms\", Json.arr (axList.map Json.str)),",
        "    (\"problems\", Json.arr (dedup.map Json.str))",
        "  ]",
        "",
        "def main : IO Unit := do",
        "  initSearchPath (← findSysroot)",
        f"  let topMods : Array Name := #[{', '.join('`' + m for m in imports)}]",
        "  let env ← importModules (topMods.map fun m => { module := m }) {} 0",
        "  let auditJson ← auditModules env topMods",
        "  let ((res, _), _) ← (runChecks.run).toIO { fileName := \"CheckAll.lean\", fileMap := default } { env := env }",
        "  let combined := match res with",
        "    | .obj kvs => Json.mkObj ((\"audit\", auditJson) :: kvs.toList)",
        "    | _ => Json.mkObj [(\"audit\", auditJson), (\"results\", res)]",
        f"  IO.FS.writeFile {json.dumps(str(out_json))} (combined.pretty ++ \"\\n\")",
    ])
    return "\n".join(lines) + "\n"


def run_lean_audit(
    cov_map: dict,
    lean_bin: str,
    tool_versions: dict[str, str],
    *,
    no_cache: bool,
) -> tuple[dict, Path]:
    """Compile all extracted + proof Lean files into base olean dir and run CheckAll.lean."""
    lean_pkgs = {k: v for k, v in cov_map["packages"].items() if v["kind"] in ("lean", "lean+quint")}
    files_to_hash = [REPO_ROOT / "coverage" / "map.json", Path(__file__).resolve()]
    for cfg in lean_pkgs.values():
        files_to_hash.append(REPO_ROOT / cfg["extracted"])
        files_to_hash.append(REPO_ROOT / cfg["proof"])
    lean_ver = tool_versions.get("lean", "unknown")
    key = sha256_bytes((sha256_tree(files_to_hash) + "|" + lean_ver + "|v2").encode("utf-8"))[:20]

    audit_dir = CACHE_DIR / "lean_audit" / key
    olean_dir = audit_dir / "olean"
    out_json = audit_dir / "audit.json"

    if not no_cache and out_json.is_file() and olean_dir.is_dir():
        return json.loads(out_json.read_text(encoding="utf-8")), olean_dir

    if audit_dir.exists():
        shutil.rmtree(audit_dir)
    olean_dir.mkdir(parents=True, exist_ok=True)

    # Compile extracted modules first, then proof modules (ScanProofs before Utf8Proofs).
    ordered_pkgs = ["scan", "num", "utf8", "probe", "resume"]
    ordered_pkgs = [p for p in ordered_pkgs if p in lean_pkgs] + [p for p in sorted(lean_pkgs) if p not in ordered_pkgs]
    compile_list = [lean_pkgs[p]["extracted"] for p in ordered_pkgs] + [lean_pkgs[p]["proof"] for p in ordered_pkgs]

    lean_env = {
        "LEAN_PATH": str(olean_dir),
        "PATH": os.path.dirname(lean_bin) + os.pathsep + os.environ.get("PATH", ""),
    }
    for rel in compile_list:
        o = olean_dir / Path(rel).with_suffix(".olean")
        o.parent.mkdir(parents=True, exist_ok=True)
        rc, out, err, timed_out = run_cmd(
            [lean_bin, "-DwarningAsError=true", "--root=.", "-o", str(o), rel],
            env=lean_env,
            timeout=180,
        )
        if timed_out or rc != 0:
            print(f"error: Lean compilation failed for {rel}:\n{out}\n{err}", file=sys.stderr)
            sys.exit(1)

    checks = []
    consequences: set[str] = set()
    for q, entry in sorted(cov_map["procedures"].items()):
        pkg, proc = q.split(".", 1)
        if pkg not in lean_pkgs:
            continue
        for c in entry.get("consequences", []):
            consequences.add(c)
        checks.append({
            "key": q,
            "namespace": lean_pkgs[pkg]["namespace"],
            "proc": proc,
            "theorems": entry.get("lean", []) + entry.get("consequences", []),
            "no_fault": entry.get("no_fault"),
        })
    imports = [lean_pkgs[p]["proof"][:-5].replace("/", ".") for p in ordered_pkgs]
    checker_src = generate_lean_checker(imports, checks, sorted(consequences), out_json)
    checker_path = audit_dir / "CheckAll.lean"
    checker_path.write_text(checker_src, encoding="utf-8")

    rc, out, err, timed_out = run_cmd([lean_bin, "--run", str(checker_path)], env=lean_env, timeout=180)
    if timed_out or rc != 0 or not out_json.is_file():
        print(f"error: Lean audit runner failed (rc={rc}, timed_out={timed_out}):\n{out}\n{err}", file=sys.stderr)
        sys.exit(1)

    return json.loads(out_json.read_text(encoding="utf-8")), olean_dir


# ============================================================================
# Formal-only mutation testing of core/
# ============================================================================

WEAK_LEAN_RE = re.compile(r"unknown|dottedIdent|recursion|heartbeat|timeout|unused", re.IGNORECASE)
REAL_LEAN_ERR_RE = re.compile(r"\berror\b")


def is_real_lean_kill(output: str) -> tuple[bool, str]:
    """Read past linter/unknown/recursion/heartbeat noise to confirm a real Lean error."""
    for line in output.splitlines():
        if REAL_LEAN_ERR_RE.search(line) and not WEAK_LEAN_RE.search(line):
            return True, line.strip()[:120]
    return False, ""


def run_mutations(
    cov_map: dict,
    odin_scan_bin: Path,
    odin_bin: str,
    raven_bin: str,
    lean_bin: str,
    quint_bin: str,
    base_olean_dir: Path,
    replay_traces: dict[str, list[Path]],
    tool_versions: dict[str, str],
    *,
    no_cache: bool,
    workers: int,
) -> dict:
    """Evaluate all mutants of core/ using formal proofs/models/replays ONLY."""
    eq_lookup: dict[tuple[str, str, int, str, str], str] = {}
    for eq in cov_map.get("equivalent_mutants", []):
        k = (eq["package"], eq["proc"], int(eq["line"]), eq["op"], eq["desc"])
        eq_lookup[k] = eq["reason"]

    mut_cache_dir = CACHE_DIR / "mutants"
    mut_cache_dir.mkdir(parents=True, exist_ok=True)

    # Collect mutant sites for all core/* packages.
    all_tasks: list[tuple[str, int, dict]] = []
    for pkg in sorted(cov_map["packages"].keys()):
        rc, out, err, _ = run_cmd([str(odin_scan_bin), "mutants", str(REPO_ROOT / "core" / pkg)], timeout=60)
        if rc != 0:
            print(f"error: odin_scan mutants failed for core/{pkg}:\n{err}", file=sys.stderr)
            sys.exit(1)
        sites = json.loads(out)["sites"]
        for idx, site in enumerate(sites):
            all_tasks.append((pkg, idx, site))

    lean_env_base = {
        "PATH": os.path.dirname(lean_bin) + os.pathsep + os.environ.get("PATH", ""),
    }

    lib_prod_files = [f for f in REPO_ROOT.glob("*.odin") if not f.name.endswith("_test.odin")]
    all_core_prod_files = [
        f
        for p in (REPO_ROOT / "core").iterdir()
        if p.is_dir() and not p.name.startswith(".")
        for f in p.glob("*.odin")
        if not f.name.endswith("_test.odin")
    ]
    quint_odin_files = (
        [f for f in (REPO_ROOT / "quint-odin").rglob("*") if f.is_file()]
        if (REPO_ROOT / "quint-odin").is_dir()
        else []
    )
    tool_ver_str = json.dumps(tool_versions, sort_keys=True)

    pkg_hashes: dict[str, str] = {}
    for pkg, cfg in cov_map["packages"].items():
        paths: list[Path] = [Path(__file__).resolve()]
        paths.extend((REPO_ROOT / "core" / pkg).glob("*.odin"))
        if cfg["kind"] in ("lean", "lean+quint"):
            paths.append(REPO_ROOT / cfg["proof"])
            if pkg == "scan":
                paths.append(REPO_ROOT / cov_map["packages"]["utf8"]["proof"])
                paths.append(REPO_ROOT / cov_map["packages"]["utf8"]["extracted"])
            elif pkg == "utf8":
                paths.append(REPO_ROOT / cov_map["packages"]["scan"]["proof"])
                paths.append(REPO_ROOT / cov_map["packages"]["scan"]["extracted"])
        if cfg["kind"] in ("quint", "lean+quint"):
            paths.append(REPO_ROOT / cfg["spec"])
            paths.append(REPO_ROOT / "raven.json")
            paths.extend(f for f in (REPO_ROOT / cfg["replay"]).rglob("*") if f.is_file())
            paths.extend(lib_prod_files)
            paths.extend(all_core_prod_files)
            paths.extend(quint_odin_files)
        pkg_hashes[pkg] = sha256_bytes((sha256_tree(paths) + "|" + tool_ver_str + "|v2").encode("utf-8"))[:20]

    def eval_one(pkg: str, idx: int, site: dict) -> dict:
        eq_key = (pkg, site["proc"], int(site["line"]), site["op"], site["desc"])
        if eq_key in eq_lookup:
            return {
                "package": pkg,
                "proc": site["proc"],
                "line": site["line"],
                "op": site["op"],
                "desc": site["desc"],
                "status": "equivalent",
                "detail": eq_lookup[eq_key],
            }

        site_hash = sha256_bytes(
            json.dumps([pkg, pkg_hashes[pkg], site], sort_keys=True).encode("utf-8")
        )[:20]
        cache_file = mut_cache_dir / f"{pkg}_{site_hash}.json"
        if not no_cache and cache_file.is_file():
            return json.loads(cache_file.read_text(encoding="utf-8"))

        cfg = cov_map["packages"][pkg]
        kind = cfg["kind"]
        status = "survived"
        detail = ""

        with tempfile.TemporaryDirectory(prefix=f"toml_mut_{pkg}_{idx}_") as tmp_str:
            tmp = Path(tmp_str)
            mut_core = tmp / "core" / pkg
            shutil.copytree(REPO_ROOT / "core" / pkg, mut_core)
            target_file = mut_core / Path(site["file"]).name
            raw = target_file.read_bytes()
            target_file.write_bytes(raw[: site["start"]] + site["replacement"].encode("utf-8") + raw[site["end"] :])

            # 1. Must compile as Odin; otherwise invalid (not counted).
            rc_c, _, _, to_c = run_cmd([odin_bin, "check", str(mut_core), "-no-entry-point"], timeout=60)
            if to_c:
                status, detail = "timeout", "odin check timed out"
            elif rc_c != 0:
                status, detail = "invalid", "does not compile"
            else:
                with raven_verify_slot():
                    # 2. Lean killer (for scan, num, utf8, probe, resume)
                    if kind in ("lean", "lean+quint"):
                        ext_rel = cfg["extracted"]
                        proof_rel = cfg["proof"]
                        ext_dst = tmp / ext_rel
                        ext_dst.parent.mkdir(parents=True, exist_ok=True)
                        ext_cmd = [raven_bin, "ir", "extract-lean", "--fragment=advanced"]
                        if pkg != "probe":
                            ext_cmd.append("--checked")
                        ext_cmd.extend([str(mut_core), "-o", str(ext_dst)])
                        rc_e, out_e, err_e, to_e = run_cmd(ext_cmd, timeout=60)
                        if to_e:
                            status, detail = "timeout", "extract-lean timed out"
                        elif rc_e != 0:
                            # IR checker rejected mutant (e.g. type/checked error); not a silent pass.
                            status, detail = "invalid", f"extract-lean rejected: {(err_e or out_e).strip()[:100]}"
                        else:
                            # Copy proofs and unchanged oleans into tmp.
                            shutil.copytree(REPO_ROOT / "proofs", tmp / "proofs", dirs_exist_ok=True)
                            # Re-write mutated extracted file on top of copied proofs/extracted.
                            rc_e2, _, _, _ = run_cmd(ext_cmd, timeout=60)
                            assert rc_e2 == 0
                            olean_tmp = tmp / "olean"
                            shutil.copytree(base_olean_dir, olean_tmp)

                            to_compile = [ext_rel, proof_rel]
                            if pkg == "scan":
                                to_compile.append("proofs/Utf8Proofs.lean")
                            for rel in to_compile:
                                stem = olean_tmp / Path(rel).with_suffix("")
                                for sfx in (".olean", ".olean.server", ".olean.private", ".ir", ".ir.sig"):
                                    f = Path(str(stem) + sfx)
                                    if f.exists():
                                        f.unlink()

                            l_env = dict(lean_env_base, LEAN_PATH=str(olean_tmp))
                            for rel in to_compile:
                                o_file = olean_tmp / Path(rel).with_suffix(".olean")
                                o_file.parent.mkdir(parents=True, exist_ok=True)
                                rc_l, out_l, err_l, to_l = run_cmd(
                                    [lean_bin, "-DwarningAsError=true", f"--root={tmp}", "-o", str(o_file), str(tmp / rel)],
                                    cwd=tmp,
                                    env=l_env,
                                    timeout=180,
                                )
                                if to_l:
                                    status, detail = "timeout", f"lean timed out on {rel}"
                                    break
                                if rc_l != 0:
                                    combined = (out_l or "") + "\n" + (err_l or "")
                                    ok_kill, why = is_real_lean_kill(combined)
                                    if ok_kill:
                                        status, detail = "killed", f"lean({rel}): {why}"
                                    else:
                                        status, detail = "survived", f"weak lean error on {rel}: {combined.strip()[:120]}"
                                    break

                    # 3. Quint model + replay killer (for table, and additionally resume if still survived)
                    if status == "survived" and kind in ("quint", "lean+quint"):
                        qext_rel = cfg["quint_extracted"] if kind == "lean+quint" else cfg["extracted"]
                        spec_rel = cfg["spec"]
                        shutil.copytree(REPO_ROOT / "specs", tmp / "specs")
                        qext_dst = tmp / qext_rel
                        qext_dst.parent.mkdir(parents=True, exist_ok=True)
                        rc_qe, out_qe, err_qe, to_qe = run_cmd(
                            [raven_bin, "ir", "extract-quint", str(mut_core), "-o", str(qext_dst)],
                            timeout=60,
                        )
                        if to_qe:
                            status, detail = "timeout", "extract-quint timed out"
                        elif rc_qe != 0:
                            status, detail = "invalid", f"extract-quint rejected: {(err_qe or out_qe).strip()[:100]}"
                        else:
                            # 3a. Fast simulation on main module and check module.
                            for mod_name, steps in [(cfg["module"], 20), (cfg["check_module"], 4)]:
                                rc_q, out_q, err_q, to_q = run_cmd(
                                    [
                                        quint_bin,
                                        "run",
                                        str(tmp / spec_rel),
                                        "--main",
                                        mod_name,
                                        "--invariant",
                                        "safe",
                                        "--max-samples",
                                        "500",
                                        "--max-steps",
                                        str(steps),
                                        "--seed",
                                        "42",
                                    ],
                                    timeout=60,
                                )
                                if to_q:
                                    status, detail = "timeout", f"quint sim timed out ({mod_name})"
                                    break
                                if rc_q != 0 and "[violation]" in (out_q + err_q):
                                    status, detail = "killed", f"quint sim violated safe ({mod_name})"
                                    break
                            # 3b. Exhaustive Veil check if simulation did not kill it.
                            if status == "survived":
                                rc_v, out_v, err_v, to_v = run_cmd(
                                    [
                                        raven_bin,
                                        "quint",
                                        "verify",
                                        str(tmp / spec_rel),
                                        "--main",
                                        cfg["check_module"],
                                        "--invariant",
                                        "safe",
                                    ],
                                    cwd=tmp,
                                    env={"RAVEN_VEIL_CACHE_GB": "8"},
                                    timeout=180,
                                )
                                if to_v:
                                    status, detail = "timeout", "veil verify timed out"
                                elif rc_v != 0 and "violated" in (out_v + err_v).lower():
                                    status, detail = "killed", f"veil violated safe ({cfg['check_module']})"
                            # 3c. Replay unchanged model traces against library built with mutant.
                            if status == "survived" and pkg in replay_traces:
                                rep_work = tmp / "rep_lib"
                                rep_work.mkdir()
                                for f in REPO_ROOT.glob("*.odin"):
                                    if not f.name.endswith("_test.odin"):
                                        shutil.copy2(f, rep_work / f.name)
                                shutil.copytree(REPO_ROOT / "core", rep_work / "core")
                                shutil.rmtree(rep_work / "core" / pkg)
                                shutil.copytree(mut_core, rep_work / "core" / pkg)
                                shutil.copytree(REPO_ROOT / "quint-odin", rep_work / "quint-odin")
                                rep_dir = rep_work / cfg["replay"]
                                shutil.copytree(REPO_ROOT / cfg["replay"], rep_dir)
                                rep_bin = tmp / "rep_bin"
                                rc_rb, _, _, to_rb = run_cmd(
                                    [odin_bin, "build", str(rep_dir), "-o:none", f"-out:{rep_bin}"],
                                    timeout=60,
                                )
                                if not to_rb and rc_rb == 0:
                                    rc_rr, out_rr, err_rr, to_rr = run_cmd(
                                        [str(rep_bin), *[str(t) for t in replay_traces[pkg]]],
                                        timeout=60,
                                    )
                                    if not to_rr and rc_rr != 0:
                                        status, detail = "killed", "replay diverged on clean traces"

        rec = {
            "package": pkg,
            "proc": site["proc"],
            "line": site["line"],
            "op": site["op"],
            "desc": site["desc"],
            "status": status,
            "detail": detail,
        }
        if status in ("killed", "invalid", "survived"):
            cache_file.write_text(json.dumps(rec, indent=1) + "\n", encoding="utf-8")
        return rec

    results: list[dict] = []
    with ThreadPoolExecutor(max_workers=max(1, workers)) as pool:
        futs = [pool.submit(eval_one, pkg, idx, site) for pkg, idx, site in all_tasks]
        for fut in as_completed(futs):
            results.append(fut.result())

    results.sort(key=lambda r: (r["package"], r["proc"], r["line"], r["op"], r["desc"]))

    by_pkg: dict[str, dict] = {}
    for pkg in sorted(cov_map["packages"].keys()):
        by_pkg[pkg] = {"sites": 0, "invalid": 0, "equivalent": 0, "killed": 0, "survived": 0, "timeout": 0}
    for r in results:
        b = by_pkg[r["package"]]
        b["sites"] += 1
        b[r["status"]] = b.get(r["status"], 0) + 1

    total_counted = sum(b["sites"] - b["invalid"] - b["equivalent"] for b in by_pkg.values())
    total_killed = sum(b["killed"] for b in by_pkg.values())
    kill_pct = (100.0 * total_killed / total_counted) if total_counted > 0 else 100.0

    return {
        "by_package": by_pkg,
        "total_sites": len(results),
        "total_counted": total_counted,
        "total_killed": total_killed,
        "total_equivalent": sum(b["equivalent"] for b in by_pkg.values()),
        "total_survived": sum(b["survived"] for b in by_pkg.values()),
        "total_timeout": sum(b["timeout"] for b in by_pkg.values()),
        "kill_pct": kill_pct,
        "survivors": [r for r in results if r["status"] in ("survived", "timeout")],
        "equivalents": [r for r in results if r["status"] == "equivalent"],
    }


# ============================================================================
# Branch coverage (core/ + every library .odin file; separate fuzz column)
# ============================================================================

def find_suite_dir(explicit: str | None) -> Path:
    cands = []
    if explicit:
        cands.append(Path(explicit))
    env_dir = os.environ.get("TOML_TEST_DIR", "").strip()
    if env_dir:
        cands.append(Path(env_dir))
    cands.append(REPO_ROOT.parent / "toml-test")
    for c in cands:
        if (c / "tests" / "files-toml-1.1.0").is_file():
            return c.resolve()
    print(
        "error: toml-test suite not found; set TOML_TEST_DIR or pass --suite-dir",
        file=sys.stderr,
    )
    sys.exit(2)


def merge_hits(acc: list[int], path: Path) -> None:
    if not path.is_file():
        return
    arr = json.loads(path.read_text(encoding="utf-8"))
    if len(arr) > len(acc):
        acc.extend([0] * (len(arr) - len(acc)))
    for i, v in enumerate(arr):
        acc[i] += int(v)


def run_branch_coverage(
    cov_map: dict,
    odin_scan_bin: Path,
    odin_bin: str,
    suite_dir: Path,
    replay_traces: dict[str, list[Path]] | None = None,
) -> dict:
    """Instrument root library + core/*, run tests/suite/replays, and measure fuzz separately."""
    with tempfile.TemporaryDirectory(prefix="toml_cov_") as tmp_str:
        tmp = Path(tmp_str)
        inst_root = tmp / "repo"
        inst_root.mkdir()
        cov_col_dir = tmp / "cov_col"
        (cov_col_dir / "cov").mkdir(parents=True)
        (cov_col_dir / "cov" / "cov.odin").write_text(COV_RUNTIME_ODIN, encoding="utf-8")

        all_points: list[dict] = []
        next_id = 0

        # Instrument root library production files.
        root_manifest = tmp / "manifest_root.json"
        rc, out, err, _ = run_cmd(
            [str(odin_scan_bin), "instrument", str(REPO_ROOT), str(inst_root), str(root_manifest), str(next_id)],
            timeout=60,
        )
        if rc != 0:
            print(f"error: odin_scan instrument root failed:\n{out}\n{err}", file=sys.stderr)
            sys.exit(1)
        m_root = json.loads(root_manifest.read_text(encoding="utf-8"))
        for pt in m_root["points"]:
            pt["scope"] = "library"
            pt["package"] = "."
            all_points.append(pt)
        next_id = m_root["next_id"]

        # Copy root test files unchanged.
        for tf in REPO_ROOT.glob("*_test.odin"):
            shutil.copy2(tf, inst_root / tf.name)

        # Instrument each core/* package.
        for pkg in sorted(cov_map["packages"].keys()):
            man = tmp / f"manifest_core_{pkg}.json"
            rc, out, err, _ = run_cmd(
                [
                    str(odin_scan_bin),
                    "instrument",
                    str(REPO_ROOT / "core" / pkg),
                    str(inst_root / "core" / pkg),
                    str(man),
                    str(next_id),
                ],
                timeout=60,
            )
            if rc != 0:
                print(f"error: odin_scan instrument core/{pkg} failed:\n{out}\n{err}", file=sys.stderr)
                sys.exit(1)
            m_pkg = json.loads(man.read_text(encoding="utf-8"))
            for pt in m_pkg["points"]:
                pt["scope"] = "core"
                pt["package"] = f"core/{pkg}"
                all_points.append(pt)
            next_id = m_pkg["next_id"]

        # Copy tests/ and quint-odin/ into instrumented workspace.
        shutil.copytree(REPO_ROOT / "tests", inst_root / "tests")
        if (REPO_ROOT / "quint-odin").is_dir():
            shutil.copytree(REPO_ROOT / "quint-odin", inst_root / "quint-odin")

        col_flag = f"-collection:cov={cov_col_dir}"
        hits_counted = [0] * next_id
        hits_fuzz = [0] * next_id

        # 1. Unit tests (includes core_test.odin plain-form comparisons and check_index).
        unit_bin = tmp / "unit_cov"
        rc, out, err, _ = run_cmd(
            [
                odin_bin,
                "build",
                str(inst_root),
                "-build-mode:test",
                "-o:none",
                col_flag,
                "-define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true",
                f"-out:{unit_bin}",
            ],
            timeout=180,
        )
        if rc != 0:
            print(f"error: instrumented unit tests failed to build:\n{out}\n{err}", file=sys.stderr)
            sys.exit(1)
        unit_cov_out = tmp / "hits_unit.json"
        rc, out, err, _ = run_cmd([str(unit_bin)], env={"TOML_COV_OUT": str(unit_cov_out)}, timeout=180)
        if rc != 0:
            print(f"error: instrumented unit tests failed:\n{out}\n{err}", file=sys.stderr)
            sys.exit(1)
        merge_hits(hits_counted, unit_cov_out)

        # 2. Official toml-test suite.
        suite_bin = tmp / "suite_cov"
        rc, out, err, _ = run_cmd(
            [odin_bin, "build", str(inst_root / "tests" / "suite"), "-o:none", col_flag, f"-out:{suite_bin}"],
            timeout=120,
        )
        if rc != 0:
            print(f"error: instrumented suite failed to build:\n{out}\n{err}", file=sys.stderr)
            sys.exit(1)
        suite_cov_out = tmp / "hits_suite.json"
        rc, out, err, _ = run_cmd([str(suite_bin), str(suite_dir)], env={"TOML_COV_OUT": str(suite_cov_out)}, timeout=120)
        if rc != 0:
            print(f"error: instrumented suite failed:\n{out}\n{err}", file=sys.stderr)
            sys.exit(1)
        merge_hits(hits_counted, suite_cov_out)

        # 3. Quint replays against instrumented library (using the same traces as raven verify).
        if replay_traces and (inst_root / "quint-odin").is_dir():
            for tc in load_replay_trace_configs(cov_map):
                pkg = tc["package"]
                traces = replay_traces.get(pkg, [])
                if not traces:
                    continue
                rep_rel = tc["replay"]
                rep_bin = tmp / f"replay_{pkg}_cov"
                rc_b, out_b, err_b, to_b = run_cmd(
                    [odin_bin, "build", str(inst_root / rep_rel), "-o:none", col_flag, f"-out:{rep_bin}"],
                    timeout=120,
                )
                if to_b or rc_b != 0:
                    print(f"error: instrumented replay {pkg} failed to build:\n{out_b}\n{err_b}", file=sys.stderr)
                    sys.exit(1)
                rep_cov_out = tmp / f"hits_replay_{pkg}.json"
                rc_r, out_r, err_r, to_r = run_cmd(
                    [str(rep_bin), *[str(p) for p in traces]],
                    env={"TOML_COV_OUT": str(rep_cov_out)},
                    timeout=180,
                )
                if to_r or rc_r != 0:
                    print(f"error: instrumented replay {pkg} failed:\n{out_r}\n{err_r}", file=sys.stderr)
                    sys.exit(1)
                merge_hits(hits_counted, rep_cov_out)

        # 4. Separate non-counting fuzz column (50,000 cases).
        fuzz_bin = tmp / "fuzz_cov"
        rc, out, err, to_fb = run_cmd(
            [odin_bin, "build", str(inst_root / "tests" / "fuzz"), "-o:none", col_flag, f"-out:{fuzz_bin}"],
            timeout=120,
        )
        if to_fb or rc != 0:
            print(f"error: instrumented fuzz build failed (rc={rc}, timed_out={to_fb}):\n{out}\n{err}", file=sys.stderr)
            sys.exit(1)
        fuzz_cov_out = tmp / "hits_fuzz.json"
        rc_f, out_f, err_f, to_fr = run_cmd(
            [str(fuzz_bin), "50000"],
            env={"TOML_COV_OUT": str(fuzz_cov_out)},
            timeout=180,
        )
        if to_fr or rc_f != 0 or not fuzz_cov_out.is_file():
            print(f"error: instrumented fuzz run failed (rc={rc_f}, timed_out={to_fr}):\n{out_f}\n{err_f}", file=sys.stderr)
            sys.exit(1)
        merge_hits(hits_fuzz, fuzz_cov_out)

        # Summarize branch coverage (if_true, if_false, for_true, for_false, case, proc).
        # Note: DESIGN-PROOF.md counts all instrumentation points (branch sides + cases + procs).
        core_total = 0
        core_hit = 0
        core_by_pkg: dict[str, dict] = {}
        lib_by_file: dict[str, dict] = {}
        uncovered_core: list[dict] = []
        uncovered_lib: list[dict] = []

        for pt in all_points:
            pid = pt["id"]
            c_hit = hits_counted[pid] > 0
            f_hit = c_hit or (hits_fuzz[pid] > 0)
            if pt["scope"] == "core":
                pkg_k = pt["package"]
                b = core_by_pkg.setdefault(pkg_k, {"total": 0, "hit": 0, "with_fuzz": 0})
                b["total"] += 1
                core_total += 1
                if c_hit:
                    b["hit"] += 1
                    core_hit += 1
                else:
                    uncovered_core.append(pt)
                if f_hit:
                    b["with_fuzz"] += 1
            else:
                fn = pt["file"]
                b = lib_by_file.setdefault(fn, {"total": 0, "hit": 0, "with_fuzz": 0})
                b["total"] += 1
                if c_hit:
                    b["hit"] += 1
                else:
                    uncovered_lib.append(pt)
                if f_hit:
                    b["with_fuzz"] += 1

        for d in core_by_pkg.values():
            d["pct"] = 100.0 * d["hit"] / d["total"] if d["total"] else 100.0
            d["fuzz_pct"] = 100.0 * d["with_fuzz"] / d["total"] if d["total"] else 100.0
        for d in lib_by_file.values():
            d["pct"] = 100.0 * d["hit"] / d["total"] if d["total"] else 100.0
            d["fuzz_pct"] = 100.0 * d["with_fuzz"] / d["total"] if d["total"] else 100.0

        lib_total = sum(d["total"] for d in lib_by_file.values())
        lib_hit = sum(d["hit"] for d in lib_by_file.values())
        lib_fuzz = sum(d["with_fuzz"] for d in lib_by_file.values())

        return {
            "core_total": core_total,
            "core_hit": core_hit,
            "core_pct": 100.0 * core_hit / core_total if core_total else 100.0,
            "core_by_package": core_by_pkg,
            "lib_total": lib_total,
            "lib_hit": lib_hit,
            "lib_pct": 100.0 * lib_hit / lib_total if lib_total else 100.0,
            "lib_fuzz_pct": 100.0 * lib_fuzz / lib_total if lib_total else 100.0,
            "lib_by_file": dict(sorted(lib_by_file.items())),
            "uncovered_core": uncovered_core,
            "uncovered_lib": uncovered_lib,
        }


def check_uncovered_explanations(
    cov_map: dict,
    branch_summary: dict,
) -> tuple[list[tuple[str, str, list[str], str]], list[tuple[str, str, list[str], str]], list[str]]:
    """Verify every uncovered branch is explicitly explained by branch tag and detect stale entries."""
    expl_raw = cov_map.get("uncovered_explanations", {})
    errors: list[str] = []

    def branch_tag(pt: dict) -> str:
        return f"L{pt['line']}:{pt['kind']}"

    def collect_actual(items: list[dict], prefix_pkg: bool) -> dict[tuple[str, str], list[str]]:
        groups: dict[tuple[str, str], list[str]] = {}
        for pt in items:
            file_key = f"{pt['package']}/{pt['file']}" if prefix_pkg else pt["file"]
            groups.setdefault((file_key, pt["proc"]), []).append(branch_tag(pt))
        for k in groups:
            groups[k].sort(key=lambda t: (int(t.split(":", 1)[0][1:]), t.split(":", 1)[1]))
        return groups

    actual_core = collect_actual(branch_summary["uncovered_core"], True)
    actual_lib = collect_actual(branch_summary["uncovered_lib"], False)
    actual_all: dict[str, set[str]] = {}
    for (f, p), tags in list(actual_core.items()) + list(actual_lib.items()):
        actual_all[f"{f}:{p}"] = set(tags)

    # Validate map entries and check for stale/missing tags.
    parsed_by_key: dict[str, list[tuple[list[str], str]]] = {}
    for key, entries in sorted(expl_raw.items()):
        if not isinstance(entries, list) or len(entries) == 0:
            errors.append(f"uncovered_explanations[{key!r}] must be a non-empty list of {{branches, reason}}")
            continue
        seen_tags: set[str] = set()
        parsed_list: list[tuple[list[str], str]] = []
        for idx, ent in enumerate(entries):
            if not isinstance(ent, dict):
                errors.append(f"uncovered_explanations[{key!r}][{idx}] must be an object")
                continue
            brs = ent.get("branches")
            reason = ent.get("reason")
            if not isinstance(brs, list) or not brs or not all(isinstance(b, str) and b.strip() for b in brs):
                errors.append(f"uncovered_explanations[{key!r}][{idx}] has invalid or empty 'branches'")
                continue
            if not isinstance(reason, str) or not reason.strip():
                errors.append(f"uncovered_explanations[{key!r}][{idx}] has empty 'reason'")
                continue
            for b in brs:
                if b in seen_tags:
                    errors.append(f"uncovered_explanations[{key!r}] lists duplicate branch {b}")
                seen_tags.add(b)
                if b not in actual_all.get(key, set()):
                    errors.append(f"stale uncovered explanation (branch covered or moved): {key} {b}")
            parsed_list.append((brs, reason.strip()))
        parsed_by_key[key] = parsed_list

    for key, actual_tags in sorted(actual_all.items()):
        explained_tags = {b for brs, _ in parsed_by_key.get(key, []) for b in brs}
        for missing in sorted(actual_tags - explained_tags, key=lambda t: (int(t.split(":", 1)[0][1:]), t)):
            errors.append(f"unexplained uncovered branch: {key} {missing}")

    def build_rows(actual_map: dict[tuple[str, str], list[str]]) -> list[tuple[str, str, list[str], str]]:
        rows: list[tuple[str, str, list[str], str]] = []
        for (f, p) in sorted(actual_map.keys()):
            key = f"{f}:{p}"
            actual_set = set(actual_map[(f, p)])
            for brs, reason in parsed_by_key.get(key, []):
                matched = [b for b in brs if b in actual_set]
                if matched:
                    rows.append((f, p, matched, reason))
        return rows

    return build_rows(actual_core), build_rows(actual_lib), errors


def write_verification_doc(
    cov_map: dict,
    thresholds: dict,
    lean_audit: dict | None,
    mut_summary: dict | None,
    branch_summary: dict,
    formal_summary: str,
    core_expl_rows: list[tuple[str, str, list[str], str]],
    lib_expl_rows: list[tuple[str, str, list[str], str]],
) -> None:
    """Write docs/verification.md summarizing all formal checks, mutants, and branch coverage."""
    lines: list[str] = [
        "# Verification and Coverage",
        "",
        "Generated by `scripts/coverage.py` (`mise run coverage` / `mise run coverage:full`).",
        "Library users need neither Raven, Lean, nor Quint: `core/` is plain Odin with zero imports.",
        "",
        "## Formal Verification (`raven verify`)",
        "",
        f"- Summary: {formal_summary}",
        "- Lean 4 proofs (`proofs/{Scan,Num,Utf8,Probe,Resume}Proofs.lean`) prove all 28 extracted procedures in `core/{scan,num,utf8,probe,resume}` against independent specifications from RFC 3629, the Gregorian calendar, RFC 3339, and open-addressing invariants.",
        "- Quint models (`specs/{table,recover}_spec.qnt`) verify TOML 1.0/1.1 table definition rules and error-recovery state transitions via Veil exhaustive model checking, reachability witnesses, and native trace replays (`tests/replay/{table,recover}`) through `toml.parse`.",
        "- Bounds of the table model: keys of at most three levels over the names `a` and `b`; the exhaustive check covers all documents of up to four statements, the replays 300 traces of 20. A key that passes two or more implicit tables needs a fourth level and is covered by a unit test (`coverage_test.odin`).",
        "- Bounds of the recovery model: the exhaustive check covers all documents of up to four statements of 13 kinds, the replays 300 traces of 12.",
        "",
        "### Plain-Form Loops Kept in the Library for Speed",
        "",
        "Five hot loops stay in the library and are checked against their proved plain forms in `core_test.odin`:",
        "- `next_stop` (`scan.odin`) vs `core/scan.next_stop` (>2M inputs up to length 5 at a guard page; calls `core/scan.both_cont`).",
        "- `utf8_seq_len` (`scan.odin`) vs `core/scan.seq_len` (>2M inputs at a guard page; calls `lead_len`, `cont`, `three_ok`, `four_ok`).",
        "- `locate_offset` (`explain.odin`) vs `core/scan.skip_lines` + `core/scan.advance` (calling them directly regressed `dict_50` by 1.5%; compared over >2M inputs).",
        "- `find_key_slot` and `lookup_in_doc` (`index.odin`) vs `core/probe.seek` (64 slots, forced equal tags, wrap-around, both `fast_hash` and `siphash_1_3`). In `find_key_slot`, `if s.node == 0` stays before `if probe.ends(s, h)` because reversing that order regressed `dict_2000_diff` by 1.3%; `lookup_in_doc` guards the loop with `if !probe.ends(s, h)` first.",
        "- `slot_put` (`index.odin`) vs `core/probe.put` (2,000 random 64-slot tables with wrap-around; calls `core/probe.next_slot`).",
        "",
        "### What Stays Unproved",
        "",
        "- Memory allocation, growth, lifetime, and raw multi-pointer reads (tested with AddressSanitizer, guard pages, and failing-allocator tests).",
        "- Floating-point decimal conversion (`core:strconv`, tested by `toml-test` and unit tests).",
        "- `resync` heuristics, hash distribution quality, and grammar outside `core/` (tested by `toml-test`, unit tests, replays, and 1,000,000 fuzz cases).",
        "",
    ]

    if lean_audit is not None:
        au = lean_audit["audit"]
        results = lean_audit["results"]
        thm_total = sum(len(r["theorems"]) for r in results)
        nf_total = sum(1 for r in results if r["no_fault"].get("has_no_fault_def"))
        axioms = ", ".join(au.get("axioms", [])) or "(none)"
        lines.extend([
            "## Lean Audit",
            "",
            f"- Audited procedures: **{len(results)}** (100% of Lean `core/` procedures)",
            f"- Audited theorem entries: **{thm_total}** (direct + consequences)",
            f"- Audited `no_fault` obligations: **{nf_total}** (with satisfiability witnesses for all preconditions)",
            f"- Axioms used: `{axioms}`",
            f"- Audit problems (`sorry`, disallowed axioms, tautologies, missing obligations): **{len(au.get('problems', []))}**",
            "",
        ])

    if mut_summary is not None:
        lines.extend([
            "## Mutation Testing of `core/` (Formal Killers Only)",
            "",
            f"Threshold: **>= {thresholds['core_mutants_killed_pct']:.1f}%** (unit tests never count).",
            f"Result: **{mut_summary['total_killed']} / {mut_summary['total_counted']}** killed (**{mut_summary['kill_pct']:.2f}%**), "
            f"{mut_summary['total_equivalent']} equivalent, {mut_summary['total_survived']} survived, {mut_summary['total_timeout']} timeout.",
            "",
            "| Package | Sites | Invalid | Equivalent | Killed | Survived | Timeout |",
            "|---|---:|---:|---:|---:|---:|---:|",
        ])
        for pkg, b in sorted(mut_summary["by_package"].items()):
            lines.append(
                f"| `core/{pkg}` | {b['sites']} | {b['invalid']} | {b['equivalent']} | {b['killed']} | {b['survived']} | {b['timeout']} |"
            )
        lines.append("")
        if mut_summary["equivalents"]:
            lines.append("### Equivalent Mutants")
            lines.append("")
            for eq in mut_summary["equivalents"]:
                lines.append(f"- `core/{eq['package']}` `{eq['proc']}:{eq['line']}` (`{eq['desc']}`): {eq['detail']}")
            lines.append("")
        if mut_summary["survivors"]:
            lines.append("### Surviving / Timed-Out Mutants")
            lines.append("")
            for sv in mut_summary["survivors"]:
                lines.append(f"- `core/{sv['package']}` `{sv['proc']}:{sv['line']}` (`{sv['desc']}`): {sv['status']} ({sv['detail']})")
            lines.append("")

    # Branch coverage tables.
    lines.extend([
        "## Branch Coverage",
        "",
        f"- `core/` branches (replays + unit tests + official suite): **{branch_summary['core_hit']} / {branch_summary['core_total']} ({branch_summary['core_pct']:.1f}%)** (threshold >= {thresholds['core_branches_pct']:.1f}%)",
        f"- Library branches (unit tests + official suite + replays): **{branch_summary['lib_hit']} / {branch_summary['lib_total']} ({branch_summary['lib_pct']:.1f}%)** (every file >= {thresholds['library_file_branches_pct']:.1f}%; with 50,000 fuzz cases: {branch_summary['lib_fuzz_pct']:.1f}%, informational only)",
        "",
        "### `core/` Packages",
        "",
        "| Package | Hit / Total | Coverage | With Fuzz (info) |",
        "|---|---:|---:|---:|",
    ])
    for pkg, d in sorted(branch_summary["core_by_package"].items()):
        lines.append(f"| `{pkg}` | {d['hit']} / {d['total']} | {d['pct']:.1f}% | {d['fuzz_pct']:.1f}% |")
    lines.extend([
        "",
        "### Library Files",
        "",
        "| File | Hit / Total | Coverage | With Fuzz (info) |",
        "|---|---:|---:|---:|",
    ])
    for fn, d in sorted(branch_summary["lib_by_file"].items()):
        lines.append(f"| `{fn}` | {d['hit']} / {d['total']} | {d['pct']:.1f}% | {d['fuzz_pct']:.1f}% |")
    lines.append("")

    if core_expl_rows:
        lines.append("### Uncovered `core/` Branches")
        lines.append("")
        for f, p, brs, reason in core_expl_rows:
            desc = ", ".join(brs)
            lines.append(f"- `{f}` `{p}` ({desc}): {reason}")
        lines.append("")

    if lib_expl_rows:
        lines.append("### Uncovered Library Branch Groups")
        lines.append("")
        for f, p, brs, reason in lib_expl_rows:
            desc = ", ".join(brs)
            lines.append(f"- `{f}` `{p}` ({desc}): {reason}")
        lines.append("")

    (REPO_ROOT / "docs" / "verification.md").write_text("\n".join(lines), encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description="Run odin-toml verification and coverage checks.")
    parser.add_argument("--no-cache", action="store_true", help="Disable caches and run raven verify --fresh")
    parser.add_argument("--branches-only", action="store_true", help="Run only branch instrumentation and report per-file gaps")
    parser.add_argument("--dump-uncovered", action="store_true", help="With --branches-only, print every uncovered branch with its source line")
    parser.add_argument("--suite-dir", default=None, help="Path to toml-test checkout")
    parser.add_argument("--workers", type=int, default=min(4, max(1, (os.cpu_count() or 2) // 2)), help="Parallel mutant workers")
    args = parser.parse_args()

    odin_bin = resolve_tool("ODIN", "odin")
    cov_map = json.loads((REPO_ROOT / "coverage" / "map.json").read_text(encoding="utf-8"))
    thresholds = json.loads((REPO_ROOT / "coverage" / "thresholds.json").read_text(encoding="utf-8"))
    suite_dir = find_suite_dir(args.suite_dir)
    odin_scan_bin = build_odin_scan(odin_bin)

    if args.branches_only:
        quint_bin = resolve_tool("QUINT_BIN", "quint", required=False) or None
        raven_bin = resolve_tool("RAVEN_BIN", "raven", required=False) or ""
        if raven_bin and not (REPO_ROOT / "quint-odin").is_dir():
            run_cmd([raven_bin, "init"], timeout=60)
        replay_traces = None
        if quint_bin and (REPO_ROOT / "quint-odin").is_dir():
            tv = get_tool_versions(odin_bin, raven_bin, "", quint_bin)
            replay_traces = ensure_clean_traces(cov_map, quint_bin, tv, no_cache=args.no_cache)
        br = run_branch_coverage(cov_map, odin_scan_bin, odin_bin, suite_dir, replay_traces=replay_traces)
        print(f"core/ branches: {br['core_hit']}/{br['core_total']} ({br['core_pct']:.1f}%)")
        print(f"library branches: {br['lib_hit']}/{br['lib_total']} ({br['lib_pct']:.1f}%, with fuzz {br['lib_fuzz_pct']:.1f}%)")
        for fn, d in sorted(br["lib_by_file"].items()):
            mark = "OK" if d["pct"] >= thresholds["library_file_branches_pct"] else "LOW"
            print(f"  [{mark:3s}] {fn:16s} {d['hit']:4d}/{d['total']:4d} ({d['pct']:5.1f}%, fuzz {d['fuzz_pct']:5.1f}%)")
        if args.dump_uncovered:
            for scope_name, items, prefix_pkg in [
                ("core", br["uncovered_core"], True),
                ("library", br["uncovered_lib"], False),
            ]:
                print(f"\nUncovered {scope_name} branches ({len(items)}):")
                by_fp: dict[tuple[str, str], list[dict]] = {}
                for pt in items:
                    fkey = f"{pt['package']}/{pt['file']}" if prefix_pkg else pt["file"]
                    by_fp.setdefault((fkey, pt["proc"]), []).append(pt)
                for (fkey, proc), pts in sorted(by_fp.items()):
                    src_lines = (REPO_ROOT / fkey).read_text(encoding="utf-8").splitlines()
                    print(f"  {fkey}:{proc}")
                    for pt in sorted(pts, key=lambda x: (x["line"], x["kind"])):
                        ln = pt["line"]
                        code = src_lines[ln - 1].strip() if 1 <= ln <= len(src_lines) else ""
                        print(f"    L{ln}:{pt['kind']:10s} | {code}")
        _, _, expl_errors = check_uncovered_explanations(cov_map, br)
        if expl_errors:
            print(f"\nExplanation check issues ({len(expl_errors)}):")
            for e in expl_errors[:20]:
                print(f"  - {e}")
            if len(expl_errors) > 20:
                print(f"  ... and {len(expl_errors) - 20} more")
        return 0

    raven_bin = resolve_tool("RAVEN_BIN", "raven")
    lean_bin = resolve_tool("RAVEN_TOOL_LEAN", "lean")
    quint_bin = resolve_tool("QUINT_BIN", "quint")
    tool_versions = get_tool_versions(odin_bin, raven_bin, lean_bin, quint_bin)

    failures: list[str] = []

    # 1. Manifest + core/ procedure list (100% mapped).
    print("== 1/5 Manifest and core/ procedure mapping ==", flush=True)
    rc_m, out_m, err_m, _ = run_cmd([sys.executable, "-B", str(REPO_ROOT / "tests" / "test_manifest.py")], timeout=60)
    if rc_m != 0:
        print(err_m or out_m, file=sys.stderr)
        return 1
    print(out_m.strip(), flush=True)

    discovered_procs: set[str] = set()
    for pkg in sorted(cov_map["packages"].keys()):
        rc_p, out_p, err_p, _ = run_cmd([str(odin_scan_bin), "procs", str(REPO_ROOT / "core" / pkg)], timeout=60)
        if rc_p != 0:
            failures.append(f"odin_scan procs failed for core/{pkg}: {err_p.strip()}")
            continue
        pdata = json.loads(out_p)
        if pdata.get("errors"):
            failures.append(f"core/{pkg} has forbidden constructs: {pdata['errors']}")
        for p in pdata["procs"]:
            discovered_procs.add(f"{pkg}.{p['name']}")
    mapped_procs = set(cov_map["procedures"].keys())
    mapped_pct = 100.0 * len(discovered_procs & mapped_procs) / len(discovered_procs) if discovered_procs else 100.0
    print(f"core/ procedures mapped: {len(discovered_procs & mapped_procs)}/{len(discovered_procs)} ({mapped_pct:.1f}%)", flush=True)
    if mapped_pct < thresholds["core_mapped_pct"]:
        failures.append(f"core mapped {mapped_pct:.1f}% < {thresholds['core_mapped_pct']:.1f}% (missing: {sorted(discovered_procs - mapped_procs)})")

    # 2. raven verify via scripts/formal.py 180 (also runs raven init on clean checkouts).
    print("== 2/5 Formal verification (raven verify) ==", flush=True)
    formal_cmd = [sys.executable, "-B", str(REPO_ROOT / "scripts" / "formal.py"), "180"]
    if args.no_cache:
        formal_cmd.append("--fresh")
    rc_f, out_f, err_f, to_f = run_cmd(formal_cmd, env={"RAVEN_BIN": raven_bin}, timeout=600)
    formal_lines = [l for l in (out_f + "\n" + err_f).splitlines() if l.strip()]
    rv_lines = [l for l in formal_lines if l.startswith("raven verify:")]
    formal_summary = " | ".join(rv_lines[-2:]) if rv_lines else f"exit {rc_f}"
    print(formal_summary, flush=True)
    if to_f or rc_f != 0:
        print(out_f[-2000:], file=sys.stderr)
        print(err_f[-2000:], file=sys.stderr)
        failures.append(f"raven verify failed ({formal_summary})")

    # 3. Lean audit.
    print("== 3/5 Lean theorem, obligation, and axiom audit ==", flush=True)
    lean_audit, base_olean_dir = run_lean_audit(cov_map, lean_bin, tool_versions, no_cache=args.no_cache)
    audit_problems = list(lean_audit["audit"].get("problems", []))
    for res in lean_audit["results"]:
        for t in res["theorems"]:
            if not t.get("ok"):
                audit_problems.append(f"{res['key']}: {t.get('error', t)}")
        nf = res["no_fault"]
        if not nf.get("ok"):
            audit_problems.append(f"{res['key']} no_fault: {nf.get('error', nf)}")
    print(
        f"Lean audit: {len(lean_audit['results'])} procedures, "
        f"{sum(len(r['theorems']) for r in lean_audit['results'])} theorems, "
        f"axioms={lean_audit['audit'].get('axioms', [])}, problems={len(audit_problems)}",
        flush=True,
    )
    if len(audit_problems) > thresholds["lean_audit_problems"]:
        for p in audit_problems:
            print(f"  AUDIT PROBLEM: {p}", file=sys.stderr)
        failures.append(f"Lean audit reported {len(audit_problems)} problems")

    # Shared clean traces matching raven.json for both mutation replays and branch coverage.
    replay_traces = ensure_clean_traces(cov_map, quint_bin, tool_versions, no_cache=args.no_cache)

    # 4. Formal-only mutation testing of core/.
    print(f"== 4/5 Mutation testing of core/ (workers={args.workers}) ==", flush=True)
    t0 = time.monotonic()
    mut_summary = run_mutations(
        cov_map,
        odin_scan_bin,
        odin_bin,
        raven_bin,
        lean_bin,
        quint_bin,
        base_olean_dir,
        replay_traces,
        tool_versions,
        no_cache=args.no_cache,
        workers=args.workers,
    )
    print(
        f"Mutants: {mut_summary['total_killed']}/{mut_summary['total_counted']} killed "
        f"({mut_summary['kill_pct']:.2f}%), {mut_summary['total_equivalent']} equivalent, "
        f"{mut_summary['total_survived']} survived, {mut_summary['total_timeout']} timeout "
        f"({time.monotonic() - t0:.1f}s)",
        flush=True,
    )
    for pkg, b in sorted(mut_summary["by_package"].items()):
        print(
            f"  core/{pkg:7s}: sites={b['sites']:3d} invalid={b['invalid']:2d} equiv={b['equivalent']:2d} "
            f"killed={b['killed']:3d} survived={b['survived']:2d} timeout={b['timeout']:2d}",
            flush=True,
        )
    if mut_summary["kill_pct"] < thresholds["core_mutants_killed_pct"]:
        failures.append(f"core mutant kill rate {mut_summary['kill_pct']:.2f}% < {thresholds['core_mutants_killed_pct']:.1f}%")
    if mut_summary["total_timeout"] > 0:
        failures.append(f"{mut_summary['total_timeout']} mutant(s) timed out (no verdict)")

    # 5. Branch coverage of core/ and library files.
    print("== 5/5 Branch coverage (core/ and library) ==", flush=True)
    br = run_branch_coverage(cov_map, odin_scan_bin, odin_bin, suite_dir, replay_traces=replay_traces)
    print(f"core/ branches: {br['core_hit']}/{br['core_total']} ({br['core_pct']:.1f}%)", flush=True)
    print(f"library branches: {br['lib_hit']}/{br['lib_total']} ({br['lib_pct']:.1f}%, with fuzz {br['lib_fuzz_pct']:.1f}%)", flush=True)
    for fn, d in sorted(br["lib_by_file"].items()):
        mark = "OK" if d["pct"] >= thresholds["library_file_branches_pct"] else "LOW"
        print(f"  [{mark:3s}] {fn:16s} {d['hit']:4d}/{d['total']:4d} ({d['pct']:5.1f}%, fuzz {d['fuzz_pct']:5.1f}%)", flush=True)
        if d["pct"] < thresholds["library_file_branches_pct"]:
            failures.append(f"{fn} branch coverage {d['pct']:.1f}% < {thresholds['library_file_branches_pct']:.1f}%")
    if br["core_pct"] < thresholds["core_branches_pct"]:
        failures.append(f"core/ branch coverage {br['core_pct']:.1f}% < {thresholds['core_branches_pct']:.1f}%")

    core_expl_rows, lib_expl_rows, expl_errors = check_uncovered_explanations(cov_map, br)
    if expl_errors:
        for e in expl_errors:
            print(f"  EXPLANATION ERROR: {e}", file=sys.stderr)
        failures.extend(expl_errors)

    # Write docs/verification.md and JSON report.
    if not expl_errors:
        write_verification_doc(
            cov_map, thresholds, lean_audit, mut_summary, br, formal_summary, core_expl_rows, lib_expl_rows
        )
    report_path = CACHE_DIR / "report.json"
    report_path.write_text(
        json.dumps(
            {
                "formal_summary": formal_summary,
                "core_mapped_pct": mapped_pct,
                "lean_audit_problems": len(audit_problems),
                "mutants": mut_summary,
                "branches": {k: v for k, v in br.items() if k not in ("uncovered_core", "uncovered_lib")},
                "failures": failures,
            },
            indent=2,
        )
        + "\n",
        encoding="utf-8",
    )

    if failures:
        print("\nCOVERAGE FAILED:", file=sys.stderr)
        for f in failures:
            print(f"  - {f}", file=sys.stderr)
        return 1

    print("\nCOVERAGE PASSED: all thresholds met; updated docs/verification.md")
    return 0


if __name__ == "__main__":
    sys.exit(main())
