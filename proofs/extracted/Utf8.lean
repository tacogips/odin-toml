-- raven-ir extract-lean (raven-ir/1 lean)
-- GENERATED from Odin source. Do not edit; regenerate with `raven-ir extract-lean`.
-- source: core/utf8
-- source-file: utf8.odin sha256=6ab25990f799a1753179eb38c3ed6861a7386094fd00426699bdec2bd8acdba5
-- overflow-default: checked
-- fragment: advanced
-- check-invariants: false
-- body-sha256: 8acd2b1d07d3b86557fc9804372d20fff2a52b9f83d22afb98f095b04d3d9363
set_option linter.unusedVariables false
namespace TomlUtf8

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

def raven_ofint_u8 (i : Int) : UInt8 := UInt8.ofNat (i % 256).toNat
def raven_ofint_u32 (i : Int) : UInt32 := UInt32.ofNat (i % 4294967296).toNat
def raven_add_u32 (a b : UInt32) : Except RavenFault UInt32 := if a.toNat + b.toNat < 4294967296 then .ok (a + b) else .error .Overflow

-- utf8.odin:3:1
structure Encoded where
  bytes : (Vector UInt8 4)
  len : UInt8
  deriving Repr, DecidableEq, Inhabited

-- utf8.odin:9:1
-- overflow mode: checked (arithmetic that leaves the type range faults with Overflow)
def is_scalar (cp : UInt32) : Except RavenFault Bool := do
  return ((decide (cp < (55296 : UInt32))) || ((decide (cp > (57343 : UInt32))) && (decide (cp ≤ (1114111 : UInt32)))))
-- proof obligation: a call of is_scalar does not fault
def is_scalar_no_fault (cp : UInt32) : Prop := (_root_.TomlUtf8.is_scalar cp).toBool = true

-- utf8.odin:13:1
-- overflow mode: checked (arithmetic that leaves the type range faults with Overflow)
-- fault site utf8.odin:18:35: No_Overflow (u32)
-- fault site utf8.odin:18:42: Div_Nonzero (u32)
-- fault site utf8.odin:18:55: No_Overflow (u32)
-- fault site utf8.odin:18:62: Div_Nonzero (u32)
-- fault site utf8.odin:21:35: No_Overflow (u32)
-- fault site utf8.odin:21:42: Div_Nonzero (u32)
-- fault site utf8.odin:21:57: No_Overflow (u32)
-- fault site utf8.odin:21:64: Div_Nonzero (u32)
-- fault site utf8.odin:21:64: Div_Nonzero (u32)
-- fault site utf8.odin:21:82: No_Overflow (u32)
-- fault site utf8.odin:21:89: Div_Nonzero (u32)
-- fault site utf8.odin:23:34: No_Overflow (u32)
-- fault site utf8.odin:23:41: Div_Nonzero (u32)
-- fault site utf8.odin:23:58: No_Overflow (u32)
-- fault site utf8.odin:23:65: Div_Nonzero (u32)
-- fault site utf8.odin:23:65: Div_Nonzero (u32)
-- fault site utf8.odin:23:85: No_Overflow (u32)
-- fault site utf8.odin:23:92: Div_Nonzero (u32)
-- fault site utf8.odin:23:92: Div_Nonzero (u32)
-- fault site utf8.odin:23:110: No_Overflow (u32)
-- fault site utf8.odin:23:117: Div_Nonzero (u32)
def encode (cp : UInt32) : Except RavenFault Encoded := do
  if (decide (cp < (128 : UInt32))) then
    return ({ bytes := (#v[(raven_ofint_u8 (cp.toNat : Int)), (0 : UInt8), (0 : UInt8), (0 : UInt8)] : (Vector UInt8 4)), len := (1 : UInt8) } : Encoded)
  if (decide (cp < (2048 : UInt32))) then
    let t6 ← (do let x5 ← (do let x3 ← (do let x1 ← (raven_add_u32 (192 : UInt32) (cp / (64 : UInt32))); pure (raven_ofint_u8 (x1.toNat : Int))); let x4 ← (do let x2 ← (raven_add_u32 (128 : UInt32) (cp % (64 : UInt32))); pure (raven_ofint_u8 (x2.toNat : Int))); pure (#v[x3, x4, (0 : UInt8), (0 : UInt8)] : (Vector UInt8 4))); pure ({ bytes := x5, len := (2 : UInt8) } : Encoded))
    return t6
  if (decide (cp < (65536 : UInt32))) then
    let t14 ← (do let x13 ← (do let x10 ← (do let x7 ← (raven_add_u32 (224 : UInt32) (cp / (4096 : UInt32))); pure (raven_ofint_u8 (x7.toNat : Int))); let x11 ← (do let x8 ← (raven_add_u32 (128 : UInt32) ((cp / (64 : UInt32)) % (64 : UInt32))); pure (raven_ofint_u8 (x8.toNat : Int))); let x12 ← (do let x9 ← (raven_add_u32 (128 : UInt32) (cp % (64 : UInt32))); pure (raven_ofint_u8 (x9.toNat : Int))); pure (#v[x10, x11, x12, (0 : UInt8)] : (Vector UInt8 4))); pure ({ bytes := x13, len := (3 : UInt8) } : Encoded))
    return t14
  let t24 ← (do let x23 ← (do let x19 ← (do let x15 ← (raven_add_u32 (240 : UInt32) (cp / (262144 : UInt32))); pure (raven_ofint_u8 (x15.toNat : Int))); let x20 ← (do let x16 ← (raven_add_u32 (128 : UInt32) ((cp / (4096 : UInt32)) % (64 : UInt32))); pure (raven_ofint_u8 (x16.toNat : Int))); let x21 ← (do let x17 ← (raven_add_u32 (128 : UInt32) ((cp / (64 : UInt32)) % (64 : UInt32))); pure (raven_ofint_u8 (x17.toNat : Int))); let x22 ← (do let x18 ← (raven_add_u32 (128 : UInt32) (cp % (64 : UInt32))); pure (raven_ofint_u8 (x18.toNat : Int))); pure (#v[x19, x20, x21, x22] : (Vector UInt8 4))); pure ({ bytes := x23, len := (4 : UInt8) } : Encoded))
  return t24
-- proof obligation: a call of encode does not fault
def encode_no_fault (cp : UInt32) : Prop := (_root_.TomlUtf8.encode cp).toBool = true

end TomlUtf8
