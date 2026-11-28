#!/usr/bin/env bash
# Summarise a synthesis sweep: one row per sweep/<period>/ directory.
# Run from the repository root after the sweep:  bash util/sweep_table.sh
# Writes sweep/summary.csv, which util/plot_sweep.py plots.
cd "${1:-.}" || exit 1
out=sweep/summary.csv
echo "period_ns,freq_MHz,slack_ns,met,cell_area_um2,macro_area_um2,logic_area_um2,leaf_cells,seq_cells,startpoint,endpoint" > $out
printf "%-7s %-6s %-8s %-4s %-12s %-12s %-7s %-6s %s\n" period MHz slack met cell_area logic_area cells seq "critical path"
for p in $(ls -d sweep/*/ 2>/dev/null | sed 's#^sweep/##; s#/$##' | sort -g -r); do
  d=sweep/$p; q=$d/qor.rpt; t=$d/timing.rpt
  [ -f "$q" ] || continue
  slack=$(awk '/Critical Path Slack:/{print $4; exit}' $q)
  cell=$(awk '/Cell Area:/{print $3; exit}' $q)
  macro=$(awk '/Macro\/Black Box Area:/{if (NF > 3) {print $4} else {getline; print $1}; exit}' $q)
  cells=$(awk '/Leaf Cell Count:/{print $4; exit}' $q)
  seq=$(awk '/Sequential Cell Count:/{print $4; exit}' $q)
  sp=$(awk '/Startpoint:/{print $2; exit}' $t)
  ep=$(awk '/Endpoint:/{print $2; exit}' $t)
  read -r mhz met logic <<< "$(awk -v p=$p -v s=$slack -v c=$cell -v m=$macro \
       'BEGIN{printf "%.0f %s %.0f", 1000/p, (s >= 0 ? "yes" : "no"), c - m}')"
  printf "%-7s %-6s %-8s %-4s %-12.0f %-12s %-7s %-6s %s -> %s\n" $p $mhz $slack $met $cell $logic $cells $seq $sp $ep
  echo "$p,$mhz,$slack,$met,$cell,$macro,$logic,$cells,$seq,$sp,$ep" >> $out
done
echo "(csv: $out)"
