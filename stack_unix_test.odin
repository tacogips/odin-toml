#+test
#+build linux, darwin, netbsd, openbsd, freebsd
package toml

import "base:runtime"
import "core:c"
import "core:sys/posix"

@(private = "file")
Stack_Parse_Job :: struct {
	data:      []u8,
	max_depth: int,
	allocator: runtime.Allocator,
	err_count: int,
	err_kind:  Error_Kind,
}

@(private = "file")
stack_parse_entry :: proc "c" (arg: rawptr) -> rawptr {
	context = runtime.default_context()
	job := (^Stack_Parse_Job)(arg)
	doc, errs := parse(job.data, Options{max_depth = job.max_depth}, job.allocator)
	job.err_count = len(errs)
	if len(errs) > 0 {
		job.err_kind = errs[0].kind
	}
	destroy(&doc)
	return nil
}

// run_parse_on_stack runs parse+destroy on a thread created with an explicit stack size.
@(private)
run_parse_on_stack :: proc(data: []u8, max_depth: int, stack_bytes: int) -> (err_count: int, err_kind: Error_Kind, ok: bool) {
	attr: posix.pthread_attr_t
	if posix.pthread_attr_init(&attr) != .NONE {
		return 0, .Out_Of_Memory, false
	}
	defer _ = posix.pthread_attr_destroy(&attr)
	if posix.pthread_attr_setstacksize(&attr, c.size_t(stack_bytes)) != .NONE {
		return 0, .Out_Of_Memory, false
	}
	job := Stack_Parse_Job{
		data      = data,
		max_depth = max_depth,
		allocator = context.allocator,
	}
	th: posix.pthread_t
	// lifetime: job and data remain alive on this frame until pthread_join completes.
	if posix.pthread_create(&th, &attr, stack_parse_entry, &job) != .NONE {
		return 0, .Out_Of_Memory, false
	}
	_ = posix.pthread_join(th)
	return job.err_count, job.err_kind, true
}
