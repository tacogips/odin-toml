package toml_table

// What a key names at the moment it is looked up.
Found :: enum u8 {
	Nothing,
	Implicit, // table made by a longer header
	Header,   // table opened by its own header, the root, an element of [[x]]
	Dotted,   // table made by a dotted key
	Inline,
	Tables,   // array of tables
	Static,   // array written as a value
	Scalar,
}

Verdict :: enum u8 {
	Create,
	Enter,
	Enter_Last, // the last element of an array of tables
	Open,       // an implicit table gets its header
	Append,
	Duplicate_Key,
	Duplicate_Table,
	Table_Defined_By_Dotted_Key,
	Dotted_Key_Into_Defined_Table,
	Inline_Table_Extended,
	Static_Array_Extended,
	Key_Is_Array_Of_Tables,
	Key_Is_Table,
	Key_Is_Not_Table,
}

// A part before the last one of [a.b.c] or [[a.b.c]].
header_part :: #force_inline proc(found: Found) -> Verdict {
	#partial switch found {
	case .Nothing:
		return .Create
	case .Implicit, .Header, .Dotted:
		return .Enter
	case .Tables:
		return .Enter_Last
	case .Inline:
		return .Inline_Table_Extended
	case .Static:
		return .Static_Array_Extended
	case:
		return .Key_Is_Not_Table // Scalar
	}
}

// A part before the last one of a.b.c = value.
dotted_part :: #force_inline proc(found: Found) -> Verdict {
	#partial switch found {
	case .Nothing:
		return .Create
	case .Implicit, .Dotted:
		return .Enter
	case .Header:
		return .Dotted_Key_Into_Defined_Table
	case .Inline:
		return .Inline_Table_Extended
	case .Tables:
		return .Key_Is_Array_Of_Tables
	case:
		return .Key_Is_Not_Table // Static, Scalar
	}
}

value_key :: #force_inline proc(found: Found) -> Verdict {
	if found == .Nothing {
		return .Create
	}
	return .Duplicate_Key
}

// The last part of [a.b.c].
table_key :: #force_inline proc(found: Found) -> Verdict {
	#partial switch found {
	case .Nothing:
		return .Create
	case .Implicit:
		return .Open
	case .Header:
		return .Duplicate_Table
	case .Dotted:
		return .Table_Defined_By_Dotted_Key
	case .Inline:
		return .Inline_Table_Extended
	case .Tables:
		return .Key_Is_Array_Of_Tables
	case:
		return .Key_Is_Not_Table // Static, Scalar
	}
}

// The last part of [[a.b.c]].
array_key :: #force_inline proc(found: Found) -> Verdict {
	#partial switch found {
	case .Nothing:
		return .Create
	case .Tables:
		return .Append
	case .Implicit, .Header, .Dotted, .Inline:
		return .Key_Is_Table
	case .Static:
		return .Static_Array_Extended
	case:
		return .Key_Is_Not_Table // Scalar
	}
}
