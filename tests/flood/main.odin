package flood

import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"
import toml "../.."

run_case :: proc(name: string, colliding: bool) {
	N :: 1_000_000
	b: strings.Builder
	strings.builder_init_len_cap(&b, 0, N * 22)
	defer strings.builder_destroy(&b)

	if colliding {
		for i in 0 ..< N {
			fmt.sbprintf(&b, "odintoml%08d = 1\n", i)
		}
		strings.write_string(&b, "odintoml00000000 = 2\n")
	} else {
		for i in 0 ..< N {
			fmt.sbprintf(&b, "key_%08d = 1\n", i)
		}
		strings.write_string(&b, "key_00000000 = 2\n")
	}

	t0 := time.tick_now()
	doc, errs := toml.parse(b.buf[:])
	elapsed := time.tick_since(t0)
	defer toml.destroy(&doc)

	secs := time.duration_seconds(elapsed)
	fmt.printf("flood %s (1M keys + trailing dup): %.3fs, err=%v\n", name, secs, errs[0].kind if len(errs) > 0 else nil)

	if len(errs) != 1 || errs[0].kind != .Duplicate_Key {
		fmt.eprintf("FAIL %s: expected Duplicate_Key, got %v\n", name, errs)
		os.exit(1)
	}
	if secs >= 1.0 {
		fmt.eprintf("FAIL %s: took %.3fs >= 1.0s\n", name, secs)
		os.exit(1)
	}
}

main :: proc() {
	run_case("normal", false)
	run_case("equal_hashes", true)
}
