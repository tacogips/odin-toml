package toml

import "core:io"
import "core:os"

// parse_file reads path in one allocation sized from file metadata (no mmap),
// then parses it as owned memory. destroy(&doc) frees the buffer.
parse_file :: proc(path: string, options := Options{}, allocator := context.allocator) -> (doc: Document, errors: []Error) {
	opts := normalize_options(options)
	f, open_err := os.open(path)
	if open_err != nil {
		return Document{}, STATIC_FILE_ERROR[:]
	}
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

	if size == 0 {
		close_err := os.close(f)
		closed = true
		if close_err != nil {
			return Document{}, STATIC_FILE_ERROR[:]
		}
		return parse_internal(nil, nil, options, allocator)
	}

	buf, alloc_err := make([]u8, int(size), allocator)
	if alloc_err != nil {
		return Document{}, STATIC_OOM_ERROR[:]
	}

	total := 0
	for total < len(buf) {
		n, read_err := os.read(f, buf[total:])
		if n > 0 {
			total += n
		}
		if read_err != nil {
			if read_err == io.Error.EOF {
				break
			}
			delete(buf, allocator)
			return Document{}, STATIC_FILE_ERROR[:]
		}
		if n == 0 {
			break
		}
	}

	close_err := os.close(f)
	closed = true
	if close_err != nil {
		delete(buf, allocator)
		return Document{}, STATIC_FILE_ERROR[:]
	}

	return parse_internal(buf[:total], buf, options, allocator)
}
