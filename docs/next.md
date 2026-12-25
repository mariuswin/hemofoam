# Next steps

Scope stays icoFoam and its comparison with OpenFOAM v2606. Plan only; nothing
here is implemented.

## Correctness and coverage

- Non-orthogonal correction: `corrected` and `limited` snGrad with the explicit
  correction flux, `nNonOrthogonalCorrectors > 0`, validated on a skewed mesh
  (a distorted blockMesh, or the `elbow` tutorial after `fluentMeshToFoam`).
- Binary `writeFormat` and compressed fields; `startFrom latestTime` restarts
  checked against OpenFOAM restarts.
- `writeControl adjustableRunTime`, `purgeWrite`, `runTimeModifiable`.
- Regression tests without OpenFOAM: reference fields of a few short runs under
  `tests/reference/`, compared in `blood test`.

## Speed, keeping results bit-identical

- The single-core gap to OpenFOAM (about 7% of cycles) is in the code around
  the solvers: matrix assembly, boundary coefficients per face, temporary
  fields per time step. Reusing buffers across time steps is the main lever.
