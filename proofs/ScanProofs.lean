import proofs.extracted.Scan

namespace TomlScan

/-- A continuation byte of RFC 3629. -/
def Tail (b : UInt8) : Prop := 128 ≤ b.toNat ∧ b.toNat ≤ 191
instance (b : UInt8) : Decidable (Tail b) := by unfold Tail; infer_instance

/-- The table of RFC 3629, section 4, for three bytes. -/
def Three (a b c : UInt8) : Prop :=
  (a.toNat = 0xE0 ∧ 0xA0 ≤ b.toNat ∧ b.toNat ≤ 0xBF ∧ Tail c) ∨
  (0xE1 ≤ a.toNat ∧ a.toNat ≤ 0xEC ∧ Tail b ∧ Tail c) ∨
  (a.toNat = 0xED ∧ 0x80 ≤ b.toNat ∧ b.toNat ≤ 0x9F ∧ Tail c) ∨
  (0xEE ≤ a.toNat ∧ a.toNat ≤ 0xEF ∧ Tail b ∧ Tail c)
instance (a b c : UInt8) : Decidable (Three a b c) := by unfold Three; infer_instance

set_option maxRecDepth 100000 in
private theorem flip_all : ∀ n : Fin 256,
    (((UInt8.ofNat n.val) ^^^ 128).toNat < 64 ↔ (128 ≤ n.val ∧ n.val ≤ 191)) := by decide

private theorem flip (b : UInt8) : (b ^^^ 128).toNat < 64 ↔ Tail b := by
  have h := flip_all ⟨b.toNat, UInt8.toNat_lt b⟩
  simpa [Tail] using h

theorem both_cont_spec (b c : UInt8) : both_cont b c = .ok (decide (Tail b ∧ Tail c)) := by
  unfold both_cont
  have h : ((b ^^^ 128) ||| (c ^^^ 128) < 64) ↔ (Tail b ∧ Tail c) := by
    rw [UInt8.lt_iff_toNat_lt, UInt8.toNat_or, ← flip b, ← flip c]
    constructor
    · intro h
      exact ⟨Nat.lt_of_le_of_lt Nat.left_le_or h, Nat.lt_of_le_of_lt Nat.right_le_or h⟩
    · intro ⟨h1, h2⟩; exact Nat.or_lt_two_pow (n := 6) h1 h2
  simp only [pure, Except.pure, h]

/-- For a lead byte E0..EF the test agrees with the table of the RFC. -/
theorem three_ok_spec (a b c : UInt8) (ha : 0xE0 ≤ a.toNat ∧ a.toNat ≤ 0xEF) :
    three_ok a b c = .ok (decide (Three a b c)) := by
  unfold three_ok
  rw [both_cont_spec]
  simp only [bind, Except.bind, pure, Except.pure, Except.ok.injEq]
  have e1 : ∀ x y : UInt8, (x = y) ↔ x.toNat = y.toNat := fun x y => UInt8.toNat_inj.symm
  rw [Bool.eq_iff_iff, decide_eq_true_iff]
  simp only [Bool.and_eq_true, Bool.not_eq_true', Bool.and_eq_false_iff, decide_eq_true_iff, decide_eq_false_iff_not,
    e1, UInt8.lt_iff_toNat_lt, UInt8.le_iff_toNat_le, ge_iff_le, UInt8.reduceToNat]
  unfold Three Tail
  omega


/-- The table of RFC 3629, section 4, for four bytes. -/
def Four (a b c d : UInt8) : Prop :=
  (a.toNat = 0xF0 ∧ 0x90 ≤ b.toNat ∧ b.toNat ≤ 0xBF ∧ Tail c ∧ Tail d) ∨
  (0xF1 ≤ a.toNat ∧ a.toNat ≤ 0xF3 ∧ Tail b ∧ Tail c ∧ Tail d) ∨
  (a.toNat = 0xF4 ∧ 0x80 ≤ b.toNat ∧ b.toNat ≤ 0x8F ∧ Tail c ∧ Tail d)
instance (a b c d : UInt8) : Decidable (Four a b c d) := by unfold Four; infer_instance

private instance {α : Type} [DecidableEq α] : DecidableEq (Except RavenFault α)
  | .ok a, .ok b => if h : a = b then isTrue (h ▸ rfl) else isFalse (fun e => h (Except.ok.inj e))
  | .error a, .error b => if h : a = b then isTrue (h ▸ rfl) else isFalse (fun e => h (Except.error.inj e))
  | .ok _, .error _ => isFalse nofun
  | .error _, .ok _ => isFalse nofun

private theorem all_bytes {P : UInt8 → Prop} (h : ∀ n : Fin 256, P (UInt8.ofNat n.val)) (b : UInt8) : P b := by
  have := h ⟨b.toNat, UInt8.toNat_lt b⟩
  simpa using this

set_option maxRecDepth 100000 in
theorem cont_spec (b : UInt8) : cont b = .ok (decide (Tail b)) := by
  refine all_bytes (P := fun b => cont b = .ok (decide (Tail b))) ?_ b
  unfold cont Tail; simp only [pure, Except.pure]; decide

/-- The number of bytes which the first byte announces (RFC 3629, section 4). -/
def leadSpec (b : Nat) : UInt8 :=
  if b ≤ 0x7F then 1 else if 0xC2 ≤ b ∧ b ≤ 0xDF then 2 else if 0xE0 ≤ b ∧ b ≤ 0xEF then 3
  else if 0xF0 ≤ b ∧ b ≤ 0xF4 then 4 else 0

set_option maxRecDepth 100000 in
theorem lead_len_spec (b : UInt8) : lead_len b = .ok (leadSpec b.toNat) := by
  refine all_bytes (P := fun b => lead_len b = .ok (leadSpec b.toNat)) ?_ b
  unfold lead_len leadSpec; simp only [pure, Except.pure]; decide

theorem four_ok_spec (a b c d : UInt8) (ha : 0xF0 ≤ a.toNat ∧ a.toNat ≤ 0xF4) :
    four_ok a b c d = .ok (decide (Four a b c d)) := by
  unfold four_ok
  rw [cont_spec, both_cont_spec]
  have e1 : ∀ x y : UInt8, (x = y) ↔ x.toNat = y.toNat := fun x y => UInt8.toNat_inj.symm
  by_cases hb : Tail b
  · simp only [hb, decide_true, ite_true, bind, Except.bind, pure, Except.pure, Except.ok.injEq]
    rw [Bool.eq_iff_iff, decide_eq_true_iff]
    simp only [Bool.and_eq_true, Bool.not_eq_true', Bool.and_eq_false_iff, decide_eq_true_iff, decide_eq_false_iff_not,
      e1, UInt8.lt_iff_toNat_lt, UInt8.le_iff_toNat_le, ge_iff_le, UInt8.reduceToNat]
    unfold Four Tail at *
    omega
  · have hn : ¬ Four a b c d := by unfold Four Tail at *; omega
    simp [hb, hn, bind, Except.bind, pure, Except.pure]

/-- Bytes that end the run in each mode (TOML: control characters other than tab, DEL, the quote, the backslash). -/
def Stop (m : Mode) (b : UInt8) : Prop :=
  (b.toNat ≤ 0x1F ∧ b.toNat ≠ 9) ∨ b.toNat = 0x7F ∨
  (m = .Basic ∧ (b.toNat = 0x22 ∨ b.toNat = 0x5C)) ∨ (m = .Literal ∧ b.toNat = 0x27)
instance (m : Mode) (b : UInt8) : Decidable (Stop m b) := by unfold Stop; infer_instance

def classSpec (m : Mode) (b : UInt8) : UInt8 :=
  if Stop m b then 1 else if b.toNat ≤ 0x7F then 0
  else if b.toNat ∈ [0xE1, 0xE2, 0xE3, 0xE4, 0xE5, 0xE6, 0xE7, 0xE8, 0xE9, 0xEA, 0xEB, 0xEC, 0xEE, 0xEF] then 2 else 3

set_option maxRecDepth 100000 in
/-- All four classes, for each byte and mode. -/
theorem stop_class_spec (b : UInt8) (m : Mode) : stop_class b m = .ok (classSpec m b) := by
  refine all_bytes (P := fun b => stop_class b m = .ok (classSpec m b)) ?_ b
  unfold stop_class classSpec Stop; simp only [pure, Except.pure]
  cases m <;> decide

/-- The short cut of the library: behind a byte of class 2, two continuation bytes are enough. -/
theorem class_two_sound (a b c : UInt8) (m : Mode) (h : stop_class a m = .ok 2) :
    lead_len a = .ok 3 ∧ three_ok a b c = both_cont b c := by
  have ha : (0xE1 ≤ a.toNat ∧ a.toNat ≤ 0xEC) ∨ (0xEE ≤ a.toNat ∧ a.toNat ≤ 0xEF) := by
    rw [stop_class_spec] at h
    unfold classSpec at h
    split at h
    · simp at h
    · split at h
      · simp at h
      · split at h
        · rename_i h3; simp only [List.mem_cons, List.not_mem_nil, or_false] at h3; omega
        · simp at h
  constructor
  · rw [lead_len_spec]; unfold leadSpec; repeat' split
    all_goals first | rfl | omega
  · rw [three_ok_spec a b c (by omega), both_cont_spec]
    have : Three a b c ↔ (Tail b ∧ Tail c) := by unfold Three Tail; omega
    simp [this]

private theorem len_ok {n : Nat} (h : n < 18446744073709551616) : raven_len_u64 n = .ok (UInt64.ofNat n) := by
  unfold raven_len_u64; simp [show n ≤ 18446744073709551615 by omega]

def get (s : Array UInt8) (i : Nat) : UInt8 := s.getD i 0

private theorem aget_ok (s : Array UInt8) (i : UInt64) (h : i.toNat < s.size) :
    raven_aget s (i.toNat : Int) = .ok (get s i.toNat) := by
  unfold raven_aget get
  simp [h]

/-- A valid character of `l` bytes stands at `i`, whole within the input (RFC 3629, section 4). -/
def Char (s : Array UInt8) (i l : Nat) : Prop := i + l ≤ s.size ∧
  ((l = 1 ∧ (get s i).toNat ≤ 0x7F) ∨
   (l = 2 ∧ 0xC2 ≤ (get s i).toNat ∧ (get s i).toNat ≤ 0xDF ∧ Tail (get s (i+1))) ∨
   (l = 3 ∧ Three (get s i) (get s (i+1)) (get s (i+2))) ∨
   (l = 4 ∧ Four (get s i) (get s (i+1)) (get s (i+2)) (get s (i+3))))

theorem Char.pos {s i l} (h : Char s i l) : 0 < l := by unfold Char at h; omega

private theorem Char.lead {s i l} (h : Char s i l) : leadSpec (get s i).toNat = UInt8.ofNat l := by
  unfold Char Three Four at h
  unfold leadSpec
  rcases h.2 with h | h | h | h <;> obtain ⟨rfl, h⟩ := h <;> (repeat' split) <;> first | rfl | omega

theorem Char.unique {s i l l'} (h : Char s i l) (h' : Char s i l') : l = l' := by
  have a := h.lead; rw [h'.lead] at a
  have e := congrArg UInt8.toNat a
  have b : l ≤ 4 := by unfold Char at h; omega
  have b' : l' ≤ 4 := by unfold Char at h'; omega
  rw [UInt8.toNat_ofNat', UInt8.toNat_ofNat'] at e
  omega

/-- `seq_len` never faults and never reads behind the end: it gives the length of the valid character
at `i`, and 0 exactly if there is none. -/
theorem seq_len_spec (s : Array UInt8) (i : UInt64) (hs : s.size < 18446744073709551616) :
    ∃ r, seq_len s i = .ok r ∧ ((r = 0 ∧ ∀ l, ¬ Char s i.toNat l) ∨ Char s i.toNat r.toNat) := by
  have hn : (UInt64.ofNat s.size).toNat = s.size := by simp [UInt64.toNat_ofNat', hs]
  unfold seq_len
  simp only [len_ok hs, bind, Except.bind, pure, Except.pure]
  generalize UInt64.ofNat s.size = n at hn
  by_cases h0 : i ≥ n
  · have h0' := UInt64.le_iff_toNat_le.mp h0
    refine ⟨0, by simp [h0], Or.inl ⟨rfl, fun l h => ?_⟩⟩
    have := h.pos; unfold Char at h; omega
  have hi : i.toNat < n.toNat := by rw [ge_iff_le, UInt64.le_iff_toNat_le] at h0; omega
  have hsub : raven_sub_u64 n i = .ok (n - i) := by unfold raven_sub_u64; exact ite_eq_left (by omega)
  have hsubn : (n - i).toNat = n.toNat - i.toNat := UInt64.toNat_sub_of_le _ _ (UInt64.le_iff_toNat_le.mpr (by omega))
  have ad : ∀ c : UInt64, c.toNat ≤ 3 → i.toNat + c.toNat < n.toNat →
      raven_add_u64 i c = .ok (i + c) ∧ (i + c).toNat = i.toNat + c.toNat := by
    intro c hc h
    have hN := UInt64.toNat_lt n
    refine ⟨by unfold raven_add_u64; exact ite_eq_left (by omega), ?_⟩
    rw [UInt64.toNat_add]; exact Nat.mod_eq_of_lt (by omega)
  have g : ∀ c : UInt64, c.toNat ≤ 3 → i.toNat + c.toNat < n.toNat →
      raven_add_u64 i c = .ok (i + c) ∧ raven_aget s ((i + c).toNat : Int) = .ok (get s (i.toNat + c.toNat)) := by
    intro c hc h
    obtain ⟨a, b⟩ := ad c hc h
    exact ⟨a, by rw [aget_ok s _ (by rw [b]; omega), b]⟩
  rw [aget_ok s i (by omega)]
  simp only [h0, lead_len_spec]
  have hcases : leadSpec (get s i.toNat).toNat = 0 ∨ leadSpec (get s i.toNat).toNat = 1 ∨
      leadSpec (get s i.toNat).toNat = 2 ∨ leadSpec (get s i.toNat).toNat = 3 ∨ leadSpec (get s i.toNat).toNat = 4 := by
    unfold leadSpec; repeat' split
    all_goals simp
  have none_of : ∀ k, leadSpec (get s i.toNat).toNat = UInt8.ofNat k → k ≤ 4 →
      ¬ Char s i.toNat k → ∀ l, ¬ Char s i.toNat l := by
    intro k hk hk4 hno l hl
    have a := hl.lead; rw [hk] at a
    have b : l ≤ 4 := by unfold Char at hl; omega
    have e := congrArg UInt8.toNat a
    rw [UInt8.toNat_ofNat', UInt8.toNat_ofNat'] at e
    have : l = k := by omega
    subst this; exact hno hl
  have hlen : ∀ w : UInt64, (n - i < w) ↔ n.toNat - i.toNat < w.toNat := by
    intro w; rw [UInt64.lt_iff_toNat_lt, hsubn]
  rcases hcases with hl | hl | hl | hl | hl
  · refine ⟨0, by simp [hl, raven_ofint_u64], Or.inl ⟨rfl, none_of 0 hl (by omega) (fun h => absurd h.pos (by omega))⟩⟩
  · have hw : raven_ofint_u64 (1 : Int) = 1 := by decide
    have hc : ¬ n - i < 1 := by rw [hlen]; show ¬ _ < 1; omega
    refine ⟨1, by simp [hl, hw, hsub, hc], Or.inr ⟨by show _ + 1 ≤ _; omega, Or.inl ⟨rfl, ?_⟩⟩⟩
    unfold leadSpec at hl; repeat' split at hl
    all_goals first | omega | simp at hl
  · have hw : raven_ofint_u64 (2 : Int) = 2 := by decide
    have hb : 0xC2 ≤ (get s i.toNat).toNat ∧ (get s i.toNat).toNat ≤ 0xDF := by
      unfold leadSpec at hl; repeat' split at hl
      all_goals first | omega | simp at hl
    by_cases hc : n - i < 2
    · refine ⟨0, by simp [hl, hw, hsub, hc], Or.inl ⟨rfl, none_of 2 hl (by omega) ?_⟩⟩
      have h := (hlen 2).mp hc
      have h' : n.toNat - i.toNat < 2 := h
      unfold Char; omega
    have h' : ¬ n.toNat - i.toNat < 2 := fun h => hc ((hlen 2).mpr h)
    obtain ⟨a1, g1⟩ := g 1 (by decide) (by show _ + 1 < _; omega)
    have t1 : (1 : UInt64).toNat = 1 := rfl
    by_cases ht : Tail (get s (i.toNat + 1))
    · refine ⟨2, by simp [-UInt64.toNat_add, hl, hw, hsub, hc, a1, g1, t1, cont_spec, ht], Or.inr ?_⟩
      exact ⟨by show _ + 2 ≤ _; omega, Or.inr (Or.inl ⟨rfl, hb.1, hb.2, ht⟩)⟩
    · refine ⟨0, by simp [-UInt64.toNat_add, hl, hw, hsub, hc, a1, g1, t1, cont_spec, ht], Or.inl ⟨rfl, none_of 2 hl (by omega) ?_⟩⟩
      intro h; unfold Char at h; rcases h.2 with h | h | h | h <;> first | omega | exact ht h.2.2.2
  · have hw : raven_ofint_u64 (3 : Int) = 3 := by decide
    have hb : 0xE0 ≤ (get s i.toNat).toNat ∧ (get s i.toNat).toNat ≤ 0xEF := by
      unfold leadSpec at hl; repeat' split at hl
      all_goals first | omega | simp at hl
    by_cases hc : n - i < 3
    · refine ⟨0, by simp [hl, hw, hsub, hc], Or.inl ⟨rfl, none_of 3 hl (by omega) ?_⟩⟩
      have h' : n.toNat - i.toNat < 3 := (hlen 3).mp hc
      unfold Char; omega
    have h' : ¬ n.toNat - i.toNat < 3 := fun h => hc ((hlen 3).mpr h)
    obtain ⟨a1, g1⟩ := g 1 (by decide) (by show _ + 1 < _; omega)
    obtain ⟨a2, g2⟩ := g 2 (by decide) (by show _ + 2 < _; omega)
    have t1 : (1 : UInt64).toNat = 1 := rfl
    have t2 : (2 : UInt64).toNat = 2 := rfl
    by_cases ht : Three (get s i.toNat) (get s (i.toNat + 1)) (get s (i.toNat + 2))
    · refine ⟨3, by simp [-UInt64.toNat_add, hl, hw, hsub, hc, a1, g1, t1, a2, g2, t2, three_ok_spec _ _ _ hb, ht], Or.inr ?_⟩
      exact ⟨by show _ + 3 ≤ _; omega, Or.inr (Or.inr (Or.inl ⟨rfl, ht⟩))⟩
    · refine ⟨0, by simp [-UInt64.toNat_add, hl, hw, hsub, hc, a1, g1, t1, a2, g2, t2, three_ok_spec _ _ _ hb, ht], Or.inl ⟨rfl, none_of 3 hl (by omega) ?_⟩⟩
      intro h; unfold Char at h; rcases h.2 with h | h | h | h <;> first | omega | exact ht h.2
  · have hw : raven_ofint_u64 (4 : Int) = 4 := by decide
    have hb : 0xF0 ≤ (get s i.toNat).toNat ∧ (get s i.toNat).toNat ≤ 0xF4 := by
      unfold leadSpec at hl; repeat' split at hl
      all_goals first | omega | simp at hl
    by_cases hc : n - i < 4
    · refine ⟨0, by simp [hl, hw, hsub, hc], Or.inl ⟨rfl, none_of 4 hl (by omega) ?_⟩⟩
      have h' : n.toNat - i.toNat < 4 := (hlen 4).mp hc
      unfold Char; omega
    have h' : ¬ n.toNat - i.toNat < 4 := fun h => hc ((hlen 4).mpr h)
    obtain ⟨a1, g1⟩ := g 1 (by decide) (by show _ + 1 < _; omega)
    obtain ⟨a2, g2⟩ := g 2 (by decide) (by show _ + 2 < _; omega)
    obtain ⟨a3, g3⟩ := g 3 (by decide) (by show _ + 3 < _; omega)
    have t1 : (1 : UInt64).toNat = 1 := rfl
    have t2 : (2 : UInt64).toNat = 2 := rfl
    have t3 : (3 : UInt64).toNat = 3 := rfl
    by_cases ht : Four (get s i.toNat) (get s (i.toNat + 1)) (get s (i.toNat + 2)) (get s (i.toNat + 3))
    · refine ⟨4, by simp [-UInt64.toNat_add, hl, hw, hsub, hc, a1, g1, t1, a2, g2, t2, a3, g3, t3, four_ok_spec _ _ _ _ hb, ht], Or.inr ?_⟩
      exact ⟨by show _ + 4 ≤ _; omega, Or.inr (Or.inr (Or.inr ⟨rfl, ht⟩))⟩
    · refine ⟨0, by simp [-UInt64.toNat_add, hl, hw, hsub, hc, a1, g1, t1, a2, g2, t2, a3, g3, t3, four_ok_spec _ _ _ _ hb, ht], Or.inl ⟨rfl, none_of 4 hl (by omega) ?_⟩⟩
      intro h; unfold Char at h; rcases h.2 with h | h | h | h <;> first | omega | exact ht h.2

theorem seq_len_zero {s : Array UInt8} {i r : UInt64} (hs : s.size < 18446744073709551616)
    (h : seq_len s i = .ok r) : (r = 0 ∧ ∀ l, ¬ Char s i.toNat l) ∨ (r ≠ 0 ∧ Char s i.toNat r.toNat) := by
  obtain ⟨r', h', hr⟩ := seq_len_spec s i hs
  rw [h] at h'; cases h'
  rcases hr with hr | hr
  · exact Or.inl hr
  · exact Or.inr ⟨fun e => absurd hr.pos (by rw [e]; decide), hr⟩

/-- From `i` to `j` the input consists of whole valid characters, none of which is a stop byte. -/
inductive Clean (s : Array UInt8) (m : Mode) : Nat → Nat → Prop
  | refl (i) : Clean s m i i
  | step {i j l} : Clean s m i j → Char s j l → ¬ Stop m (get s j) → Clean s m i (j + l)

theorem Clean.le {s m i j} (h : Clean s m i j) : i ≤ j := by
  induction h with
  | refl => exact Nat.le_refl _
  | step _ _ _ ih => omega

/-- A run ends at `r`: at the end of the input, at a stop byte, or where no valid character stands. -/
def Ends (s : Array UInt8) (m : Mode) (r : Nat) : Prop :=
  r = s.size ∨ (r < s.size ∧ (Stop m (get s r) ∨ ∀ l, ¬ Char s r l))

private theorem succ_toNat (k n : UInt64) (h : k < n) : (k + 1).toNat = k.toNat + 1 := by
  have := UInt64.toNat_lt n
  have := UInt64.lt_iff_toNat_lt.mp h
  rw [UInt64.toNat_add]; exact Nat.mod_eq_of_lt (show k.toNat + 1 < 2 ^ 64 by omega)

private theorem ns_go (s : Array UInt8) (m : Mode) (j j' k hi : UInt64) (h : k < hi)
    (hb : next_stop__loop0_body s m j k hi = .ok (0, none, j', k)) :
    next_stop__loop0 s m j k hi = next_stop__loop0 s m j' (k + 1) hi := by
  have hk1 := succ_toNat k hi h
  have hlt := UInt64.lt_iff_toNat_lt.mp h
  have hmeas : ∀ j k : UInt64, next_stop__loop0_measure s m j k hi
      = .ok ((hi.toNat : Int) - (k.toNat : Int)) := fun _ _ => rfl
  have hnn : ¬ ((hi.toNat : Int) - (k.toNat : Int) < 0) := by omega
  have hdec : (hi.toNat : Int) - ((k + 1).toNat : Int) < (hi.toNat : Int) - (k.toNat : Int) := by rw [hk1]; omega
  have hm : ∀ j₁ j₂, next_stop__loop0_m s m j₁ (k + 1) hi < next_stop__loop0_m s m j₂ k hi := by
    intro _ _; unfold next_stop__loop0_m; simp only [hmeas]; rw [hk1]; omega
  rw [next_stop__loop0]
  simp [-UInt64.toNat_add, h, hmeas, hnn, hb, hdec, hm, bind, Except.bind]

private theorem ns_ret (s : Array UInt8) (m : Mode) (j j' k hi r : UInt64) (h : k < hi)
    (hb : next_stop__loop0_body s m j k hi = .ok (2, some r, j', k)) :
    next_stop__loop0 s m j k hi = .ok (some r, j', k) := by
  have hlt := UInt64.lt_iff_toNat_lt.mp h
  have hmeas : next_stop__loop0_measure s m j k hi = .ok ((hi.toNat : Int) - (k.toNat : Int)) := rfl
  have hnn : ¬ ((hi.toNat : Int) - (k.toNat : Int) < 0) := by omega
  rw [next_stop__loop0]
  simp [h, hmeas, hnn, hb, bind, Except.bind, pure, Except.pure]

private theorem class_one (b : UInt8) (m : Mode) : stop_class b m = .ok (classSpec m b) ∧ (classSpec m b = 1 ↔ Stop m b) := by
  refine ⟨stop_class_spec b m, ?_⟩
  unfold classSpec
  by_cases h : Stop m b
  · simp [h]
  · simp only [h, ite_false, iff_false]; repeat' split
    all_goals decide

private theorem ns_loop (s : Array UInt8) (m : Mode) (start hi : UInt64)
    (hs : s.size < 18446744073709551616) (hh : hi.toNat = s.size) :
    ∀ (rem : Nat) (j k : UInt64), hi.toNat - k.toNat = rem → k.toNat ≤ j.toNat → j.toNat ≤ hi.toNat →
      Clean s m start.toNat j.toNat →
      (∃ r j' k', next_stop__loop0 s m j k hi = .ok (some r, j', k') ∧ r.toNat < hi.toNat ∧
        Clean s m start.toNat r.toNat ∧ Ends s m r.toNat) ∨
      (∃ j' k', next_stop__loop0 s m j k hi = .ok (none, j', k') ∧ Clean s m start.toNat hi.toNat) := by
  intro rem
  induction rem with
  | zero =>
    intro j k hrem hkj hj hc
    have hlt : ¬ k < hi := by rw [UInt64.lt_iff_toNat_lt]; omega
    right; refine ⟨j, k, ?_, ?_⟩
    · rw [next_stop__loop0]; simp [hlt, pure, Except.pure]
    · have : j.toNat = hi.toNat := by omega
      rw [← this]; exact hc
  | succ rem ih =>
    intro j k hrem hkj hj hc
    have hlt : k < hi := by rw [UInt64.lt_iff_toNat_lt]; omega
    have hk1 := succ_toNat k hi hlt
    by_cases hskip : k < j
    · have h1 := UInt64.lt_iff_toNat_lt.mp hskip
      have hb : next_stop__loop0_body s m j k hi = .ok (0, none, j, k) := by
        unfold next_stop__loop0_body; simp [hskip, pure, Except.pure]
      rw [ns_go s m j j k hi hlt hb]
      exact ih j (k + 1) (by rw [hk1]; omega) (by rw [hk1]; omega) hj hc
    have hkeq : k.toNat = j.toNat := by rw [UInt64.lt_iff_toNat_lt] at hskip; omega
    have hget := aget_ok s k (by omega)
    obtain ⟨hcl, hc1⟩ := class_one (get s k.toNat) m
    by_cases hst : Stop m (get s k.toNat)
    · left
      have hb : next_stop__loop0_body s m j k hi = .ok (2, some k, j, k) := by
        unfold next_stop__loop0_body
        simp [hskip, hget, hcl, hc1.mpr hst, bind, Except.bind, pure, Except.pure]
      exact ⟨k, j, k, ns_ret s m j j k hi k hlt hb, by omega, by rw [hkeq]; exact hc, Or.inr ⟨by omega, Or.inl hst⟩⟩
    have hne : ¬ classSpec m (get s k.toNat) = 1 := fun h => hst (hc1.mp h)
    obtain ⟨q, hq, _⟩ := seq_len_spec s k hs
    rcases seq_len_zero hs hq with ⟨rfl, hno⟩ | ⟨hq0, hch⟩
    · left
      have hb : next_stop__loop0_body s m j k hi = .ok (2, some k, j, k) := by
        unfold next_stop__loop0_body
        simp [hskip, hget, hcl, hne, hq, bind, Except.bind, pure, Except.pure]
      exact ⟨k, j, k, ns_ret s m j j k hi k hlt hb, by omega, by rw [hkeq]; exact hc, Or.inr ⟨by omega, Or.inr hno⟩⟩
    · have hend : k.toNat + q.toNat ≤ s.size := hch.1
      have hadd : raven_add_u64 k q = .ok (k + q) := by unfold raven_add_u64; exact ite_eq_left (by omega)
      have hkq : (k + q).toNat = k.toNat + q.toNat := by
        rw [UInt64.toNat_add]; exact Nat.mod_eq_of_lt (show _ < 2 ^ 64 by omega)
      have hb : next_stop__loop0_body s m j k hi = .ok (0, none, k + q, k) := by
        unfold next_stop__loop0_body
        simp [hskip, hget, hcl, hne, hq, hq0, hadd, bind, Except.bind, pure, Except.pure]
      rw [ns_go s m j (k + q) k hi hlt hb]
      have hp := hch.pos
      refine ih (k + q) (k + 1) (by rw [hk1]; omega) (by rw [hk1, hkq]; omega) (by rw [hkq]; omega) ?_
      rw [hkq]; exact Clean.step (by rw [hkeq]; exact hc) hch hst

/-- The scanner never faults and stays inside the input. All before the result are whole valid
characters without a stop; at the result the input ends, or a stop byte or a bad sequence stands. -/
theorem next_stop_spec (s : Array UInt8) (start : UInt64) (m : Mode)
    (hs : s.size < 18446744073709551616) (hf : start.toNat ≤ s.size) :
    ∃ r, next_stop s start m = .ok r ∧ start.toNat ≤ r.toNat ∧ r.toNat ≤ s.size ∧
      Clean s m start.toNat r.toNat ∧ Ends s m r.toNat := by
  have hn : (UInt64.ofNat s.size).toNat = s.size := by simp [UInt64.toNat_ofNat', hs]
  have h := ns_loop s m start (UInt64.ofNat s.size) hs hn _ start start rfl (Nat.le_refl _) (by rw [hn]; exact hf) (.refl _)
  rcases h with ⟨r, j', k', heq, hr, hc, he⟩ | ⟨j', k', heq, hc⟩
  · refine ⟨r, ?_, hc.le, by omega, hc, he⟩
    unfold next_stop; simp [len_ok hs, heq, bind, Except.bind, pure, Except.pure]
  · refine ⟨UInt64.ofNat s.size, ?_, by rw [hn]; exact hf, by omega, hc, Or.inl hn⟩
    unfold next_stop; simp [len_ok hs, heq, bind, Except.bind, pure, Except.pure]

/-- Two runs from the same start end at the same place: the result is the first such place. -/
theorem first_end {s m i j r} (h : Clean s m i j) (hr : Clean s m i r) (e : Ends s m r) : j ≤ r := by
  induction h with
  | refl => exact hr.le
  | @step j l hj hch hst ih =>
    have hle := ih
    -- `r` is reached through character starts only, so it is `j` or at least `j + l`
    have key : ∀ {a b}, Clean s m a b → ∀ {c}, Clean s m a c → c ≤ b → Clean s m c b := by
      intro a b hab
      induction hab with
      | refl => intro c hc hle; have := hc.le; have : c = a := by omega
                subst this; exact .refl _
      | @step b l' hb hch' hst' ih' =>
        intro c hc hle
        by_cases hcb : c ≤ b
        · exact .step (ih' hc hcb) hch' hst'
        · have inside : ∀ {c}, Clean s m a c → b < c → b + l' ≤ c := by
            intro c hc
            induction hc with
            | refl => intro h; have := hb.le; omega
            | @step d l'' hd hchd _ ihd =>
              intro h
              rcases Nat.lt_trichotomy b d with h1 | h1 | h1
              · have := ihd h1; omega
              · subst h1; rw [hch'.unique hchd]; exact Nat.le_refl _
              · have hdb := ih' hd (by omega)
                cases hdb with
                | refl => omega
                | step => 
                  have first : ∀ {x y}, Clean s m x y → x < y → ∀ {l}, Char s x l → x + l ≤ y := by
                    intro x y hxy
                    induction hxy with
                    | refl => intro h; omega
                    | @step y l₂ hxy' hcy _ ihy =>
                      intro _ l hl
                      by_cases hxy2 : x < y
                      · have := ihy hxy2 hl; omega
                      · have := hxy'.le; have : x = y := by omega
                        subst this; rw [hl.unique hcy]; exact Nat.le_refl _
                  have := first (ih' hd (by omega)) h1 hchd
                  omega
          have := inside hc (by omega)
          have : c = b + l' := by omega
          subst this; exact .refl _
    have hjr := key hr hj hle
    by_cases heq : j = r
    · subst heq
      rcases e with e | ⟨_, e | e⟩
      · have := hch.1; have := hch.pos; omega
      · exact absurd e hst
      · exact absurd hch (e l)
    · have first : ∀ {x y}, Clean s m x y → x < y → ∀ {l}, Char s x l → x + l ≤ y := by
        intro x y hxy
        induction hxy with
        | refl => intro h; omega
        | @step y l₂ hxy' hcy _ ihy =>
          intro _ l hl
          by_cases hxy2 : x < y
          · have := ihy hxy2 hl; omega
          · have := hxy'.le; have : x = y := by omega
            subst this; rw [hl.unique hcy]; exact Nat.le_refl _
      exact first hjr (by omega) hch

/-- Width of the character at `i`; a byte that starts none counts as one character. -/
def Width (s : Array UInt8) (i w : Nat) : Prop := Char s i w ∨ (w = 1 ∧ ∀ l, ¬ Char s i l)

/-- Steps over whole characters: a line feed opens line `l + 1`, column 1; any other adds one column. -/
inductive Goes (s : Array UInt8) : (Nat × Nat × Nat) → (Nat × Nat × Nat) → Prop
  | refl (p) : Goes s p p
  | feed {p i l c} : Goes s p (i, l, c) → (get s i).toNat = 10 → Goes s p (i + 1, l + 1, 1)
  | char {p i l c w} : Goes s p (i, l, c) → (get s i).toNat ≠ 10 → Width s i w → Goes s p (i + w, l, c + 1)

/-- Line feeds in the bytes from `a` on, `n` of them. -/
def feeds (s : Array UInt8) (a : Nat) : Nat → Nat
  | 0 => 0
  | n + 1 => feeds s a n + if (get s (a + n)).toNat = 10 then 1 else 0

theorem feeds_add (s : Array UInt8) (a n m : Nat) : feeds s a (n + m) = feeds s a n + feeds s (a + n) m := by
  induction m with
  | zero => rfl
  | succ m ih => rw [← Nat.add_assoc]; simp only [feeds]; rw [ih, Nat.add_assoc a n m]; omega

theorem goes_line {s p q} (h : Goes s p q) : p.1 ≤ q.1 ∧ q.2.1 = p.2.1 + feeds s p.1 (q.1 - p.1) := by
  induction h with
  | refl => simp [feeds]
  | @feed i l c _ hb ih =>
    obtain ⟨h1, h2⟩ := ih
    simp only at h1 h2 ⊢
    refine ⟨by omega, ?_⟩
    rw [show i + 1 - p.1 = (i - p.1) + 1 by omega, feeds_add, h2, show p.1 + (i - p.1) = i by omega]
    simp [feeds, hb]; omega
  | @char i l c w _ hb hw ih =>
    obtain ⟨h1, h2⟩ := ih
    simp only at h1 h2 ⊢
    refine ⟨by omega, ?_⟩
    rw [show i + w - p.1 = (i - p.1) + w by omega, feeds_add, h2, show p.1 + (i - p.1) = i by omega]
    have : feeds s i w = 0 := by
      rcases hw with hw | ⟨rfl, _⟩
      · unfold Char Three Four Tail at hw
        rcases hw.2 with h | h | h | h <;> obtain ⟨rfl, h⟩ := h <;> simp only [feeds, Nat.add_zero] <;>
          (repeat' split) <;> omega
      · simp [feeds, hb]
    omega

def nat (p : Place) : Nat × Nat × Nat := (p.u_at.toNat, p.line.toNat, p.column.toNat)

private theorem ad_go (s : Array UInt8) (off : UInt64) (p p' : Place) (k hi : UInt64) (h : k < hi)
    (hb : advance__loop0_body s off p k hi = .ok (0, none, p', k)) :
    advance__loop0 s off p k hi = advance__loop0 s off p' (k + 1) hi := by
  have hk1 := succ_toNat k hi h
  have hlt := UInt64.lt_iff_toNat_lt.mp h
  have hmeas : ∀ (p : Place) (k : UInt64), advance__loop0_measure s off p k hi
      = .ok ((hi.toNat : Int) - (k.toNat : Int)) := fun _ _ => rfl
  have hnn : ¬ ((hi.toNat : Int) - (k.toNat : Int) < 0) := by omega
  have hdec : (hi.toNat : Int) - ((k + 1).toNat : Int) < (hi.toNat : Int) - (k.toNat : Int) := by rw [hk1]; omega
  have hm : ∀ j₁ j₂, advance__loop0_m s off j₁ (k + 1) hi < advance__loop0_m s off j₂ k hi := by
    intro _ _; unfold advance__loop0_m; simp only [hmeas]; rw [hk1]; omega
  rw [advance__loop0]
  simp [-UInt64.toNat_add, h, hmeas, hnn, hb, hdec, hm, bind, Except.bind]

private theorem ad_ret (s : Array UInt8) (off : UInt64) (p r : Place) (k hi : UInt64) (h : k < hi)
    (hb : advance__loop0_body s off p k hi = .ok (2, some r, p, k)) :
    advance__loop0 s off p k hi = .ok (some r, p, k) := by
  have hlt := UInt64.lt_iff_toNat_lt.mp h
  have hmeas : advance__loop0_measure s off p k hi = .ok ((hi.toNat : Int) - (k.toNat : Int)) := rfl
  have hnn : ¬ ((hi.toNat : Int) - (k.toNat : Int) < 0) := by omega
  rw [advance__loop0]
  simp [h, hmeas, hnn, hb, bind, Except.bind, pure, Except.pure]

/-- `q` is the last character start at or before `off`. -/
def Last (s : Array UInt8) (q off : Nat) : Prop := q ≤ off ∧ (q = off ∨ ∃ w, Width s q w ∧ off < q + w)

private theorem ad_loop (s : Array UInt8) (start : Place) (off : UInt64)
    (hs : s.size < 18446744073709551616) (ho : off.toNat ≤ s.size)
    (hl : start.line.toNat + s.size < 18446744073709551616) (hc : start.column.toNat + s.size < 18446744073709551616) :
    ∀ (rem : Nat) (p : Place) (k : UInt64), off.toNat - k.toNat = rem → k.toNat ≤ p.u_at.toNat → p.u_at.toNat ≤ off.toNat →
      Goes s (nat start) (nat p) →
      p.line.toNat ≤ start.line.toNat + k.toNat → p.column.toNat ≤ start.column.toNat + k.toNat + 1 →
      (p.u_at = k → p.column.toNat ≤ start.column.toNat + k.toNat) →
      ∃ o p' k', advance__loop0 s off p k off = .ok (o, p', k') ∧
        Goes s (nat start) (nat (o.getD p')) ∧ Last s (o.getD p').u_at.toNat off.toNat := by
  intro rem
  induction rem with
  | zero =>
    intro p k hrem hkp hp hg _ _ _
    have hlt : ¬ k < off := by rw [UInt64.lt_iff_toNat_lt]; omega
    refine ⟨none, p, k, ?_, hg, hp, Or.inl (by show p.u_at.toNat = _; omega)⟩
    rw [advance__loop0]; simp [hlt, pure, Except.pure]
  | succ rem ih =>
    intro p k hrem hkp hp hg hln hcn hcn'
    have hlt : k < off := by rw [UInt64.lt_iff_toNat_lt]; omega
    have hk1 := succ_toNat k off hlt
    by_cases hskip : k < p.u_at
    · have h1 := UInt64.lt_iff_toNat_lt.mp hskip
      have hb : advance__loop0_body s off p k off = .ok (0, none, p, k) := by
        unfold advance__loop0_body; simp [hskip, pure, Except.pure]
      rw [ad_go s off p p k off hlt hb]
      refine ih p (k + 1) (by rw [hk1]; omega) (by rw [hk1]; omega) hp hg (by rw [hk1]; omega) (by rw [hk1]; omega) (fun _ => by rw [hk1]; omega)
    have hkeq : p.u_at.toNat = k.toNat := by rw [UInt64.lt_iff_toNat_lt] at hskip; omega
    have hkeq' : p.u_at = k := UInt64.toNat_inj.mp hkeq
    have hcol := hcn' hkeq'
    obtain ⟨q, hq, _⟩ := seq_len_spec s k hs
    -- the width used by the code
    have hw : ∃ w : UInt64, (if q = 0 then 1 else q) = w ∧ Width s k.toNat w.toNat ∧ 1 ≤ w.toNat := by
      rcases seq_len_zero hs hq with ⟨rfl, hno⟩ | ⟨hq0, hch⟩
      · exact ⟨1, by simp, Or.inr ⟨rfl, hno⟩, by decide⟩
      · exact ⟨q, by simp [hq0], Or.inl hch, hch.pos⟩
    obtain ⟨w, hwe, hww, hw1⟩ := hw
    have hsub : raven_sub_u64 off k = .ok (off - k) := by unfold raven_sub_u64; exact ite_eq_left (by omega)
    have hsubn : (off - k).toNat = off.toNat - k.toNat := UInt64.toNat_sub_of_le _ _ (UInt64.le_iff_toNat_le.mpr (by omega))
    have hget := aget_ok s k (by omega)
    have add : ∀ a b : UInt64, a.toNat + b.toNat < 18446744073709551616 → raven_add_u64 a b = .ok (a + b) ∧ (a + b).toNat = a.toNat + b.toNat := by
      intro a b h
      exact ⟨by unfold raven_add_u64; exact ite_eq_left h, by rw [UInt64.toNat_add]; exact Nat.mod_eq_of_lt h⟩
    have body : advance__loop0_body s off p k off = (if w > off - k then .ok (2, some p, p, k) else
        if get s k.toNat = 10 then .ok (0, none, { u_at := k + 1, line := p.line + 1, column := 1 }, k)
        else .ok (0, none, { u_at := k + w, line := p.line, column := p.column + 1 }, k)) := by
      by_cases hgt : w > off - k
      · by_cases hq0 : q = 0
        · simp only [hq0, ite_true] at hwe; subst hwe
          unfold advance__loop0_body
          simp [hskip, hq, hq0, hsub, gt_iff_lt.mp hgt, bind, Except.bind, pure, Except.pure]
        · simp only [hq0, ite_false] at hwe; subst hwe
          unfold advance__loop0_body
          simp [hskip, hq, hq0, hsub, gt_iff_lt.mp hgt, bind, Except.bind, pure, Except.pure]
      · have hgt' : ¬ off - k < w := hgt
        have hle : w.toNat ≤ off.toNat - k.toNat := by rw [UInt64.lt_iff_toNat_lt, hsubn] at hgt'; omega
        have a1 := (add k 1 (by show _ + 1 < _; omega)).1
        have a2 := (add p.line 1 (by show _ + 1 < _; omega)).1
        have a3 := (add k w (by omega)).1
        have a4 := (add p.column 1 (by show _ + 1 < _; omega)).1
        by_cases hq0 : q = 0
        · simp only [hq0, ite_true] at hwe; subst hwe
          unfold advance__loop0_body
          by_cases hlf : get s k.toNat = 10 <;>
            simp [hskip, hq, hq0, hsub, hgt', hget, hlf, a1, a2, a4, bind, Except.bind, pure, Except.pure]
        · simp only [hq0, ite_false] at hwe; subst hwe
          unfold advance__loop0_body
          by_cases hlf : get s k.toNat = 10 <;>
            simp [hskip, hq, hq0, hsub, hgt', hget, hlf, a1, a2, a3, a4, bind, Except.bind, pure, Except.pure]
    by_cases hgt : w > off - k
    · rw [ite_eq_left hgt] at body
      refine ⟨some p, p, k, ad_ret s off p p k off hlt body, hg, hp, Or.inr ⟨w.toNat, by show Width s p.u_at.toNat _; rw [hkeq]; exact hww, ?_⟩⟩
      have := UInt64.lt_iff_toNat_lt.mp hgt
      show _ < p.u_at.toNat + _; omega
    rw [ite_eq_right hgt] at body
    have hle : w.toNat ≤ off.toNat - k.toNat := by rw [gt_iff_lt, UInt64.lt_iff_toNat_lt, hsubn] at hgt; omega
    have n1 := (add k 1 (by show _ + 1 < _; omega)).2
    have n2 := (add p.line 1 (by show _ + 1 < _; omega)).2
    have n3 := (add k w (by omega)).2
    have n4 := (add p.column 1 (by show _ + 1 < _; omega)).2
    have t1 : (1 : UInt64).toNat = 1 := rfl
    rw [t1] at n1 n2 n4
    have hlfn : (get s k.toNat).toNat = 10 ↔ get s k.toNat = 10 :=
      ⟨fun h => UInt8.toNat_inj.mp h, fun h => by rw [h]; rfl⟩
    have hg' : Goes s (nat start) (k.toNat, p.line.toNat, p.column.toNat) := by rw [← hkeq]; exact hg
    by_cases hlf : get s k.toNat = 10
    · rw [ite_eq_left hlf] at body
      rw [ad_go s off p _ k off hlt body]
      refine ih _ (k + 1) (by rw [n1]; omega) (by show _ ≤ (k + 1).toNat; omega) (by show (k + 1).toNat ≤ _; omega) ?_
        (by show (p.line + 1).toNat ≤ _; omega) (by show (1 : UInt64).toNat ≤ _; omega) (fun _ => by show (1 : UInt64).toNat ≤ _; omega)
      show Goes s _ ((k + 1).toNat, (p.line + 1).toNat, 1)
      rw [n1, n2]; exact .feed hg' (hlfn.mpr hlf)
    · rw [ite_eq_right hlf] at body
      rw [ad_go s off p _ k off hlt body]
      refine ih _ (k + 1) (by rw [n1]; omega) (by show _ ≤ (k + w).toNat; omega) (by show (k + w).toNat ≤ _; omega) ?_
        (by show p.line.toNat ≤ _; omega) (by show (p.column + 1).toNat ≤ _; omega) (fun _ => by show (p.column + 1).toNat ≤ _; omega)
      show Goes s _ ((k + w).toNat, p.line.toNat, (p.column + 1).toNat)
      rw [n3, n4]; exact .char hg' (fun h => hlf (hlfn.mp h)) hww

/-- `advance` never faults. It walks over whole characters to the last character start at or before
`off`; the line grows by the line feeds passed. -/
theorem advance_spec (s : Array UInt8) (start : Place) (off : UInt64)
    (hs : s.size < 18446744073709551616) (hb : start.u_at.toNat ≤ off.toNat) (ho : off.toNat ≤ s.size)
    (hl : start.line.toNat + s.size < 18446744073709551616) (hc : start.column.toNat + s.size < 18446744073709551616) :
    ∃ r, advance s start off = .ok r ∧ Goes s (nat start) (nat r) ∧ Last s r.u_at.toNat off.toNat ∧
      r.line.toNat = start.line.toNat + feeds s start.u_at.toNat (r.u_at.toNat - start.u_at.toNat) := by
  obtain ⟨o, p', k', heq, hg, hlast⟩ := ad_loop s start off hs ho hl hc _ start start.u_at rfl (Nat.le_refl _) hb (.refl _)
    (by omega) (by omega) (fun _ => by omega)
  refine ⟨o.getD p', ?_, hg, hlast, (goes_line hg).2⟩
  unfold advance
  cases o <;> simp [heq, bind, Except.bind, pure, Except.pure]

private theorem sl_go (s : Array UInt8) (c st c' st' k hi : UInt64) (h : k < hi)
    (hb : skip_lines__loop0_body s c st k hi = .ok (0, none, c', st', k)) :
    skip_lines__loop0 s c st k hi = skip_lines__loop0 s c' st' (k + 1) hi := by
  have hk1 := succ_toNat k hi h
  have hlt := UInt64.lt_iff_toNat_lt.mp h
  have hmeas : ∀ (c st k : UInt64), skip_lines__loop0_measure s c st k hi
      = .ok ((hi.toNat : Int) - (k.toNat : Int)) := fun _ _ _ => rfl
  have hnn : ¬ ((hi.toNat : Int) - (k.toNat : Int) < 0) := by omega
  have hdec : (hi.toNat : Int) - ((k + 1).toNat : Int) < (hi.toNat : Int) - (k.toNat : Int) := by rw [hk1]; omega
  have hm : ∀ a b a' b', skip_lines__loop0_m s a b (k + 1) hi < skip_lines__loop0_m s a' b' k hi := by
    intro _ _ _ _; unfold skip_lines__loop0_m; simp only [hmeas]; rw [hk1]; omega
  rw [skip_lines__loop0]
  simp [-UInt64.toNat_add, h, hmeas, hnn, hb, hdec, hm, bind, Except.bind]

/-- A line feed is never inside a character. -/
private theorem feed_start {s i w f} (hw : Width s i w) (h1 : i < f) (h2 : f < i + w) : (get s f).toNat ≠ 10 := by
  rcases hw with hw | ⟨rfl, _⟩
  · unfold Char Three Four Tail at hw
    rcases hw.2 with h | h | h | h <;> obtain ⟨rfl, h⟩ := h
    · omega
    · have : f = i + 1 := by omega
      subst this; omega
    · have : f = i + 1 ∨ f = i + 2 := by omega
      rcases this with rfl | rfl <;> omega
    · have : f = i + 1 ∨ f = i + 2 ∨ f = i + 3 := by omega
      rcases this with rfl | rfl | rfl <;> omega
  · omega

private theorem sl_loop (s : Array UInt8) (off a : UInt64) (hs : s.size < 18446744073709551616) (ho : off.toNat ≤ s.size) :
    ∀ (rem : Nat) (c st k : UInt64), off.toNat - k.toNat = rem → a.toNat ≤ k.toNat → k.toNat ≤ off.toNat →
      c.toNat = feeds s a.toNat (k.toNat - a.toNat) →
      (c = 0 ∨ (a.toNat < st.toNat ∧ st.toNat ≤ k.toNat ∧ (get s (st.toNat - 1)).toNat = 10 ∧ feeds s st.toNat (k.toNat - st.toNat) = 0)) →
      ∃ c' st' k', skip_lines__loop0 s c st k off = .ok (none, c', st', k') ∧
        c'.toNat = feeds s a.toNat (off.toNat - a.toNat) ∧
        (c' = 0 ∨ (a.toNat < st'.toNat ∧ st'.toNat ≤ off.toNat ∧ (get s (st'.toNat - 1)).toNat = 10 ∧ feeds s st'.toNat (off.toNat - st'.toNat) = 0)) := by
  have hbound : ∀ a n, feeds s a n ≤ n := by
    intro a n; induction n with
    | zero => exact Nat.le_refl _
    | succ n ih => simp only [feeds]; split <;> omega
  intro rem
  induction rem with
  | zero =>
    intro c st k hrem hak hk hc hst
    have hlt : ¬ k < off := by rw [UInt64.lt_iff_toNat_lt]; omega
    have : k.toNat = off.toNat := by omega
    rw [this] at hc hst
    exact ⟨c, st, k, by rw [skip_lines__loop0]; simp [hlt, pure, Except.pure], hc, hst⟩
  | succ rem ih =>
    intro c st k hrem hak hk hc hst
    have hlt : k < off := by rw [UInt64.lt_iff_toNat_lt]; omega
    have hk1 := succ_toNat k off hlt
    have hget := aget_ok s k (by omega)
    have hlf : (get s k.toNat).toNat = 10 ↔ get s k.toNat = 10 :=
      ⟨fun h => UInt8.toNat_inj.mp h, fun h => by rw [h]; rfl⟩
    have hsucc : ∀ b, b ≤ k.toNat → feeds s b ((k + 1).toNat - b) = feeds s b (k.toNat - b) + if (get s k.toNat).toNat = 10 then 1 else 0 := by
      intro b hb; rw [hk1, show k.toNat + 1 - b = (k.toNat - b) + 1 by omega]
      simp only [feeds]; rw [show b + (k.toNat - b) = k.toNat by omega]
    have hcb := hbound a.toNat (k.toNat - a.toNat)
    by_cases h10 : get s k.toNat = 10
    · have t1 : (1 : UInt64).toNat = 1 := rfl
      have a1 : raven_add_u64 c 1 = .ok (c + 1) := by unfold raven_add_u64; exact ite_eq_left (by rw [t1]; omega)
      have a2 : raven_add_u64 k 1 = .ok (k + 1) := by unfold raven_add_u64; exact ite_eq_left (by rw [t1]; omega)
      have hc1 : (c + 1).toNat = c.toNat + 1 := by
        rw [UInt64.toNat_add, t1]; exact Nat.mod_eq_of_lt (show _ < 2 ^ 64 by omega)
      have body : skip_lines__loop0_body s c st k off = .ok (0, none, c + 1, k + 1, k) := by
        unfold skip_lines__loop0_body; simp [hget, h10, a1, a2, bind, Except.bind, pure, Except.pure]
      rw [sl_go s c st _ _ k off hlt body]
      refine ih _ _ (k + 1) (by omega) (by omega) (by omega) ?_ (Or.inr ⟨by omega, Nat.le_refl _, ?_, ?_⟩)
      · rw [hsucc _ hak, ite_eq_left (hlf.mpr h10)]; omega
      · rw [hk1, Nat.add_sub_cancel]; exact hlf.mpr h10
      · rw [Nat.sub_self]; rfl
    · have body : skip_lines__loop0_body s c st k off = .ok (0, none, c, st, k) := by
        unfold skip_lines__loop0_body; simp [hget, h10, bind, Except.bind, pure, Except.pure]
      rw [sl_go s c st _ _ k off hlt body]
      have hn := fun h => h10 (hlf.mp h)
      refine ih _ _ (k + 1) (by omega) (by omega) (by omega) ?_ ?_
      · rw [hsucc _ hak, ite_eq_right hn]; exact hc
      · rcases hst with h | ⟨h1, h2, h3, h4⟩
        · exact Or.inl h
        · exact Or.inr ⟨h1, by omega, h3, by rw [hsucc _ h2, ite_eq_right hn]; exact h4⟩

/-- `skip_lines` is a short cut of the same walk: it ends at a character start that the walk over whole
characters passes, and no line feed lies between it and `off`. -/
theorem skip_lines_spec (s : Array UInt8) (start : Place) (off : UInt64)
    (hs : s.size < 18446744073709551616) (hb : start.u_at.toNat ≤ off.toNat) (ho : off.toNat ≤ s.size)
    (hl : start.line.toNat + s.size < 18446744073709551616) (hcol : start.column.toNat + s.size < 18446744073709551616) :
    ∃ r, skip_lines s start off = .ok r ∧ Goes s (nat start) (nat r) ∧ r.u_at.toNat ≤ off.toNat ∧
      feeds s r.u_at.toNat (off.toNat - r.u_at.toNat) = 0 := by
  obtain ⟨c, st, k', heq, hc, hst⟩ := sl_loop s off start.u_at hs ho _ 0 start.u_at start.u_at rfl (Nat.le_refl _) hb
    (by simp [feeds]) (Or.inl rfl)
  by_cases h0 : c = 0
  · refine ⟨start, by unfold skip_lines; simp [heq, h0, bind, Except.bind, pure, Except.pure], .refl _, hb, ?_⟩
    rw [← hc, h0]; rfl
  rcases hst with h | ⟨h1, h2, h3, h4⟩
  · exact absurd h h0
  have hbound : ∀ a n, feeds s a n ≤ n := by
    intro a n; induction n with
    | zero => exact Nat.le_refl _
    | succ n ih => simp only [feeds]; split <;> omega
  have hcb := hbound start.u_at.toNat (off.toNat - start.u_at.toNat)
  have hadd : raven_add_u64 start.line c = .ok (start.line + c) := by unfold raven_add_u64; exact ite_eq_left (by omega)
  have hln : (start.line + c).toNat = start.line.toNat + c.toNat := by
    rw [UInt64.toNat_add]; exact Nat.mod_eq_of_lt (show _ < 2 ^ 64 by omega)
  refine ⟨{ u_at := st, line := start.line + c, column := 1 }, by
    unfold skip_lines; simp [heq, h0, hadd, bind, Except.bind, pure, Except.pure], ?_, h2, h4⟩
  -- the walk to the last line feed stops exactly there
  have hf : (UInt64.ofNat (st.toNat - 1)).toNat = st.toNat - 1 := by
    rw [UInt64.toNat_ofNat']; exact Nat.mod_eq_of_lt (by omega)
  obtain ⟨q, _, hg, hlast, hline⟩ := advance_spec s start (UInt64.ofNat (st.toNat - 1)) hs (by omega) (by omega) hl hcol
  rw [hf] at hlast
  have hq : q.u_at.toNat = st.toNat - 1 := by
    rcases hlast with ⟨hle, e | ⟨w, hw, hlt⟩⟩
    · exact e
    · rcases Nat.lt_or_ge q.u_at.toNat (st.toNat - 1) with h | h
      · exact absurd h3 (feed_start hw h hlt)
      · omega
  have step : Goes s (nat start) (q.u_at.toNat + 1, q.line.toNat + 1, 1) := .feed hg (by rw [hq]; exact h3)
  have hl1 := (goes_line step).2
  simp only [nat] at hl1
  have total : feeds s start.u_at.toNat (off.toNat - start.u_at.toNat)
      = feeds s start.u_at.toNat (st.toNat - start.u_at.toNat) + 0 := by
    rw [show off.toNat - start.u_at.toNat = (st.toNat - start.u_at.toNat) + (off.toNat - st.toNat) by omega, feeds_add,
      show start.u_at.toNat + (st.toNat - start.u_at.toNat) = st.toNat by omega, h4]
  have e1 : q.u_at.toNat + 1 = st.toNat := by omega
  rw [e1] at step hl1
  show Goes s (nat start) (st.toNat, (start.line + c).toNat, (1 : UInt64).toNat)
  rw [hln, hc, total, Nat.add_zero, ← hl1]
  exact step

/-! Calls do not fault. `*_witness`: the conditions can be met. -/
theorem stop_class_safe (b : UInt8) (m : Mode) : stop_class_no_fault b m := by
  unfold stop_class_no_fault; rw [stop_class_spec]; rfl
theorem lead_len_safe (b : UInt8) : lead_len_no_fault b := by
  unfold lead_len_no_fault; rw [lead_len_spec]; rfl
theorem cont_safe (b : UInt8) : cont_no_fault b := by
  unfold cont_no_fault; rw [cont_spec]; rfl
theorem both_cont_safe (b c : UInt8) : both_cont_no_fault b c := by
  unfold both_cont_no_fault; rw [both_cont_spec]; rfl
theorem three_ok_safe (a b c : UInt8) : three_ok_no_fault a b c := by
  unfold three_ok_no_fault three_ok; rw [both_cont_spec]; rfl
theorem four_ok_safe (a b c d : UInt8) : four_ok_no_fault a b c d := by
  unfold four_ok_no_fault four_ok; rw [cont_spec, both_cont_spec]
  cases decide (Tail b) <;> rfl
theorem seq_len_safe (s : Array UInt8) (i : UInt64) (hs : s.size < 18446744073709551616) : seq_len_no_fault s i := by
  obtain ⟨r, h, _⟩ := seq_len_spec s i hs
  unfold seq_len_no_fault; rw [h]; rfl
theorem seq_len_witness : ∃ (s : Array UInt8) (_ : UInt64) (_ : s.size < 18446744073709551616), True :=
  ⟨#[97], 0, by decide, trivial⟩
theorem next_stop_safe (s : Array UInt8) (start : UInt64) (m : Mode)
    (hs : s.size < 18446744073709551616) (hf : start.toNat ≤ s.size) : next_stop_no_fault s start m := by
  obtain ⟨r, h, _⟩ := next_stop_spec s start m hs hf
  unfold next_stop_no_fault; rw [h]; rfl
theorem next_stop_witness : ∃ (s : Array UInt8) (start : UInt64) (_ : Mode) (_ : s.size < 18446744073709551616)
    (_ : start.toNat ≤ s.size), True :=
  ⟨#[97], 1, .Basic, by decide, by decide, trivial⟩
theorem skip_lines_safe (s : Array UInt8) (start : Place) (off : UInt64)
    (hs : s.size < 18446744073709551616) (hb : start.u_at.toNat ≤ off.toNat) (ho : off.toNat ≤ s.size)
    (hl : start.line.toNat + s.size < 18446744073709551616) (hc : start.column.toNat + s.size < 18446744073709551616) :
    skip_lines_no_fault s start off := by
  obtain ⟨r, h, _⟩ := skip_lines_spec s start off hs hb ho hl hc
  unfold skip_lines_no_fault; rw [h]; rfl
theorem skip_lines_witness : ∃ (s : Array UInt8) (start : Place) (off : UInt64)
    (_ : s.size < 18446744073709551616) (_ : start.u_at.toNat ≤ off.toNat) (_ : off.toNat ≤ s.size)
    (_ : start.line.toNat + s.size < 18446744073709551616) (_ : start.column.toNat + s.size < 18446744073709551616), True :=
  ⟨#[10, 97], ⟨0, 1, 1⟩, 2, by decide, by decide, by decide, by decide, by decide, trivial⟩
theorem advance_safe (s : Array UInt8) (start : Place) (off : UInt64)
    (hs : s.size < 18446744073709551616) (hb : start.u_at.toNat ≤ off.toNat) (ho : off.toNat ≤ s.size)
    (hl : start.line.toNat + s.size < 18446744073709551616) (hc : start.column.toNat + s.size < 18446744073709551616) :
    advance_no_fault s start off := by
  obtain ⟨r, h, _⟩ := advance_spec s start off hs hb ho hl hc
  unfold advance_no_fault; rw [h]; rfl
theorem advance_witness : ∃ (s : Array UInt8) (start : Place) (off : UInt64)
    (_ : s.size < 18446744073709551616) (_ : start.u_at.toNat ≤ off.toNat) (_ : off.toNat ≤ s.size)
    (_ : start.line.toNat + s.size < 18446744073709551616) (_ : start.column.toNat + s.size < 18446744073709551616), True :=
  skip_lines_witness

end TomlScan
