# Error Reference

Every parse rule in TOML 1.0 and 1.1 maps to a distinct `Error_Kind`. On valid input, error diagnostics incur zero overhead: only kind and byte offsets are recorded when an error occurs, and line/column, expected/found strings, paths, hints, and formatted snippets are computed on demand with zero heap allocations.

## Error API

- `error_message(kind)` returns a constant plain-English description of `kind`.
- `error_details(doc, err)` returns `Details{expected, found, related, has_related}` using constant strings and slices of `doc`'s input.
- `error_path(buf, doc, err)` formats the key path where the error occurred (for example `server.ports[2]`) into `buf`.
- `format_error(buf, doc, err, file_name := "")` writes a diagnostic with source line, column-aligned `^` mark (handling wide CJK characters, tabs, control characters, and invalid UTF-8), optional hint, and optional `note:` line into `buf`.

On `Out_Of_Memory`, `File_Unreadable`, and `Too_Large`, `parse*` returns a zero `Document` and a static 1-element `[]Error`. `error_details` returns empty fields, `error_path` returns `""`, and `format_error` writes a single line such as `config.toml: error: file cannot be read`.

## Error Kinds

### General

| Kind | Meaning | Example |
|---|---|---|
| `Out_Of_Memory` | Allocator failed to supply memory | Any input under an exhausted allocator |
| `File_Unreadable` | `parse_file` could not open, stat, read, or close the file | Missing file path |
| `Too_Large` | Input size exceeds `Options.max_size` | Input larger than `max_size` |
| `Too_Deep` | Nesting exceeds `Options.max_depth` | `a = [[[1]]]` with `max_depth = 2` |

### Characters

| Kind | Meaning | Example |
|---|---|---|
| `Invalid_UTF8` | Byte sequence is not valid UTF-8 | `a = "\xff"` |
| `Misplaced_BOM` | UTF-8 BOM (`EF BB BF`) appears after offset 0 | `a = 1\n\xef\xbb\xbfb = 2` |
| `Bare_Carriage_Return` | CR (`\r`) not immediately followed by LF (`\n`) | `a = 1\rb = 2` |
| `Control_Character` | Disallowed control byte outside strings and comments | `\x01a = 1` |
| `Control_Character_In_Comment` | Control byte (other than tab) inside a comment | `# bad \x00` |
| `Control_Character_In_String` | Control byte (other than tab) inside a string | `a = "bad\x01"` |

### Keys

| Kind | Meaning | Example |
|---|---|---|
| `Missing_Key` | Key expected at start of statement or inline table entry | `= 1` |
| `Empty_Key_Part` | Empty segment in a dotted key | `a..b = 1` |
| `Invalid_Bare_Key_Character` | Character not allowed in a bare key (`A-Z`, `a-z`, `0-9`, `-`, `_`) | `よろ = "hi"` |
| `Multiline_String_As_Key` | Multi-line string used as a key | `"""a""" = 1` |
| `Unclosed_Quoted_Key` | Single-line quoted key missing its closing quote | `"abc\n= 1` |
| `Missing_Equals` | Expected `=` after a key | `a: 1` |

### Headers

| Kind | Meaning | Example |
|---|---|---|
| `Empty_Header` | Empty table or array-of-tables header | `[]` |
| `Unclosed_Header` | Table header missing closing `]` or `]]` | `[server` |
| `Split_Header_Brackets` | Whitespace between `[[` or `]]` | `[ [a]]`, `[[a] ]` |
| `Text_After_Header` | Unexpected tokens on the same line after a header | `[a] extra` |

### Statements

| Kind | Meaning | Example |
|---|---|---|
| `Missing_Value` | Value missing after `=` (or punctuation where a value must start) | `a =`, `a = ,` |
| `Text_After_Value` | Unexpected tokens on the same line after a value | `a = 1 2` |
| `Unquoted_Value` | Bare identifier where a quoted string or value was expected | `a = hello` |
| `Wrong_Case_Keyword` | Uppercase or mixed-case boolean or float keyword | `a = True`, `a = NaN` |

### Strings

| Kind | Meaning | Example |
|---|---|---|
| `Unclosed_Basic_String` | Basic string `"` reaches end of line or EOF | `a = "abc` |
| `Unclosed_Literal_String` | Literal string `'` reaches end of line or EOF | `a = 'abc` |
| `Unclosed_Multiline_Basic_String` | Multi-line basic string `"""` not closed | `a = """abc` |
| `Unclosed_Multiline_Literal_String` | Multi-line literal string `'''` not closed | `a = '''abc` |
| `Too_Many_Quotes` | Six or more consecutive quotes inside a multi-line string | `a = """x"""""""""` |
| `Unknown_Escape` | Unrecognized escape sequence in a basic string | `a = "\q"` |
| `Short_Hex_Escape` | Fewer hexadecimal digits than required by `\x`, `\u`, or `\U` | `a = "\u12"` |
| `Invalid_Code_Point` | Hex escape decodes to a surrogate or value above `U+10FFFF` | `a = "\uD800"` |
| `Escape_Needs_TOML_1_1` | `\e` or `\xHH` used in TOML 1.0 mode | `a = "\e"` (1.0) |
| `Text_After_Line_Ending_Backslash` | Non-whitespace character after `\` and spaces in a multi-line string | `a = """\ x\n"""` |

### Numbers

| Kind | Meaning | Example |
|---|---|---|
| `Missing_Digits` | Sign or base prefix not followed by digits | `a = 0x`, `a = +` |
| `Leading_Zero` | Decimal integer or float has a leading zero | `a = 01` |
| `Misplaced_Underscore` | Underscore not strictly between two digits | `a = 1__2`, `a = 1_` |
| `Invalid_Digit` | Digit out of range for base or trailing garbage in number | `a = 0b102` |
| `Uppercase_Prefix` | Uppercase `0X`, `0O`, or `0B` prefix | `a = 0X10` |
| `Signed_Prefixed_Integer` | Sign applied to hex, octal, or binary integer | `a = +0x10` |
| `Integer_Overflow` | Integer outside signed 64-bit range (`-2^63` .. `2^63-1`) | `a = 99999999999999999999` |
| `Missing_Integer_Part` | Float starts with decimal point | `a = .5` |
| `Missing_Fraction` | Decimal point not followed by digits | `a = 1.` |
| `Missing_Exponent` | Exponent marker `e`/`E` not followed by digits | `a = 1e+` |

### Dates and Times

| Kind | Meaning | Example |
|---|---|---|
| `Invalid_Date_Format` | Date does not match `YYYY-MM-DD` | `a = 1979-5-27` |
| `Invalid_Time_Format` | Time does not match `HH:MM[:SS[.frac]]` (fraction requires `:SS`) | `a = 07:32.5` |
| `Invalid_Offset_Format` | Timezone offset does not match `Z`, `z`, or `±HH:MM` | `a = 1979-05-27T07:32:00+1:00` |
| `Month_Out_Of_Range` | Month outside `01..12` | `a = 1979-13-01` |
| `Day_Out_Of_Range` | Day invalid for month and leap year | `a = 2023-02-29` |
| `Hour_Out_Of_Range` | Hour outside `00..23` | `a = 24:00:00` |
| `Minute_Out_Of_Range` | Minute outside `00..59` | `a = 07:60:00` |
| `Second_Out_Of_Range` | Second outside `00..60` | `a = 07:32:61` |
| `Offset_Out_Of_Range` | Offset hour `> 23` or minute `> 59` | `a = 1979-05-27T07:32:00+24:00` |
| `Seconds_Need_TOML_1_1` | Seconds omitted in TOML 1.0 mode | `a = 07:32` (1.0) |

### Arrays and Inline Tables

| Kind | Meaning | Example |
|---|---|---|
| `Unclosed_Array` | Array `[` not closed with `]` | `a = [1, 2` |
| `Unclosed_Inline_Table` | Inline table `{` not closed with `}` | `a = {x = 1` |
| `Missing_Comma` | Missing `,` between array elements or inline table entries | `a = [1 2]` |
| `Extra_Comma` | Leading or repeated `,` | `a = [, 1]` |
| `Trailing_Comma_Needs_TOML_1_1` | Trailing comma in an inline table in TOML 1.0 mode | `a = {x = 1,}` (1.0) |
| `Newline_Needs_TOML_1_1` | Newline or comment in an inline table in TOML 1.0 mode | `a = {\nx = 1\n}` (1.0) |

### Definitions

| Kind | Meaning | Example |
|---|---|---|
| `Duplicate_Key` | Key defined twice in the same table | `a = 1\na = 2` |
| `Duplicate_Table` | Table header `[t]` defined twice | `[a]\n[a]` |
| `Table_Defined_By_Dotted_Key` | Table header `[t]` conflicts with a table created by dotted keys | `a.b = 1\n[a]` |
| `Dotted_Key_Into_Defined_Table` | Dotted key adds into a table already defined by `[t]` | `[a.b]\nx = 1\n[a]\nb.y = 2` |
| `Inline_Table_Extended` | Attempt to extend an inline table via header or dotted key | `a = {b = 1}\na.c = 2` |
| `Static_Array_Extended` | Attempt to extend a static `[...]` array via `[[t]]` or `[t.x]` | `a = [1]\n[[a]]` |
| `Key_Is_Array_Of_Tables` | Key is an array of tables where a table was expected | `[[a]]\n[a]` |
| `Key_Is_Table` | Key is a table where an array of tables was expected | `[a]\n[[a]]` |
| `Key_Is_Not_Table` | Intermediate key is a scalar or non-table value | `a = 1\n[a.b]` |
