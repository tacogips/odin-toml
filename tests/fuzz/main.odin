package fuzz

import "core:fmt"
import "core:math/rand"
import "core:os"
import "core:strconv"
import "core:time"
import toml "../.."

@(rodata)
SEEDS := [?]string{
	"",
	"a = 1\nb = \"hello\"\n",
	"\"あ\" = [\"日\", \"本\"]\n",
	"[server]\nhost = \"127.0.0.1\"\nports = [80, 443]\n",
	"[[items]]\nname = \"a\\nb\"\nval = 1979-05-27T07:32:00Z\n",
	"a.b.c = { x = 1, y = [true, false, inf, nan, 0xdead_beef] }\n",
	"ml = \"\"\"\nline1\\\n  line2\n\"\"\"\nlit = '''raw\nline'''\n",
	"\xef\xbb\xbf# comment\r\nk = 07:32\r\n",
	"a = [1, 2\nb = { x = 1\nc = \"\"\"unclosed\nd = 4\n",
	"\"a\\n\"",
	"\"\\\\\"",
	"よろ = \"...\"\nkey: 1\nkey ＝ 2\n",
}

walk_value :: proc(v: toml.Value, depth: int) -> int {
	if depth > 1050 {
		return 0
	}
	k := toml.kind(v)
	acc := int(k) + toml.length(v)
	#partial switch k {
	case .Table, .Array:
		it := toml.iterate(v)
		for e in toml.next(&it) {
			acc += len(e.key) + walk_value(e.value, depth + 1)
		}
	case .String:
		s, _ := toml.get_string(v)
		acc += len(s)
	case .Integer:
		iv, _ := toml.get_int(v)
		acc += int(iv & 0xff)
	case .Float:
		_, _ = toml.get_float(v)
	case .Boolean:
		_, _ = toml.get_bool(v)
	case .Offset_Date_Time, .Local_Date_Time, .Local_Date, .Local_Time:
		_, _ = toml.get_date_time(v)
	}
	return acc
}

main :: proc() {
	count := 1_000_000
	if len(os.args) > 1 {
		if v, ok := strconv.parse_int(os.args[1]); ok && v > 0 {
			count = v
		}
	}

	rng_state := rand.create(0x20270101)
	r := rand.default_random_generator(&rng_state)

	buf: [512]u8
	err_buf: [256]u8
	path_buf: [128]u8

	special_bytes := [?]u8{
		0x00, 0x09, 0x0A, 0x0D, 0x1F, 0x20, '"', '\'', '\\', '#', '[', ']', '{', '}',
		'=', '.', ',', ':', '+', '-', '_', '0', '9', 'e', 'x', 'u', 'U', 'T', 'Z',
		0x7F, 0x80, 0xC0, 0xC2, 0xE0, 0xE3, 0xED, 0xEF, 0xF0, 0xF4, 0xF5, 0xFF,
	}

	start_all := time.tick_now()
	valid_n := 0
	invalid_n := 0
	digest: u64 = 0xcbf29ce484222325
	mix :: #force_inline proc "contextless" (h: ^u64, v: u64) {
		h^ = (h^ ~ v) * 0x100000001b3
	}

	for iter in 0 ..< count {
		mode := iter & 7
		n := 0
		if mode < 6 {
			seed := SEEDS[rand.int_max(len(SEEDS), r)]
			n = min(len(seed), len(buf))
			copy(buf[:n], seed)
			muts := 1 + rand.int_max(6, r)
			for _ in 0 ..< muts {
				op := rand.int_max(5, r)
				switch op {
				case 0: // overwrite byte
					if n > 0 {
						idx := rand.int_max(n, r)
						if rand.int_max(2, r) == 0 {
							buf[idx] = special_bytes[rand.int_max(len(special_bytes), r)]
						} else {
							buf[idx] = u8(rand.int_max(256, r))
						}
					}
				case 1: // insert byte
					if n < len(buf) {
						idx := rand.int_max(n + 1, r)
						for j := n; j > idx; j -= 1 {
							buf[j] = buf[j - 1]
						}
						buf[idx] = special_bytes[rand.int_max(len(special_bytes), r)]
						n += 1
					}
				case 2: // delete byte
					if n > 0 {
						idx := rand.int_max(n, r)
						for j := idx; j + 1 < n; j += 1 {
							buf[j] = buf[j + 1]
						}
						n -= 1
					}
				case 3: // splice another seed
					other := SEEDS[rand.int_max(len(SEEDS), r)]
					take := min(len(other), len(buf) - n)
					if take > 0 {
						copy(buf[n : n + take], other[:take])
						n += take
					}
				case 4: // truncate
					if n > 1 {
						n = rand.int_max(n, r)
					}
				}
			}
		} else {
			// Pure random bytes (0..192 bytes, covering 64/128 boundaries).
			n = rand.int_max(193, r)
			for j in 0 ..< n {
				if rand.int_max(3, r) == 0 {
					buf[j] = special_bytes[rand.int_max(len(special_bytes), r)]
				} else {
					buf[j] = u8(rand.int_max(256, r))
				}
			}
		}

		opts := toml.Options{
			version    = .V1_0 if (iter & 1) == 0 else .V1_1,
			recover    = (iter & 2) != 0,
			max_depth  = 32,
			max_errors = 16,
		}

		t0 := time.tick_now()
		doc, errs := toml.parse(buf[:n], opts)
		dt := time.tick_since(t0)
		if time.duration_seconds(dt) > 1.0 {
			fmt.eprintf("FUZZ SLOW CASE (>1s) at iter %d: %v\n", iter, dt)
			os.exit(1)
		}

		if len(errs) == 0 {
			valid_n += 1
			mix(&digest, u64(walk_value(toml.root(&doc), 0)))
		} else {
			invalid_n += 1
			mix(&digest, u64(len(errs)))
			min_stmt := 3 if (n >= 3 && buf[0] == 0xEF && buf[1] == 0xBB && buf[2] == 0xBF) else 0
			prev_stmt := -1
			for e in errs {
				if opts.recover {
					// Precondition of Resume.total: every error's statement line start is at the
					// beginning of a line (or BOM end / EOF) and strictly advances across restarts.
					at_line_start := e.statement == min_stmt || e.statement == n || (e.statement > 0 && e.statement < n && buf[e.statement - 1] == '\n')
					if !at_line_start || e.statement <= prev_stmt {
						fmt.eprintf("FUZZ RESYNC INVARIANT FAILED at iter %d: stmt=%d prev=%d n=%d\n", iter, e.statement, prev_stmt, n)
						os.exit(1)
					}
					prev_stmt = e.statement
				}
				_ = toml.error_details(&doc, e)
				p := toml.error_path(path_buf[:], &doc, e)
				f := toml.format_error(err_buf[:], &doc, e, "fuzz.toml")
				mix(&digest, u64(e.kind) | (u64(e.start) << 8) | (u64(e.end) << 24) | (u64(len(p)) << 40) | (u64(len(f)) << 48))
			}
			if opts.recover {
				mix(&digest, u64(walk_value(toml.root(&doc), 0)))
			}
		}
		toml.destroy(&doc)
	}

	elapsed := time.tick_since(start_all)
	fmt.printf("fuzz: %d cases in %.2fs (valid=%d invalid=%d digest=%016x)\n", count, time.duration_seconds(elapsed), valid_n, invalid_n, digest)
}
