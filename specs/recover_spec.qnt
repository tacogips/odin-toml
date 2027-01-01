// Reading on after errors. A document is a row of statements; units of place and cost are lines.
// `s` is the library's state, moved by the extracted after_error; a statement is read only if `s` stands at it.
// broken, spent, ended, due and lost are the history, written from the README; they never look at `s`.
module recover_spec {
  import toml_resume as r from "./extracted/resume"

  // Kinds of a statement: 0 good, 1 good over 4 lines, 2 header, 3 header again, 4 key again, 5 wrong word,
  // 6 missing comma, 7 missing comma in line 2 of 3, 8 open quote, 9 open [, 10 open {, 11 open """, 12 broken header.
  type Action = Init(int) | Add(int)

  var most: int
  var limit: int
  var line: int      // where the next statement begins
  var id: int
  var s: r::State
  var table: int     // id of its header, -1 at the top
  var repeated: bool
  var lost: bool     // below a broken header
  var open: bool     // the last statement is unclosed
  var behind: bool   // the one before it is, and reading went on behind it
  var keyed: Set[int] // tables with an entry
  var kept: Set[int] // entries the library has, as id * 100 + table + 1
  var due: Set[int]  // entries it must have
  var broken: int    // broken statements read so far
  var spent: int     // lines read a second time
  var ended: bool    // errors or work used up
  var error_line: int
  var before: int    // start before the last error
  var last: Action

  pure def height(k: int): int = if (k == 1) 4 else if (k == 7) 3 else 1
  pure def unclosed(k: int): bool = k == 9 or k == 10 or k == 11
  def is_broken(k: int): bool = k == 3 or k >= 5 or (k == 4 and not(repeated))
  pure def where(k: int, at: int): int = if (k == 7 or unclosed(k)) at + 1 else at

  // `again`: does the search for the next start give a place that is not behind the line? `ahead`: lines it looks ahead.
  action add(k: int, again: bool, ahead: int): bool = {
    val end = line + height(k)
    val reads = s.start == line and not(s.stopped)
    val bad = is_broken(k)
    val after = r::after_error({ ...s, errors: s.errors + 1 }, line, line + 1, if (again) 0 else end,
      height(k) + ahead, end + ahead, limit, most)
    val entry = id * 100 + table + 1
    val cost = height(k) + 2 * ahead // looked at, and read ahead by the parser
    all {
      k != 3 or table >= 0,
      k != 4 or and { keyed.contains(table), not(lost) },
      not(k == 12 and open), // "[x" behind an open bracket may be an element
      not(again) or height(k) == 1,
      last' = Add(k), most' = most, limit' = limit,
      line' = end, id' = id + 1, open' = unclosed(k), behind' = (open and reads),
      s' = if (not(reads)) s else if (bad) after.st else { ...s, start: end },
      before' = if (reads and bad) s.start else before,
      error_line' = if (reads and bad) where(k, line) else error_line,
      kept' = if (reads and k <= 1 and not(lost)) kept.union(Set(entry)) else kept,
      broken' = if (bad and not(ended)) broken + 1 else broken,
      spent' = if (bad and not(ended)) spent + cost else spent,
      ended' = (ended or (bad and (broken + 1 >= most or spent + cost > limit))),
      due' = if (k <= 1 and not(lost) and not(ended)) due.union(Set(entry)) else due,
      table' = if (k == 2) id else table,
      repeated' = if (k == 2 or k == 12) false else if (k == 3) true else repeated,
      lost' = if (k == 2 or k == 3) false else if (k == 12) true else lost,
      keyed' = if (k <= 1 and not(lost)) keyed.union(Set(table)) else keyed,
    }
  }

  action start(m: int, l: int): bool = all {
    last' = Init(m), most' = m, limit' = l, line' = 1, id' = 0,
    s' = { start: 1, reread: 0, errors: 0, stopped: false },
    table' = -1, repeated' = false, lost' = false, open' = false, behind' = false, keyed' = Set(), kept' = Set(), due' = Set(),
    broken' = 0, spent' = 0, ended' = false, error_line' = 0, before' = 0,
  }
  action init = { nondet m = Set(2, 100).oneOf() start(m, 100000) }
  action step = { nondet k = 0.to(12).oneOf() add(k, false, 1) }

  // Good entries around errors are kept; each broken statement gives one error, until reading stops.
  val kept_all = kept == due
  val one_error = s.errors == broken and s.errors <= most
  // Stops exactly if the errors or the work are used up; otherwise it stands at the next statement.
  val stops = s.stopped == ended
  val goes_on = s.stopped or (s.start == line and s.reread == spent and spent <= limit)
  val forward = broken > 0 implies (s.stopped or before < s.start)
  val safe = kept_all and one_error and stops and goes_on and forward

  // Witnesses: each must be violated.
  val never_stops = not(s.stopped)
  val never_silent = not(last == Add(4) and repeated and not(s.stopped) and keyed.contains(table))
  // The entry directly behind an unclosed construct is kept.
  val never_after_open = not(behind and last == Add(0) and kept.contains((id - 1) * 100 + table + 1))
  val never_lost = not(lost and last == Add(0))
}

// Every document of at most 4 statements; small limits, so that reading stops for each of the two reasons.
module recover_check_spec {
  import recover_spec as t

  var steps: int
  action init = {
    nondet m = Set(2, 100).oneOf()
    nondet l = Set(5, 1000).oneOf()
    all { t::start(m, l), steps' = 0 }
  }
  action step = {
    nondet k = 0.to(12).oneOf()
    nondet again = Set(true, false).oneOf()
    all { steps < 4, steps' = steps + 1, t::add(k, again, 1) }
  }
  val safe = t::safe
  // Witness: reading stops because of the work.
  val never_spent = not(t::s.stopped and t::broken < t::most)
}
