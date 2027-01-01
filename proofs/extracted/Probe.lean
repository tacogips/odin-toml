-- raven-ir extract-lean (raven-ir/1 lean)
-- GENERATED from Odin source. Do not edit; regenerate with `raven-ir extract-lean`.
-- source: core/probe
-- source-file: probe.odin sha256=f9d52ccd4ee871e021ea9cad1ff8ab5ff6388bd35a144ae4eab2a4f87019266b
-- overflow-default: wrap
-- fragment: advanced
-- check-invariants: false
-- body-sha256: 349972dcfe04a76111e7d292e2f77a9f784a2f7fe0dd5f9a6fced5873ffdd1e6
set_option linter.unusedVariables false
namespace TomlProbe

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

def raven_len_u32 (n : Nat) : Except RavenFault UInt32 := if n ≤ 4294967295 then .ok (UInt32.ofNat n) else .error .Len_Overflow
def raven_ofint_u64 (i : Int) : UInt64 := UInt64.ofNat (i % 18446744073709551616).toNat
def raven_shl_raw_u64 (a : UInt64) (n : Int) : UInt64 := raven_ofint_u64 ((a.toNat : Int) * 2 ^ n.toNat)
def raven_shl_u64 (a : UInt64) (n : Int) : Except RavenFault UInt64 := if 0 ≤ n ∧ n < 64 then .ok (raven_shl_raw_u64 a n) else .error .Shift_Range
def raven_aget {α : Type} (v : Array α) (i : Int) : Except RavenFault α :=
  if h : 0 ≤ i ∧ i < (v.size : Int) then .ok (v[i.toNat]'(by omega)) else .error .Index_OOB
def raven_aset {α : Type} (v : Array α) (i : Int) (x : α) : Except RavenFault (Array α) :=
  if h : 0 ≤ i ∧ i < (v.size : Int) then .ok (v.set i.toNat x (by omega)) else .error .Index_OOB

-- probe.odin:3:1
structure Slot where
  tag : UInt32
  node : UInt32
  deriving Repr, DecidableEq, Inhabited

def slots_for__loop0_measure (keys : UInt64) (k : UInt64) (_hi : UInt64) : Except RavenFault Int := pure ((_hi.toNat : Int) - (k.toNat : Int))
def slots_for__loop0_m (keys : UInt64) (k : UInt64) (_hi : UInt64) : Nat := match slots_for__loop0_measure keys k _hi with | .ok v => v.toNat | .error _ => 0

def slots_for__loop0_body (keys : UInt64) (k : UInt64) (_hi : UInt64) : Except RavenFault (Nat × (Option UInt64) × UInt64) := do
  let mut k := k
  let t2 ← (do let x1 ← (raven_shl_u64 (1 : UInt64) (k.toNat : Int)); pure (decide (x1 ≥ ((2 : UInt64) * keys))))
  if t2 then
    let t3 ← (raven_shl_u64 (1 : UInt64) (k.toNat : Int))
    return (2, (some t3), k)
  return (0, none, k)

def slots_for__loop0 (raven_rem : Nat) (keys : UInt64) (k : UInt64) (_hi : UInt64) : Except RavenFault ((Option UInt64) × UInt64) := do
  let mut k := k
  if !(decide (k < _hi)) then
    return (none, k)
  if h0 : raven_rem = 0 then
    throw RavenFault.Bound_Exceeded
  else
    let raven_mcur ← slots_for__loop0_measure keys k _hi
    if raven_mcur < 0 then
      throw RavenFault.Measure_Negative
    let raven_tb ← slots_for__loop0_body keys k _hi
    k := raven_tb.2.2
    if raven_tb.1 == 2 then
      return (raven_tb.2.1, k)
    k := (k + (1 : UInt64))
    let raven_mr := slots_for__loop0_measure keys k _hi
    let raven_okdec := match raven_mr with | .ok mn => decide (mn < raven_mcur) | .error _ => true
    if !raven_okdec then
      throw RavenFault.Measure_Not_Decreasing
    slots_for__loop0 (raven_rem - 1) keys k _hi
termination_by raven_rem

-- probe.odin:10:1
-- fault site probe.odin:12:6: Shift_In_Range (u64)
-- fault site probe.odin:13:11: Shift_In_Range (u64)
def slots_for (keys : UInt64) : Except RavenFault UInt64 := do
  let mut k : UInt64 := (6 : UInt64)
  let mut _hi : UInt64 := (32 : UInt64)
  let t4 ← slots_for__loop0 26 keys k _hi
  k := t4.2
  if let some raven_r := t4.1 then
    return raven_r
  return (0 : UInt64)
-- proof obligation: a call of slots_for does not fault
def slots_for_no_fault (keys : UInt64) : Prop := (_root_.TomlProbe.slots_for keys).toBool = true

-- probe.odin:20:1
def ends (s : Slot) (tag : UInt32) : Except RavenFault Bool := do
  return ((decide (s.node = (0 : UInt32))) || (decide (s.tag = tag)))
-- proof obligation: a call of ends does not fault
def ends_no_fault (s : Slot) (tag : UInt32) : Prop := (_root_.TomlProbe.ends s tag).toBool = true

-- probe.odin:24:1
def next_slot (idx : UInt32) (mask : UInt32) : Except RavenFault UInt32 := do
  return ((idx + (1 : UInt32)) &&& mask)
-- proof obligation: a call of next_slot does not fault
def next_slot_no_fault (idx : UInt32) (mask : UInt32) : Prop := (_root_.TomlProbe.next_slot idx mask).toBool = true

def seek__loop0_measure (slots : (Array Slot)) (start : UInt32) (tag : UInt32) (n : UInt32) (k : UInt32) (_hi : UInt32) : Except RavenFault Int := pure ((_hi.toNat : Int) - (k.toNat : Int))
def seek__loop0_m (slots : (Array Slot)) (start : UInt32) (tag : UInt32) (n : UInt32) (k : UInt32) (_hi : UInt32) : Nat := match seek__loop0_measure slots start tag n k _hi with | .ok v => v.toNat | .error _ => 0

def seek__loop0_body (slots : (Array Slot)) (start : UInt32) (tag : UInt32) (n : UInt32) (k : UInt32) (_hi : UInt32) : Except RavenFault (Nat × (Option UInt32) × UInt32) := do
  let mut k := k
  let mut idx : UInt32 := ((start + k) &&& (n - (1 : UInt32)))
  let t2 ← (do let x1 ← (raven_aget slots (idx.toNat : Int)); (_root_.TomlProbe.ends x1 tag))
  if t2 then
    return (2, (some idx), k)
  return (0, none, k)

def seek__loop0 (slots : (Array Slot)) (start : UInt32) (tag : UInt32) (n : UInt32) (k : UInt32) (_hi : UInt32) : Except RavenFault ((Option UInt32) × UInt32) :=
  let raven_mc : Nat := seek__loop0_m slots start tag n k _hi
  do
    let mut k := k
    if !(decide (k < _hi)) then
      return (none, k)
    let raven_mcur ← seek__loop0_measure slots start tag n k _hi
    if raven_mcur < 0 then
      throw RavenFault.Measure_Negative
    let raven_tb ← seek__loop0_body slots start tag n k _hi
    k := raven_tb.2.2
    if raven_tb.1 == 2 then
      return (raven_tb.2.1, k)
    k := (k + (1 : UInt32))
    let raven_mr := seek__loop0_measure slots start tag n k _hi
    let raven_okdec := match raven_mr with | .ok mn => decide (mn < raven_mcur) | .error _ => true
    if !raven_okdec then
      throw RavenFault.Measure_Not_Decreasing
    if h : seek__loop0_m slots start tag n k _hi < raven_mc then
      seek__loop0 slots start tag n k _hi
    else
      if (decide (k < _hi)) then
        match raven_mr with
        | .error e => throw e
        | .ok _ => throw RavenFault.Measure_Negative
      else
        return (none, k)
termination_by seek__loop0_m slots start tag n k _hi
decreasing_by all_goals exact h

-- probe.odin:29:1
-- fault site probe.odin:30:7: Len_In_Range (u32)
-- fault site probe.odin:33:11: Index_In_Bounds (Slot)
def seek (slots : (Array Slot)) (start : UInt32) (tag : UInt32) : Except RavenFault UInt32 := do
  let mut n : UInt32 ← (raven_len_u32 slots.size)
  let mut k : UInt32 := (0 : UInt32)
  let mut _hi : UInt32 := n
  let t3 ← seek__loop0 slots start tag n k _hi
  k := t3.2
  if let some raven_r := t3.1 then
    return raven_r
  return n
-- proof obligation: a call of seek does not fault
def seek_no_fault (slots : (Array Slot)) (start : UInt32) (tag : UInt32) : Prop := (_root_.TomlProbe.seek slots start tag).toBool = true

def put__loop0_measure (slots : (Array Slot)) (tag : UInt32) (node : UInt32) (n : UInt32) (k : UInt32) (_hi : UInt32) : Except RavenFault Int := pure ((_hi.toNat : Int) - (k.toNat : Int))
def put__loop0_m (slots : (Array Slot)) (tag : UInt32) (node : UInt32) (n : UInt32) (k : UInt32) (_hi : UInt32) : Nat := match put__loop0_measure slots tag node n k _hi with | .ok v => v.toNat | .error _ => 0

def put__loop0_body (slots : (Array Slot)) (tag : UInt32) (node : UInt32) (n : UInt32) (k : UInt32) (_hi : UInt32) : Except RavenFault (Nat × (Option (UInt32 × (Array Slot))) × (Array Slot) × UInt32) := do
  let mut slots := slots
  let mut k := k
  let mut idx : UInt32 := ((tag + k) &&& (n - (1 : UInt32)))
  let t3 ← (do let x2 ← (do let x1 ← (raven_aget slots (idx.toNat : Int)); pure x1.node); pure (decide (x2 = (0 : UInt32))))
  if t3 then
    let t4 := (idx.toNat : Int)
    let t5 ← raven_aget slots t4
    slots := (← raven_aset slots t4 ({ tag := tag, node := node } : Slot))
    return (2, (some (k, slots)), slots, k)
  return (0, none, slots, k)

def put__loop0 (slots : (Array Slot)) (tag : UInt32) (node : UInt32) (n : UInt32) (k : UInt32) (_hi : UInt32) : Except RavenFault ((Option (UInt32 × (Array Slot))) × (Array Slot) × UInt32) :=
  let raven_mc : Nat := put__loop0_m slots tag node n k _hi
  do
    let mut slots := slots
    let mut k := k
    if !(decide (k < _hi)) then
      return (none, slots, k)
    let raven_mcur ← put__loop0_measure slots tag node n k _hi
    if raven_mcur < 0 then
      throw RavenFault.Measure_Negative
    let raven_tb ← put__loop0_body slots tag node n k _hi
    slots := raven_tb.2.2.1
    k := raven_tb.2.2.2
    if raven_tb.1 == 2 then
      return (raven_tb.2.1, slots, k)
    k := (k + (1 : UInt32))
    let raven_mr := put__loop0_measure slots tag node n k _hi
    let raven_okdec := match raven_mr with | .ok mn => decide (mn < raven_mcur) | .error _ => true
    if !raven_okdec then
      throw RavenFault.Measure_Not_Decreasing
    if h : put__loop0_m slots tag node n k _hi < raven_mc then
      put__loop0 slots tag node n k _hi
    else
      if (decide (k < _hi)) then
        match raven_mr with
        | .error e => throw e
        | .ok _ => throw RavenFault.Measure_Negative
      else
        return (none, slots, k)
termination_by put__loop0_m slots tag node n k _hi
decreasing_by all_goals exact h

-- probe.odin:41:1
-- fault site probe.odin:42:7: Len_In_Range (u32)
-- fault site probe.odin:45:6: Index_In_Bounds (Slot)
-- fault site probe.odin:46:4: Index_In_Bounds (u32)
def put (slots : (Array Slot)) (tag : UInt32) (node : UInt32) : Except RavenFault (UInt32 × (Array Slot)) := do
  let mut slots := slots
  let mut n : UInt32 ← (raven_len_u32 slots.size)
  let mut k : UInt32 := (0 : UInt32)
  let mut _hi : UInt32 := n
  let t6 ← put__loop0 slots tag node n k _hi
  slots := t6.2.1
  k := t6.2.2
  if let some raven_r := t6.1 then
    return raven_r
  return (n, slots)
-- proof obligation: a call of put does not fault
def put_no_fault (slots : (Array Slot)) (tag : UInt32) (node : UInt32) : Prop := (_root_.TomlProbe.put slots tag node).toBool = true

end TomlProbe
