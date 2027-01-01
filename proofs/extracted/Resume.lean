-- raven-ir extract-lean (raven-ir/1 lean)
-- GENERATED from Odin source. Do not edit; regenerate with `raven-ir extract-lean`.
-- source: core/resume
-- source-file: resume.odin sha256=8fb199451f9a2e97638982af8c7341665b63886261d40f241600cd50b91d567d
-- overflow-default: checked
-- body-sha256: 5c7ec93be5c81079414d68d6c01225fe8334e8a974d0e503a2b5bc325c2e79fa
set_option linter.unusedVariables false
namespace TomlResume

def raven_ofint_u64 (i : Int) : UInt64 := UInt64.ofNat (i % 18446744073709551616).toNat
def raven_add_u64 (a b : UInt64) : Option UInt64 := if a.toNat + b.toNat < 18446744073709551616 then some (a + b) else none
def raven_sub_u64 (a b : UInt64) : Option UInt64 := if b.toNat ≤ a.toNat then some (a - b) else none
def raven_mul_u64 (a b : UInt64) : Option UInt64 := if a.toNat * b.toNat < 18446744073709551616 then some (a * b) else none

-- resume.odin:4:1
structure State where
  start : UInt64
  reread : UInt64
  errors : UInt64
  stopped : Bool
  deriving Repr, DecidableEq, Inhabited

-- resume.odin:12:1
-- overflow mode: checked (arithmetic that leaves the type range returns none)
-- fault site resume.odin:13:9: No_Overflow (u64)
-- fault site resume.odin:13:9: No_Overflow (u64)
def work_limit (n : UInt64) : Option UInt64 := do
  let t2 ← (do let x1 ← (raven_mul_u64 (32 : UInt64) n); (raven_add_u64 x1 (1048576 : UInt64)))
  return t2
-- proof obligation: a call of work_limit does not fault
def work_limit_no_fault (n : UInt64) : Prop := (TomlResume.work_limit n).isSome = true

-- resume.odin:17:1
-- overflow mode: checked (arithmetic that leaves the type range returns none)
def next_start (line : UInt64) (next_line : UInt64) (wanted : UInt64) : UInt64 := Id.run do
  if (decide (wanted > line)) then
    return wanted
  return next_line

-- resume.odin:26:1
-- overflow mode: checked (arithmetic that leaves the type range returns none)
-- fault site resume.odin:32:2: No_Overflow (u64)
-- fault site resume.odin:34:3: No_Overflow (u64)
-- fault site resume.odin:34:15: No_Overflow (u64)
def after_error (s : State) (line : UInt64) (next_line : UInt64) (wanted : UInt64) (looked : UInt64) (reached : UInt64) (limit : UInt64) (max_errors : UInt64) : Option State := do
  let mut s := s
  if (decide (s.errors ≥ max_errors)) then
    s := { s with stopped := true }
    return s
  let mut to : UInt64 := (_root_.TomlResume.next_start line next_line wanted)
  let t1 ← (raven_add_u64 s.reread looked)
  s := { s with reread := t1 }
  if (decide (reached > to)) then
    let t3 ← (do let x2 ← (raven_sub_u64 reached to); (raven_add_u64 s.reread x2))
    s := { s with reread := t3 }
  if (decide (s.reread > limit)) then
    s := { s with stopped := true }
    return s
  s := { s with start := to }
  return s
-- proof obligation: a call of after_error does not fault
def after_error_no_fault (s : State) (line : UInt64) (next_line : UInt64) (wanted : UInt64) (looked : UInt64) (reached : UInt64) (limit : UInt64) (max_errors : UInt64) : Prop := (TomlResume.after_error s line next_line wanted looked reached limit max_errors).isSome = true

end TomlResume
