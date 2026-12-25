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
| `blood build -o FILE` | native executable; for speed use `--release --opt 3` (the default build ran the solver 7x slower) |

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

### The solver kernels against C and OpenFOAM

The DIC preconditioner sweep (OpenFOAM's face loop, forward and backward) on a
100x100 and a 200x200 five-point grid, `clang -O3` against `blood build
--release --opt 3`, same arithmetic:

| | 100x100 | 200x200 |
|---|---|---|
| C | 6.70 ns/cell | 6.84 ns/cell |
| Blood | 6.72 ns/cell | 6.82 ns/cell |

Identical checksums. The sweep is a recurrence (each cell needs the finished
value of its lower neighbours), so it runs at the latency of a load, a
multiply and a subtract per face in any language; the bounds checks fit into
the waiting time.

`perf record` of the 100x100 icoFoam case shows the same picture for the whole
solver: OpenFOAM spends 6.35 G cycles in `DICPreconditioner::precondition`,
hemoFoam 6.29 G in `precondition`; symGaussSeidel 5.48 G against 5.57 G; Amul
2.98 G against 3.25 G. hemoFoam's remaining single-core gap (23.8 G against
22.2 G cycles in total) is in the assembly code around the solvers.

Tried and dropped, all measured with `perf stat` user cycles:

- Cell-based ("gather") Amul, residual and Gauss-Seidel (the order OpenFOAM's
  `hasLowerCSR` path uses, bit-identical): 4% more cycles; the short inner
  loops cost more instructions than the scattered stores they replace.
- Wavefront (level-scheduled) sweeps, bit-identical: 13% more cycles; the
  jumps through memory cost more than the broken dependency chain gains, in C
  as well.
- 32-bit face addressing like OpenFOAM's labels: no change.

What helped: solving the velocity components concurrently with `all { .. }`
under `std.tasks.PoolTasks` (bit-identical, they are independent systems), and
fusing the residual norm into the PCG update loop.

### Tasks

- `all { a, b }` runs both arms on the pool and returns a tuple; arms may use
  `?`. The enclosing functions need `needs { std.tasks.Tasks }` up to the
  root, and the root must `provide { std.tasks.PoolTasks } { .. }` itself:
  `std.tasks.Tasks` has no default layer, and `provide` of a layer is only
  allowed in `main` or a test.
- `BLOOD_THREADS=1` pins the pool to one thread (the arms then run one after
  the other), which keeps single-core comparisons possible.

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
- **Block strings process escapes.** A `"""` block with backslashes (the
  OpenFOAM banner's `\\` art) fails with "unknown literal escape"; use raw
  strings `r"..."` line by line (`src/io/foamfile.blood`, `banner()`).
- **Untyped literals inside interpolation.** `"${if c { 1 } else { 0 }}"` is
  `untyped_literal`; give the branches a type or use string branches.
- **Reading a parameter into a struct moves it.** `VolField { .., bc }` with a
  read parameter `bc` is `moved_read_param`; write `bc.clone()` (or take the
  parameter as `move`).
- **`std.num.parse_f64` raises `std.Malformed`.** A plain `.is_ok()` on the
  call is refused as an unhandled failure; write
  `(try std.num.parse_f64(s)).is_ok()` or `parse_f64(s) ?? fallback`.
- **`push_f64_ties_even` and `push_f64_sci` take at most 18 decimals**
  (`requires decimals <= 18`, a runtime trap otherwise). OpenFOAM writes
  `uniform/time` with 18 significant digits, which for `0.02` means 19
  decimals (`0.0200000000000000004`). `fmt_g` now takes the 19 significant
  digits from `push_f64_sci(x, 18)` and rounds them itself, ties to even like
  glibc.
- **`push_f64_sci` rounds ties away from zero** (documented: `2.5` with 0
  decimals gives `3e+00`); glibc `printf` gives `2`. Handled by the same
  digit-level rounding in `fmt_g`.
- **Use `blood build --release --opt 3` for runs.** The default build of the
  solver was 7x slower on the cavity case (0.56 s against 0.08 s for 100
  time steps).
- **The worktree guard of the agent harness** (not Blood) refused shell
  commands that contain `git`-like substrings such as `digit`; renamed
  helpers instead of fighting it.

## Things that were not a problem

- Plain `for i in 0..n` loops over `Vec<f64>` with index writes compile to
  code as fast as the C equivalent; no unsafe code or intrinsics were needed.
- Deep `mut` access (`fm.a.diag[c] += ..`, `f.b[k][bf] = ..`) works.
- `fails`/`?` error rows across modules made the OpenFOAM-style fatal errors
  straightforward.
