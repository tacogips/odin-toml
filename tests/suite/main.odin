package suite

import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import toml "../.."

normalize_datetime_str :: proc(raw: string, is_time_only: bool, allocator := context.temp_allocator) -> string {
	b: strings.Builder
	strings.builder_init(&b, allocator)
	i := 0
	n := len(raw)

	if !is_time_only {
		// Copy YYYY-MM-DD (10 bytes).
		if n < 10 {
			return raw
		}
		strings.write_string(&b, raw[:10])
		if n == 10 {
			return strings.to_string(b)
		}
		// Separator -> 'T'
		strings.write_byte(&b, 'T')
		i = 11
	}

	// Time part: HH:MM(:SS)?(.frac)?(Z|z|[+-]HH:MM)?
	if i + 5 > n {
		return raw
	}
	strings.write_string(&b, raw[i:i + 5])
	i += 5

	if i < n && raw[i] == ':' {
		if i + 3 > n {
			return raw
		}
		strings.write_string(&b, raw[i:i + 3])
		i += 3
	} else {
		strings.write_string(&b, ":00")
	}

	// Optional fractional seconds (strip trailing zeros; drop '.' if all zeros).
	if i < n && raw[i] == '.' {
		fstart := i + 1
		fend := fstart
		for fend < n && raw[fend] >= '0' && raw[fend] <= '9' {
			fend += 1
		}
		// Limit to 9 digits (nanoseconds) like Date_Time, then trim trailing zeros.
		frac := raw[fstart:fend]
		if len(frac) > 9 {
			frac = frac[:9]
		}
		for len(frac) > 0 && frac[len(frac) - 1] == '0' {
			frac = frac[:len(frac) - 1]
		}
		if len(frac) > 0 {
			strings.write_byte(&b, '.')
			strings.write_string(&b, frac)
		}
		i = fend
	}

	// Optional offset.
	if i < n {
		rest := raw[i:]
		if rest == "z" || rest == "Z" || rest == "+00:00" || rest == "-00:00" {
			strings.write_byte(&b, 'Z')
		} else {
			strings.write_string(&b, rest)
		}
	}

	return strings.to_string(b)
}

parse_expected_float :: proc(s: string) -> (f64, bool) {
	switch s {
	case "inf", "+inf":
		return math.inf_f64(1), true
	case "-inf":
		return math.inf_f64(-1), true
	case "nan", "+nan":
		return math.nan_f64(), true
	case "-nan":
		return -math.nan_f64(), true
	}
	v, _, _ := strconv.parse_f64_prefix(s)
	return v, true
}

compare_value :: proc(got: toml.Value, want: json.Value, path: string) -> (string, bool) {
	switch w in want {
	case json.Object:
		// Check if this is a tagged scalar: {"type": "...", "value": "..."}
		if len(w) == 2 {
			tval, has_t := w["type"]
			vval, has_v := w["value"]
			if has_t && has_v {
				tstr, tok := tval.(json.String)
				vstr, vok := vval.(json.String)
				if tok && vok {
					return compare_scalar(got, tstr, vstr, path)
				}
			}
		}
		if toml.kind(got) != .Table {
			return fmt.tprintf("%s: expected Table, got %v", path, toml.kind(got)), false
		}
		if toml.length(got) != len(w) {
			return fmt.tprintf("%s: table length mismatch: got %d, want %d", path, toml.length(got), len(w)), false
		}
		it := toml.iterate(got)
		for entry in toml.next(&it) {
			child_want, exists := w[entry.key]
			if !exists {
				return fmt.tprintf("%s.%s: unexpected key in parsed output", path, entry.key), false
			}
			child_path := fmt.tprintf("%s.%s", path, entry.key)
			if msg, ok := compare_value(entry.value, child_want, child_path); !ok {
				return msg, false
			}
		}
		// Also verify lookup finds every key in w.
		for k in w {
			if _, ok := toml.lookup(got, k); !ok {
				return fmt.tprintf("%s.%s: missing key in lookup", path, k), false
			}
		}
		return "", true

	case json.Array:
		if toml.kind(got) != .Array {
			return fmt.tprintf("%s: expected Array, got %v", path, toml.kind(got)), false
		}
		if toml.length(got) != len(w) {
			return fmt.tprintf("%s: array length mismatch: got %d, want %d", path, toml.length(got), len(w)), false
		}
		it := toml.iterate(got)
		idx := 0
		for entry in toml.next(&it) {
			child_path := fmt.tprintf("%s[%d]", path, idx)
			if msg, ok := compare_value(entry.value, w[idx], child_path); !ok {
				return msg, false
			}
			idx += 1
		}
		return "", true

	case json.Null, json.Integer, json.Float, json.Boolean, json.String:
		return fmt.tprintf("%s: unexpected untagged JSON value", path), false
	}
	return fmt.tprintf("%s: unknown JSON value", path), false
}

compare_scalar :: proc(got: toml.Value, want_type: string, want_val: string, path: string) -> (string, bool) {
	switch want_type {
	case "string":
		s, ok := toml.get_string(got)
		if !ok {
			return fmt.tprintf("%s: expected String, got %v", path, toml.kind(got)), false
		}
		if s != want_val {
			return fmt.tprintf("%s: string mismatch: got %q, want %q", path, s, want_val), false
		}
		return "", true

	case "integer":
		iv, ok := toml.get_int(got)
		if !ok {
			return fmt.tprintf("%s: expected Integer, got %v", path, toml.kind(got)), false
		}
		wv, wok := strconv.parse_i64(want_val)
		if !wok {
			return fmt.tprintf("%s: bad expected integer %q", path, want_val), false
		}
		if iv != wv {
			return fmt.tprintf("%s: integer mismatch: got %d, want %d", path, iv, wv), false
		}
		return "", true

	case "float":
		fv, ok := toml.get_float(got)
		if !ok {
			return fmt.tprintf("%s: expected Float, got %v", path, toml.kind(got)), false
		}
		wv, _ := parse_expected_float(want_val)
		if math.is_nan(fv) && math.is_nan(wv) {
			return "", true
		}
		if fv != wv {
			return fmt.tprintf("%s: float mismatch: got %v, want %v (raw %q)", path, fv, wv, want_val), false
		}
		return "", true

	case "bool":
		bv, ok := toml.get_bool(got)
		if !ok {
			return fmt.tprintf("%s: expected Boolean, got %v", path, toml.kind(got)), false
		}
		wb := want_val == "true"
		if bv != wb {
			return fmt.tprintf("%s: bool mismatch: got %v, want %v", path, bv, wb), false
		}
		return "", true

	case "datetime":
		if toml.kind(got) != .Offset_Date_Time {
			return fmt.tprintf("%s: expected Offset_Date_Time, got %v", path, toml.kind(got)), false
		}
		if _, ok := toml.get_date_time(got); !ok {
			return fmt.tprintf("%s: get_date_time failed", path), false
		}
		txt, tok := toml.number_text(got)
		if !tok {
			return fmt.tprintf("%s: number_text failed", path), false
		}
		g_norm := normalize_datetime_str(txt, false)
		w_norm := normalize_datetime_str(want_val, false)
		if g_norm != w_norm {
			return fmt.tprintf("%s: datetime mismatch: got %q (%q), want %q (%q)", path, g_norm, txt, w_norm, want_val), false
		}
		return "", true

	case "datetime-local":
		if toml.kind(got) != .Local_Date_Time {
			return fmt.tprintf("%s: expected Local_Date_Time, got %v", path, toml.kind(got)), false
		}
		if _, ok := toml.get_date_time(got); !ok {
			return fmt.tprintf("%s: get_date_time failed", path), false
		}
		txt, _ := toml.number_text(got)
		g_norm := normalize_datetime_str(txt, false)
		w_norm := normalize_datetime_str(want_val, false)
		if g_norm != w_norm {
			return fmt.tprintf("%s: datetime-local mismatch: got %q, want %q", path, g_norm, w_norm), false
		}
		return "", true

	case "date-local":
		if toml.kind(got) != .Local_Date {
			return fmt.tprintf("%s: expected Local_Date, got %v", path, toml.kind(got)), false
		}
		if _, ok := toml.get_date_time(got); !ok {
			return fmt.tprintf("%s: get_date_time failed", path), false
		}
		txt, _ := toml.number_text(got)
		if txt != want_val {
			return fmt.tprintf("%s: date-local mismatch: got %q, want %q", path, txt, want_val), false
		}
		return "", true

	case "time-local":
		if toml.kind(got) != .Local_Time {
			return fmt.tprintf("%s: expected Local_Time, got %v", path, toml.kind(got)), false
		}
		if _, ok := toml.get_date_time(got); !ok {
			return fmt.tprintf("%s: get_date_time failed", path), false
		}
		txt, _ := toml.number_text(got)
		g_norm := normalize_datetime_str(txt, true)
		w_norm := normalize_datetime_str(want_val, true)
		if g_norm != w_norm {
			return fmt.tprintf("%s: time-local mismatch: got %q, want %q", path, g_norm, w_norm), false
		}
		return "", true
	}
	return fmt.tprintf("%s: unknown expected type %q", path, want_type), false
}

run_version :: proc(suite_dir: string, list_file: string, ver: toml.Version, want_valid, want_invalid: int) -> int {
	list_path, lperr := filepath.join({suite_dir, "tests", list_file}, context.allocator)
	assert(lperr == nil)
	defer delete(list_path)

	list_bytes, rerr := os.read_entire_file(list_path, context.allocator)
	if rerr != nil {
		fmt.eprintf("cannot read %s: %v\n", list_path, rerr)
		return 1
	}
	defer delete(list_bytes)

	valid_count := 0
	invalid_count := 0
	failures := 0

	s := string(list_bytes)
	for raw_line in strings.split_lines_iterator(&s) {
		line := strings.trim_space(raw_line)
		if line == "" || !strings.has_suffix(line, ".toml") {
			continue
		}
		free_all(context.temp_allocator)
		toml_path, tperr := filepath.join({suite_dir, "tests", line}, context.temp_allocator)
		assert(tperr == nil)
		data, derr := os.read_entire_file(toml_path, context.temp_allocator)
		if derr != nil {
			fmt.eprintf("cannot read %s: %v\n", toml_path, derr)
			failures += 1
			continue
		}

		is_valid := strings.has_prefix(line, "valid/")
		is_invalid := strings.has_prefix(line, "invalid/")
		if is_valid {
			valid_count += 1
			doc, errs := toml.parse(data, toml.Options{version = ver})
			defer toml.destroy(&doc)
			if len(errs) != 0 {
				fmt.eprintf("FAIL [%v] %s: expected valid, got %v at %d:%d\n", ver, line, errs[0].kind, errs[0].line, errs[0].column)
				failures += 1
				continue
			}
			json_rel := fmt.tprintf("%s.json", line[:len(line) - 5])
			json_path, jperr := filepath.join({suite_dir, "tests", json_rel}, context.temp_allocator)
			assert(jperr == nil)
			jdata, jerr := os.read_entire_file(json_path, context.temp_allocator)
			if jerr != nil {
				fmt.eprintf("cannot read %s: %v\n", json_path, jerr)
				failures += 1
				continue
			}
			jv, perr := json.parse(jdata, allocator = context.temp_allocator)
			if perr != nil {
				fmt.eprintf("cannot parse JSON %s: %v\n", json_path, perr)
				failures += 1
				continue
			}
			if msg, ok := compare_value(toml.root(&doc), jv, "$"); !ok {
				fmt.eprintf("FAIL [%v] %s: %s\n", ver, line, msg)
				failures += 1
			}
		} else if is_invalid {
			invalid_count += 1
			doc, errs := toml.parse(data, toml.Options{version = ver})
			defer toml.destroy(&doc)
			if len(errs) == 0 {
				fmt.eprintf("FAIL [%v] %s: expected invalid, parsed as valid\n", ver, line)
				failures += 1
			} else if toml.kind(toml.root(&doc)) != .None {
				fmt.eprintf("FAIL [%v] %s: failed parse without recover returned non-empty root\n", ver, line)
				failures += 1
			}
		}
	}

	if valid_count != want_valid || invalid_count != want_invalid {
		fmt.eprintf(
			"FAIL [%v] count mismatch: got %d valid / %d invalid, want %d / %d\n",
			ver, valid_count, invalid_count, want_valid, want_invalid,
		)
		failures += 1
	}

	fmt.printf("toml-test %v: %d valid, %d invalid, %d failures\n", ver, valid_count, invalid_count, failures)
	return failures
}

main :: proc() {
	if len(os.args) < 2 {
		fmt.eprintln("usage: suite <toml-test-dir>")
		os.exit(2)
	}
	suite_dir := os.args[1]
	f1 := run_version(suite_dir, "files-toml-1.0.0", .V1_0, 208, 509)
	f2 := run_version(suite_dir, "files-toml-1.1.0", .V1_1, 218, 502)
	if f1 + f2 > 0 {
		os.exit(1)
	}
}
