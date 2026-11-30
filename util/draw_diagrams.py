#!/usr/bin/env python3
"""Architecture figures for the README and the design report.

usage:  python3 util/draw_diagrams.py [outdir]      (default: figures/)

  architecture_concept   dataflow: SRAM banks around the PE array, with every
                         pipeline register (input stage, column skew, row
                         registers) and the readout path
  block_diagram          RTL view: the modules of basil_linear_accel
  controller_fsm         the tile controller's state machine
  pe_schematic           inside one PE: Booth multipliers, Dadda tree, S/C
                         accumulator registers

Each is written as .svg (text as paths) and .png, light and _dark.
No titles or captions in the figures: those live in the documents.
"""
import math
import sys

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.colors import to_hex, to_rgba
from matplotlib.lines import Line2D
from matplotlib.patches import Circle, FancyArrowPatch, FancyBboxPatch, Patch, Polygon, Rectangle
from matplotlib.text import Text

OUT = sys.argv[1] if len(sys.argv) > 1 else "figures"

# palette
INK, INK2, MUTED = "#1f2328", "#57606a", "#8c959f"
LINE = "#6e7781"
MEM, MEM_E = "#ddeaf8", "#3b7dd8"          # SRAM banks
PE_F, PE_E = "#fdebd3", "#d9822b"          # processing elements
REG_F, REG_E = "#d0d7de", "#424a53"        # flip-flops
PLM_F, PLM_E = "#eef1f4", "#8c959f"        # plumbing / neutral boxes
RQ, RQ_E = "#dcf2e3", "#2f9e5b"            # readout / requant
CTL, CTL_E = "#efe7fb", "#8250df"          # control
DATA = "#3b7dd8"                           # activations / weights
OUTC = "#2f9e5b"                           # results
GATE = "#d9822b"                           # gated clock
BIASC = "#bf3989"                          # bias / load_bias

# dark variant: every light colour above (and the box fills used below) mapped to
# GitHub's dark palette; save() writes <name>_dark.svg/.png from the same figure
DARK_BG = "#0d1117"
DARK = {
    "#ffffff": "#161b22", "#f6f8fa": "#161b22",
    "#1f2328": "#e6edf3", "#57606a": "#9198a1", "#8c959f": "#7d8590", "#6e7781": "#8b949e",
    "#ddeaf8": "#0c2d52", "#3b7dd8": "#4493f8",
    "#fdebd3": "#3d2610", "#d9822b": "#f0883e",
    "#fff4e6": "#2a1c0c", "#fffaf3": "#17140f", "#fffdf9": "#17140f",
    "#d0d7de": "#30363d", "#424a53": "#c9d1d9", "#eef1f4": "#21262d",
    "#dcf2e3": "#0f3320", "#2f9e5b": "#3fb950",
    "#efe7fb": "#2b2045", "#8250df": "#a371f7",
    "#bf3989": "#e85aad",
}

plt.rcParams.update({"font.family": "DejaVu Sans", "svg.fonttype": "path"})
MONO = "DejaVu Sans Mono"


# ---------------------------------------------------------------------------
# drawing helpers
# ---------------------------------------------------------------------------
def box(ax, x, y, w, h, fc, ec, lw=1.6, r=0.08, ls="-", z=2):
    ax.add_patch(FancyBboxPatch((x, y), w, h, boxstyle=f"round,pad=0,rounding_size={r}",
                                fc=fc, ec=ec, lw=lw, ls=ls, zorder=z))


def text(ax, x, y, s, size=10, weight="normal", color=INK, ha="center", va="center", z=6, **kw):
    ax.text(x, y, s, fontsize=size, fontweight=weight, color=color, ha=ha, va=va, zorder=z,
            linespacing=1.25, **kw)


def arrow(ax, p0, p1, color=LINE, lw=1.6, ms=11, z=3, ls="-", cs="arc3"):
    ax.add_patch(FancyArrowPatch(p0, p1, arrowstyle="-|>", mutation_scale=ms, color=color, lw=lw,
                                 zorder=z, linestyle=ls, connectionstyle=cs, shrinkA=0, shrinkB=0))


def line(ax, xs, ys, color=LINE, lw=1.6, z=3, ls="-"):
    ax.plot(xs, ys, color=color, lw=lw, zorder=z, ls=ls, solid_capstyle="butt")


def dot(ax, x, y, color=LINE, r=0.045, z=4):
    ax.add_patch(Circle((x, y), r, fc=color, ec=color, zorder=z))


def reg(ax, cx, cy, w=0.36, h=0.46, z=5):
    """D flip-flop bank: shaded box with a clock wedge on the bottom edge."""
    ax.add_patch(Rectangle((cx - w / 2, cy - h / 2), w, h, fc=REG_F, ec=REG_E, lw=1.2, zorder=z))
    t = min(w, h) * 0.32
    ax.add_patch(Polygon([(cx - t, cy - h / 2), (cx + t, cy - h / 2), (cx, cy - h / 2 + t * 0.9)],
                         closed=True, fc="none", ec=REG_E, lw=0.9, zorder=z + 0.1))


def mux(ax, x, yc, w=0.38, h=1.0, z=5, fc=PLM_F, ec=REG_E):
    """Trapezoid multiplexer, inputs on the left, output on the right."""
    d = h * 0.18
    ax.add_patch(Polygon([(x, yc - h / 2), (x + w, yc - h / 2 + d), (x + w, yc + h / 2 - d),
                          (x, yc + h / 2)], closed=True, fc=fc, ec=ec, lw=1.2, zorder=z))


def canvas(x0, x1, y0, y1, k):
    """Drawing units x0..x1, y0..y1; k inches per unit (text sizes are in final points)."""
    fig, ax = plt.subplots(figsize=((x1 - x0) * k, (y1 - y0) * k))
    ax.set_xlim(x0, x1)
    ax.set_ylim(y0, y1)
    ax.set_aspect("equal")
    ax.axis("off")
    fig.subplots_adjust(0, 0, 1, 1)
    return fig, ax


def to_dark(c):
    if isinstance(c, str) and c == "none":
        return c
    r = to_rgba(c)
    if r[3] == 0:
        return c
    d = DARK.get(to_hex(r[:3]))
    return to_rgba(d, r[3]) if d else c


def darken(fig):
    """Recolour a finished figure in place (each artist once)."""
    for a in set(fig.findobj()):
        if isinstance(a, Patch):
            a.set_facecolor(to_dark(a.get_facecolor()))
            a.set_edgecolor(to_dark(a.get_edgecolor()))
        elif isinstance(a, Line2D):
            a.set_color(to_dark(a.get_color()))
            a.set_markerfacecolor(to_dark(a.get_markerfacecolor()))
            a.set_markeredgecolor(to_dark(a.get_markeredgecolor()))
        elif isinstance(a, Text):
            a.set_color(to_dark(a.get_color()))


def save(fig, name, dark=True):
    for ext in ("svg", "png"):
        fig.savefig(f"{OUT}/{name}.{ext}", dpi=200, facecolor="white")
    if dark:
        darken(fig)
        for ext in ("svg", "png"):
            fig.savefig(f"{OUT}/{name}_dark.{ext}", dpi=200, facecolor=DARK_BG)
    plt.close(fig)
    print(f"wrote {OUT}/{name}" + ("[_dark]" if dark else "") + ".svg / .png")


# ---------------------------------------------------------------------------
# 1. Dataflow with every register
# ---------------------------------------------------------------------------
def concept():
    fig, ax = canvas(0.2, 18.45, 3.0, 14.9, k=0.6)

    # grid geometry
    px0, pw, ph = 5.25, 1.05, 1.05
    cpitch, rpitch = 2.0, 1.62
    grid_top = 9.65
    colx = [px0 + j * cpitch for j in range(4)]
    rowy = [grid_top - ph - i * rpitch for i in range(4)]          # bottom edge of row i
    rowc = [y + ph / 2 for y in rowy]
    colc = [x + pw / 2 for x in colx]
    gx1 = colx[3] + pw

    # PE array frame
    box(ax, px0 - 0.45, rowy[3] - 0.55, gx1 - px0 + 0.85, grid_top - rowy[3] + 0.85,
        "#fffaf3", PE_E, lw=1.3, ls=(0, (4, 3)), z=0)

    # --- bank 1 (weights + bias) and the column skew chains -----------------
    b1y = 13.75
    box(ax, px0 - 0.45, b1y, gx1 - px0 + 0.85, 0.95, MEM, MEM_E, lw=2)
    text(ax, (px0 + gx1) / 2 + 0.2, b1y + 0.47, "SRAM bank 1  ·  weights + bias", size=12,
         weight="bold")
    dist_y = 13.25
    line(ax, [colc[0], colc[3]], [dist_y, dist_y], color=DATA, lw=2.2)
    arrow(ax, ((px0 + gx1) / 2, b1y), ((px0 + gx1) / 2, dist_y + 0.02), color=DATA, lw=2.4, ms=13)
    lvl0, step = 12.65, 0.62
    for j in range(4):
        dot(ax, colc[j], dist_y, color=DATA)
        arrow(ax, (colc[j], dist_y), (colc[j], lvl0 + 0.23), color=DATA, lw=1.5, ms=8)
        ys = [lvl0 - k * step for k in range(j + 1)]
        for k, y in enumerate(ys):
            reg(ax, colc[j], y)
            if k:
                arrow(ax, (colc[j], ys[k - 1] - 0.23), (colc[j], y + 0.23), color=DATA, lw=1.4, ms=7)
        # column bus: broadcast down the column (drawn under the PEs)
        arrow(ax, (colc[j], ys[-1] - 0.23), (colc[j], grid_top), color=DATA, lw=1.6, ms=9)
        line(ax, [colc[j], colc[j]], [grid_top, rowc[3]], color=DATA, lw=1.6, z=1)
        text(ax, colc[j] - 0.12, grid_top + 0.45, f"col {j}", size=9.5, color=DATA, ha="right")
    text(ax, px0 - 0.55, lvl0, "in_w", size=9.5, color=INK2, ha="right", family=MONO)
    text(ax, px0 - 0.55, lvl0 - 1.5 * step, "w_q", size=9.5, color=INK2, ha="right", family=MONO)

    # --- bank 0 (activations), input registers and the row registers -----------
    b0x = 0.35
    mid = (rowy[3] + grid_top) / 2
    box(ax, b0x, rowy[3] - 0.1, 1.55, grid_top - rowy[3] + 0.2, MEM, MEM_E, lw=2)
    text(ax, b0x + 0.78, mid + 0.45, "SRAM\nbank 0", size=12, weight="bold")
    text(ax, b0x + 0.78, mid - 0.55, "activations", size=10, color=INK2)
    vx, ax_reg = 2.45, 3.25
    line(ax, [vx, vx], [rowc[3], rowc[0]], color=DATA, lw=2.2)
    arrow(ax, (b0x + 1.55, (rowc[1] + rowc[2]) / 2), (vx + 0.02, (rowc[1] + rowc[2]) / 2), color=DATA,
          lw=2.4, ms=13)
    for i in range(4):
        dot(ax, vx, rowc[i], color=DATA)
        arrow(ax, (vx, rowc[i]), (ax_reg - 0.18, rowc[i]), color=DATA, lw=1.5, ms=8)
        reg(ax, ax_reg, rowc[i])
        # row bus through the array, one register between neighbouring columns
        arrow(ax, (ax_reg + 0.18, rowc[i]), (colx[0], rowc[i]), color=DATA, lw=1.6, ms=9)
        line(ax, [colx[0], colc[3]], [rowc[i], rowc[i]], color=DATA, lw=1.6, z=1)
        for j in range(1, 4):
            gx = colx[j] - (cpitch - pw) / 2
            reg(ax, gx, rowc[i], w=0.32, h=0.42)
            arrow(ax, (gx + 0.16, rowc[i]), (colx[j], rowc[i]), color=DATA, lw=1.6, ms=8, z=4)
        text(ax, ax_reg + 0.32, rowc[i] + 0.3, f"row {i}", size=9.5, color=DATA, ha="left")
    text(ax, ax_reg, rowc[0] + 0.62, "in_act", size=9.5, color=INK2, family=MONO)
    text(ax, colx[1] - (cpitch - pw) / 2, rowc[0] + 0.55, "act_q", size=9.5, color=INK2,
         family=MONO)

    # --- PEs --------------------------------------------------------------------
    for i in range(4):
        for j in range(4):
            box(ax, colx[j], rowy[i], pw, ph, PE_F, PE_E, lw=1.5, r=0.06, z=3)
            text(ax, colc[j], rowc[i], f"PE {i},{j}", size=9.5, weight="bold")

    # --- readout: per-row column mux, hybrid adder, requant, pack register --------
    mx = 13.05
    ax0, aw = 13.7, 0.9          # S + C adder
    qx0, qw = 14.85, 1.1         # requant
    for i in range(4):
        by = rowy[i] - 0.3                       # readout bus under row i
        line(ax, [colx[0] + pw - 0.22, mx], [by, by], color=OUTC, lw=1.3, z=2)
        for j in range(4):
            sx = colx[j] + pw - 0.22
            line(ax, [sx, sx], [rowy[i], by], color=OUTC, lw=1.3, z=2)
            dot(ax, sx, by, color=OUTC, r=0.04)
        ym = rowc[i] - 0.25
        mux(ax, mx, ym, w=0.36, h=1.15)
        arrow(ax, (mx + 0.36, ym), (ax0, ym), color=OUTC, lw=1.6, ms=8)
        box(ax, ax0, ym - 0.36, aw, 0.72, RQ, RQ_E, lw=1.3, r=0.05)
        text(ax, ax0 + aw / 2, ym, "S + C", size=9.5, weight="bold")
        arrow(ax, (ax0 + aw, ym), (qx0, ym), color=OUTC, lw=1.6, ms=8)
        box(ax, qx0, ym - 0.36, qw, 0.72, RQ, RQ_E, lw=1.3, r=0.05)
        text(ax, qx0 + qw / 2, ym, "requant", size=9.5)
        arrow(ax, (qx0 + qw, ym), (16.17, ym), color=OUTC, lw=1.6, ms=8)
        reg(ax, 16.38, ym, w=0.42, h=0.62)
        arrow(ax, (16.59, ym), (16.95, ym), color=OUTC, lw=1.6, ms=8)
    text(ax, mx + 0.18, rowc[0] + 0.6, "col_sel", size=9.5, color=INK2, family=MONO)

    # --- bank 2 ---------------------------------------------------------------------
    b2x = 16.95
    box(ax, b2x, rowy[3] - 0.1, 1.35, grid_top - rowy[3] + 0.2, MEM, MEM_E, lw=2)
    text(ax, b2x + 0.68, mid + 0.45, "SRAM\nbank 2", size=12, weight="bold")
    text(ax, b2x + 0.68, mid - 0.55, "outputs", size=10, color=INK2)

    save(fig, "architecture_concept")


# ---------------------------------------------------------------------------
# 2. RTL block diagram
# ---------------------------------------------------------------------------
def module(ax, x, y, w, h, name, fc="white", ec=LINE, size=10, lw=1.6, ls="-", z=2):
    box(ax, x, y, w, h, fc, ec, lw=lw, ls=ls, z=z)
    text(ax, x + w / 2, y + h / 2, name, size=size, weight="bold", family=MONO)


def block():
    fig, ax = canvas(0.2, 20.15, 0.45, 10.8, k=0.6)
    H = 11.4

    box(ax, 1.55, 0.6, 18.45, H - 1.35, "none", REG_E, lw=2, r=0.04, z=0)
    text(ax, 1.8, H - 1.05, "basil_linear_accel", size=10, weight="bold", ha="left", family=MONO)

    # external ports
    text(ax, 0.78, 9.05, "CSR", size=10, color=INK2, weight="bold")
    text(ax, 0.78, 4.35, "OBI", size=10, color=DATA, weight="bold")

    # --- control row -------------------------------------------------------------
    cy, ch = 8.35, 1.4
    module(ax, 1.95, cy, 3.0, ch, "reg_top", fc=CTL, ec=CTL_E)
    module(ax, 5.75, cy, 3.6, ch, "controller", fc=CTL, ec=CTL_E)
    module(ax, 16.75, cy, 3.0, ch, "tc_clk_gating", fc="#fff4e6", ec=GATE)
    arrow(ax, (1.2, 9.05), (1.95, 9.05))
    arrow(ax, (4.95, 9.35), (5.75, 9.35), color=CTL_E)
    arrow(ax, (5.75, 8.75), (4.95, 8.75), color=CTL_E)
    text(ax, 5.35, 9.6, "cfg", size=9, color=CTL_E)
    text(ax, 5.35, 8.5, "status", size=9, color=CTL_E)
    arrow(ax, (9.35, 9.05), (16.75, 9.05), color=CTL_E)
    text(ax, 13.0, 9.3, "busy", size=9, color=CTL_E)

    bus_y = 7.95
    line(ax, [7.55, 7.55], [cy, bus_y], color=CTL_E, lw=1.4)
    line(ax, [7.55, 16.2], [bus_y, bus_y], color=CTL_E, lw=1.4)
    arrow(ax, (10.6, bus_y), (10.6, 6.5), color=CTL_E, lw=1.3, ms=9)
    arrow(ax, (16.2, bus_y), (16.2, 7.6), color=CTL_E, lw=1.3, ms=9)
    text(ax, 10.75, 7.2, "strobes", size=9, color=CTL_E, ha="left")
    text(ax, 13.4, bus_y + 0.25, "load_bias · col_sel · requant", size=9, color=CTL_E)
    arrow(ax, (19.25, cy), (19.25, 7.6), color=GATE, lw=1.6, ms=10)
    text(ax, 19.1, 8.0, "ct_clk", size=9, color=GATE, ha="right")

    # --- OBI adapter ------------------------------------------------------------------
    module(ax, 1.95, 3.55, 2.55, 1.6, "linear_obi_\nto_sram", size=9.5)
    arrow(ax, (1.2, 4.35), (1.95, 4.35), color=DATA, lw=2)

    # --- SRAM wrapper -------------------------------------------------------------------
    sx, sw = 5.2, 3.55
    box(ax, sx, 0.9, sw, 6.65, "#f6f8fa", LINE, lw=1.4, z=1)
    text(ax, sx + sw / 2, 7.15, "sram_wrapper", size=10, weight="bold", family=MONO)
    banks = [("bank 1\nB + bias", 5.25), ("bank 0\nA", 3.3), ("bank 2\nC", 1.1)]
    for name, y in banks:
        box(ax, sx + 0.25, y, sw - 0.5, 1.4, MEM, MEM_E, lw=1.5)
        text(ax, sx + sw / 2, y + 0.7, name, size=10.5, weight="bold")
        arrow(ax, (4.5, 4.35), (sx + 0.25, y + 0.7), color=DATA, lw=1.4, ms=9)
    text(ax, 4.45, 5.6, "port A", size=9, color=DATA)

    # --- readers / writer ------------------------------------------------------------------
    rx, rw = 9.4, 2.45
    rds = [("weight_and_\nbias_reader", 5.4, DATA, 1),
           ("activation_\nreader", 3.45, DATA, 1),
           ("output_\nwriter", 1.25, OUTC, -1)]
    for name, y, col, d in rds:
        module(ax, rx, y, rw, 1.1, name, size=9.5)
        p_bank, p_rd = (sx + sw - 0.25, y + 0.55), (rx, y + 0.55)
        if d > 0:
            arrow(ax, p_bank, p_rd, color=col, lw=2.2, ms=12)
        else:
            arrow(ax, p_rd, p_bank, color=col, lw=2.2, ms=12)
        text(ax, (sx + sw - 0.25 + rx) / 2, y + 0.82, "port B", size=9, color=col)

    # --- compute_tree --------------------------------------------------------------------------
    tx, ty, tw, th = 12.6, 0.95, 7.25, 6.65
    box(ax, tx, ty, tw, th, "#fffaf3", GATE, lw=1.6, ls=(0, (5, 3)), z=0)
    text(ax, tx + 0.2, ty + th - 0.3, "compute_tree", size=10, weight="bold", ha="left", family=MONO)

    pw, ph = 0.5, 0.5
    cpitch, rpitch = 0.92, 0.7
    gx0 = 13.55
    grid_top = 5.4
    colx = [gx0 + j * cpitch for j in range(4)]
    colc = [x + pw / 2 for x in colx]
    rowy = [grid_top - ph - i * rpitch for i in range(4)]
    rowc = [y + ph / 2 for y in rowy]

    # weights: reader -> distribution -> per-column chains (1..4 regs)
    wy = 5.95
    dist_y = 7.0
    line(ax, [rx + rw, 12.3, 12.3], [wy, wy, dist_y], color=DATA, lw=2.0)
    line(ax, [12.3, colc[3]], [dist_y, dist_y], color=DATA, lw=2.0)
    lv0, st = 6.68, 0.36
    for j in range(4):
        dot(ax, colc[j], dist_y, color=DATA, r=0.04)
        ys = [lv0 - k * st for k in range(j + 1)]
        line(ax, [colc[j], colc[j]], [dist_y, ys[0] + 0.13], color=DATA, lw=1.3)
        for k, y in enumerate(ys):
            reg(ax, colc[j], y, w=0.26, h=0.26)
            if k:
                line(ax, [colc[j], colc[j]], [ys[k - 1] - 0.13, y + 0.13], color=DATA, lw=1.2)
        arrow(ax, (colc[j], ys[-1] - 0.13), (colc[j], grid_top), color=DATA, lw=1.3, ms=7)
        line(ax, [colc[j], colc[j]], [grid_top, rowc[3]], color=DATA, lw=1.3, z=1)

    # activations: reader -> distribution -> input reg -> row chain
    ay = 4.0
    ar = 13.0
    line(ax, [rx + rw, 12.3], [ay, ay], color=DATA, lw=2.0)
    line(ax, [12.3, 12.3], [rowc[3], rowc[0]], color=DATA, lw=2.0)
    for i in range(4):
        dot(ax, 12.3, rowc[i], color=DATA, r=0.04)
        line(ax, [12.3, ar - 0.13], [rowc[i], rowc[i]], color=DATA, lw=1.3)
        reg(ax, ar, rowc[i], w=0.26, h=0.3)
        arrow(ax, (ar + 0.13, rowc[i]), (colx[0], rowc[i]), color=DATA, lw=1.3, ms=7)
        line(ax, [colx[0], colc[3]], [rowc[i], rowc[i]], color=DATA, lw=1.3, z=1)
        for j in range(1, 4):
            gxc = colx[j] - (cpitch - pw) / 2
            reg(ax, gxc, rowc[i], w=0.22, h=0.3)
            arrow(ax, (gxc + 0.11, rowc[i]), (colx[j], rowc[i]), color=DATA, lw=1.3, ms=6, z=4)

    for i in range(4):
        for j in range(4):
            box(ax, colx[j], rowy[i], pw, ph, PE_F, PE_E, lw=1.2, r=0.04, z=3)
            text(ax, colc[j], rowc[i], "PE", size=8, weight="bold")

    # readout
    mx = colx[3] + pw + 0.3
    for i in range(4):
        by = rowy[i] - 0.1
        line(ax, [colx[0] + pw - 0.1, mx], [by, by], color=OUTC, lw=1.0, z=2)
        for j in range(4):
            line(ax, [colx[j] + pw - 0.1] * 2, [rowy[i], by], color=OUTC, lw=1.0, z=2)
        mux(ax, mx, rowc[i] - 0.05, w=0.24, h=0.6)
        arrow(ax, (mx + 0.24, rowc[i] - 0.05), (17.75, rowc[i] - 0.05), color=OUTC, lw=1.3, ms=7)
    ry0, rh = rowy[3] - 0.15, grid_top - rowy[3] + 0.3
    box(ax, 17.75, ry0, 0.95, rh, RQ, RQ_E)
    text(ax, 18.22, ry0 + rh / 2, "adder_array", size=9.5, weight="bold", family=MONO, rotation=90)
    box(ax, 18.8, ry0, 0.95, rh, RQ, RQ_E)
    text(ax, 19.27, ry0 + rh / 2, "row_requant_array", size=9.5, weight="bold", family=MONO,
         rotation=90)
    arrow(ax, (18.7, (rowc[1] + rowc[2]) / 2), (18.8, (rowc[1] + rowc[2]) / 2), color=OUTC, lw=1.6, ms=8)
    line(ax, [19.27, 19.27], [ry0, 1.8], color=OUTC, lw=2.0)
    arrow(ax, (19.27, 1.8), (rx + rw, 1.8), color=OUTC, lw=2.0, ms=11)
    text(ax, 15.6, 2.05, "C, 128 bit", size=9, color=OUTC)

    save(fig, "block_diagram")


# ---------------------------------------------------------------------------
# 3. Controller FSM
# ---------------------------------------------------------------------------
def fsm():
    fig, ax = canvas(0.2, 14.8, -0.75, 9.25, k=0.74)

    R = 0.72
    S = {"IDLE": (1.9, 4.8), "BIAS": (5.0, 6.6), "READ": (8.4, 6.6), "DRAIN": (11.8, 6.6),
         "READOUT": (11.8, 3.0), "WRITE": (8.4, 3.0), "WRESP": (5.0, 3.0)}
    outs = {
        "IDLE": ("busy = 0", "above"),
        "BIAS": ("read_bias (if BIAS_EN)\nload_bias next cycle", "below"),
        "READ": ("read A + B word k\nwhen both readers ready", "below"),
        "DRAIN": ("2 cycles, no reads", "below"),
        "READOUT": ("requant_en = 1\ncol_sel = 0 … 3", "above"),
        "WRITE": ("write row / packed word\n1 (int8) or 4 (int32)", "above"),
        "WRESP": ("DONE ← 1", "above"),
    }
    for name, (x, y) in S.items():
        fc, ec = (CTL, CTL_E) if name != "IDLE" else ("white", INK)
        ax.add_patch(Circle((x, y), R, fc=fc, ec=ec, lw=2, zorder=3))
        if name == "IDLE":
            ax.add_patch(Circle((x, y), R - 0.09, fc="none", ec=INK, lw=1.2, zorder=3))
        text(ax, x, y, name, size=11 if len(name) < 7 else 10, weight="bold")
        o, where = outs[name]
        dy = -(R + 0.6) if where == "below" else R + 0.6
        dx = 1.6 if name in ("DRAIN", "READOUT") else 0.0
        text(ax, x + dx, y + dy, o, size=9.5, color=INK2)

    def edge(a, b, label, lx, ly, rad=0.0, ha="center", col=INK):
        (x0, y0), (x1, y1) = S[a], S[b]
        d = math.hypot(x1 - x0, y1 - y0)
        ux, uy = (x1 - x0) / d, (y1 - y0) / d
        p0 = (x0 + ux * R, y0 + uy * R)
        p1 = (x1 - ux * R, y1 - uy * R)
        arrow(ax, p0, p1, color=col, lw=1.6, ms=13, cs=f"arc3,rad={rad}")
        if label:
            text(ax, lx, ly, label, size=10, color=col, ha=ha)

    def selfloop(name, label, ang, ha="center", dist=1.05):
        x, y = S[name]
        a0, a1 = math.radians(ang - 28), math.radians(ang + 28)
        p0 = (x + R * math.cos(a0), y + R * math.sin(a0))
        p1 = (x + R * math.cos(a1), y + R * math.sin(a1))
        arrow(ax, p0, p1, color=INK2, lw=1.4, ms=11, cs="arc3,rad=2.2")
        lx = x + (R + dist) * math.cos(math.radians(ang))
        ly = y + (R + dist) * math.sin(math.radians(ang))
        text(ax, lx, ly, label, size=9.5, color=INK2, ha=ha)

    edge("IDLE", "BIAS", "START &\ndims ok", 2.85, 6.3, ha="center")
    edge("BIAS", "READ", "!BIAS_EN | w_ready", 6.7, 6.9)
    edge("READ", "DRAIN", "fire &\nk = K/4 − 1", 10.1, 7.1)
    edge("DRAIN", "READOUT", "2nd cycle", 11.6, 4.8, ha="right")
    edge("READOUT", "WRITE", "col_sel = 3", 10.1, 3.27)
    edge("WRITE", "WRESP", "write_ready &\n(int8 | row = 3)", 6.7, 3.5)
    edge("WRESP", "IDLE", "", 0, 0)
    text(ax, 3.1, 3.45, "always", size=10, color=INK)

    selfloop("IDLE", "!START, or START with\nbad dims → ERROR, DONE", 270, dist=1.4)
    selfloop("BIAS", "BIAS_EN &\n!w_ready", 90, dist=1.4)
    selfloop("READ", "!fire | k < K/4 − 1\n(k ← k + 1 on fire)", 90, dist=1.4)
    selfloop("DRAIN", "1st cycle", 90, dist=1.2)
    selfloop("READOUT", "col_sel < 3", 270, dist=1.2)
    selfloop("WRITE", "!write_ready |\n(int32 & row < 3)", 270, dist=1.4)

    box(ax, 0.35, -0.65, 14.3, 0.95, PLM_F, PLM_E, lw=1.2)
    text(ax, 7.5, -0.175,
         "any state:  CSR RESET → IDLE (status cleared)   ·   read / write error response → ERROR (sticky)\n"
         "START ignored while busy   ·   fire = act_ready & w_ready",
         size=9.5, color=INK2)
    save(fig, "controller_fsm")


# ---------------------------------------------------------------------------
# 4. PE internals
# ---------------------------------------------------------------------------
def pe():
    fig, ax = canvas(-0.15, 17.75, 0.15, 12.45, k=0.62)

    # frame of the PE
    box(ax, 1.55, 4.3, 13.3, 8.0, "none", REG_E, lw=2, r=0.04, z=0)
    text(ax, 1.75, 12.0, "PE", size=10.5, weight="bold", ha="left", family=MONO)

    # inputs
    text(ax, 0.65, 11.35, "A[31:0]", size=9.5, color=DATA, weight="bold")
    text(ax, 0.65, 10.85, "B[31:0]", size=9.5, color=DATA, weight="bold")
    text(ax, 0.65, 5.2, "bias[31:0]", size=9.5, color=BIASC, weight="bold")
    text(ax, 0.65, 4.5, "load_bias", size=9.5, color=BIASC, weight="bold")
    ax_bus, bx_bus = 2.05, 2.45
    line(ax, [1.35, ax_bus, ax_bus], [11.35, 11.35, 6.5], color=DATA, lw=2.0)
    line(ax, [1.35, bx_bus, bx_bus], [10.85, 10.85, 6.1], color=DATA, lw=2.0)

    # four mul_blocks
    mbx, mbw, mbh = 3.0, 2.75, 1.2
    mby = [10.75, 9.25, 7.75, 6.25]
    for k, y in enumerate(mby):
        box(ax, mbx, y - mbh / 2, mbw, mbh, PE_F, PE_E, lw=1.5, r=0.06)
        text(ax, mbx + mbw / 2, y + 0.22, f"mul_block {k}", size=10, weight="bold", family=MONO)
        text(ax, mbx + mbw / 2, y - 0.25, f"A[{8*k+7}:{8*k}] × B[{8*k+7}:{8*k}]", size=8.5,
             color=INK2, family=MONO)
        dot(ax, ax_bus, y + 0.25, color=DATA)
        dot(ax, bx_bus, y - 0.15, color=DATA)
        arrow(ax, (ax_bus, y + 0.25), (mbx, y + 0.25), color=DATA, lw=1.3, ms=8)
        arrow(ax, (bx_bus, y - 0.15), (mbx, y - 0.15), color=DATA, lw=1.3, ms=8)
        arrow(ax, (mbx + mbw, y), (6.7, y), color=PE_E, lw=2.0, ms=11)
        text(ax, 6.22, y + 0.25, "5 × 32", size=8.5, color=PE_E)

    # Dadda tree: compact block, 22 rows in, 2 rows out
    tx0, tx1 = 6.7, 9.0
    box(ax, tx0, 5.45, tx1 - tx0, 5.65, "#fff4e6", PE_E, lw=2, r=0.08)
    text(ax, (tx0 + tx1) / 2, 8.6, "dadda_tree", size=10.5, weight="bold", family=MONO)
    text(ax, (tx0 + tx1) / 2, 8.0, "22 → 2 rows", size=9.5, color=INK2)
    text(ax, tx0 + 0.12, 5.75, "S, C", size=8.5, color=OUTC, ha="left", weight="bold")

    # tree outputs -> load_bias muxes -> registers
    ys_, yc_ = 8.4, 7.3
    for lab, y in (("S_t", ys_), ("C_t", yc_)):
        arrow(ax, (tx1, y), (11.0, y), color=PE_E, lw=2.0, ms=11)
        text(ax, 10.0, y + 0.22, lab, size=8.5, color=PE_E, family=MONO)
    mux(ax, 11.0, ys_, w=0.42, h=0.95)
    mux(ax, 11.0, yc_, w=0.42, h=0.95)
    text(ax, 11.21, ys_ + 0.72, "load_bias", size=8.5, color=BIASC)
    # mux second inputs: bias for S, 0 for Carry
    line(ax, [1.35, 10.6, 10.6, 11.0], [5.2, 5.2, ys_ - 0.25, ys_ - 0.25], color=BIASC, lw=1.4)
    text(ax, 10.5, ys_ - 0.25, "bias", size=8.5, color=BIASC, ha="right")
    line(ax, [10.85, 11.0], [yc_ - 0.25, yc_ - 0.25], color=BIASC, lw=1.4)
    text(ax, 10.8, yc_ - 0.25, "0", size=8.5, color=BIASC, ha="right")
    line(ax, [1.35, 11.21, 11.21], [4.5, 4.5, yc_ - 0.4], color=BIASC, lw=1.2, ls=(0, (3, 2)))
    line(ax, [11.21, 11.21], [yc_ + 0.4, ys_ - 0.4], color=BIASC, lw=1.2, ls=(0, (3, 2)))

    # S / Carry registers
    rgx = 12.35
    for lab, y in (("S", ys_), ("Carry", yc_)):
        arrow(ax, (11.42, y), (rgx - 0.35, y), color=PE_E, lw=2.0, ms=10)
        reg(ax, rgx, y, w=0.7, h=0.8)
        text(ax, rgx, y + 0.12, lab, size=9, weight="bold")
        line(ax, [rgx + 0.35, 15.4], [y, y], color=OUTC, lw=2.2)
        arrow(ax, (15.4, y), (15.9, y), color=OUTC, lw=2.2, ms=12)
        dot(ax, 13.3 if lab == "S" else 13.75, y, color=OUTC, r=0.06)
    text(ax, 16.05, ys_, "S[31:0]", size=9.5, color=OUTC, weight="bold", ha="left")
    text(ax, 16.05, yc_, "Carry[31:0]", size=9.5, color=OUTC, weight="bold", ha="left")

    # feedback: register outputs back into the tree as rows 21 and 22
    for x, y, yb in ((13.3, ys_, 4.8), (13.75, yc_, 4.65)):
        line(ax, [x, x], [y, yb], color=OUTC, lw=1.6)
        line(ax, [x, 6.95], [yb, yb], color=OUTC, lw=1.6)
    line(ax, [6.95, 6.95], [4.65, 4.8], color=OUTC, lw=1.6)
    arrow(ax, (6.95, 4.8), (6.95, 5.45), color=OUTC, lw=1.6, ms=9)

    # --- inset: one mul_block --------------------------------------------------------------
    iy0, ih = 0.3, 3.6
    box(ax, 1.55, iy0, 13.3, ih, "#fffdf9", PE_E, lw=1.4, ls=(0, (4, 3)), z=0)
    text(ax, 1.75, iy0 + ih - 0.3, "mul_block", size=10.5, weight="bold", ha="left", family=MONO)
    text(ax, 2.2, 2.35, "B (8b)", size=9.5, color=DATA, weight="bold")
    box(ax, 2.85, 1.95, 1.3, 0.8, PLM_F, PLM_E, lw=1.2)
    text(ax, 3.5, 2.35, "{B, 0}", size=9, family=MONO)
    arrow(ax, (2.6, 2.35), (2.85, 2.35), color=DATA, lw=1.4, ms=8)
    ey = [3.0, 2.55, 2.1, 1.65]
    for i, y in enumerate(ey):
        box(ax, 4.75, y - 0.18, 1.55, 0.36, "white", LINE, lw=1.1, r=0.04)
        text(ax, 5.52, y, f"booth_enc {i}", size=8.5, family=MONO)
        arrow(ax, (4.15, 2.35), (4.75, y), color=DATA, lw=1.0, ms=6)
        box(ax, 7.1, y - 0.18, 1.95, 0.36, "white", LINE, lw=1.1, r=0.04)
        text(ax, 8.07, y, f"mux_and_shift {i}", size=8.5, family=MONO)
        arrow(ax, (6.3, y), (7.1, y), color=INK2, lw=1.0, ms=6)
        arrow(ax, (9.05, y), (10.15, y), color=PE_E, lw=1.2, ms=7)
        text(ax, 9.6, y + 0.15, f"<< {2*i}", size=8, color=PE_E, family=MONO)
    text(ax, 6.55, 3.55, "sel[2:0]", size=8.5, color=INK2, family=MONO)
    text(ax, 2.2, 3.05, "A (8b)", size=9.5, color=DATA, weight="bold")
    line(ax, [2.6, 2.75, 2.75, 6.75, 6.75], [3.05, 3.05, 3.35, 3.35, 1.4], color=DATA, lw=1.0)
    for y in ey:
        arrow(ax, (6.75, y - 0.06), (7.1, y - 0.06), color=DATA, lw=0.9, ms=5)
    box(ax, 7.1, 0.5, 1.95, 0.4, "white", LINE, lw=1.1, r=0.04)
    text(ax, 8.07, 0.7, "corrector", size=8.5, family=MONO)
    line(ax, [5.52, 5.52], [ey[3] - 0.18, 0.7], color=INK2, lw=1.0)
    arrow(ax, (5.52, 0.7), (7.1, 0.7), color=INK2, lw=1.0, ms=6)
    text(ax, 6.3, 0.88, "neg", size=8.5, color=INK2, family=MONO)
    arrow(ax, (9.05, 0.7), (10.15, 0.7), color=PE_E, lw=1.2, ms=7)
    box(ax, 10.15, 0.5, 4.4, 2.7, "white", PE_E, lw=1.2, r=0.05)
    text(ax, 12.35, 1.85, "5 rows × 32 bit", size=10, weight="bold")

    save(fig, "pe_schematic")


if __name__ == "__main__":
    concept()
    block()
    fsm()
    pe()
