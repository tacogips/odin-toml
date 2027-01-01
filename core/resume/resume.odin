package toml_resume

// What reading after errors has cost, and where it goes on.
State :: struct {
	start:   u64, // where the present statement began
	reread:  u64, // bytes read again so far
	errors:  u64,
	stopped: bool,
}

// Bytes that may be read again in an input of `n` bytes.
work_limit :: proc(n: u64) -> u64 {
	return 32 * n + 1048576
}

// The next start: where resync wants to go on, but never at or before the broken line.
next_start :: proc(line, next_line, wanted: u64) -> u64 {
	if wanted > line {
		return wanted
	}
	return next_line
}

// After an error in the statement whose line begins at `line`. `looked` bytes were read to find
// `wanted`, and the parser had got as far as `reached`.
after_error :: proc(s: ^State, line, next_line, wanted, looked, reached, limit, max_errors: u64) {
	if s.errors >= max_errors {
		s.stopped = true
		return
	}
	to := next_start(line, next_line, wanted)
	s.reread += looked
	if reached > to {
		s.reread += reached - to
	}
	if s.reread > limit {
		s.stopped = true
		return
	}
	s.start = to
}
