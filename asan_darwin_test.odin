#+test
#+build darwin
package toml

// Apple's linker driver ships a sanitizer runtime without the symbol that the Odin
// compiler references when building with -sanitize:address.
when .Address in ODIN_SANITIZER_FLAGS {
	@(export, link_name = "__asan_version_mismatch_check_v8")
	asan_version_mismatch_check :: proc "c" () {}
}
