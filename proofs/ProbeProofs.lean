import proofs.extracted.Probe

namespace TomlProbe

/-- Slot number `d` steps behind `start` in a table of `n` slots. -/
def at_ (n start d : Nat) : Nat := (start + d) % n

def Ends (s : Slot) (tag : UInt32) : Prop := s.node = 0 ∨ s.tag = tag

instance (s : Slot) (tag : UInt32) : Decidable (Ends s tag) := by unfold Ends; infer_instance

/-- A slot ends a search exactly if it is empty or has the tag. -/
theorem ends_spec (s : Slot) (tag : UInt32) :
    ends s tag = .ok (decide (Ends s tag)) := by
  unfold ends Ends
  simp [pure, Except.pure, Bool.decide_or]

private theorem mask_toNat (x n : UInt32) (p : Nat) (hn : n.toNat = 2 ^ p) :
    (x &&& (n - 1)).toNat = x.toNat % n.toNat := by
  have hpos : 1 ≤ n.toNat := by rw [hn]; exact Nat.one_le_two_pow
  have h1 : (n - 1).toNat = n.toNat - 1 :=
    UInt32.toNat_sub_of_le _ _ (by rw [UInt32.le_iff_toNat_le]; exact hpos)
  rw [UInt32.toNat_and, h1, hn, Nat.and_two_pow_sub_one_eq_mod]

private theorem slot_toNat (start k n : UInt32) (p : Nat) (hn : n.toNat = 2 ^ p) :
    ((start + k) &&& (n - 1)).toNat = at_ n.toNat start.toNat k.toNat := by
  rw [mask_toNat _ _ p hn, UInt32.toNat_add]
  have hlt := UInt32.toNat_lt n
  have hp : p < 32 := by
    rcases Nat.lt_or_ge p 32 with h | h
    · exact h
    · have := Nat.pow_le_pow_right (show 0 < 2 by decide) h
      omega
  have hdvd : n.toNat ∣ 2 ^ 32 := by rw [hn]; exact Nat.pow_dvd_pow 2 (by omega)
  exact Nat.mod_mod_of_dvd _ hdvd

private theorem aget_ok {α : Type} (v : Array α) (i : UInt32) (h : i.toNat < v.size) :
    raven_aget v (i.toNat : Int) = .ok v[i.toNat] := by
  unfold raven_aget
  have hc : 0 ≤ (i.toNat : Int) ∧ (i.toNat : Int) < (v.size : Int) := by omega
  simp [hc]

private theorem aset_ok {α : Type} (v : Array α) (i : UInt32) (x : α) (h : i.toNat < v.size) :
    raven_aset v (i.toNat : Int) x = .ok (v.set i.toNat x h) := by
  unfold raven_aset
  have hc : 0 ≤ (i.toNat : Int) ∧ (i.toNat : Int) < (v.size : Int) := by omega
  simp [hc]

private theorem succ_toNat (k n : UInt32) (h : k.toNat < n.toNat) : (k + 1).toNat = k.toNat + 1 := by
  rw [UInt32.toNat_add]
  have := UInt32.toNat_lt n
  exact Nat.mod_eq_of_lt (show k.toNat + 1 < 2 ^ 32 by omega)

private theorem len_ok {n : Nat} (h : n < 4294967296) : raven_len_u32 n = .ok (UInt32.ofNat n) := by
  unfold raven_len_u32; simp [show n ≤ 4294967295 by omega]

private theorem seek_loop (slots : Array Slot) (start tag n : UInt32) (p : Nat)
    (hn : n.toNat = 2 ^ p) (hs : n.toNat = slots.size) :
    ∀ (rem : Nat) (k : UInt32), n.toNat - k.toNat = rem → k.toNat ≤ n.toNat →
      (∀ e, e < k.toNat → ∀ h, ¬ Ends (slots[at_ n.toNat start.toNat e]'h) tag) →
      (∃ r k' d, seek__loop0 slots start tag n k n = .ok (some r, k') ∧
          d < n.toNat ∧ r.toNat = at_ n.toNat start.toNat d ∧
          (∃ h, Ends (slots[at_ n.toNat start.toNat d]'h) tag) ∧
          (∀ e, e < d → ∀ h, ¬ Ends (slots[at_ n.toNat start.toNat e]'h) tag)) ∨
      (∃ k', seek__loop0 slots start tag n k n = .ok (none, k') ∧
          (∀ e, e < n.toNat → ∀ h, ¬ Ends (slots[at_ n.toNat start.toNat e]'h) tag)) := by
  intro rem
  have hpos : 0 < n.toNat := by rw [hn]; exact Nat.two_pow_pos p
  induction rem with
  | zero =>
    intro k hrem hk hno
    have hlt : ¬ k < n := by rw [UInt32.lt_iff_toNat_lt]; omega
    right
    refine ⟨k, ?_, fun e he => hno e (by omega)⟩
    rw [seek__loop0]; simp [hlt, pure, Except.pure]
  | succ rem ih =>
    intro k hrem hk hno
    have hlt : k < n := by rw [UInt32.lt_iff_toNat_lt]; omega
    have hidx := slot_toNat start k n p hn
    generalize hi' : (start + k) &&& (n - 1) = idx at hidx
    have hi : idx.toNat < slots.size := by rw [hidx, ← hs]; exact Nat.mod_lt _ hpos
    have hget := aget_ok slots idx hi
    have hk1 := succ_toNat k n (by omega)
    have hmeas : ∀ j : UInt32, seek__loop0_measure slots start tag n j n
        = .ok ((n.toNat : Int) - (j.toNat : Int)) := fun _ => rfl
    have hnn : ¬ ((n.toNat : Int) - (k.toNat : Int) < 0) := by omega
    have hat : ∀ h, slots[at_ n.toNat start.toNat k.toNat]'h = slots[idx.toNat] := by
      intro h; congr 1; exact hidx.symm
    by_cases he : Ends slots[idx.toNat] tag
    · left
      refine ⟨idx, k, k.toNat, ?_, by omega, hidx, ⟨by rw [← hidx]; exact hi, by rw [hat]; exact he⟩, hno⟩
      rw [seek__loop0]
      simp [hlt, hmeas, hnn, seek__loop0_body, hi', hget, ends_spec, he, bind, Except.bind, pure, Except.pure]
    · have hno' : ∀ e, e < (k + 1).toNat → ∀ h, ¬ Ends (slots[at_ n.toNat start.toNat e]'h) tag := by
        intro e hlt' h
        rw [hk1] at hlt'
        rcases Nat.lt_or_ge e k.toNat with h1 | h1
        · exact hno e h1 h
        · have : e = k.toNat := by omega
          subst this; rw [hat]; exact he
      have step := ih (k + 1) (by rw [hk1]; omega) (by rw [hk1]; omega) hno'
      have hdec : (n.toNat : Int) - ((k + 1).toNat : Int) < (n.toNat : Int) - (k.toNat : Int) := by
        rw [hk1]; omega
      have hm : seek__loop0_m slots start tag n (k + 1) n < seek__loop0_m slots start tag n k n := by
        unfold seek__loop0_m; simp only [hmeas]; rw [hk1]; omega
      have hun : seek__loop0 slots start tag n k n = seek__loop0 slots start tag n (k + 1) n := by
        rw [seek__loop0]
        simp [-UInt32.toNat_add, hlt, hmeas, hnn, seek__loop0_body, hi', hget, ends_spec, he, hdec, hm,
          bind, Except.bind, pure, Except.pure]
      rw [hun]; exact step

/-- In a table of 2^p slots `seek` never faults, looks at no slot twice, and gives the first slot
from `start` on that is empty or has the tag; the number of slots if there is none. -/
theorem seek_spec (slots : Array Slot) (start tag : UInt32) (p : Nat)
    (hp : p < 32) (hs : slots.size = 2 ^ p) :
    ∃ r, seek slots start tag = .ok r ∧
      ((∃ d, d < slots.size ∧ r.toNat = at_ slots.size start.toNat d ∧
          (∃ h, Ends (slots[at_ slots.size start.toNat d]'h) tag) ∧
          (∀ e, e < d → ∀ h, ¬ Ends (slots[at_ slots.size start.toNat e]'h) tag)) ∨
       (r.toNat = slots.size ∧
          ∀ e, e < slots.size → ∀ h, ¬ Ends (slots[at_ slots.size start.toNat e]'h) tag)) := by
  have hlt : slots.size < 4294967296 := by
    rw [hs]; exact Nat.pow_lt_pow_right (by decide) hp
  have hn : (UInt32.ofNat slots.size).toNat = slots.size := by simp [UInt32.toNat_ofNat', hlt]
  have h := seek_loop slots start tag (UInt32.ofNat slots.size) p (by rw [hn]; exact hs) hn
    slots.size 0 (by simp [hn]) (by simp) (by intro e he; simp at he)
  rw [hn] at h
  rcases h with ⟨r, k', d, heq, hd⟩ | ⟨k', heq, hall⟩
  · refine ⟨r, ?_, Or.inl ⟨d, hd⟩⟩
    unfold seek; simp [len_ok hlt, heq, bind, Except.bind, pure, Except.pure]
  · refine ⟨UInt32.ofNat slots.size, ?_, Or.inr ⟨hn, hall⟩⟩
    unfold seek; simp [len_ok hlt, heq, bind, Except.bind, pure, Except.pure]

/-- `put` writes the entry into the first empty slot from its own on and changes no other slot. -/
private theorem put_loop (slots : Array Slot) (tag node n : UInt32) (p d : Nat)
    (hn : n.toNat = 2 ^ p) (hs : n.toNat = slots.size) (hd : d < n.toNat)
    (hfree : ∃ h, (slots[at_ n.toNat tag.toNat d]'h).node = 0)
    (hbusy : ∀ e, e < d → ∀ h, (slots[at_ n.toNat tag.toNat e]'h).node ≠ 0) :
    ∀ (rem : Nat) (k : UInt32), d - k.toNat = rem → k.toNat ≤ d →
      ∃ k' h, put__loop0 slots tag node n k n = .ok
        (some (UInt32.ofNat d, slots.set (at_ n.toNat tag.toNat d) ⟨tag, node⟩ h),
          slots.set (at_ n.toNat tag.toNat d) ⟨tag, node⟩ h, k') := by
  have hpos : 0 < n.toNat := by omega
  have hN := UInt32.toNat_lt n
  intro rem
  induction rem with
  | zero =>
    intro k hrem hk
    have hkd : k.toNat = d := by omega
    have hkd' : UInt32.ofNat d = k := by rw [← hkd]; exact UInt32.ofNat_toNat
    have hlt : k < n := by rw [UInt32.lt_iff_toNat_lt]; omega
    have hidx := slot_toNat tag k n p hn
    generalize hi' : (tag + k) &&& (n - 1) = idx at hidx
    rw [hkd] at hidx
    have hi : idx.toNat < slots.size := by rw [hidx, ← hs]; exact Nat.mod_lt _ hpos
    obtain ⟨hb, hz⟩ := hfree
    have hz' : slots[idx.toNat].node = 0 := by
      have : slots[idx.toNat] = slots[at_ n.toNat tag.toNat d] := by congr 1
      rw [this]; exact hz
    have hnn : ¬ ((n.toNat : Int) - (k.toNat : Int) < 0) := by omega
    have hmeas : ∀ (s : Array Slot) (j : UInt32), put__loop0_measure s tag node n j n
        = .ok ((n.toNat : Int) - (j.toNat : Int)) := fun _ _ => rfl
    have hset : slots.set idx.toNat ⟨tag, node⟩ hi = slots.set (at_ n.toNat tag.toNat d) ⟨tag, node⟩ hb := by
      congr 1
    refine ⟨k, hb, ?_⟩
    rw [put__loop0]
    simp [hlt, hmeas, hnn, put__loop0_body, hi', aget_ok slots idx hi, aset_ok slots idx _ hi, hz', hkd', hset,
      bind, Except.bind, pure, Except.pure]
  | succ rem ih =>
    intro k hrem hk
    have hlt : k < n := by rw [UInt32.lt_iff_toNat_lt]; omega
    have hidx := slot_toNat tag k n p hn
    generalize hi' : (tag + k) &&& (n - 1) = idx at hidx
    have hi : idx.toNat < slots.size := by rw [hidx, ← hs]; exact Nat.mod_lt _ hpos
    have hz' : slots[idx.toNat].node ≠ 0 := by
      have hb : at_ n.toNat tag.toNat k.toNat < slots.size := by rw [← hidx]; exact hi
      have : slots[idx.toNat] = slots[at_ n.toNat tag.toNat k.toNat] := by congr 1
      rw [this]; exact hbusy k.toNat (by omega) hb
    have hk1 := succ_toNat k n (by omega)
    have hnn : ¬ ((n.toNat : Int) - (k.toNat : Int) < 0) := by omega
    have hmeas : ∀ (s : Array Slot) (j : UInt32), put__loop0_measure s tag node n j n
        = .ok ((n.toNat : Int) - (j.toNat : Int)) := fun _ _ => rfl
    have hdec : (n.toNat : Int) - ((k + 1).toNat : Int) < (n.toNat : Int) - (k.toNat : Int) := by
      rw [hk1]; omega
    have hm : put__loop0_m slots tag node n (k + 1) n < put__loop0_m slots tag node n k n := by
      unfold put__loop0_m; simp only [hmeas]; rw [hk1]; omega
    have step := ih (k + 1) (by rw [hk1]; omega) (by rw [hk1]; omega)
    have hun : put__loop0 slots tag node n k n = put__loop0 slots tag node n (k + 1) n := by
      rw [put__loop0]
      simp [-UInt32.toNat_add, hlt, hmeas, hnn, put__loop0_body, hi', aget_ok slots idx hi, hz', hdec, hm,
        bind, Except.bind, pure, Except.pure]
    rw [hun]; exact step

theorem put_spec (slots : Array Slot) (tag node : UInt32) (p d : Nat)
    (hp : p < 32) (hs : slots.size = 2 ^ p) (hd : d < slots.size)
    (hfree : ∃ h, (slots[at_ slots.size tag.toNat d]'h).node = 0)
    (hbusy : ∀ e, e < d → ∀ h, (slots[at_ slots.size tag.toNat e]'h).node ≠ 0) :
    ∃ h, put slots tag node = .ok
      (UInt32.ofNat d, slots.set (at_ slots.size tag.toNat d) ⟨tag, node⟩ h) := by
  have hlt : slots.size < 4294967296 := by
    rw [hs]; exact Nat.pow_lt_pow_right (by decide) hp
  have hn : (UInt32.ofNat slots.size).toNat = slots.size := by simp [UInt32.toNat_ofNat', hlt]
  have h := put_loop slots tag node (UInt32.ofNat slots.size) p d (by rw [hn]; exact hs) hn
    (by rw [hn]; exact hd) (by rw [hn]; exact hfree) (by rw [hn]; exact hbusy) d 0 (by simp) (by simp)
  rw [hn] at h
  obtain ⟨k', hb, heq⟩ := h
  exact ⟨hb, by unfold put; simp [len_ok hlt, heq, bind, Except.bind, pure, Except.pure]⟩

/-- The smallest power of two that is at least 64 and at least twice the keys; 0 above 2^30 keys. -/
private theorem slots_loop (keys : UInt64) (hk : keys.toNat < 2 ^ 63) :
    ∀ (rem : Nat) (k : UInt64), 32 - k.toNat = rem → 6 ≤ k.toNat → k.toNat ≤ 32 →
      (k.toNat = 6 ∨ 2 ^ (k.toNat - 1) < 2 * keys.toNat) →
      (∃ r k' p, slots_for__loop0 rem keys k 32 = .ok (some r, k') ∧ r.toNat = 2 ^ p ∧ 6 ≤ p ∧ p ≤ 31 ∧
        2 * keys.toNat ≤ 2 ^ p ∧ (p = 6 ∨ 2 ^ (p - 1) < 2 * keys.toNat)) ∨
      (∃ k', slots_for__loop0 rem keys k 32 = .ok (none, k') ∧ 2 ^ 30 < keys.toNat) := by
  have t32 : (32 : UInt64).toNat = 32 := rfl
  have h2 : ((2 : UInt64) * keys).toNat = 2 * keys.toNat := by
    rw [UInt64.toNat_mul]; exact Nat.mod_eq_of_lt (show 2 * keys.toNat < 2 ^ 64 by omega)
  intro rem
  induction rem with
  | zero =>
    intro k hrem h6 h32 hmin
    have hlt : ¬ k < 32 := by rw [UInt64.lt_iff_toNat_lt, t32]; omega
    have : k.toNat = 32 := by omega
    rw [this] at hmin
    right; refine ⟨k, ?_, by omega⟩
    rw [slots_for__loop0]; simp [hlt, pure, Except.pure]
  | succ rem ih =>
    intro k hrem h6 h32 hmin
    have hlt : k < 32 := by rw [UInt64.lt_iff_toNat_lt, t32]; omega
    have hk1 : (k + 1).toNat = k.toNat + 1 := by
      rw [UInt64.toNat_add]; exact Nat.mod_eq_of_lt (show k.toNat + 1 < 2 ^ 64 by omega)
    obtain ⟨c, hc, hcn⟩ : ∃ c, raven_shl_u64 1 (k.toNat : Int) = .ok c ∧ c.toNat = 2 ^ k.toNat := by
      have all : ∀ j : Fin 32, (match raven_shl_u64 1 (j.val : Int) with
          | .ok c => decide (c.toNat = 2 ^ j.val) | .error _ => false) = true := by decide
      have := all ⟨k.toNat, by omega⟩
      simp only at this
      split at this
      · rename_i c hc; exact ⟨c, hc, by simpa using this⟩
      · simp at this
    have hmeas : ∀ k : UInt64, slots_for__loop0_measure keys k 32 = .ok ((32 : Int) - (k.toNat : Int)) := fun _ => rfl
    have hnn : ¬ ((32 : Int) - (k.toNat : Int) < 0) := by omega
    have hdec : (32 : Int) - ((k + 1).toNat : Int) < (32 : Int) - (k.toNat : Int) := by rw [hk1]; omega
    by_cases hge : c ≥ 2 * keys
    · have hge' := UInt64.le_iff_toNat_le.mp hge; rw [h2, hcn] at hge'
      left; refine ⟨c, k, k.toNat, ?_, hcn, h6, by omega, hge', hmin⟩
      have body : slots_for__loop0_body keys k 32 = .ok (2, some c, k) := by
        unfold slots_for__loop0_body; simp [hc, hge, bind, Except.bind, pure, Except.pure]
      rw [slots_for__loop0]
      simp only [hlt, decide_true, Bool.not_true, Bool.false_eq_true, ite_false, hmeas, hnn, body, Nat.succ_ne_zero, dite_false, bind, Except.bind, pure, Except.pure]
      simp
    · have hlt2 : 2 ^ k.toNat < 2 * keys.toNat := by
        have this : ¬ (2 * keys).toNat ≤ c.toNat := fun h => hge (UInt64.le_iff_toNat_le.mpr h)
        rw [h2, hcn] at this; omega
      have body : slots_for__loop0_body keys k 32 = .ok (0, none, k) := by
        unfold slots_for__loop0_body; simp [hc, hge, bind, Except.bind, pure, Except.pure]
      have hun : slots_for__loop0 (rem + 1) keys k 32 = slots_for__loop0 rem keys (k + 1) 32 := by
        rw [slots_for__loop0]
        simp [-UInt64.toNat_add, hlt, hmeas, hnn, body, hdec, bind, Except.bind]
      rw [hun]
      exact ih (k + 1) (by omega) (by omega) (by omega) (Or.inr (by rw [hk1]; exact hlt2))

theorem slots_for_spec (keys : UInt64) (hk : keys.toNat ≤ 2 ^ 30) :
    ∃ r p, slots_for keys = .ok r ∧ r.toNat = 2 ^ p ∧ 6 ≤ p ∧ p ≤ 31 ∧ 2 * keys.toNat ≤ 2 ^ p ∧
      (p = 6 ∨ 2 ^ (p - 1) < 2 * keys.toNat) := by
  rcases slots_loop keys (by omega) 26 6 (by decide) (by decide) (by decide) (Or.inl rfl) with ⟨r, k', p, h, rest⟩ | ⟨_, _, h⟩
  · exact ⟨r, p, by unfold slots_for; simp [h, bind, Except.bind, pure, Except.pure], rest⟩
  · omega

/-- More keys than any input below 2 GiB can hold give 0. -/
theorem slots_for_none (keys : UInt64) (h1 : 2 ^ 30 < keys.toNat) (h2 : keys.toNat < 2 ^ 63) : slots_for keys = .ok 0 := by
  rcases slots_loop keys h2 26 6 (by decide) (by decide) (by decide) (Or.inl rfl) with ⟨r, k', p, _, _, _, hp, h, _⟩ | ⟨k', h, _⟩
  · have := Nat.pow_le_pow_right (show 0 < 2 by decide) hp
    omega
  · unfold slots_for; simp [h, bind, Except.bind, pure, Except.pure]

/-- One step of the library's loops is the next place of the walk that `seek` and `put` make. -/
theorem next_slot_spec (idx n : UInt32) (p : Nat) (hn : n.toNat = 2 ^ p) :
    ∃ r, next_slot idx (n - 1) = .ok r ∧ r.toNat = (idx.toNat + 1) % n.toNat := by
  refine ⟨(idx + 1) &&& (n - 1), rfl, ?_⟩
  exact slot_toNat idx 1 n p hn

/-- From the home of each entry to its slot no slot is empty. -/
def Chain (t : Array Slot) : Prop := ∀ i (h : i < t.size), t[i].node ≠ 0 →
  ∃ d, d < t.size ∧ i = at_ t.size t[i].tag.toNat d ∧
    ∀ e, e < d → ∀ h' : at_ t.size t[i].tag.toNat e < t.size, t[at_ t.size t[i].tag.toNat e].node ≠ 0

theorem chain_empty (n : Nat) : Chain (Array.replicate n ⟨0, 0⟩) := by
  intro i h hne; simp at hne

/-- `put` keeps the chains whole. -/
theorem chain_put (t : Array Slot) (tag node : UInt32) (p d : Nat)
    (hp : p < 32) (hs : t.size = 2 ^ p) (hd : d < t.size) (hnode : node ≠ 0)
    (hfree : ∃ h, (t[at_ t.size tag.toNat d]'h).node = 0)
    (hbusy : ∀ e, e < d → ∀ h, (t[at_ t.size tag.toNat e]'h).node ≠ 0) (hc : Chain t) :
    ∃ k t', put t tag node = .ok (k, t') ∧ t'.size = t.size ∧ Chain t' := by
  obtain ⟨hb, heq⟩ := put_spec t tag node p d hp hs hd hfree hbusy
  refine ⟨_, _, heq, Array.size_set .., ?_⟩
  intro i hi hne
  have hi' : i < t.size := by simpa using hi
  -- a used slot stays used
  have keep : ∀ j (hj : j < t.size) (hj' : j < (t.set (at_ t.size tag.toNat d) ⟨tag, node⟩ hb).size),
      t[j].node ≠ 0 → ((t.set (at_ t.size tag.toNat d) ⟨tag, node⟩ hb)[j]'hj').node ≠ 0 := by
    intro j hj hj' h
    rw [Array.getElem_set]; split
    · exact hnode
    · exact h
  simp only [Array.size_set]
  rw [Array.getElem_set] at hne ⊢
  split
  · rename_i e
    exact ⟨d, hd, e.symm, fun e' he h' => keep _ _ _ (hbusy e' he (by simpa using h'))⟩
  · rename_i e
    rw [ite_eq_right e] at hne
    obtain ⟨d', h1, h2, h3⟩ := hc i hi' hne
    exact ⟨d', h1, h2, fun e' he h' => keep _ _ _ (h3 e' he (by simpa using h'))⟩

/-- The library's search, said with the shipped `seek` and `next_slot`: go to the next slot which is
empty or has the tag; stop if it is empty or its node is the key wanted, otherwise go on behind it. -/
def find (t : Array Slot) (want : UInt32 → Bool) (tag : UInt32) : Nat → UInt32 → Option UInt32
  | 0, _ => none
  | fuel + 1, start =>
    match seek t start tag with
    | .error _ => none
    | .ok r =>
      if h : r.toNat < t.size then
        if t[r.toNat].node = 0 then none
        else if want t[r.toNat].node then some t[r.toNat].node
        else match next_slot r (UInt32.ofNat t.size - 1) with
          | .error _ => none
          | .ok r' => find t want tag fuel r'
      else none

private theorem at_at (n a d e : Nat) : at_ n (at_ n a d) e = at_ n a (d + e) := by
  unfold at_; rw [Nat.mod_add_mod, Nat.add_assoc]

private theorem find_from (t : Array Slot) (want : UInt32 → Bool) (tag : UInt32) (p z : Nat)
    (hp : p < 32) (hs : t.size = 2 ^ p) (hz : z < t.size) (hze : ∃ h, (t[at_ t.size tag.toNat z]'h).node = 0) :
    ∀ (fuel d : Nat) (start : UInt32), z < d + fuel → d ≤ z →
      start.toNat % t.size = at_ t.size tag.toNat d →
      (∀ e, e < d → ∀ h, (t[at_ t.size tag.toNat e]'h).node ≠ 0 ∧
        ¬ ((t[at_ t.size tag.toNat e]'h).tag = tag ∧ want (t[at_ t.size tag.toNat e]'h).node = true)) →
      (∃ x c, c < t.size ∧ find t want tag fuel start = some x ∧
        (∃ h, (t[at_ t.size tag.toNat c]'h) = ⟨tag, x⟩ ∧ x ≠ 0 ∧ want x = true)) ∨
      (find t want tag fuel start = none ∧ ∃ c, c < t.size ∧ (∃ h, (t[at_ t.size tag.toNat c]'h).node = 0) ∧
        ∀ e, e < c → ∀ h, ¬ ((t[at_ t.size tag.toNat e]'h).tag = tag ∧ want (t[at_ t.size tag.toNat e]'h).node = true)) := by
  have hpos : 0 < t.size := by omega
  have hlt32 : t.size < 4294967296 := by rw [hs]; exact Nat.pow_lt_pow_right (by decide) hp
  have hnn : (UInt32.ofNat t.size).toNat = t.size := by simp [UInt32.toNat_ofNat', hlt32]
  intro fuel
  induction fuel with
  | zero => intro d start h1 h2; omega
  | succ fuel ih =>
    intro d start hfuel hdz hstart hno
    have base : ∀ e, at_ t.size start.toNat e = at_ t.size tag.toNat (d + e) := by
      intro e; rw [← at_at, ← hstart]; unfold at_; rw [Nat.mod_add_mod]
    obtain ⟨r, hr, hcase⟩ := seek_spec t start tag p hp hs
    have hzE : ∀ h, TomlProbe.Ends (t[at_ t.size start.toNat (z - d)]'h) tag := by
      intro h; obtain ⟨hb, hz0⟩ := hze
      have e : at_ t.size start.toNat (z - d) = at_ t.size tag.toNat z := by rw [base]; congr 1; omega
      left; simp only [e]; exact hz0
    rcases hcase.symm with ⟨_, hall⟩ | ⟨q, hq, hrq, ⟨hb, hE⟩, hbefore⟩
    · exact absurd (hzE (Nat.mod_lt _ hpos)) (hall (z - d) (by omega) _)
    have hqz : d + q ≤ z := by
      rcases Nat.lt_or_ge (z - d) q with h | h
      · exact absurd (hzE (Nat.mod_lt _ hpos)) (hbefore _ h _)
      · omega
    have hrq' : r.toNat = at_ t.size tag.toNat (d + q) := by rw [hrq, base]
    have hrs : r.toNat < t.size := by rw [hrq']; exact Nat.mod_lt _ hpos
    -- nothing wanted and nothing empty before d + q
    have hno' : ∀ e, e < d + q → ∀ h, (t[at_ t.size tag.toNat e]'h).node ≠ 0 ∧
        ¬ ((t[at_ t.size tag.toNat e]'h).tag = tag ∧ want (t[at_ t.size tag.toNat e]'h).node = true) := by
      intro e he h
      rcases Nat.lt_or_ge e d with h1 | h1
      · exact hno e h1 h
      · have e2 : at_ t.size start.toNat (e - d) = at_ t.size tag.toNat e := by rw [base]; congr 1; omega
        have hb := hbefore (e - d) (by omega) (by rw [e2]; exact h)
        simp only [e2] at hb
        unfold TomlProbe.Ends at hb
        exact ⟨fun k => hb (Or.inl k), fun k => hb (Or.inr k.1)⟩
    have hEr : TomlProbe.Ends t[r.toNat] tag := by simp only [hrq]; exact hE
    unfold find
    simp only [hr, hrs, dite_true]
    by_cases h0 : t[r.toNat].node = 0
    · right; refine ⟨by simp [h0], d + q, by omega, ⟨by rw [← hrq']; exact hrs, by simp only [← hrq']; exact h0⟩, fun e he h => (hno' e he h).2⟩
    have htag : t[r.toNat].tag = tag := by rcases hEr with h | h; exact absurd h h0; exact h
    by_cases hw : want t[r.toNat].node = true
    · left; refine ⟨t[r.toNat].node, d + q, by omega, by simp [h0, hw], by rw [← hrq']; exact hrs, ?_, h0, hw⟩
      simp only [← hrq']
      cases hx : t[r.toNat]; rw [hx] at htag; simp only at htag; rw [htag]
    · obtain ⟨r', hr', hrn⟩ := next_slot_spec r (UInt32.ofNat t.size) p (by rw [hnn]; exact hs)
      rw [hnn] at hrn
      have hne : d + q ≠ z := by
        intro e; obtain ⟨hb, hz0⟩ := hze; apply h0; simp only [hrq', e]; exact hz0
      have step := ih (d + q + 1) r' (by omega) (by omega)
        (by rw [hrn, Nat.mod_mod, hrq']; show at_ t.size (at_ t.size tag.toNat (d + q)) 1 = _; rw [at_at])
        (by
          intro e he h
          rcases Nat.lt_or_ge e (d + q) with h1 | h1
          · exact hno' e h1 h
          · have : e = d + q := by omega
            subst this; simp only [← hrq']; exact ⟨h0, fun k => hw k.2⟩)
      simp only [h0, ite_false, hw, hr', Bool.false_eq_true]
      exact step

/-- A table with whole chains and one empty slot: the search finds a node exactly if an entry with this
tag and a wanted node is in the table, and then gives such a node. For any tag, so for any hash. -/
theorem found_iff_put (t : Array Slot) (want : UInt32 → Bool) (tag : UInt32) (p z : Nat)
    (hp : p < 32) (hs : t.size = 2 ^ p) (hz : z < t.size) (hze : ∃ h, (t[z]'h).node = 0) (hc : Chain t) :
    (∀ x, find t want tag t.size tag = some x → x ≠ 0 ∧ want x = true ∧ ∃ i, ∃ h : i < t.size, t[i] = ⟨tag, x⟩) ∧
    (find t want tag t.size tag = none → ∀ i (h : i < t.size), t[i].node ≠ 0 → t[i].tag = tag → want t[i].node = false) := by
  have hpos : 0 < t.size := by omega
  -- the empty slot as a distance from the home of the tag
  obtain ⟨c, hcs, hcz⟩ : ∃ c, c < t.size ∧ at_ t.size tag.toNat c = z := by
    refine ⟨(z + (t.size - tag.toNat % t.size)) % t.size, Nat.mod_lt _ hpos, ?_⟩
    have hm := Nat.mod_lt tag.toNat hpos
    unfold at_
    rw [Nat.add_mod, Nat.mod_mod, ← Nat.add_mod, ← Nat.mod_add_mod,
      show tag.toNat % t.size + (z + (t.size - tag.toNat % t.size)) = z + t.size by omega, Nat.add_mod_right]
    exact Nat.mod_eq_of_lt hz
  have h := find_from t want tag p c hp hs hcs (by rw [hcz]; exact hze) t.size 0 tag (by omega) (by omega)
    (by unfold at_; rfl) (by intro e he; omega)
  rcases h with ⟨x, c, hcs, hx, hb, he, h0, hw⟩ | ⟨hn, c, hcs, ⟨hcb, hc0⟩, hbefore⟩
  · refine ⟨fun y hy => ?_, fun k => by rw [hx] at k; exact absurd k (by simp)⟩
    rw [hx] at hy; cases hy
    exact ⟨h0, hw, _, hb, he⟩
  · refine ⟨fun y hy => by rw [hn] at hy; exact absurd hy (by simp), fun _ i hi hne htag => ?_⟩
    obtain ⟨d, hds, hid, hdb⟩ := hc i hi hne
    rw [htag] at hid hdb
    have hdc : d < c := by
      rcases Nat.lt_trichotomy d c with h1 | h1 | h1
      · exact h1
      · subst h1; exact absurd hc0 (by simp only [← hid]; exact hne)
      · exact absurd hc0 (hdb c h1 hcb)
    have := hbefore d hdc (by rw [← hid]; exact hi)
    simp only [← hid] at this
    cases hw : want t[i].node with
    | false => rfl
    | true => exact absurd ⟨htag, hw⟩ this

/-- With one empty slot there is a first one on the walk from any tag. -/
theorem first_empty (t : Array Slot) (tag : UInt32) (z : Nat) (hz : z < t.size) (hze : (t[z]'hz).node = 0) :
    ∃ d, d < t.size ∧ (∃ h, (t[at_ t.size tag.toNat d]'h).node = 0) ∧
      ∀ e, e < d → ∀ h, (t[at_ t.size tag.toNat e]'h).node ≠ 0 := by
  have hpos : 0 < t.size := by omega
  obtain ⟨c, hcs, hcz⟩ : ∃ c, c < t.size ∧ at_ t.size tag.toNat c = z := by
    refine ⟨(z + (t.size - tag.toNat % t.size)) % t.size, Nat.mod_lt _ hpos, ?_⟩
    have hm := Nat.mod_lt tag.toNat hpos
    unfold at_
    rw [Nat.add_mod, Nat.mod_mod, ← Nat.add_mod, ← Nat.mod_add_mod,
      show tag.toNat % t.size + (z + (t.size - tag.toNat % t.size)) = z + t.size by omega, Nat.add_mod_right]
    exact Nat.mod_eq_of_lt hz
  have least : ∀ n c, c ≤ n → c < t.size → (∃ h, (t[at_ t.size tag.toNat c]'h).node = 0) →
      ∃ d, d < t.size ∧ (∃ h, (t[at_ t.size tag.toNat d]'h).node = 0) ∧
        ∀ e, e < d → ∀ h, (t[at_ t.size tag.toNat e]'h).node ≠ 0 := by
    intro n
    induction n with
    | zero => intro c hc hs h0; exact ⟨c, hs, h0, fun e he => by omega⟩
    | succ n ih =>
      intro c hc hs h0
      by_cases hx : ∃ e, e < c ∧ ∃ h, (t[at_ t.size tag.toNat e]'h).node = 0
      · obtain ⟨e, he, h⟩ := hx
        exact ih e (by omega) (by omega) h
      · exact ⟨c, hs, h0, fun e he h k => hx ⟨e, he, h, k⟩⟩
  exact least c c (Nat.le_refl _) hcs ⟨by rw [hcz]; exact hz, by simp only [hcz]; exact hze⟩

/-- Entries of `new` taken out of the table: what rolling back a statement does to the slots. -/
def cleared (t : Array Slot) (new : UInt32 → Bool) : Array Slot :=
  t.map fun s => if new s.node then ⟨0, 0⟩ else s

/-- Every empty slot has tag 0 as well as node 0. -/
def ZeroEmpty (t : Array Slot) : Prop :=
  ∀ j (h : j < t.size), t[j].node = 0 → t[j] = ⟨0, 0⟩

/-- Any number of `put`s, newest last, each with an empty slot available. -/
inductive Puts (new : UInt32 → Bool) : Array Slot → Array Slot → Prop
  | refl (t) : Puts new t t
  | step {t t₁ t₂ k} (tag node) : Puts new t t₁ → new node = true →
      (∃ z, ∃ hz : z < t₁.size, t₁[z].node = 0) →
      put t₁ tag node = .ok (k, t₂) → Puts new t t₂

/-- Clearing exactly the entries put by the failed statement gives the table as it was before. -/
theorem undo_newest {new t t'} (p : Nat) (hp : p < 32) (hs : t.size = 2 ^ p)
    (hz0 : ZeroEmpty t) (h : Puts new t t') (h0 : new 0 = false)
    (hold : ∀ i (h : i < t.size), new t[i].node = false) : cleared t' new = t := by
  have clean : ∀ u : Array Slot, (∀ i (h : i < u.size), new u[i].node = false) → cleared u new = u := by
    intro u hu; unfold cleared; apply Array.ext
    · simp
    · intro i h1 h2; simp [hu i h2]
  have inv : cleared t' new = t ∧ t'.size = t.size ∧ ZeroEmpty t' := by
    induction h with
    | refl => exact ⟨clean _ hold, rfl, hz0⟩
    | @step t₁ t₂ k tag node _ hnew hempty hput ih =>
      obtain ⟨ih_clr, ih_sz, ih_ze⟩ := ih
      obtain ⟨z, hz, hz_node⟩ := hempty
      obtain ⟨d, hd, hfree, hbusy⟩ := first_empty t₁ tag z hz hz_node
      obtain ⟨hb, hput_eq⟩ := put_spec t₁ tag node p d hp (ih_sz.trans hs) hd hfree hbusy
      rw [hput] at hput_eq
      have ht2 : t₂ = t₁.set (at_ t₁.size tag.toNat d) ⟨tag, node⟩ hb :=
        (Prod.mk.inj (Except.ok.inj hput_eq)).2
      subst ht2
      obtain ⟨hb', hfree0⟩ := hfree
      have hzero : t₁[at_ t₁.size tag.toNat d]'hb = ⟨0, 0⟩ := ih_ze _ hb hfree0
      have hnode : node ≠ 0 := fun e => by rw [e, h0] at hnew; cases hnew
      refine ⟨?_, by rw [Array.size_set]; exact ih_sz, ?_⟩
      · rw [← ih_clr]
        unfold cleared; apply Array.ext
        · simp
        · intro j h1 h2
          simp only [Array.getElem_map, Array.getElem_set]
          split
          · rename_i e; subst e; simp [hzero, h0]
          · rfl
      · intro j hj hjn
        have hj' : j < t₁.size := by simpa using hj
        rw [Array.getElem_set] at hjn ⊢
        split at hjn
        · exact absurd hjn hnode
        · split
          · contradiction
          · exact ih_ze j hj' hjn
  exact inv.1

/-! Calls do not fault. `*_witness`: the conditions can be met. -/
theorem slots_for_safe (keys : UInt64) (hk : keys.toNat < 2 ^ 63) : slots_for_no_fault keys := by
  unfold slots_for_no_fault
  rcases Nat.lt_or_ge (2 ^ 30) keys.toNat with h | h
  · rw [slots_for_none keys h hk]; rfl
  · obtain ⟨r, p, hr, _⟩ := slots_for_spec keys h
    rw [hr]; rfl
theorem slots_for_witness : ∃ (keys : UInt64) (_ : keys.toNat < 2 ^ 63), True := ⟨100, by decide, trivial⟩
theorem ends_safe (s : Slot) (tag : UInt32) : ends_no_fault s tag := by
  unfold ends_no_fault; rw [ends_spec]; rfl
theorem next_slot_safe (idx mask : UInt32) : next_slot_no_fault idx mask := rfl
theorem seek_safe (slots : Array Slot) (start tag : UInt32) (hs : ∃ p, p < 32 ∧ slots.size = 2 ^ p) :
    seek_no_fault slots start tag := by
  obtain ⟨p, hp, hs⟩ := hs
  obtain ⟨r, hr, _⟩ := seek_spec slots start tag p hp hs
  unfold seek_no_fault; rw [hr]; rfl
theorem seek_witness : ∃ (slots : Array Slot) (_ _ : UInt32) (_ : ∃ p, p < 32 ∧ slots.size = 2 ^ p), True :=
  ⟨#[⟨0, 0⟩], 0, 0, ⟨0, by decide, rfl⟩, trivial⟩
theorem put_safe (slots : Array Slot) (tag node : UInt32) (hs : ∃ p, p < 32 ∧ slots.size = 2 ^ p)
    (he : ∃ i, ∃ h : i < slots.size, slots[i].node = 0) : put_no_fault slots tag node := by
  obtain ⟨p, hp, hs⟩ := hs
  obtain ⟨z, hz, h0⟩ := he
  obtain ⟨d, hd, hf, hb⟩ := first_empty slots tag z hz h0
  obtain ⟨_, hr⟩ := put_spec slots tag node p d hp hs hd hf hb
  unfold put_no_fault; rw [hr]; rfl
theorem put_witness : ∃ (slots : Array Slot) (_ _ : UInt32) (_ : ∃ p, p < 32 ∧ slots.size = 2 ^ p)
    (_ : ∃ i, ∃ h : i < slots.size, slots[i].node = 0), True :=
  ⟨#[⟨0, 0⟩], 0, 1, ⟨0, by decide, rfl⟩, ⟨0, by decide, rfl⟩, trivial⟩

end TomlProbe
