-- raven-ir extract-lean (raven-ir/1 lean)
-- GENERATED from Odin source. Do not edit; regenerate with `raven-ir extract-lean`.
-- source: core/num
-- source-file: num.odin sha256=786a6597b8fc09f3cefbe0baae2fcbae2ae5db0fb8d7fb7fc5c855f1ffd53295
-- overflow-default: checked
-- fragment: advanced
-- check-invariants: false
-- body-sha256: ab5ed1b617ee021714c8c6e03bed77d66ea49057c758ce5665fe36bd8ea6fca6
set_option linter.unusedVariables false
namespace TomlNum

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

def raven_ofint_i16 (i : Int) : Int16 := Int16.ofInt i
def raven_add_i16 (a b : Int16) : Except RavenFault Int16 := if (-32768 : Int) ≤ a.toInt + b.toInt ∧ a.toInt + b.toInt ≤ 32767 then .ok (a + b) else .error .Overflow
def raven_sub_i16 (a b : Int16) : Except RavenFault Int16 := if (-32768 : Int) ≤ a.toInt - b.toInt ∧ a.toInt - b.toInt ≤ 32767 then .ok (a - b) else .error .Overflow
def raven_mul_i16 (a b : Int16) : Except RavenFault Int16 := if (-32768 : Int) ≤ a.toInt * b.toInt ∧ a.toInt * b.toInt ≤ 32767 then .ok (a * b) else .error .Overflow
def raven_ofint_u8 (i : Int) : UInt8 := UInt8.ofNat (i % 256).toNat
def raven_sub_u8 (a b : UInt8) : Except RavenFault UInt8 := if b.toNat ≤ a.toNat then .ok (a - b) else .error .Overflow
def raven_ofint_u64 (i : Int) : UInt64 := UInt64.ofNat (i % 18446744073709551616).toNat
def raven_add_u64 (a b : UInt64) : Except RavenFault UInt64 := if a.toNat + b.toNat < 18446744073709551616 then .ok (a + b) else .error .Overflow
def raven_sub_u64 (a b : UInt64) : Except RavenFault UInt64 := if b.toNat ≤ a.toNat then .ok (a - b) else .error .Overflow
def raven_mul_u64 (a b : UInt64) : Except RavenFault UInt64 := if a.toNat * b.toNat < 18446744073709551616 then .ok (a * b) else .error .Overflow
def raven_div_u64 (a b : UInt64) : Except RavenFault UInt64 := if b = 0 then .error .Div_By_Zero else .ok (a / b)
def raven_len_u64 (n : Nat) : Except RavenFault UInt64 := if n ≤ 18446744073709551615 then .ok (UInt64.ofNat n) else .error .Len_Overflow
def raven_aget {α : Type} (v : Array α) (i : Int) : Except RavenFault α :=
  if h : 0 ≤ i ∧ i < (v.size : Int) then .ok (v[i.toNat]'(by omega)) else .error .Index_OOB

-- num.odin:3:1
inductive Status where
  | Ok
  | Overflow
  | Bad_Digit
  deriving Repr, DecidableEq, Inhabited
def Status.value : Status → Int
  | Status.Ok => 0
  | Status.Overflow => 1
  | Status.Bad_Digit => 2

-- num.odin:77:1
inductive Time_Error where
  | None
  | Hour
  | Minute
  | Second
  deriving Repr, DecidableEq, Inhabited
def Time_Error.value : Time_Error → Int
  | Time_Error.None => 0
  | Time_Error.Hour => 1
  | Time_Error.Minute => 2
  | Time_Error.Second => 3

-- num.odin:9:1
structure Acc where
  u_value : UInt64
  status : Status
  deriving Repr, DecidableEq, Inhabited

-- num.odin:15:1
-- overflow mode: checked (arithmetic that leaves the type range faults with Overflow)
-- fault site num.odin:16:13: Div_Nonzero (u64)
-- fault site num.odin:16:14: No_Overflow (u64)
-- fault site num.odin:19:21: No_Overflow (u64)
-- fault site num.odin:19:21: No_Overflow (u64)
def push_digit (u_value : UInt64) (base : UInt64) (digit : UInt64) (limit : UInt64) : Except RavenFault Acc := do
  let t3 ← (do let x2 ← (do let x1 ← (raven_sub_u64 limit digit); (raven_div_u64 x1 base)); pure (decide (u_value > x2)))
  if t3 then
    return ({ u_value := u_value, status := Status.Overflow } : Acc)
  let t6 ← (do let x5 ← (do let x4 ← (raven_mul_u64 u_value base); (raven_add_u64 x4 digit)); pure ({ u_value := x5, status := Status.Ok } : Acc))
  return t6
-- proof obligation: a call of push_digit does not fault
def push_digit_no_fault (u_value : UInt64) (base : UInt64) (digit : UInt64) (limit : UInt64) : Prop := (_root_.TomlNum.push_digit u_value base digit limit).toBool = true

-- num.odin:23:1
-- overflow mode: checked (arithmetic that leaves the type range faults with Overflow)
-- fault site num.odin:25:10: No_Overflow (u8)
-- fault site num.odin:28:10: No_Overflow (u8)
-- fault site num.odin:31:10: No_Overflow (u8)
def digit_of (b : UInt8) : Except RavenFault UInt8 := do
  if ((decide (b ≥ (48 : UInt8))) && (decide (b ≤ (57 : UInt8)))) then
    let t1 ← (raven_sub_u8 b (48 : UInt8))
    return t1
  if ((decide (b ≥ (65 : UInt8))) && (decide (b ≤ (70 : UInt8)))) then
    let t2 ← (raven_sub_u8 b (55 : UInt8))
    return t2
  if ((decide (b ≥ (97 : UInt8))) && (decide (b ≤ (102 : UInt8)))) then
    let t3 ← (raven_sub_u8 b (87 : UInt8))
    return t3
  return (16 : UInt8)
-- proof obligation: a call of digit_of does not fault
def digit_of_no_fault (b : UInt8) : Prop := (_root_.TomlNum.digit_of b).toBool = true

def digits__loop0_measure (s : (Array UInt8)) (base : UInt64) (limit : UInt64) (u_value : UInt64) (k : UInt64) (_hi : UInt64) : Except RavenFault Int := pure ((_hi.toNat : Int) - (k.toNat : Int))
def digits__loop0_m (s : (Array UInt8)) (base : UInt64) (limit : UInt64) (u_value : UInt64) (k : UInt64) (_hi : UInt64) : Nat := match digits__loop0_measure s base limit u_value k _hi with | .ok v => v.toNat | .error _ => 0

def digits__loop0_body (s : (Array UInt8)) (base : UInt64) (limit : UInt64) (u_value : UInt64) (k : UInt64) (_hi : UInt64) : Except RavenFault (Nat × (Option Acc) × UInt64 × UInt64) := do
  let mut u_value := u_value
  let mut k := k
  let t2 ← (do let x1 ← (raven_aget s (k.toNat : Int)); pure (decide (x1 = (95 : UInt8))))
  if t2 then
    return (0, none, u_value, k)
  let mut d : UInt64 ← (do let x4 ← (do let x3 ← (raven_aget s (k.toNat : Int)); (_root_.TomlNum.digit_of x3)); pure (raven_ofint_u64 (x4.toNat : Int)))
  if (decide (d ≥ base)) then
    return (2, (some ({ u_value := u_value, status := Status.Bad_Digit } : Acc)), u_value, k)
  let mut acc : Acc ← (_root_.TomlNum.push_digit u_value base d limit)
  if (decide (acc.status ≠ Status.Ok)) then
    return (2, (some acc), u_value, k)
  u_value := acc.u_value
  return (0, none, u_value, k)

def digits__loop0 (s : (Array UInt8)) (base : UInt64) (limit : UInt64) (u_value : UInt64) (k : UInt64) (_hi : UInt64) : Except RavenFault ((Option Acc) × UInt64 × UInt64) :=
  let raven_mc : Nat := digits__loop0_m s base limit u_value k _hi
  do
    let mut u_value := u_value
    let mut k := k
    if !(decide (k < _hi)) then
      return (none, u_value, k)
    let raven_mcur ← digits__loop0_measure s base limit u_value k _hi
    if raven_mcur < 0 then
      throw RavenFault.Measure_Negative
    let raven_tb ← digits__loop0_body s base limit u_value k _hi
    u_value := raven_tb.2.2.1
    k := raven_tb.2.2.2
    if raven_tb.1 == 2 then
      return (raven_tb.2.1, u_value, k)
    k := (k + (1 : UInt64))
    let raven_mr := digits__loop0_measure s base limit u_value k _hi
    let raven_okdec := match raven_mr with | .ok mn => decide (mn < raven_mcur) | .error _ => true
    if !raven_okdec then
      throw RavenFault.Measure_Not_Decreasing
    if h : digits__loop0_m s base limit u_value k _hi < raven_mc then
      digits__loop0 s base limit u_value k _hi
    else
      if (decide (k < _hi)) then
        match raven_mr with
        | .error e => throw e
        | .ok _ => throw RavenFault.Measure_Negative
      else
        return (none, u_value, k)
termination_by digits__loop0_m s base limit u_value k _hi
decreasing_by all_goals exact h

-- num.odin:37:1
-- overflow mode: checked (arithmetic that leaves the type range faults with Overflow)
-- fault site num.odin:39:7: Len_In_Range (u64)
-- fault site num.odin:41:6: Index_In_Bounds (u8)
-- fault site num.odin:44:21: Index_In_Bounds (u8)
def digits (s : (Array UInt8)) (u_from : UInt64) (base : UInt64) (limit : UInt64) : Except RavenFault Acc := do
  let mut u_value : UInt64 := (0 : UInt64)
  let mut n : UInt64 ← (raven_len_u64 s.size)
  let mut k : UInt64 := u_from
  let mut _hi : UInt64 := n
  let t5 ← digits__loop0 s base limit u_value k _hi
  u_value := t5.2.1
  k := t5.2.2
  if let some raven_r := t5.1 then
    return raven_r
  return ({ u_value := u_value, status := Status.Ok } : Acc)
-- proof obligation: a call of digits does not fault
def digits_no_fault (s : (Array UInt8)) (u_from : UInt64) (base : UInt64) (limit : UInt64) : Prop := (_root_.TomlNum.digits s u_from base limit).toBool = true

-- num.odin:57:1
-- overflow mode: checked (arithmetic that leaves the type range faults with Overflow)
-- fault site num.odin:58:10: Div_Nonzero (u16)
-- fault site num.odin:58:24: Div_Nonzero (u16)
-- fault site num.odin:58:41: Div_Nonzero (u16)
def is_leap_year (y : UInt16) : Except RavenFault Bool := do
  return (((decide ((y % (4 : UInt16)) = (0 : UInt16))) && (decide ((y % (100 : UInt16)) ≠ (0 : UInt16)))) || (decide ((y % (400 : UInt16)) = (0 : UInt16))))
-- proof obligation: a call of is_leap_year does not fault
def is_leap_year_no_fault (y : UInt16) : Prop := (_root_.TomlNum.is_leap_year y).toBool = true

-- num.odin:61:1
-- overflow mode: checked (arithmetic that leaves the type range faults with Overflow)
def days_in_month (y : UInt16) (m : UInt8) : Except RavenFault UInt8 := do
  if decide (m = (1 : UInt8)) || decide (m = (3 : UInt8)) || decide (m = (5 : UInt8)) || decide (m = (7 : UInt8)) || decide (m = (8 : UInt8)) || decide (m = (10 : UInt8)) || decide (m = (12 : UInt8)) then
    return (31 : UInt8)
  else if decide (m = (4 : UInt8)) || decide (m = (6 : UInt8)) || decide (m = (9 : UInt8)) || decide (m = (11 : UInt8)) then
    return (30 : UInt8)
  else if decide (m = (2 : UInt8)) then
    let t1 ← (_root_.TomlNum.is_leap_year y)
    if t1 then
      return (29 : UInt8)
    return (28 : UInt8)
  else
    return (0 : UInt8)
-- proof obligation: a call of days_in_month does not fault
def days_in_month_no_fault (y : UInt16) (m : UInt8) : Prop := (_root_.TomlNum.days_in_month y m).toBool = true

-- num.odin:85:1
-- overflow mode: checked (arithmetic that leaves the type range faults with Overflow)
def time_error (hour : UInt8) (minute : UInt8) (second : UInt8) : Except RavenFault Time_Error := do
  if (decide (hour > (23 : UInt8))) then
    return Time_Error.Hour
  if (decide (minute > (59 : UInt8))) then
    return Time_Error.Minute
  if (decide (second > (60 : UInt8))) then
    return Time_Error.Second
  return Time_Error.None
-- proof obligation: a call of time_error does not fault
def time_error_no_fault (hour : UInt8) (minute : UInt8) (second : UInt8) : Prop := (_root_.TomlNum.time_error hour minute second).toBool = true

-- num.odin:98:1
-- overflow mode: checked (arithmetic that leaves the type range faults with Overflow)
def offset_ok (hour : UInt8) (minute : UInt8) : Except RavenFault Bool := do
  return ((decide (hour ≤ (23 : UInt8))) && (decide (minute ≤ (59 : UInt8))))
-- proof obligation: a call of offset_ok does not fault
def offset_ok_no_fault (hour : UInt8) (minute : UInt8) : Prop := (_root_.TomlNum.offset_ok hour minute).toBool = true

-- num.odin:103:1
-- overflow mode: checked (arithmetic that leaves the type range faults with Overflow)
-- fault site num.odin:104:11: No_Overflow (i16)
-- fault site num.odin:104:11: No_Overflow (i16)
-- fault site num.odin:106:10: No_Overflow (i16)
def offset_minutes (negative : Bool) (hour : UInt8) (minute : UInt8) : Except RavenFault Int16 := do
  let mut total : Int16 ← (do let x1 ← (raven_mul_i16 (raven_ofint_i16 (hour.toNat : Int)) (60 : Int16)); (raven_add_i16 x1 (raven_ofint_i16 (minute.toNat : Int))))
  if negative then
    let t2 ← (raven_sub_i16 (0 : Int16) total)
    return t2
  return total
-- proof obligation: a call of offset_minutes does not fault
def offset_minutes_no_fault (negative : Bool) (hour : UInt8) (minute : UInt8) : Prop := (_root_.TomlNum.offset_minutes negative hour minute).toBool = true

end TomlNum
