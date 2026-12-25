#!/usr/bin/env bash
# Run a case with OpenFOAM's icoFoam and with hemoFoam's icoFoam in two scratch copies, then
# report the per-time differences of U, p and phi plus both wall times.
#
#   scripts/compare.sh [CASE_DIR] [WORK_DIR]
#
# CASE_DIR defaults to cases/cavity. WORK_DIR (default: a new temporary directory) receives
# openfoam/ and hemofoam/ copies of the case with their logs. Needs the `openfoam` wrapper
# (OpenFOAM v2606) on PATH and build/hemofoam (`blood build -o build/hemofoam`).
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
case_dir=${1:-$root/cases/cavity}
work=${2:-$(mktemp -d -t hemofoam-compare.XXXXXX)}
hemofoam=${HEMOFOAM:-$root/build/hemofoam}

[ -x "$hemofoam" ] || { echo "missing $hemofoam: run 'blood build -o build/hemofoam'" >&2; exit 1; }
command -v openfoam >/dev/null || { echo "missing the openfoam wrapper on PATH" >&2; exit 1; }

mkdir -p "$work"
for side in openfoam hemofoam; do
    rm -rf "${work:?}/$side"
    mkdir -p "$work/$side"
    cp -r "$case_dir/0" "$case_dir/constant" "$case_dir/system" "$work/$side/"
done

if [ ! -f "$case_dir/constant/polyMesh/faces" ]; then
    for side in openfoam hemofoam; do
        openfoam blockMesh -case "$work/$side" > "$work/$side/log.blockMesh"
    done
fi

now() { date +%s.%N; }

t0=$(now)
openfoam icoFoam -case "$work/openfoam" > "$work/openfoam/log.icoFoam"
t1=$(now)
"$hemofoam" icoFoam -case "$work/hemofoam" > "$work/hemofoam/log.icoFoam"
t2=$(now)

"$hemofoam" foamCompare -case "$work/openfoam" -against "$work/hemofoam"

# solver log lines without timing information
strip() { grep -v -E '^(ExecutionTime|real|user|sys)' "$1" | sed -n '/^Starting time loop/,$p' | grep -v '^\s*$'; }
if diff <(strip "$work/openfoam/log.icoFoam") <(strip "$work/hemofoam/log.icoFoam") > "$work/log.diff"; then
    echo "solver logs: identical (residuals, iterations, Courant numbers, continuity errors)"
else
    echo "solver logs: $(grep -c '^[<>]' "$work/log.diff") differing lines, see $work/log.diff"
fi

awk -v a="$t0" -v b="$t1" -v c="$t2" 'BEGIN {
    printf "wall time: OpenFOAM icoFoam %.3f s, hemoFoam icoFoam %.3f s\n", b - a, c - b }'
echo "work directory: $work"
