// Rules for defining tables. Paths: 0 root, 1 a, 2 b, 3 a.a, 4 a.b, 5 a.a.a, 6 a.a.b.
// Three levels are needed: [a.a] [a] a.a = 1 is the shortest way to a dotted key into a table with a header.
// `made` is what the library finds. opened, scalars, inlines, statics, dotted and lists are the history, written from toml.io.
module table_spec {
  import toml_table as m from "./extracted/table"

  type Action = Init | Header(int) | Element(int) | Pair(int) | Braces(int) | Brackets(int)
  // v1, v2: verdicts for the two parts above the last one; Enter if there is no such part
  type Walk = { v: m::Verdict, made: int -> m::Found }

  pure val PATHS = Set(1, 2, 3, 4, 5, 6)
  pure def up(p: int): int = if (p == 3 or p == 4) 1 else if (p == 5 or p == 6) 3 else 0
  pure def below(p: int): Set[int] = if (p == 1) Set(3, 4, 5, 6) else if (p == 3) Set(5, 6) else Set()

  var made: int -> m::Found
  var section: int
  var opened: Set[int]
  var scalars: Set[int]
  var inlines: Set[int]
  var statics: Set[int]
  var dotted: Set[int]
  var lists: Set[int]
  var last: Action
  var verdict: m::Verdict
  var via1: m::Verdict
  var via2: m::Verdict

  pure def good(v: m::Verdict): bool =
    v == m::Verdict_Create or v == m::Verdict_Enter or v == m::Verdict_Enter_Last
      or v == m::Verdict_Open or v == m::Verdict_Append

  // ---- history only
  def written(p: int): bool = scalars.contains(p) or inlines.contains(p) or statics.contains(p)
  def known(p: int): bool = opened.contains(p) or written(p) or dotted.contains(p) or lists.contains(p)
  def there(p: int): bool = known(p) or below(p).exists(q => known(q))
  def above(p: int): Set[int] = PATHS.filter(q => below(q).contains(p))
  def header_allowed(p: int): bool = and {
    above(p).forall(q => not(written(q))),
    not(known(p)),
  }
  def element_allowed(p: int): bool = and {
    above(p).forall(q => not(written(q))), lists.contains(p) or not(there(p)),
  }
  // Parts between the section and the last one: no table which a header or [[ ]] defined, no value.
  def between(p: int): Set[int] = above(p).filter(q => q != section and not(below(q).contains(section)))
  def value_allowed(p: int): bool = and {
    not(there(p)),
    between(p).forall(q => not(opened.contains(q)) and not(lists.contains(q)) and not(written(q))),
  }

  // The verdict which toml.io asks for, from the history alone.
  def want_header_part(q: int): m::Verdict =
    if (q == 0) m::Verdict_Enter else if (not(there(q))) m::Verdict_Create
    else if (lists.contains(q)) m::Verdict_Enter_Last
    else if (inlines.contains(q)) m::Verdict_Inline_Table_Extended
    else if (statics.contains(q)) m::Verdict_Static_Array_Extended
    else if (scalars.contains(q)) m::Verdict_Key_Is_Not_Table
    else m::Verdict_Enter
  def want_dotted_part(q: int): m::Verdict =
    if (q == 0) m::Verdict_Enter else if (not(there(q))) m::Verdict_Create
    else if (opened.contains(q)) m::Verdict_Dotted_Key_Into_Defined_Table
    else if (lists.contains(q)) m::Verdict_Key_Is_Array_Of_Tables
    else if (inlines.contains(q)) m::Verdict_Inline_Table_Extended
    else if (scalars.contains(q) or statics.contains(q)) m::Verdict_Key_Is_Not_Table
    else m::Verdict_Enter
  def want_table(p: int): m::Verdict =
    if (opened.contains(p)) m::Verdict_Duplicate_Table
    else if (dotted.contains(p)) m::Verdict_Table_Defined_By_Dotted_Key
    else if (lists.contains(p)) m::Verdict_Key_Is_Array_Of_Tables
    else if (inlines.contains(p)) m::Verdict_Inline_Table_Extended
    else if (scalars.contains(p) or statics.contains(p)) m::Verdict_Key_Is_Not_Table
    else if (there(p)) m::Verdict_Open else m::Verdict_Create
  def want_array(p: int): m::Verdict =
    if (lists.contains(p)) m::Verdict_Append
    else if (statics.contains(p)) m::Verdict_Static_Array_Extended
    else if (scalars.contains(p)) m::Verdict_Key_Is_Not_Table
    else if (there(p)) m::Verdict_Key_Is_Table else m::Verdict_Create
  def want_value(p: int): m::Verdict = if (there(p)) m::Verdict_Duplicate_Key else m::Verdict_Create
  // The first refusal decides; behind it nothing is asked.
  pure def after(before: m::Verdict, v: m::Verdict): m::Verdict = if (good(before)) v else before

  // ---- the library's way: part after part
  pure def enter(w: Walk, p: int, by_key: bool): Walk =
    if (not(good(w.v))) w else if (p == 0) { v: m::Verdict_Enter, made: w.made } else {
      val found = w.made.get(p)
      val v = if (by_key) m::dotted_part(found).ret else m::header_part(found).ret
      val made2 = if (not(good(v))) w.made
        else if (by_key) w.made.set(p, m::Found_Dotted)
        else if (found == m::Found_Nothing) w.made.set(p, m::Found_Implicit)
        else w.made
      { v: v, made: made2 }
    }
  pure def from(made0: int -> m::Found): Walk = { v: m::Verdict_Enter, made: made0 }
  pure def skip(p: int, sec: int): int = if (p == sec or below(p).contains(sec)) 0 else p

  action unchanged = all {
    made' = made, section' = section, opened' = opened, scalars' = scalars, inlines' = inlines, statics' = statics, dotted' = dotted, lists' = lists,
  }

  action header(p: int): bool = {
    val w1 = enter(from(made), up(up(p)), false)
    val w = enter({ v: w1.v, made: w1.made }, up(p), false)
    val v = if (good(w.v)) m::table_key(w.made.get(p)).ret else w.v
    all {
      last' = Header(p), verdict' = v, via1' = w1.v, via2' = w.v,
      if (good(v)) all {
        made' = w.made.set(p, m::Found_Header), section' = p, opened' = opened.union(Set(p)),
        scalars' = scalars, inlines' = inlines, statics' = statics, dotted' = dotted, lists' = lists,
      } else unchanged,
    }
  }

  action element(p: int): bool = {
    val w1 = enter(from(made), up(up(p)), false)
    val w = enter({ v: w1.v, made: w1.made }, up(p), false)
    val v = if (good(w.v)) m::array_key(w.made.get(p)).ret else w.v
    val gone = below(p)
    all {
      last' = Element(p), verdict' = v, via1' = w1.v, via2' = w.v,
      if (good(v)) all {
        made' = gone.fold(w.made, (acc, q) => acc.set(q, m::Found_Nothing)).set(p, m::Found_Tables),
        section' = p, opened' = opened.exclude(gone), scalars' = scalars.exclude(gone),
        inlines' = inlines.exclude(gone), statics' = statics.exclude(gone),
        dotted' = dotted.exclude(gone), lists' = lists.exclude(gone).union(Set(p)),
      } else unchanged,
    }
  }

  pure def found_of(k: int): m::Found = if (k == 0) m::Found_Scalar else if (k == 1) m::Found_Inline else m::Found_Static
  pure def action_of(k: int, p: int): Action = if (k == 0) Pair(p) else if (k == 1) Braces(p) else Brackets(p)

  action value(p: int, k: int): bool = {
    val w1 = enter(from(made), skip(up(up(p)), section), true)
    val w = enter({ v: w1.v, made: w1.made }, skip(up(p), section), true)
    val v = if (good(w.v)) m::value_key(w.made.get(p)).ret else w.v
    all {
      section == 0 or above(p).contains(section),
      last' = action_of(k, p), verdict' = v, via1' = w1.v, via2' = w.v,
      if (good(v)) all {
        made' = w.made.set(p, found_of(k)),
        scalars' = if (k == 0) scalars.union(Set(p)) else scalars, inlines' = if (k == 1) inlines.union(Set(p)) else inlines,
        statics' = if (k == 2) statics.union(Set(p)) else statics, dotted' = dotted.union(between(p)),
        section' = section, opened' = opened, lists' = lists,
      } else unchanged,
    }
  }

  action init = all {
    made' = PATHS.mapBy(p => m::Found_Nothing), section' = 0, opened' = Set(), scalars' = Set(), inlines' = Set(), statics' = Set(), dotted' = Set(), lists' = Set(),
    last' = Init, verdict' = m::Verdict_Create, via1' = m::Verdict_Enter, via2' = m::Verdict_Enter,
  }
  action step = {
    nondet p = PATHS.oneOf()
    any { header(p), element(p), value(p, 0), value(p, 1), value(p, 2) }
  }

  // Each table has one maker; nothing stands below a written value; the library's view is the history.
  val one_maker = PATHS.forall(p => and {
    not(opened.contains(p) and dotted.contains(p)), not(lists.contains(p) and dotted.contains(p)),
    not(opened.contains(p) and lists.contains(p)),
    written(p) implies and { not(opened.contains(p)), not(dotted.contains(p)), not(lists.contains(p)),
      below(p).forall(q => not(known(q))) },
  })
  val same = PATHS.forall(p => and {
    (made.get(p) == m::Found_Nothing) == not(there(p)),
    (made.get(p) == m::Found_Header) == opened.contains(p),
    (made.get(p) == m::Found_Dotted) == dotted.contains(p),
    (made.get(p) == m::Found_Tables) == lists.contains(p),
    (made.get(p) == m::Found_Scalar) == scalars.contains(p),
    (made.get(p) == m::Found_Inline) == inlines.contains(p),
    (made.get(p) == m::Found_Static) == statics.contains(p),
  })
  val safe = one_maker and same

  // Witnesses: each must be violated.
  val no_dotted_into_defined = verdict != m::Verdict_Dotted_Key_Into_Defined_Table
  val no_defined_by_dotted = verdict != m::Verdict_Table_Defined_By_Dotted_Key
  val no_open = verdict != m::Verdict_Open
  val no_key_is_list = not(verdict == m::Verdict_Key_Is_Array_Of_Tables and last == Pair(5))
}

// The right verdict for every part of every statement, and accepted exactly if the history allows it,
// for every document of at most 4 statements.
module table_check_spec {
  import toml_table as m from "./extracted/table"
  import table_spec as t

  var allowed: bool
  var want1: m::Verdict
  var want2: m::Verdict
  var want: m::Verdict
  var steps: int
  action init = all {
    t::init, allowed' = true, want1' = m::Verdict_Enter, want2' = m::Verdict_Enter, want' = m::Verdict_Create, steps' = 0,
  }
  action compare(a: bool, v1: m::Verdict, v2: m::Verdict, v: m::Verdict): bool = all {
    allowed' = a, want1' = v1, want2' = t::after(v1, v2), want' = t::after(t::after(v1, v2), v),
  }
  action step = {
    nondet p = t::PATHS.oneOf()
    nondet k = Set(0, 1, 2).oneOf()
    val a1 = t::up(t::up(p))
    val a2 = t::up(p)
    val h1 = t::want_header_part(a1)
    val h2 = t::want_header_part(a2)
    all {
      steps < 4, steps' = steps + 1,
      any {
        all { t::header(p), compare(t::header_allowed(p), h1, h2, t::want_table(p)) },
        all { t::element(p), compare(t::element_allowed(p), h1, h2, t::want_array(p)) },
        all { t::value(p, k), compare(t::value_allowed(p), t::want_dotted_part(t::skip(a1, t::section)),
          t::want_dotted_part(t::skip(a2, t::section)), t::want_value(p)) },
      },
    }
  }
  val exact = t::good(t::verdict) == allowed
  val right_verdict = t::via1 == want1 and t::via2 == want2 and t::verdict == want
  val safe = t::safe and exact and right_verdict
}
