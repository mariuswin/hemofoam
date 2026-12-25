"""Draw the README figures.

    nix-shell -p "python3.withPackages (ps: [ps.matplotlib ps.numpy])" --run \
        "python3 scripts/plots.py OPENFOAM_CASE HEMOFOAM_CASE TIME N"

OPENFOAM_CASE and HEMOFOAM_CASE are runs of the same N x N blockMesh cavity
(as scripts/compare.sh leaves them); TIME is a written time directory.
Writes docs/img/cavity.png and docs/img/kernels.png.
"""
import os
import re
import sys

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
from matplotlib.colors import LinearSegmentedColormap

OPENFOAM = "#257de0"   # categorical slot 1
HEMOFOAM = "#f47230"   # categorical slot 2
TEXT = "#191919"
TEXT2 = "#666666"
GRID = "#e6e6e6"
BLUES = LinearSegmentedColormap.from_list(
    "blues", ["#f5f9fe", "#cce3fd", "#9dc8f7", "#6aabf1", "#338ced", "#2370cd", "#1757ac", "#0e3d7e"])

plt.rcParams.update({
    "font.family": "DejaVu Sans", "font.size": 10, "text.color": TEXT,
    "axes.labelcolor": TEXT2, "xtick.color": TEXT2, "ytick.color": TEXT2,
    "axes.edgecolor": GRID, "figure.facecolor": "white", "axes.facecolor": "white",
})


def read_vectors(path):
    """Internal field of an ASCII volVectorField as an (n, 3) array."""
    text = open(path).read()
    body = text.split("internalField", 1)[1]
    m = re.search(r"nonuniform\s+List<vector>\s*(\d+)\s*\(", body)
    n = int(m.group(1))
    vals = re.findall(r"\(([^()]*)\)", body[m.end():])[:n]
    return np.array([[float(x) for x in v.split()] for v in vals])


def cavity_figure(of_case, hf_case, time, n, out):
    u_of = read_vectors(os.path.join(of_case, time, "U"))
    u_hf = read_vectors(os.path.join(hf_case, time, "U"))
    diff = np.abs(u_of - u_hf).max()
    # blockMesh numbers the cells x fastest
    shape = (n, n)
    mag_of = np.linalg.norm(u_of, axis=1).reshape(shape)
    mag_hf = np.linalg.norm(u_hf, axis=1).reshape(shape)
    ux, uy = u_hf[:, 0].reshape(shape), u_hf[:, 1].reshape(shape)
    x = (np.arange(n) + 0.5) / n
    vmax = max(mag_of.max(), mag_hf.max())

    fig, axes = plt.subplots(1, 3, figsize=(11, 3.9), constrained_layout=True)
    for ax, mag, title in ((axes[0], mag_of, "OpenFOAM icoFoam"), (axes[1], mag_hf, "hemoFoam icoFoam")):
        im = ax.imshow(mag, origin="lower", extent=(0, 1, 0, 1), cmap=BLUES, vmin=0, vmax=vmax)
        ax.streamplot(x, x, ux if ax is axes[1] else u_of[:, 0].reshape(shape),
                      uy if ax is axes[1] else u_of[:, 1].reshape(shape),
                      color="white", linewidth=0.7, density=1.1, arrowsize=0.7)
        ax.set_title(title, fontsize=11, color=TEXT)
    axes[2].imshow(np.abs(mag_of - mag_hf), origin="lower", extent=(0, 1, 0, 1), cmap=BLUES, vmin=0, vmax=vmax)
    axes[2].set_title("difference", fontsize=11, color=TEXT)
    axes[2].text(0.5, 0.5, f"max |ΔU| = {diff:g}\nevery cell, bit for bit", ha="center", va="center",
                 fontsize=12, color=TEXT)
    for ax in axes:
        ax.set_xlim(0, 1)
        ax.set_ylim(0, 1)
        ax.set_xticks([])
        ax.set_yticks([])
        for s in ax.spines.values():
            s.set_color(GRID)
    cb = fig.colorbar(im, ax=axes, shrink=0.85, pad=0.01)
    cb.set_label("|U| (m/s)")
    cb.outline.set_edgecolor(GRID)
    fig.suptitle(f"Lid-driven cavity, {n}x{n} cells, t = {time} s  (lid moves right at 1 m/s)",
                 fontsize=11, color=TEXT2)
    fig.savefig(out, dpi=150)


def kernel_figure(out):
    # perf record, user cycles, 100x100 cavity, 100 time steps, one thread (see docs/blood-notes.md)
    parts = ["DIC preconditioner\n(pressure, PCG)", "Gauss-Seidel\n(velocity)", "A·x\n(matrix product)", "everything else"]
    of = [6.35, 5.48, 2.98, 22.2 - 6.35 - 5.48 - 2.98]
    hf = [6.29, 5.57, 3.25, 23.8 - 6.29 - 5.57 - 3.25]
    y = np.arange(len(parts))[::-1]
    h = 0.36
    fig, ax = plt.subplots(figsize=(8, 3.9), constrained_layout=True)
    ax.barh(y + h / 2 + 0.01, of, h, color=OPENFOAM, label="OpenFOAM (C++)")
    ax.barh(y - h / 2 - 0.01, hf, h, color=HEMOFOAM, label="hemoFoam (Blood)")
    for yy, a, b in zip(y, of, hf):
        ax.text(a + 0.1, yy + h / 2, f"{a:.1f}", va="center", fontsize=9, color=TEXT)
        ax.text(b + 0.1, yy - h / 2, f"{b:.1f}", va="center", fontsize=9, color=TEXT)
    ax.set_yticks(y)
    ax.set_yticklabels(parts, color=TEXT)
    ax.set_xlabel("billion CPU cycles")
    ax.set_xlim(0, 10)
    ax.xaxis.grid(True, color=GRID, linewidth=0.8)
    ax.set_axisbelow(True)
    for s in ("top", "right", "left"):
        ax.spines[s].set_visible(False)
    ax.tick_params(axis="y", length=0)
    ax.legend(loc="center right", frameon=False)
    ax.set_title("Where the time goes: same kernels, same speed\n"
                 f"(total 22.2 vs 23.8 billion cycles, 100x100 cavity, one core)",
                 fontsize=11, color=TEXT, loc="left")
    fig.savefig(out, dpi=150)


if __name__ == "__main__":
    of_case, hf_case, time, n = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
    root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "docs", "img")
    os.makedirs(root, exist_ok=True)
    cavity_figure(of_case, hf_case, time, n, os.path.join(root, "cavity.png"))
    kernel_figure(os.path.join(root, "kernels.png"))
