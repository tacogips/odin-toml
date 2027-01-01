#!/usr/bin/env python3
"""Verify coverage/map.json, coverage/thresholds.json, raven.json, and core/ stay in step.

Runs offline without Raven, Lean, or Quint.
"""

from __future__ import annotations

import json
from pathlib import Path
import re
import sys

REPO_ROOT = Path(__file__).resolve().parent.parent


def die(errors: list[str]) -> int:
    for err in errors:
        print(f"manifest error: {err}", file=sys.stderr)
    return 1


def find_core_procs(pkg_dir: Path) -> set[str]:
    procs: set[str] = set()
    proc_re = re.compile(r"(?m)^([A-Za-z_][A-Za-z0-9_]*)\s*::\s*(?:#[A-Za-z_]+\s+)*proc\b")
    for p in sorted(pkg_dir.glob("*.odin")):
        if p.name.endswith("_test.odin"):
            continue
        text = p.read_text(encoding="utf-8")
        for m in proc_re.finditer(text):
            procs.add(m.group(1))
    return procs


def find_lean_theorems(path: Path) -> set[str]:
    text = path.read_text(encoding="utf-8")
    return set(re.findall(r"(?m)^\s*(?:private\s+)?theorem\s+([A-Za-z0-9_'.]+)\b", text))


def find_quint_vals(path: Path) -> set[str]:
    text = path.read_text(encoding="utf-8")
    return set(re.findall(r"(?m)^\s*(?:pure\s+)?val\s+([A-Za-z0-9_]+)\b", text))


def find_quint_modules(path: Path) -> set[str]:
    text = path.read_text(encoding="utf-8")
    return set(re.findall(r"(?m)^\s*module\s+([A-Za-z0-9_]+)\b", text))


def main() -> int:
    errors: list[str] = []

    map_path = REPO_ROOT / "coverage" / "map.json"
    thresh_path = REPO_ROOT / "coverage" / "thresholds.json"
    raven_path = REPO_ROOT / "raven.json"

    for p in (map_path, thresh_path, raven_path):
        if not p.is_file():
            errors.append(f"missing required file: {p.relative_to(REPO_ROOT)}")
    if errors:
        return die(errors)

    cov_map = json.loads(map_path.read_text(encoding="utf-8"))
    thresholds = json.loads(thresh_path.read_text(encoding="utf-8"))
    raven_cfg = json.loads(raven_path.read_text(encoding="utf-8"))

    # 1. Threshold floor checks (never weakened).
    required_thresholds = {
        "core_mapped_pct": 100.0,
        "core_mutants_killed_pct": 95.0,
        "core_branches_pct": 95.0,
        "library_file_branches_pct": 90.0,
    }
    for key, floor in required_thresholds.items():
        val = thresholds.get(key)
        if not isinstance(val, (int, float)) or val < floor:
            errors.append(f"thresholds.json {key}={val!r} must be >= {floor}")
    if thresholds.get("lean_audit_problems") != 0:
        errors.append(f"thresholds.json lean_audit_problems={thresholds.get('lean_audit_problems')!r} must be 0")

    # 2. Every directory under core/ is in map.json and has an extraction.
    core_dir = REPO_ROOT / "core"
    disk_pkgs = sorted(d.name for d in core_dir.iterdir() if d.is_dir() and not d.name.startswith("."))
    packages: dict = cov_map.get("packages", {})
    map_pkgs = sorted(packages.keys())
    if disk_pkgs != map_pkgs:
        errors.append(f"core/ packages {disk_pkgs} != coverage/map.json packages {map_pkgs}")

    lean_theorems_by_pkg: dict[str, set[str]] = {}
    quint_vals_by_spec: dict[str, set[str]] = {}
    quint_mods_by_spec: dict[str, set[str]] = {}
    mapped_specs: set[str] = set()
    mapped_replays: set[str] = set()

    for pkg, cfg in packages.items():
        kind = cfg.get("kind", "")
        if kind in ("lean", "lean+quint"):
            ext = cfg.get("extracted", "")
            proof = cfg.get("proof", "")
            if not ext or not (REPO_ROOT / ext).is_file():
                errors.append(f"core/{pkg}: missing Lean extraction {ext!r}")
            if not proof or not (REPO_ROOT / proof).is_file():
                errors.append(f"core/{pkg}: missing Lean proof {proof!r}")
            else:
                lean_theorems_by_pkg[pkg] = find_lean_theorems(REPO_ROOT / proof)
        if kind in ("quint", "lean+quint"):
            qext = cfg.get("quint_extracted" if kind == "lean+quint" else "extracted", "")
            spec = cfg.get("spec", "")
            replay = cfg.get("replay", "")
            if not qext or not (REPO_ROOT / qext).is_file():
                errors.append(f"core/{pkg}: missing Quint extraction {qext!r}")
            if not spec or not (REPO_ROOT / spec).is_file():
                errors.append(f"core/{pkg}: missing Quint spec {spec!r}")
            else:
                mapped_specs.add(spec)
                quint_vals_by_spec[spec] = find_quint_vals(REPO_ROOT / spec)
                quint_mods_by_spec[spec] = find_quint_modules(REPO_ROOT / spec)
            if not replay or not (REPO_ROOT / replay / "raven.model.json").is_file():
                errors.append(f"core/{pkg}: missing replay manifest in {replay!r}")
            else:
                mapped_replays.add(replay)
        if kind not in ("lean", "quint", "lean+quint"):
            errors.append(f"core/{pkg}: unknown package kind {kind!r}")

    # 3. Every procedure in core/* is mapped and every mapped procedure exists.
    disk_procs: set[str] = set()
    for pkg in disk_pkgs:
        for proc_name in find_core_procs(core_dir / pkg):
            disk_procs.add(f"{pkg}.{proc_name}")

    procedures: dict = cov_map.get("procedures", {})
    map_procs = set(procedures.keys())
    for missing in sorted(disk_procs - map_procs):
        errors.append(f"unmapped core procedure: {missing}")
    for extra in sorted(map_procs - disk_procs):
        errors.append(f"mapped procedure not found in core/: {extra}")

    # Index raven.json models and replays.
    raven_models: dict = raven_cfg.get("models", {})
    raven_replays: dict = raven_cfg.get("replays", {})

    raven_invs_by_spec: dict[str, set[str]] = {}
    for spec_rel, entries in raven_models.items():
        if spec_rel not in mapped_specs:
            errors.append(f"raven.json model {spec_rel!r} is not mapped in coverage/map.json")
        if not (REPO_ROOT / spec_rel).is_file():
            errors.append(f"raven.json model file missing: {spec_rel}")
            continue
        vals = quint_vals_by_spec.setdefault(spec_rel, find_quint_vals(REPO_ROOT / spec_rel))
        mods = quint_mods_by_spec.setdefault(spec_rel, find_quint_modules(REPO_ROOT / spec_rel))
        invs = raven_invs_by_spec.setdefault(spec_rel, set())
        for ent in entries:
            mod = ent.get("main", "")
            if mod not in mods:
                errors.append(f"raven.json {spec_rel}: module {mod!r} not found")
            if "invariant" in ent:
                inv = ent["invariant"]
                invs.add(inv)
                if inv not in vals:
                    errors.append(f"raven.json {spec_rel}: invariant {inv!r} not found")
            for inv in ent.get("verify", []):
                invs.add(inv)
                if inv not in vals:
                    errors.append(f"raven.json {spec_rel}: verify invariant {inv!r} not found")
            for ref in ent.get("refute", []):
                if ref not in vals:
                    errors.append(f"raven.json {spec_rel}: refute witness {ref!r} not found")

    for spec_rel in sorted(mapped_specs):
        if spec_rel not in raven_models:
            errors.append(f"mapped spec {spec_rel!r} is not run by raven.json")

    for rep_rel, rep_cfg in raven_replays.items():
        if rep_rel not in mapped_replays:
            errors.append(f"raven.json replay {rep_rel!r} is not mapped in coverage/map.json")
        for m in rep_cfg.get("models", []):
            if m not in raven_models:
                errors.append(f"raven.json replay {rep_rel!r} references unknown model {m!r}")
    for rep_rel in sorted(mapped_replays):
        if rep_rel not in raven_replays:
            errors.append(f"mapped replay {rep_rel!r} is not run by raven.json")

    # 4. Every mapped theorem, no_fault, invariant, and replay exists and is run.
    for key, entry in sorted(procedures.items()):
        if "." not in key:
            errors.append(f"invalid procedure key {key!r}")
            continue
        pkg, _proc = key.split(".", 1)
        cfg = packages.get(pkg)
        if not cfg:
            continue
        kind = cfg.get("kind", "")
        lean_list = entry.get("lean", [])
        cons_list = entry.get("consequences", [])
        inv_list = entry.get("invariants", [])
        rep_list = entry.get("replays", [])

        if not (lean_list or inv_list or rep_list):
            errors.append(f"{key}: has no lean, invariants, or replays mapping")

        if kind in ("lean", "lean+quint"):
            if not lean_list:
                errors.append(f"{key}: Lean package procedure must have at least one direct lean theorem")
            ns = cfg.get("namespace", "")
            prefix = ns + "."
            thms = lean_theorems_by_pkg.get(pkg, set())
            for full_name in lean_list + cons_list:
                if not full_name.startswith(prefix):
                    errors.append(f"{key}: theorem {full_name!r} does not start with namespace {prefix!r}")
                else:
                    short = full_name[len(prefix):]
                    if short not in thms:
                        errors.append(f"{key}: theorem {full_name!r} not found in {cfg.get('proof')}")
            nf = entry.get("no_fault")
            if nf:
                for field in ("theorem", "witness"):
                    full_name = nf.get(field)
                    if full_name:
                        if not full_name.startswith(prefix):
                            errors.append(f"{key}: no_fault.{field} {full_name!r} wrong namespace")
                        elif full_name[len(prefix):] not in thms:
                            errors.append(f"{key}: no_fault.{field} {full_name!r} not found in {cfg.get('proof')}")

        if inv_list:
            spec = cfg.get("spec", "")
            vals = quint_vals_by_spec.get(spec, set())
            run_invs = raven_invs_by_spec.get(spec, set())
            for inv in inv_list:
                if inv not in vals:
                    errors.append(f"{key}: invariant {inv!r} not found in {spec}")
                if inv not in run_invs:
                    errors.append(f"{key}: invariant {inv!r} is not run by raven.json")

        if rep_list:
            for rep in rep_list:
                if rep not in raven_replays:
                    errors.append(f"{key}: replay {rep!r} is not run by raven.json")

    # 5. Validate uncovered_explanations schema (tied to explicit L<line>:<kind> branches).
    expl = cov_map.get("uncovered_explanations", {})
    if not isinstance(expl, dict):
        errors.append("uncovered_explanations must be a JSON object")
    else:
        tag_re = re.compile(r"^L[1-9][0-9]*:(if_true|if_false|for_true|for_false|case|proc)$")
        for key, groups in sorted(expl.items()):
            if ":" not in key:
                errors.append(f"uncovered_explanations key {key!r} must be '<file>:<proc>'")
                continue
            file_rel, _proc = key.split(":", 1)
            if not (REPO_ROOT / file_rel).is_file():
                errors.append(f"uncovered_explanations file not found: {file_rel}")
            if not isinstance(groups, list) or not groups:
                errors.append(f"uncovered_explanations[{key!r}] must be a non-empty list of {{branches, reason}}")
                continue
            seen_tags: set[str] = set()
            for idx, grp in enumerate(groups):
                if not isinstance(grp, dict):
                    errors.append(f"uncovered_explanations[{key!r}][{idx}] must be an object")
                    continue
                brs = grp.get("branches")
                reason = grp.get("reason")
                if not isinstance(brs, list) or not brs:
                    errors.append(f"uncovered_explanations[{key!r}][{idx}] must have non-empty 'branches'")
                else:
                    for b in brs:
                        if not isinstance(b, str) or not tag_re.match(b):
                            errors.append(f"uncovered_explanations[{key!r}][{idx}] invalid branch tag {b!r}")
                        elif b in seen_tags:
                            errors.append(f"uncovered_explanations[{key!r}] duplicate branch tag {b!r}")
                        else:
                            seen_tags.add(b)
                if not isinstance(reason, str) or not reason.strip():
                    errors.append(f"uncovered_explanations[{key!r}][{idx}] must have non-empty 'reason'")

    if errors:
        return die(errors)

    print(
        f"manifest ok: {len(disk_pkgs)} core packages, {len(procedures)} procedures, "
        f"{len(raven_models)} Quint models, {len(raven_replays)} replays"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
