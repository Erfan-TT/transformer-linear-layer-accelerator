#!/usr/bin/env bash
# Synthesis clock sweep: runs `make synth` at each period and keeps every
# point's reports in sweep/<period>/ (and qor.rpt as sweep/qor_<period>.rpt).
# Run from the repository root with Design Compiler on PATH. 10.0 ns is a
# plain `make synth`. Afterwards: bash util/sweep_table.sh and
# python3 util/plot_sweep.py.
mkdir -p sweep
for p in 9.0 8.0 7.0 6.5 6.0 5.5 5.0; do
  echo "=== $p ns  $(date +%T)"
  make synth CLK_PERIOD=$p > sweep/make_$p.log 2>&1 || echo "    make synth failed at $p, see sweep/make_$p.log"
  rm -rf sweep/$p && cp -r implementation/design_compiler/reports sweep/$p
  cp sweep/$p/qor.rpt sweep/qor_$p.rpt
done
