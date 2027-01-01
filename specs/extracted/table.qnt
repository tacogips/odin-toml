// raven-ir extract-quint (raven-ir/1 quint)
// GENERATED from Odin source. Do not edit; regenerate with `raven-ir extract-quint`.
// source: core/table
// source-file: table.odin sha256=6f7fa52933edd1b827b193c448e60569b2ce8e5242017fd9a14e1c8bf399e3ad
// overflow-default: wrap
// body-sha256: afce7b41feb9a19d3352f486e57e463ca018513e99edff3b5218f1009e2168cd
module toml_table {
  // ---- fixed-width integer primitives (Quint `int` is unbounded) ----
  pure def enum_value_Found(x: Found): int = match x { | Found_Nothing => 0 | Found_Implicit => 1 | Found_Header => 2 | Found_Dotted => 3 | Found_Inline => 4 | Found_Tables => 5 | Found_Static => 6 | Found_Scalar => 7 }
  
  // table.odin:4:1
  type Found = Found_Nothing | Found_Implicit | Found_Header | Found_Dotted | Found_Inline | Found_Tables | Found_Static | Found_Scalar
  // table.odin:15:1
  type Verdict = Verdict_Create | Verdict_Enter | Verdict_Enter_Last | Verdict_Open | Verdict_Append | Verdict_Duplicate_Key | Verdict_Duplicate_Table | Verdict_Table_Defined_By_Dotted_Key | Verdict_Dotted_Key_Into_Defined_Table | Verdict_Inline_Table_Extended | Verdict_Static_Array_Extended | Verdict_Key_Is_Array_Of_Tables | Verdict_Key_Is_Table | Verdict_Key_Is_Not_Table
  
  // table.odin:33:1
  pure def header_part(found: Found): { ret: Verdict, fault: bool } = {
    val f0 = { done: false, fault: false, ret: Verdict_Create }
    val t1 = enum_value_Found(found)
    val f2 = if (t1 == 0) {
      val f3 = { ...f0, ret: Verdict_Create, done: true }
      f3
    } else if (t1 == 1 or t1 == 2 or t1 == 3) {
      val f4 = { ...f0, ret: Verdict_Enter, done: true }
      f4
    } else if (t1 == 5) {
      val f5 = { ...f0, ret: Verdict_Enter_Last, done: true }
      f5
    } else if (t1 == 4) {
      val f6 = { ...f0, ret: Verdict_Inline_Table_Extended, done: true }
      f6
    } else if (t1 == 6) {
      val f7 = { ...f0, ret: Verdict_Static_Array_Extended, done: true }
      f7
    } else {
      val f8 = { ...f0, ret: Verdict_Key_Is_Not_Table, done: true }
      f8
    }
    { ret: f2.ret, fault: f2.fault }
  }
  
  // table.odin:51:1
  pure def dotted_part(found: Found): { ret: Verdict, fault: bool } = {
    val f0 = { done: false, fault: false, ret: Verdict_Create }
    val t1 = enum_value_Found(found)
    val f2 = if (t1 == 0) {
      val f3 = { ...f0, ret: Verdict_Create, done: true }
      f3
    } else if (t1 == 1 or t1 == 3) {
      val f4 = { ...f0, ret: Verdict_Enter, done: true }
      f4
    } else if (t1 == 2) {
      val f5 = { ...f0, ret: Verdict_Dotted_Key_Into_Defined_Table, done: true }
      f5
    } else if (t1 == 4) {
      val f6 = { ...f0, ret: Verdict_Inline_Table_Extended, done: true }
      f6
    } else if (t1 == 5) {
      val f7 = { ...f0, ret: Verdict_Key_Is_Array_Of_Tables, done: true }
      f7
    } else {
      val f8 = { ...f0, ret: Verdict_Key_Is_Not_Table, done: true }
      f8
    }
    { ret: f2.ret, fault: f2.fault }
  }
  
  // table.odin:68:1
  pure def value_key(found: Found): { ret: Verdict, fault: bool } = {
    val f0 = { done: false, fault: false, ret: Verdict_Create }
    val f1 = if ((found == Found_Nothing)) {
      val f2 = { ...f0, ret: Verdict_Create, done: true }
      f2
    } else {
      f0
    }
    val f3 = if (f1.done) f1 else {
      val f4 = { ...f1, ret: Verdict_Duplicate_Key, done: true }
      f4
    }
    { ret: f3.ret, fault: f3.fault }
  }
  
  // table.odin:76:1
  pure def table_key(found: Found): { ret: Verdict, fault: bool } = {
    val f0 = { done: false, fault: false, ret: Verdict_Create }
    val t1 = enum_value_Found(found)
    val f2 = if (t1 == 0) {
      val f3 = { ...f0, ret: Verdict_Create, done: true }
      f3
    } else if (t1 == 1) {
      val f4 = { ...f0, ret: Verdict_Open, done: true }
      f4
    } else if (t1 == 2) {
      val f5 = { ...f0, ret: Verdict_Duplicate_Table, done: true }
      f5
    } else if (t1 == 3) {
      val f6 = { ...f0, ret: Verdict_Table_Defined_By_Dotted_Key, done: true }
      f6
    } else if (t1 == 4) {
      val f7 = { ...f0, ret: Verdict_Inline_Table_Extended, done: true }
      f7
    } else if (t1 == 5) {
      val f8 = { ...f0, ret: Verdict_Key_Is_Array_Of_Tables, done: true }
      f8
    } else {
      val f9 = { ...f0, ret: Verdict_Key_Is_Not_Table, done: true }
      f9
    }
    { ret: f2.ret, fault: f2.fault }
  }
  
  // table.odin:96:1
  pure def array_key(found: Found): { ret: Verdict, fault: bool } = {
    val f0 = { done: false, fault: false, ret: Verdict_Create }
    val t1 = enum_value_Found(found)
    val f2 = if (t1 == 0) {
      val f3 = { ...f0, ret: Verdict_Create, done: true }
      f3
    } else if (t1 == 5) {
      val f4 = { ...f0, ret: Verdict_Append, done: true }
      f4
    } else if (t1 == 1 or t1 == 2 or t1 == 3 or t1 == 4) {
      val f5 = { ...f0, ret: Verdict_Key_Is_Table, done: true }
      f5
    } else if (t1 == 6) {
      val f6 = { ...f0, ret: Verdict_Static_Array_Extended, done: true }
      f6
    } else {
      val f7 = { ...f0, ret: Verdict_Key_Is_Not_Table, done: true }
      f7
    }
    { ret: f2.ret, fault: f2.fault }
  }
  
}
