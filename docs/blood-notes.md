# Blood notes

What worked, what did not, and the workarounds used while writing hemoFoam in
[Blood](https://github.com/anomalyco/blood). Blood is pre-alpha; these notes
are tied to the version below.

## Version

- `blood 0.0.22 (#22a8a91f, store vintage #97d9c993)`, release of 2026-12-24
  (the task text mentioned 0.0.19; 0.0.22 was the latest release when work
  started, and `skills/blood/SKILL.md` documents the 0.0.22 syntax).
- clang 21.1.8 from nixpkgs as `BLOOD_CC`.
- Host: NixOS, x86-64-v3, glibc 2.44 (nixpkgs).

## Installing on NixOS

`scripts/install-blood.sh` does all of this; it installs into `~/.blood` only.

1. The upstream installer (`tools/install/install.sh`) downloads and verifies
   the archive, then smoke-runs `blood --version`, which fails on NixOS with
   "Could not start dynamically linked executable" (the binary asks for
   `/lib64/ld-linux-x86-64.so.2`). The binary only needs libc, libm, libdl and
   libpthread.
2. Building from source is no way out: the compiler is self-hosting and needs
   a `blood` binary to build itself.
3. Fix: `patchelf --set-interpreter <glibc>/lib/ld-linux-x86-64.so.2
   --set-rpath <glibc>/lib` on `blood` and `blood-dev`, with glibc from
   `nix build nixpkgs#glibc.out --out-link ~/.blood/glibc` (the out-link is a GC
   root, so the interpreter path stays valid).
4. The patched compiler then refuses the shipped std-store:
   `std-store ... cannot be read by this compiler (the K2 sysroot manifest does
   not match this compiler at byte 0 ...)`. The std-store is keyed to the
   exact compiler image. Rebuild it from the matching source tag with the
   patched compiler:
   `cd blood-v0.0.22 && BLOOD_STD_STORE=0 blood build --std-store DIR`
   (about 30 s, 375 files), and put `DIR` in place of
   `~/.blood/toolchains/v0.0.22/std-store`.
5. clang from nixpkgs: `nix build nixpkgs#clang --out-link ~/.blood/clang`, put
   `~/.blood/clang/bin` on `PATH` (or set `BLOOD_CC`). Binaries that `blood
   build` links with this clang wrapper run on NixOS without changes.

## CLI (checked)

| Command | Result |
|---|---|
| `blood new app` | creates `package.blood`, `main.blood`, `AGENTS.md`, `.gitignore` |
| `blood test` | ~0.5 s for a small package; compiles natively, caches results |
| `blood run` | works (`hello from app`) |
| `blood check`, `blood lint` | work; `lint` warns `unwired_export` for public functions only reached from tests |
| `blood build -o FILE` | optimized native executable (`--dev` for -O0) |

A package picks up `.blood` files in subdirectories (`src/io/*.blood` etc.);
namespaces are free-form (`namespace hemofoam.io`), there are no imports.

## Language features used (all work in 0.0.22)

- `struct`, `@derive(Copy)` structs (`V3`), enums with payloads (`Tok.Word(str)`),
  recursive types through `Vec` (`Dict` -> `Vec<Entry>` -> `Vec<Dict>`).
- `Vec<f64>` / `Vec<V3>` indexing and in-place writes `v[i] = x`, nested
  writes through `mut` parameters (`m.pts[i] = ...`, `stack[top].set(e)`).
- `fails { E }` / `fail E { .. }` / `?` / `catch`, `??` defaults.
- File I/O through `std.sys.Fs.read_text`, `std.sys.write_text`.
- `std.num.parse_f64`, `std.num.parse_i64`.
- `std.text.push_f64_sci` / `push_f64_ties_even` as the base for a C-style
  `%g` formatter (`src/io/format.blood`).

## Performance

Tridiagonal matrix-vector product, 1e6 rows, 100 repetitions, `f64`, bounds
checks on (Blood always checks):

| | time |
|---|---|
| Blood 0.0.22 `blood build` (release) | 0.33 s |
| C, clang 21 `-O2 -march=x86-64-v3` | 0.39 s |

Same result bit for bit (`5.4403014033452845e+26`). Bounds and overflow checks
cost nothing measurable here.

## Pitfalls and workarounds

- **Test titles are definitions.** `test "twice"` next to `fn twice` fails
  with `duplicate_definition`. Give tests sentence titles.
- **Slices of `str` are views.** `let w: str = text[i..j]` and then storing `w`
  in a `Vec` that is returned fails with `view_escapes`, although the guide says
  an un-annotated slice is an owned `str`. `.to_owned()` does not exist on
  `str`; write `text[i..j].clone()`.
- **`$` in string literals interpolates.** OpenFOAM macros like `$p` in a
  test string must be written `$$p`.
- **No negative literals in patterns.** `x is .Num(-0.0025)` is
  `unsupported_pattern`; compare a converted value instead.
