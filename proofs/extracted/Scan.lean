-- raven-ir extract-lean (raven-ir/1 lean)
-- GENERATED from Odin source. Do not edit; regenerate with `raven-ir extract-lean`.
-- source: core/scan
-- source-file: scan.odin sha256=ffe880129e9244891bb66d86569120243a9d27fe2429a91e6ac3bc0e2fc7d3db
-- overflow-default: checked
-- fragment: advanced
-- check-invariants: false
-- body-sha256: 55a025753e2ef15942948f5ca99d7d2f103d4e39eb3196d5d16f625e6a8655d3
set_option linter.unusedVariables false
namespace TomlScan

inductive RavenFault where
  | Div_By_Zero
  | Div_Overflow
  | Shift_Range
  | Overflow
  | Index_OOB
  | Slice_OOB
  | Len_Overflow
  | Measure_Negative
  | Measure_Not_Decreasing
  | Bound_Exceeded
  | Invariant_Violation
  deriving Repr, DecidableEq, Inhabited

def raven_ofint_u64 (i : Int) : UInt64 := UInt64.ofNat (i % 18446744073709551616).toNat
def raven_add_u64 (a b : UInt64) : Except RavenFault UInt64 := if a.toNat + b.toNat < 18446744073709551616 then .ok (a + b) else .error .Overflow
def raven_sub_u64 (a b : UInt64) : Except RavenFault UInt64 := if b.toNat ≤ a.toNat then .ok (a - b) else .error .Overflow
def raven_len_u64 (n : Nat) : Except RavenFault UInt64 := if n ≤ 18446744073709551615 then .ok (UInt64.ofNat n) else .error .Len_Overflow
def raven_aget {α : Type} (v : Array α) (i : Int) : Except RavenFault α :=
  if h : 0 ≤ i ∧ i < (v.size : Int) then .ok (v[i.toNat]'(by omega)) else .error .Index_OOB

-- scan.odin:3:1
inductive Mode where
  | Basic
  | Literal
  | Comment
  deriving Repr, DecidableEq, Inhabited
def Mode.value : Mode → Int
  | Mode.Basic => 0
  | Mode.Literal => 1
  | Mode.Comment => 2

-- scan.odin:106:1
structure Place where
  u_at : UInt64
  line : UInt64
  column : UInt64
  deriving Repr, DecidableEq, Inhabited

-- scan.odin:10:1
-- overflow mode: checked (arithmetic that leaves the type range faults with Overflow)
def stop_class (b : UInt8) (mode : Mode) : Except RavenFault UInt8 := do
  if (decide (b ≥ (128 : UInt8))) then
    if (((decide (b ≥ (225 : UInt8))) && (decide (b ≤ (239 : UInt8)))) && (decide (b ≠ (237 : UInt8)))) then
      return (2 : UInt8)
    return (3 : UInt8)
  if (((decide (b < (32 : UInt8))) && (decide (b ≠ (9 : UInt8)))) || (decide (b = (127 : UInt8)))) then
    return (1 : UInt8)
  if ((decide (mode = Mode.Basic)) && ((decide (b = (34 : UInt8))) || (decide (b = (92 : UInt8))))) then
    return (1 : UInt8)
  if ((decide (mode = Mode.Literal)) && (decide (b = (39 : UInt8)))) then
    return (1 : UInt8)
  return (0 : UInt8)
-- proof obligation: a call of stop_class does not fault
def stop_class_no_fault (b : UInt8) (mode : Mode) : Prop := (_root_.TomlScan.stop_class b mode).toBool = true

-- scan.odin:30:1
-- overflow mode: checked (arithmetic that leaves the type range faults with Overflow)
def lead_len (b0 : UInt8) : Except RavenFault UInt8 := do
  if (decide (b0 < (128 : UInt8))) then
    return (1 : UInt8)
  if ((decide (b0 < (194 : UInt8))) || (decide (b0 > (244 : UInt8)))) then
    return (0 : UInt8)
  if (decide (b0 < (224 : UInt8))) then
    return (2 : UInt8)
  if (decide (b0 < (240 : UInt8))) then
    return (3 : UInt8)
  return (4 : UInt8)
-- proof obligation: a call of lead_len does not fault
def lead_len_no_fault (b0 : UInt8) : Prop := (_root_.TomlScan.lead_len b0).toBool = true

-- scan.odin:46:1
-- overflow mode: checked (arithmetic that leaves the type range faults with Overflow)
def cont (b : UInt8) : Except RavenFault Bool := do
  return (decide ((b &&& (192 : UInt8)) = (128 : UInt8)))
-- proof obligation: a call of cont does not fault
def cont_no_fault (b : UInt8) : Prop := (_root_.TomlScan.cont b).toBool = true

-- scan.odin:51:1
-- overflow mode: checked (arithmetic that leaves the type range faults with Overflow)
def both_cont (b1 : UInt8) (b2 : UInt8) : Except RavenFault Bool := do
  return (decide (((b1 ^^^ (128 : UInt8)) ||| (b2 ^^^ (128 : UInt8))) < (64 : UInt8)))
-- proof obligation: a call of both_cont does not fault
def both_cont_no_fault (b1 : UInt8) (b2 : UInt8) : Prop := (_root_.TomlScan.both_cont b1 b2).toBool = true

-- scan.odin:55:1
-- overflow mode: checked (arithmetic that leaves the type range faults with Overflow)
def three_ok (b0 : UInt8) (b1 : UInt8) (b2 : UInt8) : Except RavenFault Bool := do
  let t3 ← (do let x2 ← (do let x1 ← (_root_.TomlScan.both_cont b1 b2); pure (x1 && (!((decide (b0 = (224 : UInt8))) && (decide (b1 < (160 : UInt8))))))); pure (x2 && (!((decide (b0 = (237 : UInt8))) && (decide (b1 ≥ (160 : UInt8)))))))
  return t3
-- proof obligation: a call of three_ok does not fault
def three_ok_no_fault (b0 : UInt8) (b1 : UInt8) (b2 : UInt8) : Prop := (_root_.TomlScan.three_ok b0 b1 b2).toBool = true

-- scan.odin:59:1
-- overflow mode: checked (arithmetic that leaves the type range faults with Overflow)
def four_ok (b0 : UInt8) (b1 : UInt8) (b2 : UInt8) (b3 : UInt8) : Except RavenFault Bool := do
  let t4 ← (do let x3 ← (do let x2 ← (do let x1 ← (_root_.TomlScan.cont b1); (if x1 then (_root_.TomlScan.both_cont b2 b3) else pure false)); pure (x2 && (!((decide (b0 = (240 : UInt8))) && (decide (b1 < (144 : UInt8))))))); pure (x3 && (!((decide (b0 = (244 : UInt8))) && (decide (b1 ≥ (144 : UInt8)))))))
  return t4
-- proof obligation: a call of four_ok does not fault
def four_ok_no_fault (b0 : UInt8) (b1 : UInt8) (b2 : UInt8) (b3 : UInt8) : Prop := (_root_.TomlScan.four_ok b0 b1 b2 b3).toBool = true

-- scan.odin:64:1
-- overflow mode: checked (arithmetic that leaves the type range faults with Overflow)
-- fault site scan.odin:65:7: Len_In_Range (u64)
-- fault site scan.odin:69:23: Index_In_Bounds (u8)
-- fault site scan.odin:70:18: No_Overflow (u64)
-- fault site scan.odin:73:24: Index_In_Bounds (u8)
-- fault site scan.odin:73:26: No_Overflow (u64)
-- fault site scan.odin:76:28: Index_In_Bounds (u8)
-- fault site scan.odin:76:34: Index_In_Bounds (u8)
-- fault site scan.odin:76:36: No_Overflow (u64)
-- fault site scan.odin:76:44: Index_In_Bounds (u8)
-- fault site scan.odin:76:46: No_Overflow (u64)
-- fault site scan.odin:79:27: Index_In_Bounds (u8)
-- fault site scan.odin:79:33: Index_In_Bounds (u8)
-- fault site scan.odin:79:35: No_Overflow (u64)
-- fault site scan.odin:79:43: Index_In_Bounds (u8)
-- fault site scan.odin:79:45: No_Overflow (u64)
-- fault site scan.odin:79:53: Index_In_Bounds (u8)
-- fault site scan.odin:79:55: No_Overflow (u64)
def seq_len (s : (Array UInt8)) (i : UInt64) : Except RavenFault UInt64 := do
  let mut n : UInt64 ← (raven_len_u64 s.size)
  if (decide (i ≥ n)) then
    return (0 : UInt64)
  let mut want : UInt64 ← (do let x2 ← (do let x1 ← (raven_aget s (i.toNat : Int)); (_root_.TomlScan.lead_len x1)); pure (raven_ofint_u64 (x2.toNat : Int)))
  let t4 ← (if (decide (want = (0 : UInt64))) then pure true else (do let x3 ← (raven_sub_u64 n i); pure (decide (x3 < want))))
  if t4 then
    return (0 : UInt64)
  let t9 ← (if (decide (want = (2 : UInt64))) then (do let x8 ← (do let x7 ← (do let x6 ← (do let x5 ← (raven_add_u64 i (1 : UInt64)); pure (x5.toNat : Int)); (raven_aget s x6)); (_root_.TomlScan.cont x7)); pure (!x8)) else pure false)
  if t9 then
    return (0 : UInt64)
  let t18 ← (if (decide (want = (3 : UInt64))) then (do let x17 ← (do let x14 ← (raven_aget s (i.toNat : Int)); let x15 ← (do let x11 ← (do let x10 ← (raven_add_u64 i (1 : UInt64)); pure (x10.toNat : Int)); (raven_aget s x11)); let x16 ← (do let x13 ← (do let x12 ← (raven_add_u64 i (2 : UInt64)); pure (x12.toNat : Int)); (raven_aget s x13)); (_root_.TomlScan.three_ok x14 x15 x16)); pure (!x17)) else pure false)
  if t18 then
    return (0 : UInt64)
  let t30 ← (if (decide (want = (4 : UInt64))) then (do let x29 ← (do let x25 ← (raven_aget s (i.toNat : Int)); let x26 ← (do let x20 ← (do let x19 ← (raven_add_u64 i (1 : UInt64)); pure (x19.toNat : Int)); (raven_aget s x20)); let x27 ← (do let x22 ← (do let x21 ← (raven_add_u64 i (2 : UInt64)); pure (x21.toNat : Int)); (raven_aget s x22)); let x28 ← (do let x24 ← (do let x23 ← (raven_add_u64 i (3 : UInt64)); pure (x23.toNat : Int)); (raven_aget s x24)); (_root_.TomlScan.four_ok x25 x26 x27 x28)); pure (!x29)) else pure false)
  if t30 then
    return (0 : UInt64)
  return want
-- proof obligation: a call of seq_len does not fault
def seq_len_no_fault (s : (Array UInt8)) (i : UInt64) : Prop := (_root_.TomlScan.seq_len s i).toBool = true

def next_stop__loop0_measure (s : (Array UInt8)) (mode : Mode) (j : UInt64) (k : UInt64) (_hi : UInt64) : Except RavenFault Int := pure ((_hi.toNat : Int) - (k.toNat : Int))
def next_stop__loop0_m (s : (Array UInt8)) (mode : Mode) (j : UInt64) (k : UInt64) (_hi : UInt64) : Nat := match next_stop__loop0_measure s mode j k _hi with | .ok v => v.toNat | .error _ => 0

def next_stop__loop0_body (s : (Array UInt8)) (mode : Mode) (j : UInt64) (k : UInt64) (_hi : UInt64) : Except RavenFault (Nat × (Option UInt64) × UInt64 × UInt64) := do
  let mut j := j
  let mut k := k
  if (decide (k < j)) then
    return (0, none, j, k)
  let t3 ← (do let x2 ← (do let x1 ← (raven_aget s (k.toNat : Int)); (_root_.TomlScan.stop_class x1 mode)); pure (decide (x2 = (1 : UInt8))))
  if t3 then
    return (2, (some k), j, k)
  let mut seq : UInt64 ← (_root_.TomlScan.seq_len s k)
  if (decide (seq = (0 : UInt64))) then
    return (2, (some k), j, k)
  let t4 ← (raven_add_u64 k seq)
  j := t4
  return (0, none, j, k)

def next_stop__loop0 (s : (Array UInt8)) (mode : Mode) (j : UInt64) (k : UInt64) (_hi : UInt64) : Except RavenFault ((Option UInt64) × UInt64 × UInt64) :=
  let raven_mc : Nat := next_stop__loop0_m s mode j k _hi
  do
    let mut j := j
    let mut k := k
    if !(decide (k < _hi)) then
      return (none, j, k)
    let raven_mcur ← next_stop__loop0_measure s mode j k _hi
    if raven_mcur < 0 then
      throw RavenFault.Measure_Negative
    let raven_tb ← next_stop__loop0_body s mode j k _hi
    j := raven_tb.2.2.1
    k := raven_tb.2.2.2
    if raven_tb.1 == 2 then
      return (raven_tb.2.1, j, k)
    k := (k + (1 : UInt64))
    let raven_mr := next_stop__loop0_measure s mode j k _hi
    let raven_okdec := match raven_mr with | .ok mn => decide (mn < raven_mcur) | .error _ => true
    if !raven_okdec then
      throw RavenFault.Measure_Not_Decreasing
    if h : next_stop__loop0_m s mode j k _hi < raven_mc then
      next_stop__loop0 s mode j k _hi
    else
      if (decide (k < _hi)) then
        match raven_mr with
        | .error e => throw e
        | .ok _ => throw RavenFault.Measure_Negative
      else
        return (none, j, k)
termination_by next_stop__loop0_m s mode j k _hi
decreasing_by all_goals exact h

-- scan.odin:86:1
-- overflow mode: checked (arithmetic that leaves the type range faults with Overflow)
-- fault site scan.odin:87:7: Len_In_Range (u64)
-- fault site scan.odin:93:17: Index_In_Bounds (u8)
-- fault site scan.odin:100:7: No_Overflow (u64)
def next_stop (s : (Array UInt8)) (u_from : UInt64) (mode : Mode) : Except RavenFault UInt64 := do
  let mut n : UInt64 ← (raven_len_u64 s.size)
  let mut j : UInt64 := u_from
  let mut k : UInt64 := u_from
  let mut _hi : UInt64 := n
  let t5 ← next_stop__loop0 s mode j k _hi
  j := t5.2.1
  k := t5.2.2
  if let some raven_r := t5.1 then
    return raven_r
  return n
-- proof obligation: a call of next_stop does not fault
def next_stop_no_fault (s : (Array UInt8)) (u_from : UInt64) (mode : Mode) : Prop := (_root_.TomlScan.next_stop s u_from mode).toBool = true

def skip_lines__loop0_measure (s : (Array UInt8)) (count : UInt64) (start : UInt64) (k : UInt64) (_hi : UInt64) : Except RavenFault Int := pure ((_hi.toNat : Int) - (k.toNat : Int))
def skip_lines__loop0_m (s : (Array UInt8)) (count : UInt64) (start : UInt64) (k : UInt64) (_hi : UInt64) : Nat := match skip_lines__loop0_measure s count start k _hi with | .ok v => v.toNat | .error _ => 0

def skip_lines__loop0_body (s : (Array UInt8)) (count : UInt64) (start : UInt64) (k : UInt64) (_hi : UInt64) : Except RavenFault (Nat × (Option Place) × UInt64 × UInt64 × UInt64) := do
  let mut count := count
  let mut start := start
  let mut k := k
  let t2 ← (do let x1 ← (raven_aget s (k.toNat : Int)); pure (decide (x1 = (10 : UInt8))))
  if t2 then
    let t3 ← (raven_add_u64 count (1 : UInt64))
    count := t3
    let t4 ← (raven_add_u64 k (1 : UInt64))
    start := t4
  return (0, none, count, start, k)

def skip_lines__loop0 (s : (Array UInt8)) (count : UInt64) (start : UInt64) (k : UInt64) (_hi : UInt64) : Except RavenFault ((Option Place) × UInt64 × UInt64 × UInt64) :=
  let raven_mc : Nat := skip_lines__loop0_m s count start k _hi
  do
    let mut count := count
    let mut start := start
    let mut k := k
    if !(decide (k < _hi)) then
      return (none, count, start, k)
    let raven_mcur ← skip_lines__loop0_measure s count start k _hi
    if raven_mcur < 0 then
      throw RavenFault.Measure_Negative
    let raven_tb ← skip_lines__loop0_body s count start k _hi
    count := raven_tb.2.2.1
    start := raven_tb.2.2.2.1
    k := raven_tb.2.2.2.2
    k := (k + (1 : UInt64))
    let raven_mr := skip_lines__loop0_measure s count start k _hi
    let raven_okdec := match raven_mr with | .ok mn => decide (mn < raven_mcur) | .error _ => true
    if !raven_okdec then
      throw RavenFault.Measure_Not_Decreasing
    if h : skip_lines__loop0_m s count start k _hi < raven_mc then
      skip_lines__loop0 s count start k _hi
    else
      if (decide (k < _hi)) then
        match raven_mr with
        | .error e => throw e
        | .ok _ => throw RavenFault.Measure_Negative
      else
        return (none, count, start, k)
termination_by skip_lines__loop0_m s count start k _hi
decreasing_by all_goals exact h

-- scan.odin:113:1
-- overflow mode: checked (arithmetic that leaves the type range faults with Overflow)
-- fault site scan.odin:117:6: Index_In_Bounds (u8)
-- fault site scan.odin:118:4: No_Overflow (u64)
-- fault site scan.odin:119:12: No_Overflow (u64)
-- fault site scan.odin:125:34: No_Overflow (u64)
def skip_lines (s : (Array UInt8)) (u_from : Place) (offset : UInt64) : Except RavenFault Place := do
  let mut count : UInt64 := (0 : UInt64)
  let mut start : UInt64 := u_from.u_at
  let mut k : UInt64 := u_from.u_at
  let mut _hi : UInt64 := offset
  let t5 ← skip_lines__loop0 s count start k _hi
  count := t5.2.1
  start := t5.2.2.1
  k := t5.2.2.2
  if (decide (count = (0 : UInt64))) then
    return u_from
  let t7 ← (do let x6 ← (raven_add_u64 u_from.line count); pure ({ u_at := start, line := x6, column := (1 : UInt64) } : Place))
  return t7
-- proof obligation: a call of skip_lines does not fault
def skip_lines_no_fault (s : (Array UInt8)) (u_from : Place) (offset : UInt64) : Prop := (_root_.TomlScan.skip_lines s u_from offset).toBool = true

def advance__loop0_measure (s : (Array UInt8)) (offset : UInt64) (p : Place) (k : UInt64) (_hi : UInt64) : Except RavenFault Int := pure ((_hi.toNat : Int) - (k.toNat : Int))
def advance__loop0_m (s : (Array UInt8)) (offset : UInt64) (p : Place) (k : UInt64) (_hi : UInt64) : Nat := match advance__loop0_measure s offset p k _hi with | .ok v => v.toNat | .error _ => 0

def advance__loop0_body (s : (Array UInt8)) (offset : UInt64) (p : Place) (k : UInt64) (_hi : UInt64) : Except RavenFault (Nat × (Option Place) × Place × UInt64) := do
  let mut p := p
  let mut k := k
  if (decide (k < p.u_at)) then
    return (0, none, p, k)
  let mut width : UInt64 ← (_root_.TomlScan.seq_len s k)
  if (decide (width = (0 : UInt64))) then
    width := (1 : UInt64)
  let t2 ← (do let x1 ← (raven_sub_u64 offset k); pure (decide (width > x1)))
  if t2 then
    return (2, (some p), p, k)
  let t4 ← (do let x3 ← (raven_aget s (k.toNat : Int)); pure (decide (x3 = (10 : UInt8))))
  if t4 then
    let t7 ← (do let x5 ← (raven_add_u64 k (1 : UInt64)); let x6 ← (raven_add_u64 p.line (1 : UInt64)); pure ({ u_at := x5, line := x6, column := (1 : UInt64) } : Place))
    p := t7
  else
    let t10 ← (do let x8 ← (raven_add_u64 k width); let x9 ← (raven_add_u64 p.column (1 : UInt64)); pure ({ u_at := x8, line := p.line, column := x9 } : Place))
    p := t10
  return (0, none, p, k)

def advance__loop0 (s : (Array UInt8)) (offset : UInt64) (p : Place) (k : UInt64) (_hi : UInt64) : Except RavenFault ((Option Place) × Place × UInt64) :=
  let raven_mc : Nat := advance__loop0_m s offset p k _hi
  do
    let mut p := p
    let mut k := k
    if !(decide (k < _hi)) then
      return (none, p, k)
    let raven_mcur ← advance__loop0_measure s offset p k _hi
    if raven_mcur < 0 then
      throw RavenFault.Measure_Negative
    let raven_tb ← advance__loop0_body s offset p k _hi
    p := raven_tb.2.2.1
    k := raven_tb.2.2.2
    if raven_tb.1 == 2 then
      return (raven_tb.2.1, p, k)
    k := (k + (1 : UInt64))
    let raven_mr := advance__loop0_measure s offset p k _hi
    let raven_okdec := match raven_mr with | .ok mn => decide (mn < raven_mcur) | .error _ => true
    if !raven_okdec then
      throw RavenFault.Measure_Not_Decreasing
    if h : advance__loop0_m s offset p k _hi < raven_mc then
      advance__loop0 s offset p k _hi
    else
      if (decide (k < _hi)) then
        match raven_mr with
        | .error e => throw e
        | .ok _ => throw RavenFault.Measure_Negative
      else
        return (none, p, k)
termination_by advance__loop0_m s offset p k _hi
decreasing_by all_goals exact h

-- scan.odin:129:1
-- overflow mode: checked (arithmetic that leaves the type range faults with Overflow)
-- fault site scan.odin:139:14: No_Overflow (u64)
-- fault site scan.odin:142:6: Index_In_Bounds (u8)
-- fault site scan.odin:143:19: No_Overflow (u64)
-- fault site scan.odin:143:33: No_Overflow (u64)
-- fault site scan.odin:145:19: No_Overflow (u64)
-- fault site scan.odin:145:54: No_Overflow (u64)
def advance (s : (Array UInt8)) (u_from : Place) (offset : UInt64) : Except RavenFault Place := do
  let mut p : Place := u_from
  let mut k : UInt64 := u_from.u_at
  let mut _hi : UInt64 := offset
  let t11 ← advance__loop0 s offset p k _hi
  p := t11.2.1
  k := t11.2.2
  if let some raven_r := t11.1 then
    return raven_r
  return p
-- proof obligation: a call of advance does not fault
def advance_no_fault (s : (Array UInt8)) (u_from : Place) (offset : UInt64) : Prop := (_root_.TomlScan.advance s u_from offset).toBool = true

end TomlScan
