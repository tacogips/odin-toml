package toml

import resume "core/resume"

// Cold resynchronization scanner for error recovery and unclosed construct detection.
// Uses a fixed 1024-entry bracket stack plus an overflow counter (so deeply nested inputs
// never allocate or panic) and measures indentation from the start of S's line.

@(private)
RESYNC_STACK_CAP :: 1024

@(private)
RESYNC_HDR_CACHE_CAP :: 4

@(private)
Resync_Hdr_Entry :: struct {
	from:   int,
	pos:    int,
	hdr_ok: bool,
	valid:  bool,
}

@(private)
Resync_Cache :: struct {
	hdr:          [RESYNC_HDR_CACHE_CAP]Resync_Hdr_Entry,
	hdr_next:     int,
	step8_from:   int,
	step8_stop:   int,
	step8_closer: int,
	step8_valid:  bool,
}

@(private)
resync_eol :: proc "contextless" (s: []u8, i: int) -> int {
	j := i
	n := len(s)
	for j < n && s[j] != '\n' {
		j += 1
	}
	return j + 1 if j < n else n
}

@(private)
resync_line_start :: proc "contextless" (s: []u8, pos: int) -> int {
	j := pos
	for j > 0 && s[j - 1] != '\n' {
		j -= 1
	}
	return j
}

@(private)
resync_indent :: proc "contextless" (s: []u8, i: int) -> int {
	j := i
	n := len(s)
	for j < n && (s[j] == ' ' || s[j] == '\t') {
		j += 1
	}
	return j - i
}

@(private)
resync_match_key_part :: proc "contextless" (s: []u8, i: int) -> (int, bool) {
	n := len(s)
	if i >= n {
		return i, false
	}
	c := s[i]
	if c == '"' {
		j := i + 1
		for j < n && s[j] != '"' && s[j] != '\n' {
			if s[j] == '\\' && j + 1 < n && s[j + 1] != '\n' {
				j += 2
			} else {
				j += 1
			}
		}
		if j < n && s[j] == '"' {
			return j + 1, true
		}
		return j, false
	}
	if c == '\'' {
		j := i + 1
		for j < n && s[j] != '\'' && s[j] != '\n' {
			j += 1
		}
		if j < n && s[j] == '\'' {
			return j + 1, true
		}
		return j, false
	}
	if BARE_KEY[c] {
		j := i + 1
		for j < n && BARE_KEY[s[j]] {
			j += 1
		}
		return j, true
	}
	return i, false
}

@(private)
resync_match_key :: proc "contextless" (s: []u8, i: int) -> (end: int, ok: bool) {
	n := len(s)
	j := i
	for j < n && (s[j] == ' ' || s[j] == '\t') {
		j += 1
	}
	j, ok = resync_match_key_part(s, j)
	if !ok {
		return j, false
	}
	for {
		for j < n && (s[j] == ' ' || s[j] == '\t') {
			j += 1
		}
		if j < n && s[j] == '.' {
			j += 1
			for j < n && (s[j] == ' ' || s[j] == '\t') {
				j += 1
			}
			j, ok = resync_match_key_part(s, j)
			if !ok {
				return j, false
			}
			continue
		}
		break
	}
	return j, true
}

@(private)
resync_is_key_line :: proc "contextless" (s: []u8, i: int) -> (eq_end: int, ok: bool) {
	j, kok := resync_match_key(s, i)
	if !kok {
		return j, false
	}
	if j < len(s) && s[j] == '=' {
		return j + 1, true
	}
	return j, false
}

@(private)
resync_next_content_line :: proc "contextless" (s: []u8, i: int) -> int {
	n := len(s)
	cur := i
	for cur < n {
		j := cur
		for j < n && (s[j] == ' ' || s[j] == '\t' || s[j] == '\r') {
			j += 1
		}
		if j < n && s[j] != '\n' && s[j] != '#' {
			return cur
		}
		cur = resync_eol(s, cur)
	}
	return n
}

@(private)
resync_looks_like_value :: proc "contextless" (inner: []u8) -> bool {
	a := 0
	b := len(inner)
	for a < b && (inner[a] == ' ' || inner[a] == '\t') {
		a += 1
	}
	for b > a && (inner[b - 1] == ' ' || inner[b - 1] == '\t') {
		b -= 1
	}
	if a >= b {
		return false
	}
	t := inner[a:b]
	c := t[0]
	if (c >= '0' && c <= '9') || c == '+' || c == '-' {
		return true
	}
	st := string(t)
	if st == "true" || st == "false" || st == "inf" || st == "nan" {
		return true
	}
	if c == '"' {
		j := 1
		for j < len(t) && t[j] != '"' && t[j] != '\n' {
			if t[j] == '\\' && j + 1 < len(t) && t[j + 1] != '\n' {
				j += 2
			} else {
				j += 1
			}
		}
		return j == len(t) - 1 && t[j] == '"'
	}
	if c == '\'' {
		j := 1
		for j < len(t) && t[j] != '\'' && t[j] != '\n' {
			j += 1
		}
		return j == len(t) - 1 && t[j] == '\''
	}
	return false
}

@(private)
resync_is_header_line :: proc "contextless" (s: []u8, i: int, prev: u8, cache: ^Resync_Cache = nil) -> (ok: bool, scan_end: int) {
	n := len(s)
	j := i
	for j < n && (s[j] == ' ' || s[j] == '\t') {
		j += 1
	}
	if j >= n || s[j] != '[' {
		return false, j
	}
	open_n := 1
	if j + 1 < n && s[j + 1] == '[' {
		open_n = 2
	}
	key_start := j + open_n
	key_end, kok := resync_match_key(s, key_start)
	if !kok {
		return false, key_end
	}
	close_n := 0
	for key_end + close_n < n && s[key_end + close_n] == ']' && close_n < 2 {
		close_n += 1
	}
	if close_n != open_n {
		return false, key_end + close_n
	}
	k := key_end + close_n
	for k < n && (s[k] == ' ' || s[k] == '\t') {
		k += 1
	}
	if k < n && s[k] == '#' {
		for k < n && s[k] != '\n' {
			k += 1
		}
	}
	if k < n && s[k] == '\r' {
		k += 1
	}
	if k < n && s[k] != '\n' {
		return false, k
	}
	if resync_looks_like_value(s[key_start:key_end]) && (prev == '[' || prev == ',') {
		return false, k
	}
	after_hdr := resync_eol(s, i)
	if cache != nil {
		for &e in cache.hdr {
			if e.valid && after_hdr >= e.from && after_hdr <= e.pos {
				return e.hdr_ok, after_hdr
			}
		}
	}
	nxt := resync_next_content_line(s, after_hdr)
	hdr_ok: bool
	end_pos: int
	if nxt == n {
		hdr_ok = true
		end_pos = n
	} else {
		k_end, is_k := resync_is_key_line(s, nxt)
		if is_k {
			hdr_ok = true
			end_pos = k_end
		} else {
			m := nxt
			for m < n && (s[m] == ' ' || s[m] == '\t') {
				m += 1
			}
			hdr_ok = m < n && s[m] == '['
			end_pos = max(k_end, m)
		}
	}
	if cache != nil {
		cache.hdr[cache.hdr_next] = Resync_Hdr_Entry{
			from   = after_hdr,
			pos    = nxt,
			hdr_ok = hdr_ok,
			valid  = true,
		}
		cache.hdr_next = (cache.hdr_next + 1) % RESYNC_HDR_CACHE_CAP
	}
	return hdr_ok, end_pos
}

@(private)
resync_first_stmt :: proc "contextless" (s: []u8, from: int, cache: ^Resync_Cache = nil) -> (int, int) {
	n := len(s)
	i := from
	read_bytes := 0
	for i < n {
		k_end, is_k := resync_is_key_line(s, i)
		if is_k {
			read_bytes += k_end - i
			return i, read_bytes
		}
		is_hdr, h_end := resync_is_header_line(s, i, 0, cache)
		if is_hdr {
			read_bytes += h_end - i
			return i, read_bytes
		}
		nxt := resync_eol(s, i)
		read_bytes += max(nxt, max(k_end, h_end)) - i
		i = nxt
	}
	return n, read_bytes
}

@(private)
Resync_Cand :: struct {
	valid:     bool,
	offset:    int,
	height:    int,
	open_pos:  int,
	open_kind: Error_Kind,
}

@(private)
resync :: proc "contextless" (s: []u8, S: int, cache: ^Resync_Cache = nil) -> (restart: int, unclosed: bool, open_pos: int, bytes_read: int) {
	r, u, op, _, br := resync_full(s, S, cache)
	return r, u, op, br
}

@(private)
resync_full :: proc "contextless" (s: []u8, S: int, cache: ^Resync_Cache = nil) -> (restart: int, unclosed: bool, open_pos: int, open_kind: Error_Kind, bytes_read: int) {
	n := len(s)
	if S >= n {
		return n, false, -1, .Unclosed_Array, 0
	}
	ls := resync_line_start(s, S)
	ind := resync_indent(s, ls)

	// Step 1: S is a header -> restart at the next line, closed.
	{
		j := ls
		for j < n && (s[j] == ' ' || s[j] == '\t') {
			j += 1
		}
		if j < n && s[j] == '[' {
			r := resync_eol(s, ls)
			r2, extra := resync_step8(s, r, cache)
			return r2, false, -1, .Unclosed_Header, (r - ls) + extra
		}
	}

	stack_ch: [RESYNC_STACK_CAP]u8
	stack_pos: [RESYNC_STACK_CAP]int
	sp := 0
	overflow := 0
	stack_sq := 0
	stack_cur := 0
	has_brace := 0

	top_info :: proc "contextless" (stack_ch: ^[RESYNC_STACK_CAP]u8, stack_pos: ^[RESYNC_STACK_CAP]int, sp: int) -> (int, Error_Kind) {
		if sp <= 0 {
			return -1, .Unclosed_Array
		}
		ch := stack_ch[sp - 1]
		pos := stack_pos[sp - 1]
		return pos, (.Unclosed_Inline_Table if ch == '{' else .Unclosed_Array)
	}

	i := ls
	cur_line_start := ls
	prev: u8 = 0
	cand: Resync_Cand
	weak: Resync_Cand
	pend: Resync_Cand
	max_i := ls
	lookahead_bytes := 0

	finish_unclosed := proc "contextless" (
		s: []u8,
		ls: int,
		max_i: int,
		lookahead_bytes: int,
		cand: Resync_Cand,
		weak: Resync_Cand,
		fallback_off: int,
		fallback_open: int,
		fallback_kind: Error_Kind,
		cache: ^Resync_Cache,
	) -> (int, bool, int, Error_Kind, int) {
		r := fallback_off
		op := fallback_open
		okind := fallback_kind
		if cand.valid {
			r = cand.offset
			op = cand.open_pos
			okind = cand.open_kind
		} else if weak.valid {
			r = weak.offset
			op = weak.open_pos
			okind = weak.open_kind
		}
		r2, extra := resync_step8(s, r, cache)
		return r2, true, op, okind, (max_i - ls) + lookahead_bytes + extra
	}

	for i < n {
		if i > max_i {
			max_i = i
		}
		c := s[i]
		if c == '\n' {
			total_depth := sp + overflow
			if pend.valid && prev == ',' && total_depth == pend.height {
				if cand.valid && cand.offset == pend.offset {
					cand.valid = false
				}
				if weak.valid && weak.offset == pend.offset {
					weak.valid = false
				}
			}
			pend.valid = false
			i += 1
			cur_line_start = i
			if sp == 0 && overflow == 0 {
				r2, extra := resync_step8(s, i, cache)
				return r2, false, -1, .Unclosed_Array, (max_i - ls) + lookahead_bytes + extra
			}
			if i >= n {
				break
			}
			is_hdr, h_end := resync_is_header_line(s, i, prev, cache)
			lookahead_bytes += h_end - i
			if is_hdr {
				op, okind := top_info(&stack_ch, &stack_pos, sp)
				return finish_unclosed(s, ls, max_i, lookahead_bytes, cand, weak, i, op, okind, cache)
			}
			k_end, is_k := resync_is_key_line(s, i)
			lookahead_bytes += k_end - i
			if is_k {
				if has_brace == 0 {
					op, okind := top_info(&stack_ch, &stack_pos, sp)
					return finish_unclosed(s, ls, max_i, lookahead_bytes, cand, weak, i, op, okind, cache)
				}
				top_is_bracket := sp > 0 && overflow == 0 && stack_ch[sp - 1] == '['
				if top_is_bracket || (prev != '{' && prev != ',') {
					op, okind := top_info(&stack_ch, &stack_pos, sp)
					pend = Resync_Cand{
						valid     = true,
						offset    = i,
						height    = sp + overflow,
						open_pos  = op,
						open_kind = okind,
					}
					if !cand.valid && resync_indent(s, i) <= ind {
						cand = pend
					} else if !weak.valid {
						weak = pend
					}
				}
			}
		} else if c == ' ' || c == '\t' || c == '\r' {
			i += 1
		} else if c == '#' {
			for i < n && s[i] != '\n' {
				i += 1
			}
		} else if c == '"' || c == '\'' {
			if i + 2 < n && s[i + 1] == c && s[i + 2] == c {
				ml_open := i
				ml_kind: Error_Kind = .Unclosed_Multiline_Basic_String if c == '"' else .Unclosed_Multiline_Literal_String
				j := i + 3
				for j < n && !(j + 2 < n && s[j] == c && s[j + 1] == c && s[j + 2] == c) {
					if c == '"' && s[j] == '\\' && j + 1 < n {
						if s[j + 1] == '\n' {
							cur_line_start = j + 2
						}
						j += 2
					} else {
						if s[j] == '\n' {
							cur_line_start = j + 1
						}
						j += 1
					}
				}
				if j > max_i {
					max_i = j
				}
				if j >= n {
					fb, fb_read := resync_first_stmt(s, resync_eol(s, ml_open), cache)
					lookahead_bytes += fb_read
					return finish_unclosed(s, ls, max_i, lookahead_bytes, cand, weak, fb, ml_open, ml_kind, cache)
				}
				// On a later line than the opening, if only `key =` stands before the closing
				// quotes and non-delimiter text follows them, treat the string as unclosed.
				line_st := cur_line_start
				if line_st > ml_open {
					eq_end, is_k := resync_is_key_line(s, line_st)
					lookahead_bytes += eq_end - line_st
					if is_k {
						only_ws := true
						for k := eq_end; k < j; k += 1 {
							if s[k] != ' ' && s[k] != '\t' {
								only_ws = false
								break
							}
						}
						if only_ws {
							after := j + 3
							for after < n && (s[after] == ' ' || s[after] == '\t' || s[after] == '\r') {
								after += 1
							}
							if after < n {
								ac := s[after]
								if ac != '\n' && ac != '#' && ac != ',' && ac != ']' && ac != '}' {
									fb, fb_read := resync_first_stmt(s, resync_eol(s, ml_open), cache)
									lookahead_bytes += fb_read
									return finish_unclosed(s, ls, max_i, lookahead_bytes, cand, weak, fb, ml_open, ml_kind, cache)
								}
							}
						}
					}
				}
				j += 3
				for _ in 0 ..< 2 {
					if j < n && s[j] == c {
						j += 1
					}
				}
				i = j
			} else {
				j := i + 1
				for j < n && s[j] != c && s[j] != '\n' {
					if c == '"' && s[j] == '\\' && j + 1 < n && s[j + 1] != '\n' {
						j += 2
					} else {
						j += 1
					}
				}
				i = (j + 1) if (j < n && s[j] == c) else j
			}
			prev = c
		} else {
			if c == '[' || c == '{' {
				if c == '{' {
					has_brace += 1
				}
				if sp < RESYNC_STACK_CAP && overflow == 0 {
					stack_ch[sp] = c
					stack_pos[sp] = i
					sp += 1
					if c == '[' {
						stack_sq += 1
					} else {
						stack_cur += 1
					}
				} else {
					overflow += 1
				}
			} else if c == ']' || c == '}' {
				want: u8 = '[' if c == ']' else '{'
				if overflow > 0 {
					overflow -= 1
					if want == '{' && has_brace > 0 {
						has_brace -= 1
					}
				} else if (stack_sq if want == '[' else stack_cur) > 0 {
					found := -1
					for k := sp - 1; k >= 0; k -= 1 {
						if stack_ch[k] == want {
							found = k
							break
						}
					}
					if found >= 0 {
						for k := found; k < sp; k += 1 {
							if stack_ch[k] == '{' {
								stack_cur -= 1
								if has_brace > 0 {
									has_brace -= 1
								}
							} else {
								stack_sq -= 1
							}
						}
						sp = found
						total_depth := sp + overflow
						if cand.valid && total_depth < cand.height {
							cand.valid = false
						}
						if weak.valid && total_depth < weak.height {
							weak.valid = false
						}
					}
				}
			}
			prev = c
			i += 1
		}
	}

	if sp > 0 || overflow > 0 {
		op, okind := top_info(&stack_ch, &stack_pos, sp)
		return finish_unclosed(s, ls, n, lookahead_bytes, cand, weak, n, op, okind, cache)
	}
	return n, false, -1, .Unclosed_Array, (n - ls) + lookahead_bytes
}

@(private)
resync_step8 :: proc "contextless" (s: []u8, r_in: int, cache: ^Resync_Cache = nil) -> (int, int) {
	if cache != nil && cache.step8_valid && r_in >= cache.step8_from && r_in <= cache.step8_stop {
		return max(r_in, cache.step8_closer), 0
	}
	n := len(s)
	r := r_in
	last_closer := 0
	i := r
	read_bytes := 0
	for i < n {
		k_end, is_k := resync_is_key_line(s, i)
		if is_k {
			read_bytes += k_end - i
			break
		}
		is_hdr, h_end := resync_is_header_line(s, i, ',', cache)
		if is_hdr {
			read_bytes += h_end - i
			break
		}
		j := i
		for j < n && (s[j] == ' ' || s[j] == '\t' || s[j] == '\r') {
			j += 1
		}
		nxt := resync_eol(s, i)
		if j < n && (s[j] == ']' || s[j] == '}' || s[j] == ',') {
			r = nxt
			last_closer = nxt
		}
		read_bytes += max(nxt, max(k_end, h_end)) - i
		i = nxt
	}
	if cache != nil {
		cache.step8_from = r_in
		cache.step8_stop = i
		cache.step8_closer = last_closer
		cache.step8_valid = true
	}
	return r, read_bytes
}

@(private)
recover_after_error :: proc(p: ^Parser, work_limit: int) -> bool {
	st := resume.State{reread = u64(p.reread_bytes), errors = u64(p.err_len)}
	line, next_line, wanted, looked: int
	if int(p.err_len) < p.opts.max_errors { // otherwise reading stops, wherever the next start would be
		p.max_reached = max(p.max_reached, p.i)
		line = line_start_of(p, p.stmt_start)
		wanted, looked = p.resync_pos, p.resync_bytes
		if !p.resync_done {
			wanted, _, _, looked = resync(p.s[:p.n], line, &p.resync_cache)
			looked += p.resync_bytes
		}
		p.resync_bytes = 0
		next_line = line
		for next_line < p.n && p.s[next_line] != '\n' {
			next_line += 1
		}
		next_line = min(next_line + 1, p.n)
	}
	st.start = u64(line)
	resume.after_error(&st, u64(line), u64(next_line), u64(wanted), u64(looked), u64(p.max_reached), u64(work_limit), u64(p.opts.max_errors))
	p.reread_bytes = int(st.reread)
	if st.stopped {
		p.incomplete = true
		return false
	}
	p.i = int(st.start)
	return p.i < p.n
}

@(private, cold)
fail :: #force_no_inline proc(p: ^Parser, kind: Error_Kind, start, end: int, related := -1) {
	if p.oom {
		return
	}
	if p.errors == nil {
		cap_err := p.opts.max_errors if p.opts.recover else 1
		errs, alloc_err := make([]Error, cap_err, p.allocator)
		if alloc_err != nil {
			p.oom = true
			return
		}
		p.errors = errs
	}
	if int(p.err_len) >= len(p.errors) {
		p.incomplete = true
		return
	}

	stmt_ls := line_start_of(p, p.stmt_start)
	err := Error{
		kind      = kind,
		start     = start,
		end       = end,
		related   = related,
		statement = stmt_ls,
		table     = p.cur_table,
	}

	// Call resync once when the error occurs inside brackets, in or after a multi-line string,
	// or at EOF (also without recover), unless the statement itself already finished EOL.
	// Reclassify as Unclosed_* when resync reports unclosed and either the error starts at
	// or behind the restart line or the error is Newline_Needs_TOML_1_1.
	should_resync := !p.dup_stmt_key && (start >= p.n || stmt_has_bracket_or_multiline(p.s[:p.n], stmt_ls, min(max(p.i, start), p.n)))
	if should_resync && kind != .Too_Deep {
		restart, unclosed, open_pos, open_kind, bytes_read := resync_full(p.s[:p.n], stmt_ls, &p.resync_cache)
		p.resync_done = true
		p.resync_pos = restart
		p.resync_bytes += bytes_read
		if unclosed && (err.start >= restart || err.kind == .Newline_Needs_TOML_1_1) {
			err.kind = open_kind
			err.related = open_pos
			// Range is the key or header at the restart line, or empty at EOF.
			rs, re := restart_token_range(p.s[:p.n], restart)
			err.start = rs
			err.end = re
		}
	}

	p.errors[p.err_len] = err
	p.err_len += 1
}

@(private)
stmt_has_bracket_or_multiline :: proc "contextless" (s: []u8, stmt_ls, end_pos: int) -> bool {
	i := stmt_ls
	for i < end_pos && (s[i] == ' ' || s[i] == '\t') {
		i += 1
	}
	if i >= end_pos || s[i] == '[' || s[i] == '#' {
		return false
	}
	for i < end_pos {
		c := s[i]
		if c == '[' || c == '{' {
			return true
		}
		if (c == '"' || c == '\'') && i + 2 < len(s) && s[i + 1] == c && s[i + 2] == c {
			return true
		}
		i += 1
	}
	return false
}

@(private)
restart_token_range :: proc "contextless" (s: []u8, restart: int) -> (int, int) {
	n := len(s)
	i := restart
	for i < n && (s[i] == ' ' || s[i] == '\t') {
		i += 1
	}
	if i >= n {
		return n, n
	}
	start := i
	if s[i] == '[' {
		// Header token up to closing ] or ]] or EOL.
		j := i + 1
		if j < n && s[j] == '[' {
			j += 1
		}
		for j < n && s[j] != '\n' && s[j] != '\r' && s[j] != ']' {
			j += 1
		}
		for j < n && s[j] == ']' {
			j += 1
		}
		return start, j
	}
	// Key token up to blank, =, #, or EOL.
	j := i
	in_q: u8 = 0
	for j < n {
		c := s[j]
		if in_q != 0 {
			if in_q == '"' && c == '\\' && j + 1 < n {
				j += 2
				continue
			}
			if c == in_q {
				in_q = 0
			}
			j += 1
			continue
		}
		if c == '"' || c == '\'' {
			in_q = c
			j += 1
			continue
		}
		if c == ' ' || c == '\t' || c == '=' || c == '\n' || c == '\r' || c == '#' {
			break
		}
		j += 1
	}
	return start, j
}
