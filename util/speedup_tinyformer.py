#!/usr/bin/env python3
"""Accelerator cycles for tinyformer's linear layers, and the Amdahl speedup.

usage:  python3 util/speedup_tinyformer.py

The calls are the k_linear_i8 calls inside tinyformer's `linear` profiling
region (software baseline, sw/applications/tinyformer/main.c, lines 160-253), with its
defaults SEQ = 8, DM = 16, DFF = 32, NLAYER = 2, NCLASS = 4.

One START computes one 4x4 output tile. Cycles per tile are the ones `make
sim` measures (docs/DESIGN_REPORT.md 3.4), with int32 outputs as k_linear_i8 returns:
    busy (controller out of IDLE)        = K/4 + 12
    START sampled -> DONE read back      = K/4 + 14
Rows and output columns that are not a multiple of 4 are padded up to a full
tile (the classifier has 1 row). Moving A, B, bias and C over OBI and
programming the CSRs is NOT counted here (see docs/DESIGN_REPORT.md 7.1).
"""
from math import ceil

SEQ, DM, DFF, NLAYER, NCLASS = 8, 16, 32, 2, 4

# Software baseline: tinyformer at the default size, profiled on the RISC-V core
SW_LINEAR = 976_644
SW_TOTAL = 1_215_208

per_layer = [            # (name, rows, n_in = K, n_out)
    ("Q projection", SEQ, DM, DM),
    ("K projection", SEQ, DM, DM),
    ("V projection", SEQ, DM, DM),
    ("O projection", SEQ, DM, DM),
    ("FFN 1", SEQ, DM, DFF),
    ("FFN 2", SEQ, DFF, DM),
]
calls = [(f"layer {l}: {n}", r, k, o) for l in range(NLAYER) for n, r, k, o in per_layer]
calls.append(("classifier", 1, DM, NCLASS))


def tile_cycles(k, *, with_handshake=True):
    assert k % 4 == 0 and 4 <= k <= 252, k
    return k // 4 + (14 if with_handshake else 12)


tot_tiles = tot_busy = tot_hs = tot_macs = 0
print(f"{'call':26s} {'rows x K x n_out':>17s} {'tiles':>5s} {'busy':>6s} {'start->done':>11s}")
for name, rows, k, n_out in calls:
    tiles = ceil(rows / 4) * ceil(n_out / 4)
    busy = tiles * tile_cycles(k, with_handshake=False)
    hs = tiles * tile_cycles(k)
    tot_tiles += tiles
    tot_busy += busy
    tot_hs += hs
    tot_macs += rows * k * n_out
    print(f"{name:26s} {f'{rows} x {k} x {n_out}':>17s} {tiles:5d} {busy:6d} {hs:11d}")

print(f"{'total':26s} {'':>17s} {tot_tiles:5d} {tot_busy:6d} {tot_hs:11d}")
print(f"useful MACs: {tot_macs}; at 64 MAC/cycle that is {tot_macs / 64:.0f} cycles "
      f"({tot_macs / 64 / tot_hs:.0%} of start->done)")

for label, acc in (("start->done", tot_hs), ("busy", tot_busy)):
    k_speedup = SW_LINEAR / acc
    f = SW_LINEAR / SW_TOTAL
    app = SW_TOTAL / (SW_TOTAL - SW_LINEAR + acc)
    print(f"[{label:11s}] kernel {SW_LINEAR} -> {acc} cycles: {k_speedup:.0f}x; "
          f"application (share {f:.3%}): {app:.3f}x (Amdahl ceiling {1 / (1 - f):.3f}x)")
