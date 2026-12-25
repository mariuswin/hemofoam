# hemoFoam

What happens if you rewrite one OpenFOAM solver, line by line, in a brand-new
programming language, and then race the two against each other?

hemoFoam is OpenFOAM's `icoFoam` (the solver for laminar, incompressible,
time-dependent flow) re-implemented in [Blood](https://github.com/anomalyco/blood),
a young systems language that promises C-like speed with bounds-checked
safety. The reference is ESI OpenFOAM v2606. It is a small side-by-side
experiment, not a CFD package: one solver, one kind of case, measured
carefully.

## The result in one picture

![OpenFOAM and hemoFoam velocity fields for the lid-driven cavity, and their difference, which is zero everywhere](docs/img/cavity.png)

The lid-driven cavity is a square box full of fluid whose top wall slides to
the right. A big vortex forms. Both programs read the same unmodified OpenFOAM
case and write their results in OpenFOAM's file format. The files hemoFoam
writes are **byte-for-byte identical** to OpenFOAM's: every velocity, every
pressure, every face flux, at every write time. The solver logs match line by
line as well: residuals, iteration counts, Courant numbers, continuity errors.
Only the timing lines differ.

That works because hemoFoam does the same floating-point operations in the
same order as OpenFOAM: same mesh geometry, same discretisation, same linear
solvers, same summation order. Change the order of two additions and the last
digits change, so this is a good test that nothing was skipped or
approximated.

## Who is faster?

Single core, Intel Coffee Lake, OpenFOAM v2606 from nixpkgs (`-O3`), hemoFoam
built with `blood build --release --opt 3`:

| Case | OpenFOAM | hemoFoam |
|---|---|---|
| tutorial cavity, 20x20 cells, 100 steps | 0.08 s | 0.08 s |
| cavity 200x200 (40 000 cells), 100 steps | 51.5 s | 56.6 s |

On the small case they tie; on the big one OpenFOAM wins by about 10%. A
profile shows why the race is this close:

![Bar chart: CPU cycles per kernel. DIC preconditioner 6.3 vs 6.3, Gauss-Seidel 5.5 vs 5.6, matrix product 3.0 vs 3.2, everything else 7.4 vs 8.7 billion cycles](docs/img/kernels.png)

Both programs spend about two thirds of their time in the same three loops,
and run them at the same speed. The two big ones are sweeps (the DIC
preconditioner of the pressure solver and the Gauss-Seidel smoother for the
velocity) where every cell needs the freshly computed value of its neighbour.
The CPU mostly waits for that chain of load, multiply and subtract, and C++
and Blood wait equally long. In a separate microbenchmark the DIC sweep takes
6.7 ns per cell in C (`clang -O3`) and in Blood, with the same checksum.
hemoFoam's small deficit is in "everything else": building the matrices and
temporary fields, where OpenFOAM's code is more tuned.

So Blood's claim holds in this test: as fast as C, with every array access
bounds-checked. It does not make an inherently sequential algorithm faster.
Things tried that did not help are listed in
[docs/blood-notes.md](docs/blood-notes.md).

## What hemoFoam can do

- Reads an OpenFOAM case directory: `constant/polyMesh` (ASCII),
  `system/controlDict`, `fvSchemes`, `fvSolution`,
  `constant/transportProperties`, `0/U`, `0/p`, including `$macro`
  substitution, `{ $p; relTol 0; }` dictionary merges and regex keys.
- Boundary conditions `fixedValue`, `zeroGradient`, `noSlip`, `empty`,
  `symmetry`, `fixedGradient`, `fixedFluxPressure`, `calculated`.
- Schemes `Euler`; `Gauss linear` and `Gauss upwind` for convection;
  `Gauss linear` gradient; `Gauss linear orthogonal|uncorrected` laplacian.
- Linear solvers `PCG` (DIC, diagonal), `PBiCGStab` (DILU), `smoothSolver`
  (`GaussSeidel`, `symGaussSeidel`) with OpenFOAM's tolerances and residual
  normalisation.
- The full icoFoam PISO loop, including the details that matter for identical
  results (`ddtCorr`, `constrainHbyA`, `adjustPhi`, pressure reference).
- Writes `U`, `p`, `phi` and `uniform/time` in OpenFOAM's ASCII format, so
  ParaView and OpenFOAM tools read the results.

Not supported: non-orthogonal correction on skewed meshes, binary files,
cyclic patches. See [docs/next.md](docs/next.md).

## Try it

Install Blood (into `~/.blood`, no root needed; on NixOS the script patches
the prebuilt compiler):

```sh
scripts/install-blood.sh
export PATH="$HOME/.blood/bin:$PATH"
```

Build, test and run the cavity:

```sh
blood test
blood build --release --opt 3 -o build/hemofoam

cp -r cases/cavity /tmp/cavity
build/hemofoam icoFoam -case /tmp/cavity | tee /tmp/cavity/log.icoFoam
touch /tmp/cavity/case.foam               # open this file in ParaView
```

Race it against OpenFOAM (needs the `openfoam` command of OpenFOAM v2606):

```sh
scripts/compare.sh                         # cavity in a temporary directory
scripts/compare.sh path/to/case work/dir   # any icoFoam case
```

The script runs both solvers on copies of the case and prints the largest
field difference per time step, whether the logs match, and both run times.
`scripts/plots.py` redraws the two figures above from such a run.

Other commands: `hemofoam checkMesh -case DIR` (mesh statistics),
`hemofoam foamCompare -case A -against B` (field differences).

## Code layout

```
src/io       tokenizer, dictionary parser, file headers, %g number formatting
src/mesh     polyMesh reader, geometry, checkMesh
src/fields   volume and surface fields, reading and writing, comparison
src/fv       boundary conditions, fvMatrix, finite-volume operators
src/linalg   LDU matrix, PCG, PBiCGStab, smoothSolver
src/solvers  case controls, icoFoam
cases/       the cavity tutorial case
scripts/     install-blood.sh, compare.sh, plots.py
docs/        blood-notes.md (working with Blood), next.md
```

## License

MIT, see [LICENSE](LICENSE). The cavity case comes from the OpenFOAM
tutorials (GPL-3.0); see [cases/README.md](cases/README.md).
