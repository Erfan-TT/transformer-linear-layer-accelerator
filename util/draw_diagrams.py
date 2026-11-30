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
            linespacing=1.3, **kw)


def arrow(ax, p0, p1, color=LINE, lw=1.6, ms=11, z=3, ls="-", cs="arc3"):
    ax.add_patch(FancyArrowPatch(p0, p1, arrowstyle="-|>", mutation_scale=ms, color=color, lw=lw,
                                 zorder=z, linestyle=ls, connectionstyle=cs, shrinkA=0, shrinkB=0))


def line(ax, xs, ys, color=LINE, lw=1.6, z=3, ls="-"):
    ax.plot(xs, ys, color=color, lw=lw, zorder=z, ls=ls, solid_capstyle="butt")


def dot(ax, x, y, color=LINE, r=0.045, z=4):
    ax.add_patch(Circle((x, y), r, fc=color, ec=color, zorder=z))


def reg(ax, cx, cy, w=0.36, h=0.46, z=5, label=None, lsize=7):
    """D flip-flop bank: shaded box with a clock wedge on the bottom edge."""
    ax.add_patch(Rectangle((cx - w / 2, cy - h / 2), w, h, fc=REG_F, ec=REG_E, lw=1.2, zorder=z))
    t = min(w, h) * 0.32
    ax.add_patch(Polygon([(cx - t, cy - h / 2), (cx + t, cy - h / 2), (cx, cy - h / 2 + t * 0.9)],
                         closed=True, fc="none", ec=REG_E, lw=0.9, zorder=z + 0.1))
    if label:
        text(ax, cx, cy + 0.05, label, size=lsize, color=INK, z=z + 0.2, family=MONO)


def mux(ax, x, yc, w=0.38, h=1.0, z=5, label=None, lsize=7, fc=PLM_F, ec=REG_E):
    """Trapezoid multiplexer, inputs on the left, output on the right."""
    d = h * 0.18
    ax.add_patch(Polygon([(x, yc - h / 2), (x + w, yc - h / 2 + d), (x + w, yc + h / 2 - d),
                          (x, yc + h / 2)], closed=True, fc=fc, ec=ec, lw=1.2, zorder=z))
    if label:
        text(ax, x + w / 2, yc, label, size=lsize, rotation=90, z=z + 0.2)


def canvas(w, h):
    fig, ax = plt.subplots(figsize=(w, h))
    ax.set_xlim(0, w)
    ax.set_ylim(0, h)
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


def save(fig, name):
    for ext in ("svg", "png"):
        fig.savefig(f"{OUT}/{name}.{ext}", dpi=200, facecolor="white")
    darken(fig)
    for ext in ("svg", "png"):
        fig.savefig(f"{OUT}/{name}_dark.{ext}", dpi=200, facecolor=DARK_BG)
    plt.close(fig)
    print(f"wrote {OUT}/{name}[_dark].svg / .png")


def legend(ax, x0, y, items, step=3.3, size=8.5):
    for k, (lab, kind, col) in enumerate(items):
        x = x0 + k * step
        if kind == "reg":
            reg(ax, x + 0.18, y, w=0.26, h=0.32)
        elif kind == "dash":
            line(ax, [x, x + 0.5], [y, y], color=col, lw=2.2, ls=(0, (4, 2)))
        else:
            line(ax, [x, x + 0.5], [y, y], color=col, lw=2.4)
        text(ax, x + 0.62, y, lab, size=size, color=INK2, ha="left")


# ---------------------------------------------------------------------------
# 1. Dataflow with every register
# ---------------------------------------------------------------------------
def concept():
    W, H = 18.6, 16.1
    fig, ax = canvas(W, H)

    text(ax, 0.35, H - 0.4, "Dataflow:  C (4×4) = A (4×K) · B (K×4) + bias", size=15,
         weight="bold", ha="left")
    text(ax, 0.35, H - 0.85,
         "64 int8 MACs / cycle  ·  activations move one column per cycle along the rows  ·  "
         "column j's weights are delayed to match", size=9.5, color=INK2, ha="left")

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
    text(ax, (px0 + gx1) / 2, rowy[3] - 0.85,
         "4 × 4 output-stationary PE array  ·  PE = 4 Booth MACs + Dadda tree + carry-save (S, C) accumulator",
         size=8.8, color=INK2)

    # --- bank 1 (weights + bias) and the column skew chains -----------------
    b1y = 13.75
    box(ax, px0 - 0.45, b1y, gx1 - px0 + 0.85, 0.95, MEM, MEM_E, lw=2)
    text(ax, (px0 + gx1) / 2 + 0.2, b1y + 0.62, "SRAM bank 1  ·  weights B + bias", size=11.5,
         weight="bold")
    text(ax, (px0 + gx1) / 2 + 0.2, b1y + 0.27,
         "weight_and_bias_reader: one 128-bit word = 4 columns × 4 int8 (or 4 int32 biases)",
         size=8.4, color=INK2)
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
        n = j + 1
        text(ax, colc[j] + 0.3, ys[-1], f"{n} reg{'s' if n > 1 else ''}", size=7.8, color=INK2,
             ha="left")
        text(ax, colc[j] - 0.1, grid_top + 0.55, f"col {j}", size=7.6, color=DATA, ha="right")
    text(ax, px0 - 0.55, lvl0, "input reg\nin_w", size=7.8, color=INK2, ha="right")
    text(ax, px0 - 0.55, lvl0 - 1.5 * step, "column skew\nw_q (j regs)", size=7.8, color=INK2,
         ha="right")

    # --- bank 0 (activations), input registers and the row registers -----------
    b0x = 0.35
    box(ax, b0x, rowy[3] - 0.1, 1.55, grid_top - rowy[3] + 0.2, MEM, MEM_E, lw=2)
    text(ax, b0x + 0.78, (rowy[3] + grid_top) / 2 + 0.75, "SRAM\nbank 0", size=11.5, weight="bold")
    text(ax, b0x + 0.78, (rowy[3] + grid_top) / 2 - 0.35, "activations A\n(transposed)\n\n4 rows × 4 int8\nper word",
         size=8.2, color=INK2)
    vx, ax_reg = 2.45, 3.25
    line(ax, [vx, vx], [rowc[3], rowc[0]], color=DATA, lw=2.2)
    arrow(ax, (b0x + 1.55, (rowc[1] + rowc[2]) / 2), (vx + 0.02, (rowc[1] + rowc[2]) / 2), color=DATA,
          lw=2.4, ms=13)
    text(ax, vx - 0.08, rowy[3] - 0.32, "activation_reader", size=7.6, color=DATA)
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
        text(ax, ax_reg + 0.3, rowc[i] + 0.2, f"row {i}", size=7.6, color=DATA, ha="left")
    text(ax, ax_reg, rowc[0] + 0.62, "input reg\nin_act", size=7.8, color=INK2)
    text(ax, colx[1] - (cpitch - pw) / 2, rowc[0] + 0.55, "act_q", size=7.6, color=INK2,
         family=MONO)

    # --- PEs --------------------------------------------------------------------
    for i in range(4):
        for j in range(4):
            box(ax, colx[j], rowy[i], pw, ph, PE_F, PE_E, lw=1.5, r=0.06, z=3)
            text(ax, colc[j], rowc[i] + 0.2, f"PE {i},{j}", size=9, weight="bold")
            text(ax, colc[j], rowc[i] - 0.2, "S, C", size=7.8, color=INK2, family=MONO)

    # --- readout: per-row column mux, hybrid adder, requant, pack register --------
    mx = 13.05
    for i in range(4):
        by = rowy[i] - 0.3                       # readout bus under row i
        line(ax, [colx[0] + pw - 0.22, mx], [by, by], color=OUTC, lw=1.3, z=2)
        for j in range(4):
            sx = colx[j] + pw - 0.22
            line(ax, [sx, sx], [rowy[i], by], color=OUTC, lw=1.3, z=2)
            dot(ax, sx, by, color=OUTC, r=0.04)
        ym = rowc[i] - 0.25
        mux(ax, mx, ym, w=0.36, h=1.15)
        arrow(ax, (mx + 0.36, ym), (13.75, ym), color=OUTC, lw=1.6, ms=8)
        box(ax, 13.75, ym - 0.36, 0.95, 0.72, RQ, RQ_E, lw=1.3, r=0.05)
        text(ax, 14.22, ym, "S + C", size=8.4, weight="bold")
        arrow(ax, (14.7, ym), (14.95, ym), color=OUTC, lw=1.6, ms=8)
        box(ax, 14.95, ym - 0.36, 0.95, 0.72, RQ, RQ_E, lw=1.3, r=0.05)
        text(ax, 15.42, ym + 0.1, ">>> sh", size=7.8, family=MONO)
        text(ax, 15.42, ym - 0.16, "sat int8", size=7.4, color=INK2)
        arrow(ax, (15.9, ym), (16.15, ym), color=OUTC, lw=1.6, ms=8)
        reg(ax, 16.36, ym, w=0.42, h=0.62)
        arrow(ax, (16.57, ym), (16.95, ym), color=OUTC, lw=1.6, ms=8)
    hy = rowc[0] + 0.72
    text(ax, mx + 0.18, hy, "4:1 mux\ncol_sel", size=7.6, color=INK2)
    text(ax, 14.22, hy, "hybrid\nadder", size=7.6, color=INK2)
    text(ax, 15.42, hy, "requant", size=7.6, color=INK2)
    text(ax, 16.36, hy, "pack\nreg", size=7.6, color=INK2)
    text(ax, (mx + 16.6) / 2, rowy[3] - 0.85, "readout: column c in cycle c, 4 cycles", size=8.4,
         color=OUTC)

    # --- bank 2 ---------------------------------------------------------------------
    b2x = 16.95
    box(ax, b2x, rowy[3] - 0.1, 1.35, grid_top - rowy[3] + 0.2, MEM, MEM_E, lw=2)
    text(ax, b2x + 0.68, (rowy[3] + grid_top) / 2 + 0.75, "SRAM\nbank 2", size=11.5, weight="bold")
    text(ax, b2x + 0.68, (rowy[3] + grid_top) / 2 - 0.35, "outputs C\n\noutput_writer:\n1 word int8\nor 4 int32",
         size=8.2, color=INK2)

    # --- bias -------------------------------------------------------------------------
    text(ax, gx1 + 0.55, 11.85,
         "bias: the bias word arrives on the\nweight lanes; load_bias follows the\nsame skew, so PE (i, j) "
         "loads S = bias[j],\nC = 0 one cycle before its first MAC", size=8, color=BIASC, ha="left")

    # --- host side ----------------------------------------------------------------------
    hy0, hh = 0.3, 1.1
    box(ax, 0.35, hy0, 6.6, hh, PLM_F, PLM_E)
    text(ax, 3.65, hy0 + 0.74, "OBI subordinate (32 bit)", size=10.5, weight="bold")
    text(ax, 3.65, hy0 + 0.34, "port A of every bank: CPU / DMA writes A, B, bias, reads C",
         size=8.4, color=INK2)
    box(ax, 7.35, hy0, 10.95, hh, CTL, CTL_E)
    text(ax, 12.82, hy0 + 0.74, "CSRs + controller FSM", size=10.5, weight="bold")
    text(ax, 12.82, hy0 + 0.34,
         "drives the reader / writer strobes, load_bias, col_sel and the requant settings",
         size=8.4, color=INK2)

    legend(ax, 0.45, 1.95, [("register (1 cycle)", "reg", None),
                                     ("activations / weights", "line", DATA),
                                     ("S, C readout and results", "line", OUTC)], step=4.0)
    save(fig, "architecture_concept")


# ---------------------------------------------------------------------------
# 2. RTL block diagram
# ---------------------------------------------------------------------------
def module(ax, x, y, w, h, name, body="", fc="white", ec=LINE, size=10, bsize=8, lw=1.6,
           ls="-", z=2, name_dy=0.28):
    box(ax, x, y, w, h, fc, ec, lw=lw, ls=ls, z=z)
    text(ax, x + w / 2, y + h - name_dy, name, size=size, weight="bold", family=MONO)
    if body:
        text(ax, x + w / 2, y + (h - name_dy - 0.15) / 2, body, size=bsize, color=INK2)


def block():
    W, H = 20.3, 11.4
    fig, ax = canvas(W, H)

    box(ax, 1.55, 0.6, 18.45, H - 1.35, "none", INK, lw=2.2, r=0.04, z=0)
    text(ax, 1.8, H - 0.45, "basil_linear_accel", size=14, weight="bold", ha="left", family=MONO)
    text(ax, 5.3, H - 0.45, "RTL block diagram  ·  clk_i, rst_ni", size=9.5, color=INK2, ha="left")

    # external ports
    text(ax, 0.78, 9.05, "CSR\nreg_iface", size=9, color=INK2)
    text(ax, 0.78, 4.35, "OBI\n32 bit", size=9, color=DATA, weight="bold")

    # --- control row -------------------------------------------------------------
    cy, ch = 8.35, 1.4
    module(ax, 1.95, cy, 3.0, ch, "reg_top", "reggen CSR block\nCTRL CFG STATUS DIMENSION\noffsets  RQ_SHIFT",
           fc=CTL, ec=CTL_E)
    module(ax, 5.75, cy, 3.6, ch, "controller", "7-state FSM, one tile\nper START (see FSM figure)",
           fc=CTL, ec=CTL_E)
    module(ax, 16.75, cy, 3.0, ch, "tc_clk_gating", "en = busy | start | reset\n→ sg13g2_slgcp_1",
           fc="#fff4e6", ec=GATE)
    arrow(ax, (1.2, 9.05), (1.95, 9.05))
    arrow(ax, (4.95, 9.25), (5.75, 9.25), color=CTL_E)
    arrow(ax, (5.75, 8.75), (4.95, 8.75), color=CTL_E)
    text(ax, 5.35, 9.45, "cfg", size=7.8, color=CTL_E)
    text(ax, 5.35, 8.55, "status", size=7.8, color=CTL_E)
    arrow(ax, (9.35, 9.05), (16.75, 9.05), color=CTL_E)
    text(ax, 13.0, 9.22, "busy", size=7.8, color=CTL_E)

    bus_y = 7.95
    line(ax, [7.55, 7.55], [cy, bus_y], color=CTL_E, lw=1.4)
    line(ax, [7.55, 16.2], [bus_y, bus_y], color=CTL_E, lw=1.4)
    arrow(ax, (10.6, bus_y), (10.6, 6.5), color=CTL_E, lw=1.3, ms=9)
    arrow(ax, (16.2, bus_y), (16.2, 7.6), color=CTL_E, lw=1.3, ms=9)
    text(ax, 10.7, 7.55, "read / write strobes, offsets", size=7.6, color=CTL_E, ha="left")
    text(ax, 13.5, bus_y + 0.17, "load_bias · col_sel · requant_en / set · shift", size=7.6,
         color=CTL_E)
    arrow(ax, (19.25, cy), (19.25, 7.6), color=GATE, lw=1.6, ms=10)
    text(ax, 19.35, 8.0, "ct_clk", size=7.8, color=GATE, ha="left")

    # --- OBI adapter ------------------------------------------------------------------
    module(ax, 1.95, 3.55, 2.55, 1.6, "linear_obi_\nto_sram", "bank decode\nerror response",
           name_dy=0.45, bsize=8)
    arrow(ax, (1.2, 4.35), (1.95, 4.35), color=DATA, lw=2)

    # --- SRAM wrapper -------------------------------------------------------------------
    sx, sw = 5.2, 3.55
    box(ax, sx, 0.9, sw, 6.65, "#f6f8fa", LINE, lw=1.4, z=1)
    text(ax, sx + sw / 2, 7.25, "sram_wrapper", size=10.5, weight="bold", family=MONO)
    text(ax, sx + sw / 2, 6.95, "3 banks × 256 × 128 bit = 12 KB", size=8, color=INK2)
    banks = [("bank 1 · B + bias", "weights, 4 × int32 bias", 5.25),
             ("bank 0 · A", "activations (transposed)", 3.3),
             ("bank 2 · C", "outputs", 1.1)]
    for name, body, y in banks:
        box(ax, sx + 0.25, y, sw - 0.5, 1.4, MEM, MEM_E, lw=1.5)
        text(ax, sx + sw / 2, y + 1.05, name, size=10, weight="bold")
        text(ax, sx + sw / 2, y + 0.7, body, size=8, color=INK2)
        text(ax, sx + sw / 2, y + 0.36, "4 × RM_IHPSG13_2P_256x32", size=7.4, color=MUTED, family=MONO)
        arrow(ax, (4.5, 4.35), (sx + 0.25, y + 0.7), color=DATA, lw=1.4, ms=9)
    text(ax, 4.8, 5.3, "port A\n32 bit", size=7.6, color=DATA)

    # --- readers / writer ------------------------------------------------------------------
    rx, rw = 9.4, 2.45
    rds = [("weight_and_\nbias_reader", "16 int8 or 4 int32", 5.4, DATA, 1),
           ("activation_\nreader", "16 int8 / word", 3.45, DATA, 1),
           ("output_writer", "1 word (int8)\nor 4 (int32)", 1.25, OUTC, -1)]
    for name, body, y, col, d in rds:
        module(ax, rx, y, rw, 1.1, name, body, size=8.4, bsize=7.6, name_dy=0.36 if "\n" in name else 0.3)
        p_bank, p_rd = (sx + sw - 0.25, y + 0.55), (rx, y + 0.55)
        if d > 0:
            arrow(ax, p_bank, p_rd, color=col, lw=2.2, ms=12)
        else:
            arrow(ax, p_rd, p_bank, color=col, lw=2.2, ms=12)
        text(ax, (sx + sw - 0.25 + rx) / 2, y + 0.82, "port B\n128", size=7.4, color=col)

    # --- compute_tree --------------------------------------------------------------------------
    tx, ty, tw, th = 12.6, 0.95, 7.25, 6.65
    box(ax, tx, ty, tw, th, "#fffaf3", GATE, lw=1.6, ls=(0, (5, 3)), z=0)
    text(ax, tx + 0.2, ty + th - 0.28, "compute_tree", size=10.5, weight="bold", ha="left", family=MONO)
    text(ax, tx + 2.05, ty + th - 0.28, "gated clock", size=8, color=GATE, ha="left")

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
    text(ax, colc[3] + 0.3, lv0 - 1.5 * st, "1 / 2 / 3 / 4\nregs", size=7, color=INK2, ha="left")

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
    text(ax, ar, rowy[3] - 0.32, "in_act", size=7, color=INK2, family=MONO)

    for i in range(4):
        for j in range(4):
            box(ax, colx[j], rowy[i], pw, ph, PE_F, PE_E, lw=1.2, r=0.04, z=3)
            text(ax, colc[j], rowc[i], "PE", size=7, weight="bold")

    # readout
    mx = colx[3] + pw + 0.3
    for i in range(4):
        by = rowy[i] - 0.1
        line(ax, [colx[0] + pw - 0.1, mx], [by, by], color=OUTC, lw=1.0, z=2)
        for j in range(4):
            line(ax, [colx[j] + pw - 0.1] * 2, [rowy[i], by], color=OUTC, lw=1.0, z=2)
        mux(ax, mx, rowc[i] - 0.05, w=0.24, h=0.6)
        arrow(ax, (mx + 0.24, rowc[i] - 0.05), (17.75, rowc[i] - 0.05), color=OUTC, lw=1.3, ms=7)
    text(ax, mx + 0.12, grid_top + 0.25, "col_sel", size=7, color=INK2, family=MONO)
    module(ax, 17.75, rowy[3] - 0.15, 0.95, grid_top - rowy[3] + 0.3, "adder_\narray",
           "4 ×\nhyb_adder\nS + C", fc=RQ, ec=RQ_E, size=7.6, bsize=7.2, name_dy=0.4)
    module(ax, 18.8, rowy[3] - 0.15, 0.95, grid_top - rowy[3] + 0.3, "row_\nrequant_\narray",
           ">>> shift\nsaturate\npack reg\n× 4 rows", fc=RQ, ec=RQ_E, size=7.6, bsize=7.2, name_dy=0.55)
    arrow(ax, (18.7, (rowc[1] + rowc[2]) / 2), (18.8, (rowc[1] + rowc[2]) / 2), color=OUTC, lw=1.6, ms=8)
    line(ax, [19.27, 19.27], [rowy[3] - 0.15, 1.8], color=OUTC, lw=2.0)
    arrow(ax, (19.27, 1.8), (rx + rw, 1.8), color=OUTC, lw=2.0, ms=11)
    text(ax, 15.6, 1.97, "packed C tile (128 bit)", size=7.6, color=OUTC)

    legend(ax, 2.0, 0.22, [("register", "reg", None), ("payload (A, B, bias)", "line", DATA),
                           ("results (C)", "line", OUTC), ("control / status", "line", CTL_E),
                           ("gated clock domain", "dash", GATE)], step=3.55)
    save(fig, "block_diagram")


# ---------------------------------------------------------------------------
# 3. Controller FSM
# ---------------------------------------------------------------------------
def fsm():
    W, H = 15.0, 9.9
    fig, ax = canvas(W, H)
    text(ax, 0.35, H - 0.4, "controller  ·  one 4 × 4 tile per START", size=14, weight="bold",
         ha="left")
    text(ax, 0.35, H - 0.82, "transitions are taken on the clock edge; labels are the conditions",
         size=9, color=INK2, ha="left")

    R = 0.68
    S = {"IDLE": (1.9, 4.8), "BIAS": (5.0, 6.6), "READ": (8.4, 6.6), "DRAIN": (11.8, 6.6),
         "READOUT": (11.8, 3.0), "WRITE": (8.4, 3.0), "WRESP": (5.0, 3.0)}
    outs = {
        "IDLE": ("busy = 0", "above"),
        "BIAS": ("read_bias (if BIAS_EN)\nload_bias next cycle", "below"),
        "READ": ("read A + B word k\nwhen both readers ready", "below"),
        "DRAIN": ("2 cycles, no reads\nlast response + input reg", "below"),
        "READOUT": ("requant_en = 1\ncol_sel = 0 … 3", "above"),
        "WRITE": ("write row / packed word\n1 (int8) or 4 (int32)", "above"),
        "WRESP": ("DONE ← 1", "above"),
    }
    for name, (x, y) in S.items():
        fc, ec = (CTL, CTL_E) if name != "IDLE" else ("white", INK)
        ax.add_patch(Circle((x, y), R, fc=fc, ec=ec, lw=2, zorder=3))
        if name == "IDLE":
            ax.add_patch(Circle((x, y), R - 0.09, fc="none", ec=INK, lw=1.2, zorder=3))
        text(ax, x, y, name, size=9.5 if len(name) < 7 else 8.6, weight="bold")
        o, where = outs[name]
        dy = -(R + 0.5) if where == "below" else R + 0.5
        dx = 1.45 if name in ("DRAIN", "READOUT") else 0.0
        text(ax, x + dx, y + dy, o, size=7.8, color=INK2)

    def edge(a, b, label, lx, ly, rad=0.0, ha="center", col=INK):
        (x0, y0), (x1, y1) = S[a], S[b]
        d = math.hypot(x1 - x0, y1 - y0)
        ux, uy = (x1 - x0) / d, (y1 - y0) / d
        p0 = (x0 + ux * R, y0 + uy * R)
        p1 = (x1 - ux * R, y1 - uy * R)
        arrow(ax, p0, p1, color=col, lw=1.6, ms=13, cs=f"arc3,rad={rad}")
        if label:
            text(ax, lx, ly, label, size=8, color=col, ha=ha)

    def selfloop(name, label, ang, ha="center", dist=1.05):
        x, y = S[name]
        a0, a1 = math.radians(ang - 28), math.radians(ang + 28)
        p0 = (x + R * math.cos(a0), y + R * math.sin(a0))
        p1 = (x + R * math.cos(a1), y + R * math.sin(a1))
        arrow(ax, p0, p1, color=INK2, lw=1.4, ms=11, cs="arc3,rad=2.2")
        lx = x + (R + dist) * math.cos(math.radians(ang))
        ly = y + (R + dist) * math.sin(math.radians(ang))
        text(ax, lx, ly, label, size=7.8, color=INK2, ha=ha)

    edge("IDLE", "BIAS", "START &\ndims ok", 2.95, 6.25, ha="center")
    edge("BIAS", "READ", "!BIAS_EN | w_ready", 6.7, 6.85)
    edge("READ", "DRAIN", "fire &\nk = K/4 − 1", 10.1, 7.02)
    edge("DRAIN", "READOUT", "2nd cycle", 11.65, 4.8, ha="right")
    edge("READOUT", "WRITE", "col_sel = 3", 10.1, 3.22)
    edge("WRITE", "WRESP", "write_ready &\n(int8 | row = 3)", 6.7, 3.42)
    edge("WRESP", "IDLE", "", 0, 0)
    text(ax, 3.05, 3.45, "always", size=8, color=INK)

    selfloop("IDLE", "!START, or START with\nbad dims → ERROR, DONE", 270, dist=1.3)
    selfloop("BIAS", "BIAS_EN &\n!w_ready", 90, dist=1.3)
    selfloop("READ", "!fire | k < K/4 − 1\n(k ← k + 1 on fire)", 90, dist=1.3)
    selfloop("DRAIN", "1st cycle", 90, dist=1.15)
    selfloop("READOUT", "col_sel < 3", 270, dist=1.15)
    selfloop("WRITE", "!write_ready |\n(int32 & row < 3)", 270, dist=1.3)

    box(ax, 0.35, 0.08, 14.3, 0.6, PLM_F, PLM_E, lw=1.2)
    text(ax, 7.5, 0.38,
         "any state:  CSR RESET → IDLE (status cleared)   ·   read / write error response → ERROR (sticky)"
         "   ·   START ignored while busy   ·   fire = act_ready & w_ready",
         size=8.2, color=INK2)
    save(fig, "controller_fsm")


# ---------------------------------------------------------------------------
# 4. PE internals
# ---------------------------------------------------------------------------
def pe():
    W, H = 17.0, 13.2
    fig, ax = canvas(W, H)
    text(ax, 0.35, H - 0.4, "PE  ·  four int8 MACs per cycle into a carry-save accumulator", size=14,
         weight="bold", ha="left")
    text(ax, 0.35, H - 0.82, "S + Carry += Σk A[k]·B[k]   (k = 0 … 3)   —   the accumulator never resolves "
         "its carries inside the loop", size=9, color=INK2, ha="left")

    # frame of the PE
    box(ax, 1.55, 4.35, 13.3, 7.95, "none", INK, lw=2, r=0.04, z=0)
    text(ax, 1.75, 12.05, "PE", size=11, weight="bold", ha="left", family=MONO)

    # inputs
    text(ax, 0.65, 11.35, "A[31:0]", size=8.6, color=DATA, weight="bold")
    text(ax, 0.65, 10.85, "B[31:0]", size=8.6, color=DATA, weight="bold")
    text(ax, 0.65, 10.45, "4 × int8 lanes", size=7.4, color=DATA)
    text(ax, 0.65, 5.2, "bias[31:0]\n(weight lane)", size=8.2, color=BIASC, weight="bold")
    text(ax, 0.65, 4.5, "load_bias", size=8.2, color=BIASC, weight="bold")
    ax_bus, bx_bus = 2.05, 2.45
    line(ax, [1.2, ax_bus, ax_bus], [11.35, 11.35, 6.5], color=DATA, lw=2.0)
    line(ax, [1.2, bx_bus, bx_bus], [10.85, 10.85, 6.1], color=DATA, lw=2.0)

    # four mul_blocks
    mbx, mbw, mbh = 3.0, 2.75, 1.2
    mby = [10.75, 9.25, 7.75, 6.25]
    for k, y in enumerate(mby):
        box(ax, mbx, y - mbh / 2, mbw, mbh, PE_F, PE_E, lw=1.5, r=0.06)
        text(ax, mbx + mbw / 2, y + 0.3, f"mul_block {k}", size=9.2, weight="bold", family=MONO)
        text(ax, mbx + mbw / 2, y - 0.12, f"A[{8*k+7}:{8*k}] × B[{8*k+7}:{8*k}]", size=7.6, color=INK2,
             family=MONO)
        text(ax, mbx + mbw / 2, y - 0.4, "4 Booth rows + correction" + (" + K" if k == 0 else ""),
             size=7.2, color=INK2)
        dot(ax, ax_bus, y + 0.25, color=DATA)
        dot(ax, bx_bus, y - 0.15, color=DATA)
        arrow(ax, (ax_bus, y + 0.25), (mbx, y + 0.25), color=DATA, lw=1.3, ms=8)
        arrow(ax, (bx_bus, y - 0.15), (mbx, y - 0.15), color=DATA, lw=1.3, ms=8)
        arrow(ax, (mbx + mbw, y), (6.7, y), color=PE_E, lw=2.0, ms=11)
        text(ax, 6.2, y + 0.2, "5 × 32", size=7.4, color=PE_E)
    text(ax, mbx + mbw / 2, 4.88, "K = PE_CONST: cancels the Booth\nsign-bit offsets of all 16 rows",
         size=7.4, color=INK2)

    # Dadda tree: compact block, 22 rows in, 2 rows out
    tx0, tx1 = 6.7, 9.0
    box(ax, tx0, 5.45, tx1 - tx0, 5.65, "#fff4e6", PE_E, lw=2, r=0.08)
    text(ax, (tx0 + tx1) / 2, 10.55, "dadda_tree", size=10, weight="bold", family=MONO)
    text(ax, (tx0 + tx1) / 2, 10.05, "22 rows → 2", size=9, weight="bold", color=INK)
    text(ax, (tx0 + tx1) / 2, 8.55, "rows per level\n22 → 19 → 13\n→ 9 → 6 → 4\n→ 3 → 2", size=7.8,
         color=INK2)
    text(ax, (tx0 + tx1) / 2, 6.6, "7 levels of FA / HA\nschedule computed\nat elaboration", size=7.4,
         color=INK2)
    text(ax, tx0 + 0.12, 5.75, "S, C in", size=7, color=OUTC, ha="left", weight="bold")

    # tree outputs -> load_bias muxes -> registers
    ys_, yc_ = 8.4, 7.3
    for lab, y in (("S_t", ys_), ("C_t", yc_)):
        arrow(ax, (tx1, y), (11.0, y), color=PE_E, lw=2.0, ms=11)
        text(ax, 10.0, y + 0.2, lab, size=7.6, color=PE_E, family=MONO)
    mux(ax, 11.0, ys_, w=0.42, h=0.95)
    mux(ax, 11.0, yc_, w=0.42, h=0.95)
    text(ax, 11.21, ys_ + 0.7, "load_bias", size=7.2, color=BIASC)
    # mux second inputs: bias for S, 0 for Carry
    line(ax, [1.2, 10.6, 10.6, 11.0], [5.2, 5.2, ys_ - 0.25, ys_ - 0.25], color=BIASC, lw=1.4)
    text(ax, 10.52, ys_ - 0.25, "bias", size=7, color=BIASC, ha="right")
    line(ax, [10.85, 11.0], [yc_ - 0.25, yc_ - 0.25], color=BIASC, lw=1.4)
    text(ax, 10.8, yc_ - 0.25, "0", size=7.4, color=BIASC, ha="right")
    line(ax, [1.2, 11.21, 11.21], [4.5, 4.5, yc_ - 0.4], color=BIASC, lw=1.2, ls=(0, (3, 2)))
    line(ax, [11.21, 11.21], [yc_ + 0.4, ys_ - 0.4], color=BIASC, lw=1.2, ls=(0, (3, 2)))

    # S / Carry registers
    rgx = 12.35
    for lab, y in (("S", ys_), ("Carry", yc_)):
        arrow(ax, (11.42, y), (rgx - 0.35, y), color=PE_E, lw=2.0, ms=10)
        reg(ax, rgx, y, w=0.7, h=0.8)
        text(ax, rgx, y + 0.12, lab, size=8.6, weight="bold")
        line(ax, [rgx + 0.35, 15.4], [y, y], color=OUTC, lw=2.2)
        arrow(ax, (15.4, y), (15.9, y), color=OUTC, lw=2.2, ms=12)
        dot(ax, 13.3 if lab == "S" else 13.75, y, color=OUTC, r=0.06)
    text(ax, 16.4, ys_, "S[31:0]", size=9, color=OUTC, weight="bold")
    text(ax, 16.4, yc_, "Carry[31:0]", size=9, color=OUTC, weight="bold")
    text(ax, rgx, 9.25, "accumulator\n(sync. reset)", size=7.6, color=INK2)
    text(ax, 15.8, 9.0, "to the readout mux\n(S + C resolved there)", size=7.6, color=OUTC)

    # feedback: register outputs back into the tree as rows 21 and 22
    for x, y, yb in ((13.3, ys_, 4.8), (13.75, yc_, 4.65)):
        line(ax, [x, x], [y, yb], color=OUTC, lw=1.6)
        line(ax, [x, 6.95], [yb, yb], color=OUTC, lw=1.6)
    line(ax, [6.95, 6.95], [4.65, 4.8], color=OUTC, lw=1.6)
    arrow(ax, (6.95, 4.8), (6.95, 5.45), color=OUTC, lw=1.6, ms=9)
    text(ax, 7.15, 5.0, "feedback: S, Carry → tree rows 21 – 22", size=7.8, color=OUTC, ha="left")

    # --- inset: one mul_block --------------------------------------------------------------
    iy0, ih = 0.3, 3.6
    box(ax, 1.55, iy0, 13.3, ih, "#fffdf9", PE_E, lw=1.4, ls=(0, (4, 3)), z=0)
    text(ax, 1.75, iy0 + ih - 0.27, "inside mul_block  (radix-4 Booth, 8 × 8 bit)", size=10,
         weight="bold", ha="left")
    text(ax, 2.2, 2.35, "B (8b)", size=8.4, color=DATA, weight="bold")
    box(ax, 2.85, 1.95, 1.3, 0.8, PLM_F, PLM_E, lw=1.2)
    text(ax, 3.5, 2.35, "{B, 0}\n9 bits", size=7.6)
    arrow(ax, (2.6, 2.35), (2.85, 2.35), color=DATA, lw=1.4, ms=8)
    ey = [3.0, 2.55, 2.1, 1.65]
    for i, y in enumerate(ey):
        box(ax, 4.75, y - 0.18, 1.55, 0.36, "white", LINE, lw=1.1, r=0.04)
        text(ax, 5.52, y, f"booth_enc {i}", size=7.2, family=MONO)
        arrow(ax, (4.15, 2.35), (4.75, y), color=DATA, lw=1.0, ms=6)
        box(ax, 7.1, y - 0.18, 1.85, 0.36, "white", LINE, lw=1.1, r=0.04)
        text(ax, 8.02, y, f"mux_and_shift {i}", size=7.2, family=MONO)
        arrow(ax, (6.3, y), (7.1, y), color=INK2, lw=1.0, ms=6)
        arrow(ax, (8.95, y), (10.15, y), color=PE_E, lw=1.2, ms=7)
        text(ax, 9.55, y + 0.13, f"<< {2*i}", size=6.8, color=PE_E, family=MONO)
    text(ax, 6.55, 3.55, "sel[2:0]", size=7, color=INK2, family=MONO)
    text(ax, 3.5, 1.3, "encoder i: b[2i+1 : 2i−1]\n→ 0, ±A, ±2A", size=7.2, color=INK2)
    text(ax, 8.02, 1.2, "select, invert if neg,\nflip sign bit", size=7.2, color=INK2)
    text(ax, 2.2, 3.05, "A (8b)", size=8.4, color=DATA, weight="bold")
    line(ax, [2.6, 2.75, 2.75, 6.75, 6.75], [3.05, 3.05, 3.35, 3.35, 1.4], color=DATA, lw=1.0)
    for y in ey:
        arrow(ax, (6.75, y - 0.06), (7.1, y - 0.06), color=DATA, lw=0.9, ms=5)
    box(ax, 7.1, 0.5, 1.85, 0.4, "white", LINE, lw=1.1, r=0.04)
    text(ax, 8.02, 0.7, "corrector", size=7.2, family=MONO)
    line(ax, [5.52, 5.52], [ey[3] - 0.18, 0.7], color=INK2, lw=1.0)
    arrow(ax, (5.52, 0.7), (7.1, 0.7), color=INK2, lw=1.0, ms=6)
    text(ax, 6.3, 0.85, "neg bits", size=7, color=INK2)
    arrow(ax, (8.95, 0.7), (10.15, 0.7), color=PE_E, lw=1.2, ms=7)
    box(ax, 10.15, 0.5, 4.4, 2.7, "white", PE_E, lw=1.2, r=0.05)
    text(ax, 12.35, 2.75, "5 rows × 32 bit", size=8.6, weight="bold")
    text(ax, 12.35, 1.95, "rows 0 – 3: Booth partial products\nshifted by 2i, sign bit inverted\n"
         "(no sign extension needed)", size=7.4, color=INK2)
    text(ax, 12.35, 0.95, "row 4: the +1 of each negated row\n(+ PE_CONST in mul_block 0)", size=7.4,
         color=INK2)

    save(fig, "pe_schematic")


if __name__ == "__main__":
    concept()
    block()
    fsm()
    pe()
