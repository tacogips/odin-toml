package bench

import "base:runtime"
import "core:fmt"
import "core:math/rand"
import "core:strings"

Bench_Case :: struct {
	name:    string,
	kind:    string,
	entries: int,
}

BENCH_CASES :: [12]Bench_Case{
	{"dict_50",       "dict",     50},
	{"dict_2000",     "dict",     2000},
	{"dict_100000",   "dict",     100000},
	{"config_30",     "config",   30},
	{"config_5000",   "config",   5000},
	{"tables_20000",  "tables",   20000},
	{"aot_20000",     "aot",      20000},
	{"ints_200000",   "ints",     200000},
	{"floats_100000", "floats",   100000},
	{"long_5000",     "long",     5000},
	{"long_esc_5000", "long_esc", 5000},
	{"comments",      "comments", 20000},
}

Varied_Dict_Case :: struct {
	name:    string,
	entries: int,
	runs:    int,
	reps:    int,
	seed:    u64,
}

VARIED_DICT_CASES :: [2]Varied_Dict_Case{
	{"dict_50_diff",   50,   61, 10, 1042},
	{"dict_2000_diff", 2000, 61,  1, 2042},
}

@(rodata)
KANA := [?]string{
	"あ", "い", "う", "え", "お", "か", "き", "く", "け", "こ",
	"さ", "し", "す", "せ", "そ", "た", "ち", "つ", "て", "と",
	"な", "に", "の", "は", "ひ", "ふ", "ま", "み", "も", "や",
	"ゆ", "よ", "ら", "り", "る", "ん",
}

@(rodata)
KANJI := [?]string{
	"東", "京", "都", "漢", "字", "変", "換", "入", "力", "日",
	"本", "語", "辞", "書", "人", "名", "地", "図", "大", "学",
}

write_words :: proc(b: ^strings.Builder, gen: runtime.Random_Generator, set: []string, lo, hi: int) {
	n := lo + rand.int_max(hi - lo + 1, gen)
	for _ in 0 ..< n {
		strings.write_string(b, set[rand.int_max(len(set), gen)])
	}
}

write_dict :: proc(b: ^strings.Builder, rng: runtime.Random_Generator, n: int) {
	strings.write_string(b, "# user dictionary\nversion = 1\n\n[words]\n")
	for i in 0 ..< n {
		strings.write_byte(b, '"')
		write_words(b, rng, KANA[:], 2, 6)
		fmt.sbprintf(b, "%d\" = ", i)
		if rand.int_max(10, rng) < 7 {
			strings.write_byte(b, '"')
			write_words(b, rng, KANJI[:], 1, 4)
			strings.write_string(b, "\"\n")
		} else {
			m := 2 + rand.int_max(3, rng)
			strings.write_byte(b, '[')
			for j in 0 ..< m {
				if j > 0 {
					strings.write_string(b, ", ")
				}
				strings.write_byte(b, '"')
				write_words(b, rng, KANJI[:], 1, 4)
				strings.write_byte(b, '"')
			}
			strings.write_string(b, "]\n")
		}
	}
}

generate_dict_batch :: proc(entries, count: int, seed: u64, allocator := context.allocator) -> [][]u8 {
	rng_state := rand.create(seed)
	rng := rand.default_random_generator(&rng_state)
	batch := make([][]u8, count, allocator)
	for idx in 0 ..< count {
		b: strings.Builder
		strings.builder_init(&b, allocator)
		write_dict(&b, rng, entries)
		res := make([]u8, len(b.buf), allocator)
		copy(res, b.buf[:])
		strings.builder_destroy(&b)
		batch[idx] = res
	}
	return batch
}

destroy_dict_batch :: proc(batch: [][]u8, allocator := context.allocator) {
	for d in batch {
		delete(d, allocator)
	}
	delete(batch, allocator)
}

generate_input :: proc(kind: string, n: int, allocator := context.allocator) -> []u8 {
	rng_state := rand.create(42)
	rng := rand.default_random_generator(&rng_state)
	b: strings.Builder
	strings.builder_init(&b, allocator)
	switch kind {
	case "dict":
		write_dict(&b, rng, n)
	case "tables":
		for i in 0 ..< n {
			fmt.sbprintf(&b, "[section-%d]\nname = \"item %d\"\nenabled = true\ncount = %d\n\n", i, i, i * 7)
		}
	case "aot":
		for _ in 0 ..< n {
			strings.write_string(&b, "[[word]]\nreading = \"")
			write_words(&b, rng, KANA[:], 2, 6)
			strings.write_string(&b, "\"\nsurface = \"")
			write_words(&b, rng, KANJI[:], 1, 4)
			strings.write_string(&b, "\"\npos = \"noun\"\n\n")
		}
	case "ints":
		for i in 0 ..< n / 100 {
			fmt.sbprintf(&b, "row%d = [", i)
			for j in 0 ..< 100 {
				if j > 0 {
					strings.write_string(&b, ", ")
				}
				fmt.sbprintf(&b, "%d", rand.int_max(100000, rng))
			}
			strings.write_string(&b, "]\n")
		}
	case "floats":
		for i in 0 ..< n / 100 {
			fmt.sbprintf(&b, "row%d = [", i)
			for j in 0 ..< 100 {
				if j > 0 {
					strings.write_string(&b, ", ")
				}
				fmt.sbprintf(&b, "%.4f", rand.float64(rng) * 1000)
			}
			strings.write_string(&b, "]\n")
		}
	case "long":
		for i in 0 ..< n {
			fmt.sbprintf(&b, "text%d = \"", i)
			length := 40 + rand.int_max(300, rng)
			for _ in 0 ..< length {
				strings.write_byte(&b, u8('a' + rand.int_max(26, rng)))
			}
			strings.write_string(&b, "\"\n")
		}
	case "long_esc":
		for i in 0 ..< n {
			fmt.sbprintf(&b, "text%d = \"", i)
			length := 40 + rand.int_max(300, rng)
			for j in 0 ..< length {
				if j > 0 && j % 32 == 0 {
					switch (i + j) % 4 {
					case 0: strings.write_string(&b, "\\n")
					case 1: strings.write_string(&b, "\\t")
					case 2: strings.write_string(&b, "\\\"")
					case 3: strings.write_string(&b, "\\\\")
					}
				} else {
					strings.write_byte(&b, u8('a' + rand.int_max(26, rng)))
				}
			}
			strings.write_string(&b, "\"\n")
		}
	case "comments":
		for i in 0 ..< n {
			strings.write_string(&b, "# ")
			length := 10 + rand.int_max(80, rng)
			for _ in 0 ..< length {
				strings.write_byte(&b, u8('a' + rand.int_max(26, rng)))
			}
			strings.write_byte(&b, '\n')
			if i % 3 == 0 {
				fmt.sbprintf(&b, "key%d = %d\n", i, i)
			}
		}
	case "config":
		for i in 0 ..< n {
			fmt.sbprintf(
				&b,
				"# server %d\n[server.host%d]\naddress = \"10.0.%d.%d\"\nport = %d\nroles = [\"web\", \"db\"]\nenabled = true\n  ratio = 0.%d\n\n",
				i, i, i / 256, i % 256, 8000 + i, i + 1,
			)
		}
	}
	res := make([]u8, len(b.buf), allocator)
	copy(res, b.buf[:])
	strings.builder_destroy(&b)
	return res
}

dict_to_json :: proc(toml_data: []u8, allocator := context.allocator) -> []u8 {
	s := string(toml_data)
	b: strings.Builder
	strings.builder_init(&b, allocator)
	strings.write_string(&b, "{\"version\":1,\"words\":{")
	first := true
	for line in strings.split_lines_iterator(&s) {
		if !strings.has_prefix(line, "\"") {
			continue
		}
		if !first {
			strings.write_byte(&b, ',')
		}
		first = false
		sep := strings.index(line, " = ")
		if sep < 0 {
			continue
		}
		strings.write_string(&b, line[:sep])
		strings.write_byte(&b, ':')
		strings.write_string(&b, line[sep + 3:])
		strings.write_byte(&b, '\n')
	}
	strings.write_string(&b, "}}")
	res := make([]u8, len(b.buf), allocator)
	copy(res, b.buf[:])
	strings.builder_destroy(&b)
	return res
}
