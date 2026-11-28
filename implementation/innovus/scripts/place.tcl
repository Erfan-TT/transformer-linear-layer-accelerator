# Stage 4: clock-gate-aware placement with pre-CTS optimisation.

redirect -tee $REPORT_DIR/04_place.log {

  log_stage "Placement"

  check_timing -verbose > $REPORT_DIR/04_place.check_timing.rpt
  check_design -type all -out_file $REPORT_DIR/04_place.check_design.rpt

  set_db place_global_clock_gate_aware true

  log PLACE "Running place_opt_design"
  place_opt_design -report_dir $REPORT_DIR/04_place.place_opt

  # Tie cells for constant inputs.
  add_tieoffs -cell $design(tie_cells) -prefix TIE

  log PLACE "Reporting post-placement"

  time_design -pre_cts -expanded_views       -report_dir $REPORT_DIR/04_place.timing
  time_design -pre_cts -expanded_views -hold -report_dir $REPORT_DIR/04_place.timing

  report_timing -nworst 10 > $REPORT_DIR/04_place.timing_top10.rpt
  report_area -detail      > $REPORT_DIR/04_place.area.rpt

  report_congestion -hotspot > $REPORT_DIR/04_place.congestion.rpt

  write_db $design(DB_DIR)/post_place.db
}
