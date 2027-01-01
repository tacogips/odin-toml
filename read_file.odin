package toml

import "base:runtime"
import "core:io"
import "core:os"

// parse_file reads path in one allocation sized from file metadata (no mmap),
// then parses it as owned memory. destroy(&doc) frees the buffer.
parse_file :: proc(path: string, options := Options{}, allocator := context.allocator) -> (doc: Document, errors: []Error) {
	f, open_err := os.open(path)
	if open_err != nil {
		return Document{}, STATIC_FILE_ERROR[:]
	}
	return parse_open_file(f, options, allocator)
}

@(private)
parse_open_file :: proc(f: ^os.File, options: Options, allocator: runtime.Allocator) -> (doc: Document, errors: []Error) {
	opts := normalize_options(options)
	closed := false
	defer if !closed {
		_ = os.close(f)
	}

	size, size_err := os.file_size(f)
	if size_err != nil || size < 0 {
		return Document{}, STATIC_FILE_ERROR[:]
	}
	if size > i64(opts.max_size) {
		return Document{}, STATIC_TOO_LARGE_ERROR[:]
	}

	buf: []u8
	total := 0
	if size > 0 {
		alloc_err: runtime.Allocator_Error
		buf, alloc_err = make([]u8, int(size), allocator)
		if alloc_err != nil {
			return Document{}, STATIC_OOM_ERROR[:]
		}
		for total < len(buf) {
			n, read_err := os.read(f, buf[total:])
			total += n
			if read_err != nil {
				if read_err == io.Error.EOF {
					break
				}
				delete(buf, allocator)
				return Document{}, STATIC_FILE_ERROR[:]
			}
		}
	}

	close_err := os.close(f)
	closed = true
	if close_err != nil {
		delete(buf, allocator)
		return Document{}, STATIC_FILE_ERROR[:]
	}

	if buf == nil {
		return parse_internal(nil, nil, options, allocator)
	}
	return parse_internal(buf[:total], buf, options, allocator)
}
