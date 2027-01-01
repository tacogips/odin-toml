#+test
#+build !linux
#+build !darwin
#+build !netbsd
#+build !openbsd
#+build !freebsd
package toml

import "core:thread"

@(private = "file")
Stack_Parse_Job :: struct {
	data:      []u8,
	max_depth: int,
	err_count: int,
	err_kind:  Error_Kind,
}

@(private = "file")
stack_parse_worker :: proc(job: ^Stack_Parse_Job) {
	doc, errs := parse(job.data, Options{max_depth = job.max_depth})
	job.err_count = len(errs)
	if len(errs) > 0 {
		job.err_kind = errs[0].kind
	}
	destroy(&doc)
}

@(private)
run_parse_on_stack :: proc(data: []u8, max_depth: int, stack_bytes: int) -> (err_count: int, err_kind: Error_Kind, ok: bool) {
	_ = stack_bytes
	job, jerr := new(Stack_Parse_Job)
	if jerr != nil {
		return 0, .Out_Of_Memory, false
	}
	defer free(job)
	job.data = data
	job.max_depth = max_depth
	// lifetime: job and data remain alive until thread.destroy joins.
	th := thread.create_and_start_with_poly_data(job, stack_parse_worker)
	if th == nil {
		return 0, .Out_Of_Memory, false
	}
	thread.destroy(th)
	return job.err_count, job.err_kind, true
}
