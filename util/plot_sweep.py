#!/usr/bin/env python3
"""Standard-cell area against clock period, from the synthesis sweep.

usage (from the repository root):
    python3 util/plot_sweep.py [sweep/summary.csv] [figures/synth_sweep.png]

summary.csv is written by sweep_table.sh.
The macro area is left out: it is the same 1,155,200 um^2 at every point and
would flatten the curve.
"""
import csv
import sys

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt

SRC = sys.argv[1] if len(sys.argv) > 1 else "sweep/summary.csv"
DST = sys.argv[2] if len(sys.argv) > 2 else "figures/synth_sweep.png"

# Floor set by the SRAM -> obi_rsp_o[rdata] path:
# 5.16 ns macro access + 0.50 ns of gates + 0.50 ns output delay + 0.07 ns uncertainty.
FLOOR_NS = 6.23

BLUE = "#2a78d6"
INK = "#0b0b0b"
INK2 = "#52514e"
GRID = "#e4e3df"
SHADE = "#f0efec"

with open(SRC, newline="") as f:
    rows = sorted(csv.DictReader(f), key=lambda r: float(r["period_ns"]))
period = [float(r["period_ns"]) for r in rows]
area = [float(r["logic_area_um2"]) / 1e3 for r in rows]
met = [r["met"] == "yes" for r in rows]
mhz = [round(1000 / p) for p in period]
ref = area[period.index(max(period))]          # slowest point = baseline

met_p = [p for p, m in zip(period, met) if m]
met_a = [a for a, m in zip(area, met) if m]
bad_p = [p for p, m in zip(period, met) if not m]
bad_a = [a for a, m in zip(area, met) if not m]

plt.rcParams.update({"font.size": 9, "axes.edgecolor": INK2, "axes.labelcolor": INK,
                     "xtick.color": INK2, "ytick.color": INK2})
fig, ax = plt.subplots(figsize=(7.2, 4.4))

# region where no period can close
lo = min(period) - 0.25
ax.axvspan(lo, FLOOR_NS, color=SHADE, zorder=0, linewidth=0)
ax.axvline(FLOOR_NS, color=INK2, linewidth=1, linestyle=(0, (4, 3)), zorder=1)
ax.text(FLOOR_NS - 0.06, 0.04, f"floor {FLOOR_NS:.2f} ns, nothing\nbelow it can close:\nSRAM access 5.16\n+ OBI read path 0.50\n+ output delay 0.50\n+ uncertainty 0.07",
        transform=ax.get_xaxis_transform(), ha="right", va="bottom", fontsize=8, color=INK2)

# line: solid through the met points, dashed into the failing ones
ax.plot(met_p, met_a, color=BLUE, linewidth=2, zorder=2)
if bad_p and met_p:
    ax.plot([met_p[0]] + bad_p[::-1], [met_a[0]] + bad_a[::-1], color=BLUE, linewidth=1.5,
            linestyle=(0, (3, 2)), zorder=2)
ax.plot(met_p, met_a, "o", markersize=7, color=BLUE, markeredgecolor="white",
        markeredgewidth=1.5, zorder=3, label="timing met")
ax.plot(bad_p, bad_a, "o", markersize=7, markerfacecolor="white", markeredgecolor=BLUE,
        markeredgewidth=1.8, zorder=3, label="timing not met")

# selective direct labels: growth over the slowest point
# (offset in points, horizontal alignment, vertical alignment), placed off the line
LABEL_AT = {8.0: ((-7, -7), "right", "top"), 7.0: ((-7, -7), "right", "top"),
            6.5: ((8, -3), "left", "top"), 6.0: ((0, 9), "center", "bottom")}
for p, a in zip(period, area):
    if p in LABEL_AT:
        off, ha, va = LABEL_AT[p]
        ax.annotate(f"+{(a / ref - 1) * 100:.1f}%", (p, a), textcoords="offset points",
                    xytext=off, ha=ha, va=va, fontsize=8, color=INK)

# f_max
if met_p:
    p0, a0 = met_p[0], met_a[0]
    ax.annotate(f"f$_{{max}}$ = {1000 / p0:.0f} MHz\n({p0:g} ns, last point met)", (p0, a0),
                textcoords="offset points", xytext=(28, 22), ha="left", va="bottom",
                fontsize=8.5, color=INK,
                arrowprops=dict(arrowstyle="-", color=INK2, linewidth=0.8))

ax.set_xlim(lo, max(period) + 0.25)
ax.set_xticks(period)
ax.set_xticklabels([f"{p:g}\n{f}" for p, f in zip(period, mhz)])
ax.set_xlabel("clock period (ns)  /  frequency (MHz)")
ax.set_ylabel("standard-cell area (10$^3$ µm$^2$)")
ax.set_ylim(min(area) - 12, max(area) + 14)
ax.grid(axis="y", color=GRID, linewidth=0.8)
ax.set_axisbelow(True)
for s in ("top", "right"):
    ax.spines[s].set_visible(False)
ax.legend(loc="upper right", frameon=False, fontsize=8.5)

fig.suptitle("basil_linear_accel: synthesis area against clock period", x=0.02, ha="left",
             fontsize=11, color=INK)
ax.set_title("Design Compiler compile_ultra, slow_1p08V_125C, 10k wire load.\n"
             "The 12 SRAM macros (1,155 k µm², the same at every point) are not included.",
             loc="left", fontsize=8, color=INK2)
fig.tight_layout()
fig.savefig(DST, dpi=200)
print("wrote", DST)

# dark variant for GitHub's dark theme: same figure, colours swapped
from matplotlib.colors import to_hex, to_rgba
from matplotlib.lines import Line2D
from matplotlib.patches import Patch
from matplotlib.text import Text

BG = "#0d1117"
DARK = {"#ffffff": BG, "#000000": "#e6edf3", BLUE: "#4493f8", INK: "#e6edf3", INK2: "#9198a1",
        GRID: "#30363d", SHADE: "#161b22"}


def dk(c):
    if isinstance(c, str) and c == "none":
        return c
    r = to_rgba(c)
    d = DARK.get(to_hex(r[:3])) if r[3] else None
    return to_rgba(d, r[3]) if d else c


for a in set(fig.findobj()):
    if isinstance(a, Patch):
        a.set_facecolor(dk(a.get_facecolor()))
        a.set_edgecolor(dk(a.get_edgecolor()))
    elif isinstance(a, Line2D):
        a.set_color(dk(a.get_color()))
        a.set_markerfacecolor(dk(a.get_markerfacecolor()))
        a.set_markeredgecolor(dk(a.get_markeredgecolor()))
    elif isinstance(a, Text):
        a.set_color(dk(a.get_color()))
DST_DARK = DST.rsplit(".", 1)[0] + "_dark.png"
fig.savefig(DST_DARK, dpi=200, facecolor=BG)
print("wrote", DST_DARK)
