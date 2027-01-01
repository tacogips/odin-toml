import proofs.extracted.Utf8
import proofs.ScanProofs

namespace TomlUtf8

/-- RFC 3629, section 3, as sums: the bytes of a code point. -/
def specBytes (c : Nat) : List Nat :=
  if c < 0x80 then [c]
  else if c < 0x800 then [0xC0 + c / 64, 0x80 + c % 64]
  else if c < 0x10000 then [0xE0 + c / 4096, 0x80 + c / 64 % 64, 0x80 + c % 64]
  else [0xF0 + c / 262144, 0x80 + c / 4096 % 64, 0x80 + c / 64 % 64, 0x80 + c % 64]

def taken (e : Encoded) : List Nat := (e.bytes.toList.take e.len.toNat).map UInt8.toNat

/-- The length fits the array, and the bytes behind it are zero. -/
def Rest (e : Encoded) : Prop := e.len.toNat ≤ 4 ∧ ∀ b ∈ e.bytes.toList.drop e.len.toNat, b = 0

private theorem add_ok {a b : UInt32} (h : a.toNat + b.toNat < 4294967296) :
    raven_add_u32 a b = .ok (a + b) := by unfold raven_add_u32; exact ite_eq_left h

/-- `encode` never faults for a code point and gives exactly the bytes of RFC 3629. -/
private theorem encode_bytes (cp : UInt32) (h : cp.toNat ≤ 0x10FFFF) :
    ∃ e, encode cp = .ok e ∧ taken e = specBytes cp.toNat ∧ Rest e := by
  have e1 : (cp < (128 : UInt32)) ↔ cp.toNat < 0x80 := UInt32.lt_iff_toNat_lt
  have e2 : (cp < (2048 : UInt32)) ↔ cp.toNat < 0x800 := UInt32.lt_iff_toNat_lt
  have e3 : (cp < (65536 : UInt32)) ↔ cp.toNat < 0x10000 := UInt32.lt_iff_toNat_lt
  have add : ∀ (a b : UInt32), a.toNat ≤ 240 → b.toNat ≤ 4096 → raven_add_u32 a b = .ok (a + b) :=
    fun a b h1 h2 => add_ok (by omega)
  have q1 : (cp / 64).toNat = cp.toNat / 64 := UInt32.toNat_div ..
  have q2 : (cp / 4096).toNat = cp.toNat / 4096 := UInt32.toNat_div ..
  have q3 : (cp / 262144).toNat = cp.toNat / 262144 := UInt32.toNat_div ..
  have r0 : (cp % 64).toNat = cp.toNat % 64 := UInt32.toNat_mod ..
  have r1 : (cp / 64 % 64).toNat = cp.toNat / 64 % 64 := by rw [UInt32.toNat_mod, q1]; rfl
  have r2 : (cp / 4096 % 64).toNat = cp.toNat / 4096 % 64 := by rw [UInt32.toNat_mod, q2]; rfl
  have b : ∀ (a x : UInt32), a.toNat + x.toNat < 256 →
      (raven_ofint_u8 ((a + x).toNat : Int)).toNat = a.toNat + x.toNat := by
    intro a x hx
    have hs : (a + x).toNat = a.toNat + x.toNat := by
      rw [UInt32.toNat_add]; exact Nat.mod_eq_of_lt (by omega)
    unfold raven_ofint_u8
    rw [hs, UInt8.toNat_ofNat']
    omega
  by_cases h1 : cp.toNat < 0x80
  · have hc : (raven_ofint_u8 (cp.toNat : Int)).toNat = cp.toNat := by
      unfold raven_ofint_u8; rw [UInt8.toNat_ofNat']; omega
    refine ⟨_, by unfold encode; simp only [e1.mpr h1, decide_true, ite_true, pure, Except.pure]; rfl, ?_, by simp [Rest]⟩
    simp [taken, specBytes, h1, hc]
  have n1 : ¬ cp < (128 : UInt32) := fun k => h1 (e1.mp k)
  have a0 := add 128 (cp % 64) (by decide) (by rw [r0]; omega)
  have a1 := add 128 (cp / 64 % 64) (by decide) (by rw [r1]; omega)
  have a2 := add 128 (cp / 4096 % 64) (by decide) (by rw [r2]; omega)
  have b0 := b 128 (cp % 64) (by rw [r0]; show 128 + _ < 256; omega)
  have b1 := b 128 (cp / 64 % 64) (by rw [r1]; show 128 + _ < 256; omega)
  have b2 := b 128 (cp / 4096 % 64) (by rw [r2]; show 128 + _ < 256; omega)
  rw [r0] at b0; rw [r1] at b1; rw [r2] at b2
  by_cases h2 : cp.toNat < 0x800
  · have l := add 192 (cp / 64) (by decide) (by rw [q1]; omega)
    have bl := b 192 (cp / 64) (by rw [q1]; show 192 + _ < 256; omega)
    rw [q1] at bl
    refine ⟨_, by
      unfold encode
      simp only [n1, e2.mpr h2, a0, l, decide_true, decide_false, Bool.false_eq_true, ite_true, ite_false, bind, Except.bind, pure, Except.pure]; rfl, ?_, by simp [Rest]⟩
    simp only [taken, specBytes, h1, h2, ite_true, ite_false]
    simpa using ⟨bl, b0⟩
  have n2 : ¬ cp < (2048 : UInt32) := fun k => h2 (e2.mp k)
  by_cases h3 : cp.toNat < 0x10000
  · have l := add 224 (cp / 4096) (by decide) (by rw [q2]; omega)
    have bl := b 224 (cp / 4096) (by rw [q2]; show 224 + _ < 256; omega)
    rw [q2] at bl
    refine ⟨_, by
      unfold encode
      simp only [n1, n2, e3.mpr h3, a0, a1, l, decide_true, decide_false, Bool.false_eq_true, ite_true, ite_false, bind, Except.bind, pure, Except.pure]; rfl, ?_, by simp [Rest]⟩
    simp only [taken, specBytes, h1, h2, h3, ite_true, ite_false]
    simpa using ⟨bl, b1, b0⟩
  have n3 : ¬ cp < (65536 : UInt32) := fun k => h3 (e3.mp k)
  have l := add 240 (cp / 262144) (by decide) (by rw [q3]; omega)
  have bl := b 240 (cp / 262144) (by rw [q3]; show 240 + _ < 256; omega)
  rw [q3] at bl
  refine ⟨_, by
    unfold encode
    simp only [n1, n2, n3, a0, a1, a2, l, decide_false, Bool.false_eq_true, ite_false, bind, Except.bind, pure, Except.pure]; rfl, ?_, by simp [Rest]⟩
  simp only [taken, specBytes, h1, h2, h3, ite_false]
  simpa using ⟨bl, b2, b1, b0⟩

/-- Decoding by the bit patterns of RFC 3629, section 3: 0xxxxxxx, 110xxxxx 10xxxxxx, and so on.
`/` takes the marking bits, `%` the free ones. Says nothing about shortest forms. -/
def decode : List Nat → Option Nat
  | [a] => if a < 128 then some a else none
  | [a, b] => if a / 32 = 6 ∧ b / 64 = 2 then some (a % 32 * 64 + b % 64) else none
  | [a, b, c] => if a / 16 = 14 ∧ b / 64 = 2 ∧ c / 64 = 2 then some ((a % 16 * 64 + b % 64) * 64 + c % 64) else none
  | [a, b, c, d] =>
    if a / 8 = 30 ∧ b / 64 = 2 ∧ c / 64 = 2 ∧ d / 64 = 2 then some (((a % 8 * 64 + b % 64) * 64 + c % 64) * 64 + d % 64) else none
  | _ => none

/-- `encode` never faults; decoding its bytes gives the code point back, and no shorter form does. -/
theorem encode_spec (cp : UInt32) (h : cp.toNat ≤ 0x10FFFF) :
    ∃ e, encode cp = .ok e ∧ Rest e ∧ decode (taken e) = some cp.toNat ∧
      ∀ l, decode l = some cp.toNat → (taken e).length ≤ l.length := by
  obtain ⟨e, he, ht, hr⟩ := encode_bytes cp h
  refine ⟨e, he, hr, ?_, ?_⟩ <;> rw [ht] <;> unfold specBytes <;> generalize cp.toNat = c at h
  · split
    · simp only [decode]; rw [ite_eq_left (by omega)]
    split
    · simp only [decode]; rw [ite_eq_left (by omega)]; congr 1; omega
    split
    · simp only [decode]; rw [ite_eq_left (by omega)]; congr 1; omega
    · simp only [decode]; rw [ite_eq_left (by omega)]; congr 1; omega
  · intro l hl
    unfold decode at hl
    split at hl <;> (try split at hl) <;> simp at hl <;> (repeat' split) <;>
      simp only [List.length_cons, List.length_nil] <;> omega

/-- A code point written with `digits` hexadecimal digits never needs more bytes than digits. The raw escape
has two bytes more (`\\x`, `\\u`, `\\U`), so decoded text may be written over its raw form. -/
theorem encode_not_longer (cp : UInt32) (digits : Nat) (h : cp.toNat ≤ 0x10FFFF) (hd : cp.toNat < 16 ^ digits)
    (h0 : 0 < digits) : ∃ e, encode cp = .ok e ∧ e.len.toNat ≤ digits := by
  obtain ⟨e, he, ht, hr, _⟩ := encode_bytes cp h
  refine ⟨e, he, ?_⟩
  have hl : e.len.toNat = (specBytes cp.toNat).length := by
    rw [← ht]; simp only [taken, List.length_map, List.length_take, Vector.length_toList]; omega
  rw [hl]; unfold specBytes
  generalize cp.toNat = c at h hd
  match digits, h0 with
  | 1, _ => rw [ite_eq_left (by omega)]; simp
  | 2, _ => (repeat' split) <;> simp only [List.length_cons, List.length_nil] <;> omega
  | 3, _ => (repeat' split) <;> simp only [List.length_cons, List.length_nil] <;> omega
  | n + 4, _ => (repeat' split) <;> simp only [List.length_cons, List.length_nil] <;> omega

/-- At most 0x10FFFF and no surrogate (Unicode, D76). -/
theorem is_scalar_spec (cp : UInt32) :
    is_scalar cp = .ok (decide (cp.toNat ≤ 0x10FFFF ∧ ¬ (0xD800 ≤ cp.toNat ∧ cp.toNat ≤ 0xDFFF))) := by
  unfold is_scalar
  simp only [pure, Except.pure, Except.ok.injEq, UInt32.lt_iff_toNat_lt, UInt32.le_iff_toNat_le, gt_iff_lt, UInt32.reduceToNat]
  rw [Bool.eq_iff_iff]; simp; omega

/-- The two packages agree: the scanner takes the bytes of `encode` as one whole character exactly if
the code point is a scalar value, and as no character otherwise. -/
theorem encode_accepted (cp : UInt32) (h : cp.toNat ≤ 0x10FFFF) :
    ∃ e n, encode cp = .ok e ∧ TomlScan.seq_len ((taken e).map UInt8.ofNat).toArray 0 = .ok n ∧
      (is_scalar cp = .ok true ↔ n.toNat = (taken e).length) ∧ (is_scalar cp = .ok false ↔ n = 0) := by
  obtain ⟨e, he, ht, _⟩ := encode_bytes cp h
  have hsize : ((taken e).map UInt8.ofNat).toArray.size < 18446744073709551616 := by
    rw [ht]; unfold specBytes; (repeat' split) <;> simp
  have hpos : 0 < (taken e).length := by rw [ht]; unfold specBytes; (repeat' split) <;> simp
  obtain ⟨n, hn, _⟩ := TomlScan.seq_len_spec _ 0 hsize
  refine ⟨e, n, he, hn, ?_⟩
  have hcase := TomlScan.seq_len_zero hsize hn
  rw [is_scalar_spec]
  simp only [Except.ok.injEq, decide_eq_true_iff, decide_eq_false_iff_not]
  have z : (0 : UInt64).toNat = 0 := rfl
  rw [z] at hcase
  have b : ∀ x : Nat, x < 256 → (UInt8.ofNat x).toNat = x := fun x hx => by rw [UInt8.toNat_ofNat']; omega
  -- what the scanner sees
  have yes : (cp.toNat ≤ 0x10FFFF ∧ ¬ (0xD800 ≤ cp.toNat ∧ cp.toNat ≤ 0xDFFF)) →
      TomlScan.Char ((taken e).map UInt8.ofNat).toArray 0 (taken e).length := by
    rw [ht]; unfold specBytes; generalize cp.toNat = c at h; intro hsc
    split
    · refine ⟨by simp, Or.inl ⟨rfl, ?_⟩⟩
      simp only [TomlScan.get, List.map, Array.getD_eq_getD_getElem?, List.getElem?_toArray, List.getElem?_cons_zero, Option.getD_some]
      rw [b _ (by omega)]; omega
    split
    · refine ⟨by simp, Or.inr (Or.inl ⟨rfl, ?_⟩)⟩
      simp only [TomlScan.get, TomlScan.Tail, List.map, Array.getD_eq_getD_getElem?, List.getElem?_toArray, List.getElem?_cons_zero, List.getElem?_cons_succ, Nat.zero_add, Option.getD_some]
      rw [b _ (by omega), b _ (by omega)]; omega
    split
    · refine ⟨by simp, Or.inr (Or.inr (Or.inl ⟨rfl, ?_⟩))⟩
      simp only [TomlScan.get, TomlScan.Three, TomlScan.Tail, List.map, Array.getD_eq_getD_getElem?, List.getElem?_toArray, List.getElem?_cons_zero, List.getElem?_cons_succ, Nat.zero_add, Option.getD_some]
      rw [b _ (by omega), b _ (by omega), b _ (by omega)]; omega
    · refine ⟨by simp, Or.inr (Or.inr (Or.inr ⟨rfl, ?_⟩))⟩
      simp only [TomlScan.get, TomlScan.Four, TomlScan.Tail, List.map, Array.getD_eq_getD_getElem?, List.getElem?_toArray, List.getElem?_cons_zero, List.getElem?_cons_succ, Nat.zero_add, Option.getD_some]
      rw [b _ (by omega), b _ (by omega), b _ (by omega), b _ (by omega)]; omega
  have no : (0xD800 ≤ cp.toNat ∧ cp.toNat ≤ 0xDFFF) → ∀ l, ¬ TomlScan.Char ((taken e).map UInt8.ofNat).toArray 0 l := by
    rw [ht]; unfold specBytes; generalize cp.toNat = c at h; intro hsu l hc
    rw [ite_eq_right (by omega), ite_eq_right (by omega), ite_eq_left (by omega)] at hc
    have hc := hc.2
    simp only [TomlScan.get, TomlScan.Three, TomlScan.Four, TomlScan.Tail, List.map, Array.getD_eq_getD_getElem?, List.getElem?_toArray, List.getElem?_cons_zero, List.getElem?_cons_succ, Nat.zero_add, Option.getD_some] at hc
    rw [b _ (by omega : 224 + c / 4096 < 256), b _ (by omega : 128 + c / 64 % 64 < 256), b _ (by omega : 128 + c % 64 < 256)] at hc
    omega
  by_cases hs : 0xD800 ≤ cp.toNat ∧ cp.toNat ≤ 0xDFFF
  · rcases hcase with ⟨rfl, _⟩ | ⟨_, hc⟩
    · exact ⟨⟨fun k => absurd hs k.2, fun k => by rw [z] at k; omega⟩, ⟨fun _ => rfl, fun _ k => k.2 hs⟩⟩
    · exact absurd hc (no hs _)
  · have hy := yes ⟨h, hs⟩
    rcases hcase with ⟨_, hno⟩ | ⟨h0, hc⟩
    · exact absurd hy (hno _)
    · exact ⟨⟨fun _ => hc.unique hy, fun _ => ⟨h, hs⟩⟩, ⟨fun k => absurd ⟨h, hs⟩ k, fun k => absurd k h0⟩⟩

/-! Calls do not fault. `*_witness`: the condition can be met. -/
theorem is_scalar_safe (cp : UInt32) : is_scalar_no_fault cp := by
  unfold is_scalar_no_fault; rw [is_scalar_spec]; rfl
theorem encode_safe (cp : UInt32) (h : cp.toNat ≤ 0x10FFFF) : encode_no_fault cp := by
  obtain ⟨e, he, _⟩ := encode_spec cp h
  unfold encode_no_fault; rw [he]; rfl
theorem encode_witness : ∃ (cp : UInt32) (_ : cp.toNat ≤ 0x10FFFF), True := ⟨0x10FFFF, by decide, trivial⟩

end TomlUtf8
