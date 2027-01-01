import proofs.extracted.Num

namespace TomlNum


/-- The sum is exact, and overflow is reported exactly if the true value is above the limit. -/
theorem push_digit_spec (value base digit limit : UInt64)
    (hb : 0 < base.toNat) (hd : digit.toNat ≤ limit.toNat) :
    push_digit value base digit limit = .ok
      (if value.toNat * base.toNat + digit.toNat ≤ limit.toNat
       then { u_value := value * base + digit, status := .Ok }
       else { u_value := value, status := .Overflow }) := by
  have hl := UInt64.toNat_lt limit
  have hsub : (limit - digit).toNat = limit.toNat - digit.toNat :=
    UInt64.toNat_sub_of_le _ _ (by rw [UInt64.le_iff_toNat_le]; exact hd)
  have hb0 : ¬ base = 0 := by intro h; subst h; simp at hb
  have hdiv : (value > (limit - digit) / base) ↔
      ¬ (value.toNat * base.toNat + digit.toNat ≤ limit.toNat) := by
    rw [gt_iff_lt, UInt64.lt_iff_toNat_lt, UInt64.toNat_div, hsub,
      Nat.div_lt_iff_lt_mul hb]
    omega
  have h1 : raven_sub_u64 limit digit = .ok (limit - digit) := by simp [raven_sub_u64, hd]
  have h2 : raven_div_u64 (limit - digit) base = .ok ((limit - digit) / base) := by
    simp [raven_div_u64, hb0]
  by_cases h : value.toNat * base.toNat + digit.toNat ≤ limit.toNat
  · have hn : ¬ value > (limit - digit) / base := by rw [hdiv]; exact fun k => k h
    have hm : value.toNat * base.toNat < 18446744073709551616 := by omega
    have hmul : (value * base).toNat = value.toNat * base.toNat := by
      rw [UInt64.toNat_mul]; exact Nat.mod_eq_of_lt hm
    have ha : (value * base).toNat + digit.toNat < 18446744073709551616 := by rw [hmul]; omega
    have h3 : raven_mul_u64 value base = .ok (value * base) := by
      unfold raven_mul_u64; exact ite_eq_left hm
    have h4 : raven_add_u64 (value * base) digit = .ok (value * base + digit) := by
      unfold raven_add_u64; exact ite_eq_left ha
    unfold push_digit
    simp only [h1, h2, h3, h4, hn, h, decide_false, ite_true, ite_false, Bool.false_eq_true, bind, Except.bind, pure, Except.pure]
  · have hn : value > (limit - digit) / base := by rw [hdiv]; exact h
    unfold push_digit
    simp only [h1, h2, hn, h, decide_true, ite_true, ite_false, bind, Except.bind, pure, Except.pure]

def specLeap (y : Nat) : Bool := (y % 4 == 0 && y % 100 != 0) || y % 400 == 0

def specDays (y m : Nat) : Nat :=
  match m with
  | 1 | 3 | 5 | 7 | 8 | 10 | 12 => 31
  | 4 | 6 | 9 | 11 => 30
  | 2 => if specLeap y then 29 else 28
  | _ => 0

/-- A year is a leap year exactly by the Gregorian rule. -/
theorem is_leap_year_spec (y : UInt16) : is_leap_year y = .ok (specLeap y.toNat) := by
  unfold is_leap_year specLeap
  simp [UInt16.toNat_inj.symm, UInt16.toNat_mod, pure, Except.pure, bne, Bool.beq_eq_decide_eq]

set_option maxRecDepth 100000 in
/-- For every year and month number the days are those of the calendar; 0 for a month that does not exist. -/
theorem days_in_month_spec (y : UInt16) (m : UInt8) :
    days_in_month y m = .ok (UInt8.ofNat (specDays y.toNat m.toNat)) := by
  have hleap := is_leap_year_spec y
  have hm : ∀ m : Fin 256, ∀ b : Bool,
      (if decide (UInt8.ofNat m = 1) || decide (UInt8.ofNat m = 3) || decide (UInt8.ofNat m = 5) || decide (UInt8.ofNat m = 7) || decide (UInt8.ofNat m = 8) || decide (UInt8.ofNat m = 10) || decide (UInt8.ofNat m = 12) then 31
          else if decide (UInt8.ofNat m = 4) || decide (UInt8.ofNat m = 6) || decide (UInt8.ofNat m = 9) || decide (UInt8.ofNat m = 11) then 30
          else if decide (UInt8.ofNat m = 2) then (if b then 29 else 28) else 0 : UInt8)
      = UInt8.ofNat (match m.val with
        | 1 | 3 | 5 | 7 | 8 | 10 | 12 => 31 | 4 | 6 | 9 | 11 => 30 | 2 => if b then 29 else 28 | _ => 0) := by
    decide
  have h := hm ⟨m.toNat, UInt8.toNat_lt m⟩ (specLeap y.toNat)
  have hmm : UInt8.ofNat m.toNat = m := UInt8.ofNat_toNat
  simp only [hmm] at h
  unfold days_in_month specDays
  rw [hleap]
  simp only [bind, Except.bind, pure, Except.pure] at h ⊢
  rw [← h]
  cases specLeap y.toNat <;> (repeat' split) <;> simp_all

/-- Without 100- and 400-year rules the calendar repeats after 4 years; with them after 400. -/
theorem leap_period (y : Nat) : specLeap (y + 400) = specLeap y := by
  unfold specLeap
  rw [show (y + 400) % 4 = y % 4 by omega, show (y + 400) % 100 = y % 100 by omega, show (y + 400) % 400 = y % 400 by omega]

def dayCount (y m : Nat) : Nat :=
  match days_in_month (UInt16.ofNat y) (UInt8.ofNat m) with
  | .ok d => d.toNat
  | .error _ => 0


private theorem dayCount_eq (y m : Nat) (hy : y < 65536) (hm : m < 256) : dayCount y m = specDays y m := by
  unfold dayCount
  rw [days_in_month_spec]
  have e1 : (UInt16.ofNat y).toNat = y := by rw [UInt16.toNat_ofNat']; omega
  have e2 : (UInt8.ofNat m).toNat = m := by rw [UInt8.toNat_ofNat']; omega
  have hd : specDays y m < 256 := by unfold specDays; (repeat' split) <;> omega
  simp only [e1, e2, UInt8.toNat_ofNat']; omega

/-- Days of the year `y`, from the shipped procedure. -/
def yearDays (y : Nat) : Nat :=
  dayCount y 1 + dayCount y 2 + dayCount y 3 + dayCount y 4 + dayCount y 5 + dayCount y 6 +
  dayCount y 7 + dayCount y 8 + dayCount y 9 + dayCount y 10 + dayCount y 11 + dayCount y 12

theorem year_days (y : Nat) (hy : y < 65536) : yearDays y = if specLeap y then 366 else 365 := by
  unfold yearDays
  simp only [dayCount_eq y _ hy (by omega : 1 < 256), dayCount_eq y _ hy (by omega : 2 < 256), dayCount_eq y _ hy (by omega : 3 < 256),
    dayCount_eq y _ hy (by omega : 4 < 256), dayCount_eq y _ hy (by omega : 5 < 256), dayCount_eq y _ hy (by omega : 6 < 256),
    dayCount_eq y _ hy (by omega : 7 < 256), dayCount_eq y _ hy (by omega : 8 < 256), dayCount_eq y _ hy (by omega : 9 < 256),
    dayCount_eq y _ hy (by omega : 10 < 256), dayCount_eq y _ hy (by omega : 11 < 256), dayCount_eq y _ hy (by omega : 12 < 256), specDays]
  cases specLeap y <;> rfl

def sum : Nat → (Nat → Nat) → Nat
  | 0, _ => 0
  | n + 1, f => sum n f + f n

theorem sum_congr (n : Nat) (f g : Nat → Nat) (h : ∀ i, i < n → f i = g i) : sum n f = sum n g := by
  induction n with
  | zero => rfl
  | succ n ih => simp only [sum]; rw [ih (fun i hi => h i (by omega)), h n (by omega)]

set_option maxRecDepth 100000 in
/-- The Gregorian cycle, said without the leap rule: each of the cycles of 400 years from year 0 on has
146,097 days in the shipped procedure, which is a whole number of weeks. -/
theorem days_cycle (c : Nat) (hc : c < 163) :
    sum 400 (fun y => yearDays (400 * c + y)) = 146097 ∧ 146097 % 7 = 0 := by
  refine ⟨?_, by decide⟩
  have per : ∀ c y, specLeap (400 * c + y) = specLeap y := by
    intro c y; unfold specLeap
    rw [show (400 * c + y) % 4 = y % 4 by omega, show (400 * c + y) % 100 = y % 100 by omega,
      show (400 * c + y) % 400 = y % 400 by omega]
  rw [sum_congr 400 _ (fun y => if specLeap y then 366 else 365)
    (fun i hi => by rw [year_days _ (by omega), per])]
  decide +kernel

private theorem all_bytes {P : UInt8 → Prop} (h : ∀ n : Fin 256, P (UInt8.ofNat n.val)) (b : UInt8) : P b := by
  have := h ⟨b.toNat, UInt8.toNat_lt b⟩
  simpa using this

private instance {α : Type} [DecidableEq α] : DecidableEq (Except RavenFault α)
  | .ok a, .ok b => if h : a = b then isTrue (h ▸ rfl) else isFalse (fun e => h (Except.ok.inj e))
  | .error a, .error b => if h : a = b then isTrue (h ▸ rfl) else isFalse (fun e => h (Except.error.inj e))
  | .ok _, .error _ => isFalse nofun
  | .error _, .ok _ => isFalse nofun

/-- ASCII "0123456789ABCDEF" and "0123456789abcdef". -/
def upper : List Nat := [48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 65, 66, 67, 68, 69, 70]
def lower : List Nat := [48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 97, 98, 99, 100, 101, 102]

/-- The place of the byte in one of the two rows; 16 if it is in none. -/
def digitOf (b : Nat) : Nat := min (upper.idxOf b) (lower.idxOf b)

set_option maxRecDepth 100000 in
/-- For all 256 bytes. -/
theorem digit_of_spec (b : UInt8) : digit_of b = .ok (UInt8.ofNat (digitOf b.toNat)) := by
  refine all_bytes (P := fun b => digit_of b = .ok (UInt8.ofNat (digitOf b.toNat))) ?_ b
  unfold digit_of digitOf upper lower; simp only [pure, Except.pure]; decide +kernel

private theorem digitOf_le (b : Nat) : digitOf b ≤ 16 := by
  have h : upper.idxOf b ≤ upper.length := List.idxOf_le_length
  have : upper.length = 16 := rfl
  unfold digitOf; omega

def get (s : Array UInt8) (i : Nat) : Nat := (s.getD i 0).toNat

/-- The number which the `n` bytes from `a` on write in base `b`, `_` (95) left out. -/
def value (s : Array UInt8) (b a : Nat) : Nat → Nat
  | 0 => 0
  | n + 1 => if get s (a + n) = 95 then value s b a n else value s b a n * b + digitOf (get s (a + n))

/-- Each of these bytes is `_` or a digit of base `b`. -/
def AllDigits (s : Array UInt8) (b a n : Nat) : Prop :=
  ∀ i, i < n → get s (a + i) = 95 ∨ digitOf (get s (a + i)) < b

private theorem value_mono (s : Array UInt8) (b a n m : Nat) (hb : 1 ≤ b) (h : n ≤ m) : value s b a n ≤ value s b a m := by
  induction m with
  | zero => have : n = 0 := by omega
            subst this; exact Nat.le_refl _
  | succ m ih =>
    by_cases hn : n = m + 1
    · subst hn; exact Nat.le_refl _
    · refine Nat.le_trans (ih (by omega)) ?_
      show _ ≤ if _ then _ else _
      split
      · exact Nat.le_refl _
      · exact Nat.le_trans (Nat.le_mul_of_pos_right _ hb) (Nat.le_add_right _ _)

private theorem succ_toNat (k n : UInt64) (h : k < n) : (k + 1).toNat = k.toNat + 1 := by
  have := UInt64.toNat_lt n
  have := UInt64.lt_iff_toNat_lt.mp h
  rw [UInt64.toNat_add]; exact Nat.mod_eq_of_lt (show k.toNat + 1 < 2 ^ 64 by omega)

private theorem dg_go (s : Array UInt8) (b l v v' k hi : UInt64) (h : k < hi)
    (hb : digits__loop0_body s b l v k hi = .ok (0, none, v', k)) :
    digits__loop0 s b l v k hi = digits__loop0 s b l v' (k + 1) hi := by
  have hk1 := succ_toNat k hi h
  have hlt := UInt64.lt_iff_toNat_lt.mp h
  have hmeas : ∀ v k : UInt64, digits__loop0_measure s b l v k hi
      = .ok ((hi.toNat : Int) - (k.toNat : Int)) := fun _ _ => rfl
  have hnn : ¬ ((hi.toNat : Int) - (k.toNat : Int) < 0) := by omega
  have hdec : (hi.toNat : Int) - ((k + 1).toNat : Int) < (hi.toNat : Int) - (k.toNat : Int) := by rw [hk1]; omega
  have hm : ∀ j₁ j₂, digits__loop0_m s b l j₁ (k + 1) hi < digits__loop0_m s b l j₂ k hi := by
    intro _ _; unfold digits__loop0_m; simp only [hmeas]; rw [hk1]; omega
  rw [digits__loop0]
  simp [-UInt64.toNat_add, h, hmeas, hnn, hb, hdec, hm, bind, Except.bind]

private theorem dg_ret (s : Array UInt8) (b l v k hi : UInt64) (r : Acc) (h : k < hi)
    (hb : digits__loop0_body s b l v k hi = .ok (2, some r, v, k)) :
    digits__loop0 s b l v k hi = .ok (some r, v, k) := by
  have hlt := UInt64.lt_iff_toNat_lt.mp h
  have hmeas : digits__loop0_measure s b l v k hi = .ok ((hi.toNat : Int) - (k.toNat : Int)) := rfl
  have hnn : ¬ ((hi.toNat : Int) - (k.toNat : Int) < 0) := by omega
  rw [digits__loop0]
  simp [h, hmeas, hnn, hb, bind, Except.bind, pure, Except.pure]

/-- What a result says about the `n` bytes from `a` on. -/
def Says (s : Array UInt8) (b l a n : Nat) (r : Acc) : Prop :=
  match r.status with
  | .Ok => AllDigits s b a n ∧ r.u_value.toNat = value s b a n ∧ value s b a n ≤ l
  | .Overflow => ∃ m, m ≤ n ∧ AllDigits s b a m ∧ l < value s b a m
  | .Bad_Digit => ∃ m, m < n ∧ AllDigits s b a m ∧ value s b a m ≤ l ∧ get s (a + m) ≠ 95 ∧ b ≤ digitOf (get s (a + m))

private theorem dg_loop (s : Array UInt8) (b l start hi : UInt64) (hh : hi.toNat = s.size)
    (hb : 2 ≤ b.toNat ∧ b.toNat ≤ 16) (hl : 15 ≤ l.toNat) :
    ∀ (rem : Nat) (v k : UInt64), hi.toNat - k.toNat = rem → start.toNat ≤ k.toNat → k.toNat ≤ hi.toNat →
      AllDigits s b.toNat start.toNat (k.toNat - start.toNat) →
      v.toNat = value s b.toNat start.toNat (k.toNat - start.toNat) → v.toNat ≤ l.toNat →
      (∃ r v' k', digits__loop0 s b l v k hi = .ok (some r, v', k') ∧ r.status ≠ .Ok ∧
        Says s b.toNat l.toNat start.toNat (hi.toNat - start.toNat) r) ∨
      (∃ v' k', digits__loop0 s b l v k hi = .ok (none, v', k') ∧
        Says s b.toNat l.toNat start.toNat (hi.toNat - start.toNat) { u_value := v', status := .Ok }) := by
  intro rem
  induction rem with
  | zero =>
    intro v k hrem hsk hk hall hv hvl
    have hlt : ¬ k < hi := by rw [UInt64.lt_iff_toNat_lt]; omega
    right; refine ⟨v, k, ?_, ?_⟩
    · rw [digits__loop0]; simp [hlt, pure, Except.pure]
    · have : k.toNat = hi.toNat := by omega
      rw [← this]; exact ⟨hall, hv, by omega⟩
  | succ rem ih =>
    intro v k hrem hsk hk hall hv hvl
    have hlt : k < hi := by rw [UInt64.lt_iff_toNat_lt]; omega
    have hk1 := succ_toNat k hi hlt
    have hget : raven_aget s (k.toNat : Int) = .ok (s.getD k.toNat 0) := by
      unfold raven_aget; simp [show k.toNat < s.size by omega]
    have hat : start.toNat + (k.toNat - start.toNat) = k.toNat := by omega
    have hsucc : (k + 1).toNat - start.toNat = (k.toNat - start.toNat) + 1 := by omega
    have hgn : get s k.toNat = (s.getD k.toNat 0).toNat := rfl
    generalize hc : s.getD k.toNat 0 = c at hget hgn
    have h95 : c = 95 ↔ get s k.toNat = 95 := by
      rw [hgn]; exact ⟨fun h => by rw [h]; rfl, fun h => UInt8.toNat_inj.mp h⟩
    by_cases hu : c = 95
    · have body : digits__loop0_body s b l v k hi = .ok (0, none, v, k) := by
        unfold digits__loop0_body; simp [hget, hu, bind, Except.bind, pure, Except.pure]
      rw [dg_go s b l v v k hi hlt body]
      refine ih v (k + 1) (by omega) (by omega) (by omega) ?_ ?_ hvl
      · rw [hsucc]; intro i hi'
        rcases Nat.lt_succ_iff_lt_or_eq.mp hi' with h | h
        · exact hall i h
        · subst h; rw [hat]; exact Or.inl (h95.mp hu)
      · rw [hsucc, value, hat, ite_eq_left (h95.mp hu)]; exact hv
    have hu' : get s k.toNat ≠ 95 := fun h => hu (h95.mpr h)
    have hle := digitOf_le c.toNat
    generalize hd : raven_ofint_u64 ((UInt8.ofNat (digitOf c.toNat)).toNat : Int) = d
    have hdn : d.toNat = digitOf c.toNat := by
      rw [← hd]; unfold raven_ofint_u64
      rw [UInt8.toNat_ofNat', UInt64.toNat_ofNat']; omega
    by_cases hbad : d ≥ b
    · have hbad' := UInt64.le_iff_toNat_le.mp hbad
      left
      have body : digits__loop0_body s b l v k hi = .ok (2, some { u_value := v, status := .Bad_Digit }, v, k) := by
        unfold digits__loop0_body
        simp only [hget, hu, digit_of_spec, hd, hbad, decide_true, decide_false, Bool.false_eq_true, ite_true, ite_false, bind, Except.bind, pure, Except.pure]
      refine ⟨_, v, k, dg_ret s b l v k hi _ hlt body, by simp, k.toNat - start.toNat, by omega, hall, by omega, ?_, ?_⟩
      · rw [hat]; exact hu'
      · rw [hat, hgn, ← hdn]; exact hbad'
    have hgood : d.toNat < b.toNat := by rw [ge_iff_le, UInt64.le_iff_toNat_le] at hbad; omega
    have hp := push_digit_spec v b d l (by omega) (by omega)
    have hval : value s b.toNat start.toNat (k.toNat - start.toNat + 1) = v.toNat * b.toNat + d.toNat := by
      rw [value, hat, ite_eq_right hu', ← hv, hgn, hdn]
    have hall' : AllDigits s b.toNat start.toNat (k.toNat - start.toNat + 1) := by
      intro i hi'
      rcases Nat.lt_succ_iff_lt_or_eq.mp hi' with h | h
      · exact hall i h
      · subst h; rw [hat, hgn, ← hdn]; exact Or.inr hgood
    by_cases hfit : v.toNat * b.toNat + d.toNat ≤ l.toNat
    · rw [ite_eq_left hfit] at hp
      have hL := UInt64.toNat_lt l
      have hvb : (v * b + d).toNat = v.toNat * b.toNat + d.toNat := by
        have h1 : (v * b).toNat = v.toNat * b.toNat := by rw [UInt64.toNat_mul]; exact Nat.mod_eq_of_lt (by omega)
        rw [UInt64.toNat_add, h1]; exact Nat.mod_eq_of_lt (by omega)
      have body : digits__loop0_body s b l v k hi = .ok (0, none, v * b + d, k) := by
        unfold digits__loop0_body
        simp only [hget, hu, digit_of_spec, hd, hbad, hp, decide_false, Bool.false_eq_true, ite_false, bind, Except.bind, pure, Except.pure]
        simp
      rw [dg_go s b l v _ k hi hlt body]
      exact ih _ (k + 1) (by omega) (by omega) (by omega) (by rw [hsucc]; exact hall') (by rw [hsucc, hval]; exact hvb) (by omega)
    · rw [ite_eq_right hfit] at hp
      left
      have body : digits__loop0_body s b l v k hi = .ok (2, some { u_value := v, status := .Overflow }, v, k) := by
        unfold digits__loop0_body
        simp only [hget, hu, digit_of_spec, hd, hbad, hp, decide_false, Bool.false_eq_true, ite_false, bind, Except.bind, pure, Except.pure]
        simp
      exact ⟨_, v, k, dg_ret s b l v k hi _ hlt body, by simp, k.toNat - start.toNat + 1, by omega, hall', by omega⟩

/-- `digits` never faults. Ok: all bytes are digits, and the value is exact and within the limit.
Overflow: the value of the digits up to some place is above the limit, so is that of all of them.
Bad_Digit: the first byte which is no digit of this base. -/
theorem digits_spec (s : Array UInt8) (start b l : UInt64) (hs : s.size < 18446744073709551616)
    (hf : start.toNat ≤ s.size) (hb : 2 ≤ b.toNat ∧ b.toNat ≤ 16) (hl : 15 ≤ l.toNat) :
    ∃ r, digits s start b l = .ok r ∧ Says s b.toNat l.toNat start.toNat (s.size - start.toNat) r := by
  have hn : (UInt64.ofNat s.size).toNat = s.size := by simp [UInt64.toNat_ofNat', hs]
  have hlen : raven_len_u64 s.size = .ok (UInt64.ofNat s.size) := by
    unfold raven_len_u64; simp [show s.size ≤ 18446744073709551615 by omega]
  have h := dg_loop s b l start (UInt64.ofNat s.size) hn hb hl _ 0 start rfl (Nat.le_refl _) (by omega)
    (by intro i hi; omega) (by simp [value]) (by simp)
  rw [hn] at h
  rcases h with ⟨r, v', k', heq, _, hr⟩ | ⟨v', k', heq, hr⟩
  · exact ⟨r, by unfold digits; simp [hlen, heq, bind, Except.bind, pure, Except.pure], hr⟩
  · exact ⟨_, by unfold digits; simp [hlen, heq, bind, Except.bind, pure, Except.pure], hr⟩

/-- Overflow is final: no later digit brings the value back below the limit. -/
theorem overflow_final (s : Array UInt8) (b l a n m : Nat) (hb : 1 ≤ b) (h : m ≤ n) (ho : l < value s b a m) :
    l < value s b a n := Nat.lt_of_lt_of_le ho (value_mono s b a m n hb h)

/-- The first part out of range, in the order hour, minute, second; 60 is allowed for a second only. -/
theorem time_error_spec (h m s : UInt8) :
    ∃ e, time_error h m s = .ok e ∧
      (e = .None ↔ h.toNat < 24 ∧ m.toNat < 60 ∧ s.toNat < 61) ∧ (e = .Hour ↔ 24 ≤ h.toNat) ∧
      (e = .Minute ↔ h.toNat < 24 ∧ 60 ≤ m.toNat) ∧ (e = .Second ↔ h.toNat < 24 ∧ m.toNat < 60 ∧ 61 ≤ s.toNat) := by
  have c : ∀ a b : UInt8, (a > b) ↔ b.toNat < a.toNat := fun a b => UInt8.lt_iff_toNat_lt
  have t1 : (23 : UInt8).toNat = 23 := rfl
  have t2 : (59 : UInt8).toNat = 59 := rfl
  have t3 : (60 : UInt8).toNat = 60 := rfl
  unfold time_error
  simp only [c, t1, t2, t3, pure, Except.pure, decide_eq_true_iff]
  split
  · exact ⟨.Hour, rfl, by simp; omega, by simp; omega, by simp; omega, by simp; omega⟩
  split
  · exact ⟨.Minute, rfl, by simp; omega, by simp; omega, by simp; omega, by simp; omega⟩
  split
  · exact ⟨.Second, rfl, by simp; omega, by simp; omega, by simp; omega, by simp; omega⟩
  · exact ⟨.None, rfl, by simp; omega, by simp; omega, by simp; omega, by simp; omega⟩

theorem offset_ok_spec (h m : UInt8) : offset_ok h m = .ok (decide (h.toNat < 24 ∧ m.toNat < 60)) := by
  unfold offset_ok
  simp only [pure, Except.pure, Except.ok.injEq, UInt8.le_iff_toNat_le, UInt8.reduceToNat]
  rw [Bool.eq_iff_iff]; simp; omega

/-- An accepted offset never overflows and lies within 23:59 on both sides. -/
theorem offset_minutes_spec (neg : Bool) (h m : UInt8) (hok : offset_ok h m = .ok true) :
    ∃ r, offset_minutes neg h m = .ok r ∧
      r.toInt = (if neg then -1 else 1) * ((h.toNat : Int) * 60 + m.toNat) ∧ -1439 ≤ r.toInt ∧ r.toInt ≤ 1439 := by
  rw [offset_ok_spec] at hok
  simp only [Except.ok.injEq, decide_eq_true_iff] at hok
  have red : ∀ x : Int, -32768 ≤ x → x ≤ 32767 → x.bmod 65536 = x := by
    intro x h1 h2; rw [Int.bmod_def]; split <;> omega
  have of : ∀ n : Nat, n < 100 → (raven_ofint_i16 (n : Int)).toInt = n := by
    intro n hn; unfold raven_ofint_i16; rw [Int16.toInt_ofInt]; exact red _ (by omega) (by omega)
  have hh := of h.toNat (by omega)
  have hm := of m.toNat (by omega)
  have t60 : (60 : Int16).toInt = 60 := rfl
  have m1 : raven_mul_i16 (raven_ofint_i16 (h.toNat : Int)) 60 = .ok (raven_ofint_i16 (h.toNat : Int) * 60) := by
    unfold raven_mul_i16; exact ite_eq_left (by rw [hh, t60]; omega)
  have v1 : (raven_ofint_i16 (h.toNat : Int) * 60).toInt = h.toNat * 60 := by
    rw [Int16.toInt_mul, hh, t60]; exact red _ (by omega) (by omega)
  have m2 : raven_add_i16 (raven_ofint_i16 (h.toNat : Int) * 60) (raven_ofint_i16 (m.toNat : Int))
      = .ok (raven_ofint_i16 (h.toNat : Int) * 60 + raven_ofint_i16 (m.toNat : Int)) := by
    unfold raven_add_i16; exact ite_eq_left (by rw [v1, hm]; omega)
  have v2 : (raven_ofint_i16 (h.toNat : Int) * 60 + raven_ofint_i16 (m.toNat : Int)).toInt = h.toNat * 60 + m.toNat := by
    rw [Int16.toInt_add, v1, hm]; exact red _ (by omega) (by omega)
  generalize raven_ofint_i16 (h.toNat : Int) * 60 + raven_ofint_i16 (m.toNat : Int) = t at m2 v2
  cases neg with
  | false =>
    exact ⟨t, by unfold offset_minutes; simp [m1, m2, bind, Except.bind, pure, Except.pure], by simp [v2], by omega, by omega⟩
  | true =>
    have t0 : (0 : Int16).toInt = 0 := rfl
    have m3 : raven_sub_i16 0 t = .ok (0 - t) := by unfold raven_sub_i16; exact ite_eq_left (by rw [t0, v2]; omega)
    have v3 : (0 - t).toInt = -(h.toNat * 60 + m.toNat) := by
      rw [Int16.toInt_sub, t0, v2, red _ (by omega) (by omega)]; omega
    exact ⟨0 - t, by unfold offset_minutes; simp only [m1, m2, m3, bind, Except.bind, pure, Except.pure, ite_true],
      by rw [v3]; simp, by omega, by omega⟩

/-- Values by calculation, so that a wrong step is refuted and not only left unproved. -/
theorem month_values : days_in_month 1900 0 = .ok 0 ∧ days_in_month 1900 13 = .ok 0 ∧ days_in_month 2000 12 = .ok 31 := by decide +kernel
theorem push_values : (push_digit 9 10 5 95).toOption.map (·.u_value) = some 95 := by decide +kernel
theorem push_full : (push_digit 9 10 6 95).toOption.map (·.status) = some .Overflow := by decide +kernel
theorem offset_values : (offset_minutes false 2 30).toOption.map (·.toInt) = some 150 := by decide +kernel

/-! Calls do not fault. `*_witness`: the conditions can be met. -/
theorem push_digit_safe (value base digit limit : UInt64) (hb : 0 < base.toNat) (hd : digit.toNat ≤ limit.toNat) :
    push_digit_no_fault value base digit limit := by
  unfold push_digit_no_fault; rw [push_digit_spec value base digit limit hb hd]; rfl
theorem push_digit_witness : ∃ (_ base digit limit : UInt64) (_ : 0 < base.toNat) (_ : digit.toNat ≤ limit.toNat), True :=
  ⟨0, 10, 5, 9, by decide, by decide, trivial⟩
theorem digit_of_safe (b : UInt8) : digit_of_no_fault b := by
  unfold digit_of_no_fault; rw [digit_of_spec]; rfl
theorem digits_safe (s : Array UInt8) (start b l : UInt64) (hs : s.size < 18446744073709551616)
    (hf : start.toNat ≤ s.size) (hb : 2 ≤ b.toNat ∧ b.toNat ≤ 16) (hl : 15 ≤ l.toNat) : digits_no_fault s start b l := by
  obtain ⟨r, h, _⟩ := digits_spec s start b l hs hf hb hl
  unfold digits_no_fault; rw [h]; rfl
theorem digits_witness : ∃ (s : Array UInt8) (start b l : UInt64) (_ : s.size < 18446744073709551616)
    (_ : start.toNat ≤ s.size) (_ : 2 ≤ b.toNat ∧ b.toNat ≤ 16) (_ : 15 ≤ l.toNat), True :=
  ⟨#[49], 0, 10, 99, by decide, by decide, by decide, by decide, trivial⟩
theorem is_leap_year_safe (y : UInt16) : is_leap_year_no_fault y := by
  unfold is_leap_year_no_fault; rw [is_leap_year_spec]; rfl
theorem days_in_month_safe (y : UInt16) (m : UInt8) : days_in_month_no_fault y m := by
  unfold days_in_month_no_fault; rw [days_in_month_spec]; rfl
theorem time_error_safe (h m s : UInt8) : time_error_no_fault h m s := by
  obtain ⟨e, he, _⟩ := time_error_spec h m s
  unfold time_error_no_fault; rw [he]; rfl
theorem offset_ok_safe (h m : UInt8) : offset_ok_no_fault h m := by
  unfold offset_ok_no_fault; rw [offset_ok_spec]; rfl
theorem offset_minutes_safe (neg : Bool) (h m : UInt8) (hok : offset_ok h m = .ok true) : offset_minutes_no_fault neg h m := by
  obtain ⟨r, hr, _⟩ := offset_minutes_spec neg h m hok
  unfold offset_minutes_no_fault; rw [hr]; rfl
theorem offset_minutes_witness : ∃ (_ : Bool) (h m : UInt8) (_ : offset_ok h m = .ok true), True :=
  ⟨false, 2, 30, by rw [offset_ok_spec]; rfl, trivial⟩

end TomlNum
