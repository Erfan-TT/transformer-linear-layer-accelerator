# Stage 8: fillers, final DRC / connectivity checks with an ECO repair pass,
# reports, and export of netlist, SDC, SDF, SPEF and the merged GDS.

redirect -tee $REPORT_DIR/08_export.log {

  log_stage "Fillers, verification and export"

  # The default (add_fillers_with_drc true) knowingly places fillers that
  # violate DRC, expecting a later route to fix them. After routing nothing
  # does: it gave 1,756 violations, mostly shorts against ECO cells. Off, it
  # leaves small gaps in the rows instead.
  set_db add_fillers_with_drc false

  log EXPORT "Adding fillers"
  add_fillers -base_cells $design(fillers) -prefix FILLER

  log EXPORT "Verifying"
  check_filler       -out_file $REPORT_DIR/08_export.filler.rpt
  check_place        $REPORT_DIR/08_export.place.rpt
  check_route
  log EXPORT "Marking DRC violations"
  check_drc -limit 100000 -out_file $REPORT_DIR/08_export.drc_before_eco.rpt

  log EXPORT "Repairing them"
  if {[catch {route_eco -fix_drc} msg]} {
    log EXPORT "WARNING: route_eco -fix_drc did not run: $msg"
  }

  log EXPORT "Re-checking"
  check_connectivity -type all -out_file $REPORT_DIR/08_export.connectivity.rpt
  check_drc -limit 100000      -out_file $REPORT_DIR/08_export.drc.rpt

  extract_rc

  report_area  -detail > $REPORT_DIR/08_export.area.rpt
  report_gate_count    > $REPORT_DIR/08_export.gate_count.rpt
  report_power         > $REPORT_DIR/08_export.power_estimate.rpt
  report_timing -nworst 10        > $REPORT_DIR/08_export.timing_setup.rpt
  report_timing -nworst 10 -early > $REPORT_DIR/08_export.timing_hold.rpt

  set OUT $design(EXPORT_DIR)
  log EXPORT "Writing outputs to $OUT"

  write_netlist                    $OUT/$design(TOPLEVEL)_pnr.v
  write_netlist -include_pg_ports  $OUT/$design(TOPLEVEL)_pnr_pg.v

  write_sdc $OUT/$design(TOPLEVEL)_pnr.sdc

  # SDF for the post-layout gate-level simulation: min delays from the
  # fast hold view, typ/max from the slow setup view.
  write_sdf $OUT/$design(TOPLEVEL)_pnr.sdf \
    -recompute_delaycal \
    -precision 4 \
    -min_view hold_fast \
    -typical_view setup_slow \
    -max_view setup_slow \
    -map_setuphold merge_always \
    -map_negative_checks \
    -map_negative_delays \
    -min_period_edges posedge

  write_parasitics -spef_file $OUT/$design(TOPLEVEL)_pnr.spef -rc_corner rc_slow

  write_stream -merge $design(ALL_GDS) \
               -die_area_as_boundary -unit 1000 -uniquify_cell_names \
               $OUT/$design(TOPLEVEL).gds

  write_db $design(DB_DIR)/final.db

  log EXPORT "Done. Reports in $REPORT_DIR, outputs in $OUT"
}
