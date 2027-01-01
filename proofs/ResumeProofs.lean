import proofs.extracted.Resume

namespace TomlResume

/-- Two values by calculation, so that a wrong constant is refuted and not only left unproved. -/
theorem work_limit_values : work_limit 0 = some 1048576 ∧ work_limit 2 = some 1048640 := by decide +kernel

/-- 32 bytes for each byte of the input and 1 MiB; no overflow for any input the library takes. -/
theorem work_limit_spec (n : UInt64) (h : n.toNat ≤ 2147483648) :
    ∃ r, work_limit n = some r ∧ r.toNat = 32 * n.toNat + 1048576 := by
  have h1 : ((32 : UInt64) * n).toNat = 32 * n.toNat := by
    rw [UInt64.toNat_mul]; exact Nat.mod_eq_of_lt (show 32 * n.toNat < 2 ^ 64 by omega)
  have c : (1048576 : UInt64).toNat = 1048576 := by decide
  have m : raven_mul_u64 32 n = some (32 * n) := by
    unfold raven_mul_u64; exact ite_eq_left (show 32 * n.toNat < _ by omega)
  have a : raven_add_u64 (32 * n) 1048576 = some (32 * n + 1048576) := by
    unfold raven_add_u64; rw [h1, c]; exact ite_eq_left (by omega)
  -- for any constant: with the number in the goal the kernel counts to it in steps of one (50 s)
  have e : ∀ k r : UInt64, raven_add_u64 (32 * n) k = some r →
      (do let t ← (do let x ← raven_mul_u64 32 n; raven_add_u64 x k); return t) = some r := by
    intro k r h; rw [m]; simp [h]
  refine ⟨32 * n + 1048576, by unfold work_limit; exact e _ _ a, ?_⟩
  rw [UInt64.toNat_add, h1, c]; exact Nat.mod_eq_of_lt (by omega)

/-- The wanted place if it lies behind the beginning of the broken line, otherwise the next line. -/
theorem next_start_spec (line next_line wanted : UInt64) :
    next_start line next_line wanted = if line.toNat < wanted.toNat then wanted else next_line := by
  unfold next_start
  by_cases h : wanted > line
  · have := UInt64.lt_iff_toNat_lt.mp h; simp [h, this]
  · have h' : ¬ line.toNat < wanted.toNat := fun k => h (UInt64.lt_iff_toNat_lt.mpr k)
    rw [ite_eq_right h']; simp [h]

theorem next_start_forward (line next_line wanted : UInt64) (h : line < next_line) :
    line < next_start line next_line wanted := by
  rw [next_start_spec]; split
  · exact UInt64.lt_iff_toNat_lt.mpr (by assumption)
  · exact h

/-- What the error costs: bytes looked at, and bytes behind the new start that were read already. -/
def cost (line next_line wanted looked reached : UInt64) : Nat :=
  looked.toNat + (reached.toNat - (next_start line next_line wanted).toNat)

/-- Reading stops exactly if the errors are used up or the bytes read again are above the limit;
otherwise it goes on at `next_start` and the cost is added exactly. -/
theorem after_error_spec (s : State) (line next_line wanted looked reached limit most : UInt64)
    (hroom : s.reread.toNat + looked.toNat + reached.toNat < 18446744073709551616) :
    ∃ s', after_error s line next_line wanted looked reached limit most = some s' ∧
      s'.errors = s.errors ∧
      (s'.stopped = true ↔ s.stopped = true ∨ most.toNat ≤ s.errors.toNat ∨
        limit.toNat < s.reread.toNat + cost line next_line wanted looked reached) ∧
      (s.errors.toNat < most.toNat → s'.reread.toNat = s.reread.toNat + cost line next_line wanted looked reached) ∧
      s'.start = (if most.toNat ≤ s.errors.toNat ∨ limit.toNat < s.reread.toNat + cost line next_line wanted looked reached
        then s.start else next_start line next_line wanted) := by
  unfold cost
  generalize hto : next_start line next_line wanted = to
  have h1 : (s.reread + looked).toNat = s.reread.toNat + looked.toNat := by
    rw [UInt64.toNat_add]; exact Nat.mod_eq_of_lt (by omega)
  have a1 : raven_add_u64 s.reread looked = some (s.reread + looked) := by
    unfold raven_add_u64; exact ite_eq_left (by omega)
  unfold after_error
  rw [hto]
  by_cases hm : s.errors ≥ most
  · have hm' := UInt64.le_iff_toNat_le.mp hm
    have hm2 : ¬ s.errors.toNat < most.toNat := by omega
    exact ⟨{ s with stopped := true }, by simp [hm], rfl, by simp [hm'], by simp [hm2], by simp [hm']⟩
  have hm' : ¬ most.toNat ≤ s.errors.toNat := fun k => hm (UInt64.le_iff_toNat_le.mpr k)
  by_cases hr : reached > to
  · have hle : to.toNat ≤ reached.toNat := Nat.le_of_lt (UInt64.lt_iff_toNat_lt.mp hr)
    have h2 : (reached - to).toNat = reached.toNat - to.toNat :=
      UInt64.toNat_sub_of_le _ _ (UInt64.le_iff_toNat_le.mpr hle)
    have h3 : (s.reread + looked + (reached - to)).toNat
        = s.reread.toNat + (looked.toNat + (reached.toNat - to.toNat)) := by
      rw [UInt64.toNat_add, h1, h2, Nat.add_assoc]; exact Nat.mod_eq_of_lt (by omega)
    have a2 : raven_sub_u64 reached to = some (reached - to) := by
      unfold raven_sub_u64; exact ite_eq_left hle
    have a3 : raven_add_u64 (s.reread + looked) (reached - to) = some (s.reread + looked + (reached - to)) := by
      unfold raven_add_u64; exact ite_eq_left (by rw [h1, h2]; omega)
    by_cases hl : s.reread + looked + (reached - to) > limit
    · have hl' := UInt64.lt_iff_toNat_lt.mp hl; rw [h3] at hl'
      exact ⟨{ s with reread := s.reread + looked + (reached - to), stopped := true },
        by simp [hm, a1, a2, a3, hr, hl], rfl, by simp [hl'], fun _ => h3, by simp [hl']⟩
    · have hl' := UInt64.le_iff_toNat_le.mp (UInt64.not_lt.mp hl); rw [h3] at hl'
      have hl2 := Nat.not_lt.mpr hl'
      exact ⟨{ s with reread := s.reread + looked + (reached - to), start := to },
        by simp [hm, a1, a2, a3, hr, hl], rfl, by simp [hm', hl2], fun _ => h3, by simp [hm', hl2]⟩
  · have hle : reached.toNat ≤ to.toNat := UInt64.le_iff_toNat_le.mp (UInt64.not_lt.mp hr)
    have h3 : (s.reread + looked).toNat = s.reread.toNat + (looked.toNat + (reached.toNat - to.toNat)) := by omega
    by_cases hl : s.reread + looked > limit
    · have hl' := UInt64.lt_iff_toNat_lt.mp hl; rw [h3] at hl'
      exact ⟨{ s with reread := s.reread + looked, stopped := true },
        by simp [hm, a1, hr, hl], rfl, by simp [hl'], fun _ => h3, by simp [hl']⟩
    · have hl' := UInt64.le_iff_toNat_le.mp (UInt64.not_lt.mp hl); rw [h3] at hl'
      have hl2 := Nat.not_lt.mpr hl'
      exact ⟨{ s with reread := s.reread + looked, start := to },
        by simp [hm, a1, hr, hl], rfl, by simp [hm', hl2], fun _ => h3, by simp [hm', hl2]⟩

/-- Any number of errors, none of which stopped reading. `c` is the sum of their costs. The caller sets
`errors` before each call; each broken line begins at or behind the last start. -/
inductive Run (limit most : UInt64) : State → State → Nat → Prop
  | refl (s) : Run limit most s s 0
  | step {s s₁ s₂ c} (errors line next_line wanted looked reached : UInt64) :
      Run limit most s s₁ c → s₁.start ≤ line → line < next_line →
      s₁.reread.toNat + looked.toNat + reached.toNat < 18446744073709551616 →
      after_error { s₁ with errors := errors } line next_line wanted looked reached limit most = some s₂ →
      s₂.stopped = false →
      Run limit most s s₂ (c + cost line next_line wanted looked reached)

/-- Over any number of errors the starts only grow, and the bytes read again are counted without loss
and stay within the limit. -/
theorem total {limit most s s' c} (h : Run limit most s s' c) :
    s'.reread.toNat = s.reread.toNat + c ∧
    (s' = s ∨ (s.start < s'.start ∧ s'.reread.toNat ≤ limit.toNat)) := by
  induction h with
  | refl => exact ⟨rfl, Or.inl rfl⟩
  | @step s₁ s₂ c errors line next_line wanted looked reached _ hl hn hroom he hs ih =>
    obtain ⟨s', h1, _, h2, h3, h4⟩ := after_error_spec { s₁ with errors := errors } line next_line wanted looked reached limit most hroom
    rw [he] at h1; cases h1
    have hno := mt h2.mpr (by rw [hs]; decide)
    simp only [not_or, Nat.not_le, Nat.not_lt] at hno
    obtain ⟨_, he', hc⟩ := hno
    have hre := h3 he'
    rw [ite_eq_right (fun k => k.elim (fun a => absurd he' (Nat.not_lt.mpr a)) (fun b => absurd hc (Nat.not_le.mpr b)))] at h4
    have hf := next_start_forward line next_line wanted hn
    simp only at hre hc
    refine ⟨by omega, Or.inr ⟨?_, by omega⟩⟩
    rw [h4, UInt64.lt_iff_toNat_lt]
    have a := UInt64.lt_iff_toNat_lt.mp hf
    have b := UInt64.le_iff_toNat_le.mp hl
    rcases ih.2 with e | ⟨e, _⟩
    · rw [e] at b; omega
    · have := UInt64.lt_iff_toNat_lt.mp e; omega

/-! Calls do not fault (`next_start` has no such obligation). `*_witness`: the condition can be met. -/
theorem work_limit_safe (n : UInt64) (h : n.toNat ≤ 2147483648) : work_limit_no_fault n := by
  obtain ⟨r, hr, _⟩ := work_limit_spec n h
  unfold work_limit_no_fault; rw [hr]; rfl
theorem work_limit_witness : ∃ (n : UInt64) (_ : n.toNat ≤ 2147483648), True := ⟨7, by decide, trivial⟩
theorem after_error_safe (s : State) (line next_line wanted looked reached limit most : UInt64)
    (hroom : s.reread.toNat + looked.toNat + reached.toNat < 18446744073709551616) :
    after_error_no_fault s line next_line wanted looked reached limit most := by
  obtain ⟨r, hr, _⟩ := after_error_spec s line next_line wanted looked reached limit most hroom
  unfold after_error_no_fault; rw [hr]; rfl
theorem after_error_witness : ∃ (s : State) (_ _ _ looked reached _ _ : UInt64)
    (_ : s.reread.toNat + looked.toNat + reached.toNat < 18446744073709551616), True :=
  ⟨⟨0, 0, 0, false⟩, 0, 1, 1, 1, 1, 9, 9, by decide, trivial⟩

end TomlResume
