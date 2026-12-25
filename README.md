# hemoFoam

An OpenFOAM-compatible finite-volume CFD solver written in
[Blood](https://github.com/anomalyco/blood). The first solver is a
line-by-line reimplementation of OpenFOAM's `icoFoam` (ESI OpenFOAM v2606):
transient, incompressible, laminar, PISO.

"Compatible" means case-compatible: hemoFoam reads an unmodified OpenFOAM case
directory and writes time directories that OpenFOAM utilities and ParaView
read as if OpenFOAM had written them.

## Status

Works:

- Reading `constant/polyMesh` (`points`, `faces`, `owner`, `neighbour`,
  `boundary`; ASCII), `system/controlDict`, `fvSchemes`, `fvSolution`,
  `constant/transportProperties`, `0/U`, `0/p`. The dictionary parser handles
  `$macro` substitution, `{$p; relTol 0;}` dictionary merges, regex keys
  (`"(U|k)"`) and comments.
- Mesh geometry exactly as OpenFOAM computes it (face centres and areas by
  triangle decomposition, cell centres and volumes by pyramid decomposition,
  weights, delta coefficients).
- Boundary conditions: `fixedValue`, `zeroGradient`, `noSlip`, `empty`,
  `symmetry`/`symmetryPlane`, `fixedGradient`, `fixedFluxPressure`,
  `calculated`.
- Schemes: `Euler` ddt; `Gauss linear` and `Gauss upwind` for `div(phi,U)`;
  `Gauss linear` gradient; `Gauss linear orthogonal|uncorrected` laplacian
  (`corrected` is accepted on orthogonal meshes, where it is identical);
  `linear` interpolation.
- Linear solvers: `PCG` (DIC, diagonal, none), `PBiCGStab` (DILU, DIC,
  diagonal, none), `smoothSolver` (`GaussSeidel`, `symGaussSeidel`), with
  `tolerance`, `relTol`, `maxIter`, `minIter`, `nSweeps` and OpenFOAM's
  residual normalisation.
- `icoFoam`: PISO with `nCorrectors`, `nNonOrthogonalCorrectors`,
  `momentumPredictor`, `pRefCell`/`pRefValue`, `ddtCorr` (Rhie-Chow style
  flux correction), `constrainHbyA`, `adjustPhi`, `constrainPressure`, Courant
  number and continuity error output in the `log.icoFoam` format.
- Output: `U`, `p`, `phi` and `uniform/time` per write time
  (`writeControl timeStep|runTime`, `writePrecision`, `timePrecision`), ASCII.

Scope is icoFoam and its comparison with OpenFOAM. Not yet: non-orthogonal
correction on skewed meshes, binary/compressed I/O, cyclic/AMI patches. See
[docs/next.md](docs/next.md).

## Validation against OpenFOAM v2606

`scripts/compare.sh` runs a case with OpenFOAM's `icoFoam` and with hemoFoam,
then compares `U`, `p` and `phi` at every write time and the solver logs.

| Case | Cells | Steps | Max. relative field difference | Solver log |
|---|---|---|---|---|
| `cases/cavity` (tutorial) | 400 | 100 | 0 (files byte-identical) | identical |
| cavity 200x200, dt 0.0004 | 40 000 | 100 | 0 | identical |

The written files of the tutorial run (`U`, `p`, `phi`, `uniform/time` at 0.1
to 0.5) are byte-identical to OpenFOAM's; the log matches line by line
(residuals, iteration counts, Courant numbers, continuity errors) except for
`ExecutionTime`. This is possible because hemoFoam performs the same floating
point operations in the same order as OpenFOAM, which is built without FMA
contraction; a different operation order would leave differences at the
level of the solver tolerances.

### Performance

x86-64 (Intel Coffee Lake), hemoFoam built with `blood build --release --opt 3`,
OpenFOAM v2606 from nixpkgs (`-O3`, serial). `ExecutionTime` of the last time
step, runs interleaved:

| Case | OpenFOAM icoFoam | hemoFoam, 1 thread | hemoFoam, default |
|---|---|---|---|
| `cases/cavity`, 400 cells, 100 steps | 0.08 s | 0.08 s | 0.08 s |
| cavity 200x200, 40 000 cells, 100 steps | 51.4 s, 51.6 s | 56.4 s, 56.9 s | 50.4 s, 47.9 s |

"default" solves Ux and Uy at the same time on two threads (`all { .. }` on
Blood's task pool). The two are independent systems, so the results stay
bit-identical; `BLOOD_THREADS=1` turns this off. Everything else is serial in
both programs.

Where the time goes, measured with `perf` on a 100x100 cavity (user cycles,
single thread):

| | OpenFOAM | hemoFoam |
|---|---|---|
| DIC preconditioner (PCG for p) | 6.35 G | 6.29 G |
| symGaussSeidel (U) | 5.48 G | 5.57 G |
| Amul | 2.98 G | 3.25 G |
| total | 22.2 G | 23.8 G |

The two programs spend their time in the same kernels, at the same speed.
These kernels are recurrences: in a DIC or Gauss-Seidel sweep every cell
needs the finished value of its neighbour, so the CPU waits on
load-multiply-subtract chains, and neither SIMD nor more cores help without
changing the algorithm. Blood runs that chain as fast as C (6.7 ns per cell
for both sweeps, `clang -O3` and Blood measured on the same grid). Large
speed-ups would need a different preconditioner or smoother, and then the
iteration counts and results would no longer match OpenFOAM's. Details and
the experiments that did not pay off: [docs/blood-notes.md](docs/blood-notes.md).

## Install Blood

hemoFoam is developed with Blood 0.0.22 and clang 21.

```sh
scripts/install-blood.sh            # installs into ~/.blood, no root needed
export PATH="$HOME/.blood/bin:$PATH"
blood --version
```

On NixOS the script patches the prebuilt compiler to the nixpkgs glibc,
rebuilds the standard library store and links clang from nixpkgs; on other
systems it runs the upstream installer. Details and pitfalls:
[docs/blood-notes.md](docs/blood-notes.md).

## Build and run

```sh
blood test                                    # unit tests (dictionary, mesh, fields, solvers)
blood build --release --opt 3 -o build/hemofoam

cp -r cases/cavity /tmp/cavity
build/hemofoam icoFoam -case /tmp/cavity | tee /tmp/cavity/log.icoFoam
```

Other applications:

```sh
build/hemofoam checkMesh -case DIR                     # mesh statistics
build/hemofoam foamCompare -case REF -against TEST     # field differences per time
build/hemofoam foamFormat -case DIR -time T -field U   # read and rewrite a field
```

Results open in ParaView like any OpenFOAM case (`touch case.foam`).

## Compare with OpenFOAM

Needs the `openfoam` wrapper of OpenFOAM v2606 on `PATH`:

```sh
scripts/compare.sh                         # cases/cavity in a temporary directory
scripts/compare.sh path/to/case work/dir   # any icoFoam case; runs blockMesh if needed
```

## Layout

```
src/io       tokenizer, dictionary parser, OpenFOAM file headers, %g formatting
src/mesh     polyMesh reader, geometry, checkMesh
src/fields   vol/surface fields, read/write, foamCompare
src/fv       boundary conditions, fvMatrix, fvm/fvc operators
src/linalg   LDU matrix, PCG, PBiCGStab, smoothSolver, preconditioners
src/solvers  controls, icoFoam
cases/       cavity tutorial case
tests/       mesh and field tests on the cavity case
scripts/     install-blood.sh, compare.sh
docs/        blood-notes.md, next.md
```

## License

MIT, see [LICENSE](LICENSE). The cavity case under `cases/` comes from the
OpenFOAM tutorials (GPL-3.0); see [cases/README.md](cases/README.md).
