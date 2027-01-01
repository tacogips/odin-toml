// raven-ir extract-quint (raven-ir/1 quint)
// GENERATED from Odin source. Do not edit; regenerate with `raven-ir extract-quint`.
// source: core/resume
// source-file: resume.odin sha256=8fb199451f9a2e97638982af8c7341665b63886261d40f241600cd50b91d567d
// overflow-default: wrap
// body-sha256: dbf5c588929bbdcb6709f0cc345d199cef1d7df200325169af55bdcb8a83a343
module toml_resume {
  // ---- fixed-width integer primitives (Quint `int` is unbounded) ----
  pure def wrap_modulo(x: int, modulus: int): int = if (x % modulus < 0) x % modulus + modulus else x % modulus
  pure def wrap_u64(x: int): int = wrap_modulo(x, 18446744073709551616)
  
  // resume.odin:4:1
  type State = { start: int, reread: int, errors: int, stopped: bool }
  
  // resume.odin:12:1
  pure def work_limit(n: int): { ret: int, fault: bool } = {
    val f0 = { done: false, fault: false, ret: 0 }
    val t2 = (32 * n)
    val t3 = (wrap_u64(t2) + 1048576)
    val f1 = { ...f0, ret: wrap_u64(t3), done: true }
    { ret: f1.ret, fault: f1.fault }
  }
  
  // resume.odin:17:1
  pure def next_start(line: int, next_line: int, wanted: int): { ret: int, fault: bool } = {
    val f0 = { done: false, fault: false, ret: 0 }
    val f1 = if ((wanted > line)) {
      val f2 = { ...f0, ret: wanted, done: true }
      f2
    } else {
      f0
    }
    val f3 = if (f1.done) f1 else {
      val f4 = { ...f1, ret: next_line, done: true }
      f4
    }
    { ret: f3.ret, fault: f3.fault }
  }
  
  // resume.odin:26:1
  pure def after_error(state_in: State, line: int, next_line: int, wanted: int, looked: int, reached: int, limit: int, max_errors: int): { st: State, fault: bool } = {
    val f0 = { st: state_in, done: false, fault: false, l7_to: 0 }
    val f1 = if ((f0.st.errors >= max_errors)) {
      val f2 = { ...f0, st: { ...f0.st, stopped: true } }
      val f3 = { ...f2, done: true }
      f3
    } else {
      f0
    }
    val f4 = if (f1.done) f1 else {
      val t5 = next_start(line, next_line, wanted)
      val f6 = if (t5.fault) { ...f1, done: true, fault: true } else { ...f1, l7_to: t5.ret }
      f6
    }
    val f7 = if (f4.done) f4 else {
      val t8 = (f4.st.reread + looked)
      val f9 = { ...f4, st: { ...f4.st, reread: wrap_u64(t8) } }
      f9
    }
    val f10 = if (f7.done) f7 else {
      val f11 = if ((reached > f7.l7_to)) {
        val t12 = (reached - f7.l7_to)
        val t13 = (f7.st.reread + wrap_u64(t12))
        val f14 = { ...f7, st: { ...f7.st, reread: wrap_u64(t13) } }
        f14
      } else {
        f7
      }
      f11
    }
    val f15 = if (f10.done) f10 else {
      val f16 = if ((f10.st.reread > limit)) {
        val f17 = { ...f10, st: { ...f10.st, stopped: true } }
        val f18 = { ...f17, done: true }
        f18
      } else {
        f10
      }
      f16
    }
    val f19 = if (f15.done) f15 else {
      val f20 = { ...f15, st: { ...f15.st, start: f15.l7_to } }
      f20
    }
    { st: if (f19.fault) state_in else f19.st, fault: f19.fault }
  }
  
}
