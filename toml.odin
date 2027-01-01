package toml

import probe "core/probe"
import "base:runtime"

Version :: enum u8 {
	V1_1,
	V1_0,
}

Options :: struct {
	version:    Version, // zero value: TOML 1.1
	recover:    bool,
	max_size:   int,     // bytes; 0 = 256 MiB, never above 2 GiB - 64
	max_depth:  int,     // levels; 0 = 128, never above 1000
	max_errors: int,     // 0 = 100, never above 10000; used with recover
}

Location :: struct {
	line:   int,
	column: int,
	offset: int,
}

Error_Kind :: enum u8 {
	// General
	Out_Of_Memory,
	File_Unreadable,
	Too_Large,
	Too_Deep,

	// Characters
	Invalid_UTF8,
	Misplaced_BOM,
	Bare_Carriage_Return,
	Control_Character,
	Control_Character_In_Comment,
	Control_Character_In_String,

	// Keys
	Missing_Key,
	Empty_Key_Part,
	Invalid_Bare_Key_Character,
	Multiline_String_As_Key,
	Unclosed_Quoted_Key,
	Missing_Equals,

	// Headers
	Empty_Header,
	Unclosed_Header,
	Split_Header_Brackets,
	Text_After_Header,

	// Statements
	Missing_Value,
	Text_After_Value,
	Unquoted_Value,
	Wrong_Case_Keyword,

	// Strings
	Unclosed_Basic_String,
	Unclosed_Literal_String,
	Unclosed_Multiline_Basic_String,
	Unclosed_Multiline_Literal_String,
	Too_Many_Quotes,
	Unknown_Escape,
	Short_Hex_Escape,
	Invalid_Code_Point,
	Escape_Needs_TOML_1_1,
	Text_After_Line_Ending_Backslash,

	// Numbers
	Missing_Digits,
	Leading_Zero,
	Misplaced_Underscore,
	Invalid_Digit,
	Uppercase_Prefix,
	Signed_Prefixed_Integer,
	Integer_Overflow,
	Missing_Integer_Part,
	Missing_Fraction,
	Missing_Exponent,

	// Dates
	Invalid_Date_Format,
	Invalid_Time_Format,
	Invalid_Offset_Format,
	Month_Out_Of_Range,
	Day_Out_Of_Range,
	Hour_Out_Of_Range,
	Minute_Out_Of_Range,
	Second_Out_Of_Range,
	Offset_Out_Of_Range,
	Seconds_Need_TOML_1_1,

	// Arrays and inline tables
	Unclosed_Array,
	Unclosed_Inline_Table,
	Missing_Comma,
	Extra_Comma,
	Trailing_Comma_Needs_TOML_1_1,
	Newline_Needs_TOML_1_1,

	// Definitions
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

Error :: struct {
	kind:      Error_Kind,
	line:      int,
	column:    int,
	start:     int,
	end:       int,
	related:   int, // where it was opened or first defined; -1 if none
	statement: int, // private: start of the statement
	table:     u32, // private: node of the current table
}

Kind :: enum u8 {
	None,
	Table,
	Array,
	String,
	Integer,
	Float,
	Boolean,
	Offset_Date_Time,
	Local_Date_Time,
	Local_Date,
	Local_Time,
}

Value :: struct {
	doc: ^Document,
	id:  u32,
}

Path :: union {
	string,
	int,
}

Date_Time :: struct {
	year:           u16,
	month:          u8,
	day:            u8,
	hour:           u8,
	minute:         u8,
	second:         u8,
	offset_minutes: i16,
	nanosecond:     u32,
}

Entry :: struct {
	key:   string,
	value: Value,
}

Iterator :: struct {
	// Private fields; do not access directly.
	doc:      ^Document,
	cur:      u32,
	last:     u32,
	is_array: bool,
	done:     bool,
}

Locator :: struct {
	// Private fields; do not access directly.
	offset:     int,
	line:       int,
	line_start: int,
	column:     int,
}

Details :: struct {
	expected:    string,
	found:       string,
	related:     Location,
	has_related: bool,
}

Document :: struct {
	// Private fields; do not access directly.
	source:     []u8,
	owned:      []u8,
	nodes:      []Node,
	slots:      []Slot,
	escapes:    []u8,
	errors:     []Error,
	allocator:  runtime.Allocator,
	sip_key:    [2]u64,
	node_count: u32,
	esc_len:    u32,
	err_count:  u32,
	sip:        bool,
	failed:     bool,
	incomplete: bool,
	joined:     bool, // slots lie in the block of nodes
}

@(private)
Def :: enum u8 {
	Implicit,
	Header,
	Dotted,
	Inline,
	Array_Of_Tables,
	Static,
}

@(private)
Flag :: enum u8 {
	Key_Escaped,
	Value_Escaped,
	True,
	Bad_Header,
}

@(private)
Flags :: bit_set[Flag; u8]

@(private)
Node :: struct {
	key_off: u32,
	key_len: u32,
	val_pos: u32,
	next:    u32,
	parent:  u32,
	kind:    Kind,
	def:     Def,
	flags:   Flags,
	_:       u8,
	using _: struct #raw_union {
		text: struct {
			off, len: u32,
		},
		list: struct {
			last, count: u32,
		},
	},
}
#assert(size_of(Node) == 32)

@(private)
Slot :: probe.Slot
#assert(size_of(Slot) == 8)

@(private)
NIL :: max(u32)

@(private)
DEFAULT_MAX_SIZE :: 256 * 1024 * 1024
@(private)
HARD_MAX_SIZE :: (1 << 31) - 64
@(private)
DEFAULT_MAX_DEPTH :: 128
@(private)
HARD_MAX_DEPTH :: 1000
@(private)
DEFAULT_MAX_ERRORS :: 100
@(private)
HARD_MAX_ERRORS :: 10000
@(private)
INDEX_THRESHOLD :: 8

@(private, rodata)
STATIC_OOM_ERROR := [1]Error{{kind = .Out_Of_Memory, line = 1, column = 1, related = -1}}
@(private, rodata)
STATIC_FILE_ERROR := [1]Error{{kind = .File_Unreadable, line = 1, column = 1, related = -1}}
@(private, rodata)
STATIC_TOO_LARGE_ERROR := [1]Error{{kind = .Too_Large, line = 1, column = 1, related = -1}}

@(private)
normalize_options :: proc "contextless" (opts: Options) -> Options {
	out := opts
	if out.max_size <= 0 {
		out.max_size = DEFAULT_MAX_SIZE
	} else if out.max_size > HARD_MAX_SIZE {
		out.max_size = HARD_MAX_SIZE
	}
	if out.max_depth <= 0 {
		out.max_depth = DEFAULT_MAX_DEPTH
	} else if out.max_depth > HARD_MAX_DEPTH {
		out.max_depth = HARD_MAX_DEPTH
	}
	if out.max_errors <= 0 {
		out.max_errors = DEFAULT_MAX_ERRORS
	} else if out.max_errors > HARD_MAX_ERRORS {
		out.max_errors = HARD_MAX_ERRORS
	}
	return out
}

// parse parses TOML from data, borrowing data until destroy(&doc).
parse :: proc(data: []u8, options := Options{}, allocator := context.allocator) -> (doc: Document, errors: []Error) {
	return parse_internal(data, nil, options, allocator)
}

// parse_owned parses TOML from data and takes ownership of data (freed by destroy, also on failure).
parse_owned :: proc(data: []u8, options := Options{}, allocator := context.allocator) -> (doc: Document, errors: []Error) {
	return parse_internal(data, data, options, allocator)
}

// parse_copy copies data using allocator and parses the copy; destroy frees the copy.
parse_copy :: proc(data: []u8, options := Options{}, allocator := context.allocator) -> (doc: Document, errors: []Error) {
	opts := normalize_options(options)
	if len(data) > opts.max_size {
		return Document{}, STATIC_TOO_LARGE_ERROR[:]
	}
	buf, alloc_err := make([]u8, len(data), allocator)
	if alloc_err != nil {
		return Document{}, STATIC_OOM_ERROR[:]
	}
	if len(data) > 0 {
		copy(buf, data)
	}
	return parse_internal(buf, buf, options, allocator)
}

incomplete :: proc(doc: ^Document) -> bool {
	if doc == nil {
		return false
	}
	return doc.incomplete
}

// destroy frees all memory owned by doc, including errors and any owned input buffer.
// Safe on a zero, failed, or already destroyed Document.
destroy :: proc(doc: ^Document) {
	if doc == nil {
		return
	}
	a := doc.allocator
	if doc.owned != nil {
		delete(doc.owned, a)
	}
	if doc.nodes != nil {
		free_nodes(doc.nodes, doc.slots, doc.joined, a)
	}
	if doc.slots != nil && !doc.joined {
		delete(doc.slots, a)
	}
	if doc.escapes != nil {
		delete(doc.escapes, a)
	}
	if doc.errors != nil {
		delete(doc.errors, a)
	}
	doc^ = {}
}

@(private)
Parser :: struct {
	s:             [^]u8,
	n:             int,
	i:             int,
	nodes:         []Node,
	node_len:      u32,
	key_bound:     int, // after grow_nodes: no more keys than this
	joined:        bool,
	slots:         []Slot,
	smask:         u32,
	sip_key:       [2]u64,
	sip:           bool,
	escapes:       []u8,
	esc_len:       u32,
	errors:        []Error,
	err_len:       u32,
	allocator:     runtime.Allocator,
	opts:          Options,
	cur_table:     u32,
	cur_depth:     int,
	stmt_start:    int,
	stmt_nodes:    u32,
	stmt_esc:      u32,
	depth:         int,
	dup_stmt_key:  bool,
	has_bom:       bool,
	oom:           bool,
	incomplete:    bool,
	resync_done:   bool,
	resync_pos:    int,
	resync_bytes:  int, // read by fail to find resync_pos, not yet counted
	resync_cache:  Resync_Cache,
	reread_bytes:  int,
	max_reached:   int,
}

@(private)
parse_internal :: proc(source: []u8, owned: []u8, options: Options, allocator: runtime.Allocator) -> (doc: Document, errors: []Error) {
	opts := normalize_options(options)
	if len(source) > opts.max_size {
		if owned != nil {
			delete(owned, allocator)
		}
		return Document{}, STATIC_TOO_LARGE_ERROR[:]
	}

	init_cap := len(source) / 12 + 32
	nodes, alloc_err := alloc_slice_non_zeroed(Node, init_cap, allocator)
	if alloc_err != nil {
		if owned != nil {
			delete(owned, allocator)
		}
		return Document{}, STATIC_OOM_ERROR[:]
	}

	p: Parser = ---
	p.s = raw_data(source)
	p.n = len(source)
	p.i = 0
	p.nodes = nodes
	p.node_len = 1
	p.key_bound = 0
	p.joined = false
	p.nodes[0] = Node{
		parent = NIL,
		kind   = .Table,
		def    = .Header,
	}
	p.slots = nil
	p.smask = 0
	p.sip_key = {}
	p.sip = false
	p.escapes = nil
	p.esc_len = 0
	p.errors = nil
	p.err_len = 0
	p.allocator = allocator
	p.opts = opts
	p.cur_table = 0
	p.cur_depth = 0
	p.stmt_start = 0
	p.stmt_nodes = 1
	p.stmt_esc = 0
	p.depth = 0
	p.dup_stmt_key = false
	p.has_bom = false
	p.oom = false
	p.incomplete = false
	p.resync_done = false
	p.resync_pos = 0
	p.resync_bytes = 0
	p.resync_cache = {}
	p.reread_bytes = 0
	p.max_reached = 0

	parse_document(&p)

	if p.oom {
		if owned != nil {
			delete(owned, allocator)
		}
		if p.nodes != nil {
			free_nodes(p.nodes, p.slots, p.joined, allocator)
		}
		if p.slots != nil && !p.joined {
			delete(p.slots, allocator)
		}
		if p.escapes != nil {
			delete(p.escapes, allocator)
		}
		if p.errors != nil {
			delete(p.errors, allocator)
		}
		return Document{}, STATIC_OOM_ERROR[:]
	}

	out := Document{
		source     = source,
		owned      = owned,
		nodes      = p.nodes,
		slots      = p.slots,
		escapes    = p.escapes,
		errors     = p.errors,
		allocator  = allocator,
		sip_key    = p.sip_key,
		node_count = p.node_len,
		esc_len    = p.esc_len,
		err_count  = p.err_len,
		sip        = p.sip,
		failed     = p.err_len > 0 && !opts.recover,
		incomplete = p.incomplete,
		joined     = p.joined,
	}

	if p.err_len > 0 {
		compute_error_locations(&out, p.errors[:p.err_len])
		return out, p.errors[:p.err_len]
	}
	return out, nil
}
