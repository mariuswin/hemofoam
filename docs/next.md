# Next steps

Plan only; nothing here is implemented. Order is by what unblocks the most.

## 1. Harden the icoFoam base

- Non-orthogonal correction: `corrected` and `limited` snGrad with the explicit
  correction flux (`fvm::laplacian` `faceFluxCorrectionPtr`), `Gauss linear`
  gradient on the correction vectors, `nNonOrthogonalCorrectors > 0` tested
  on a skewed mesh (e.g. `elbow` after `fluentMeshToFoam`, or a distorted
  blockMesh).
- Binary `writeFormat` and compressed fields (`format binary`, `.gz`);
  `startFrom latestTime` restarts verified against OpenFOAM restarts.
- `writeControl adjustableRunTime`, `purgeWrite`, `runTimeModifiable`
  (re-read `controlDict` each step).
- More boundary conditions: `inletOutlet`, `totalPressure`,
  `pressureInletOutletVelocity`, `uniformFixedValue` (Function1 tables),
  `cyclic` (needs coupled LDU interfaces).
- Regression tests without OpenFOAM: store reference fields of a few short
  runs under `tests/reference/` and compare in `blood test`.

## 2. simpleFoam (steady, SIMPLE)

- `steadyState` ddt, under-relaxation of equations (`UEqn.relax()`) and fields
  (`p.relax()`), `consistent` (SIMPLEC) option.
- `residualControl` convergence check, `fvOptions` hooks left out at first.
- `bounded Gauss` div schemes, `linearUpwind grad(U)`, `limitedLinear`,
  `LUST` (needs the gradient-based explicit correction of
  `limitedSurfaceInterpolationScheme`).
- GAMG for p: agglomeration (faceAreaPair), restriction/prolongation,
  `GaussSeidel` smoother, `nCellsInCoarsestLevel`. GAMG is what makes the
  DrivAer pressure solve affordable; PCG alone needs thousands of iterations.
- Validation: `pitzDaily` against OpenFOAM, same iteration counts as goal.

## 3. Turbulence: k-omega SST

- `incompressible::momentumTransportModel` interface: `divDevSigma(U)` with
  `nuEff` and the `dev2(T(grad(U)))` term.
- kOmegaSST (Menter 2003 as in OpenFOAM): F1/F23 blending, `wallDist` (meshWave
  first, Poisson later), production limiter, `kqRWallFunction`,
  `omegaWallFunction` (blended), `nutkWallFunction`, `nutUSpaldingWallFunction`.
- Wall functions modify matrix coefficients on wall-adjacent cells
  (`setValues` on omega); that needs a `setValues` on `FvMatrix`.
- Validation: `pitzDaily` (kOmegaSST variant), `motorBike` coarse mesh.

## 4. DrivAer

- Mesh: snappyHexMesh output (polyhedral cells, faceZones, cellZones) must
  read; ASCII and binary polyMesh, `faceZones`/`cellZones` ignored but parsed.
- Several million cells: memory layout (structure of arrays as now), 64-bit
  labels only where needed, no per-step allocation in hot loops.
- Moving ground / rotating wheels: `movingWallVelocity`,
  `rotatingWallVelocity`; `MRF` later.
- Force coefficients function object (`forceCoeffs`) for the comparison with
  published DrivAer data.

## 5. Parallelism with Blood tasks

- Shared-memory first: split cell and face loops (matrix assembly, `Amul`,
  precondition sweeps for diagonal/Jacobi) over Blood tasks. DIC/DILU and
  Gauss-Seidel are sequential; options are colouring, block-Jacobi DIC per
  task, or switching to GAMG with a parallel smoother.
- Reductions (`sumMag`, `sumProd`) must stay deterministic for comparability:
  fixed chunking and pairwise sums in chunk order.
- Distributed memory (decomposePar cases, `processor` patches) only after the
  shared-memory version, with Blood's process/IPC layer if it gains one.

## 6. Optimisations

- Avoid allocations per time step: reuse `FvMatrix`, `H`, gradient buffers.
- Precompute boundary-coefficient patterns per patch type instead of matching
  per face; cache `nf` (unit normals) and `1/V`.
- Fused `Amul` + residual + `sumMag` in the solvers; profile with `perf` on
  the 200x200 cavity.
- Renumbering (`renumberMesh`, RCM) improves cache use of the LDU loops.
- `--pgo` and `--lto` builds of Blood once correctness is pinned by tests.
