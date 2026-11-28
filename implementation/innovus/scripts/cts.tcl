# Stage 5: clock tree synthesis (CCOpt) with the integrated clock-gating
# cells, then post-CTS setup and hold optimisation.

redirect -tee $REPORT_DIR/05_cts.log {

  log_stage "Clock tree synthesis"

  set_db cts_buffer_cells        $design(cts_buffers)
  set_db cts_inverter_cells      $design(cts_inverters)
  set_db cts_clock_gating_cells  {sg13g2_lgcp_1 sg13g2_slgcp_1}
  set_db cts_use_inverters       true

  set_db cts_target_skew                 $design(cts_target_skew)
  set_db cts_target_max_transition_time  $design(cts_target_max_trans)

  set_db design_bottom_routing_layer $design(route_bottom_layer)
  set_db design_top_routing_layer    $design(route_top_layer)

  log CTS "target skew $design(cts_target_skew) ns, max transition $design(cts_target_max_trans) ns"

  ccopt_design -report_dir $REPORT_DIR/05_cts.ccopt

  log CTS "Reporting the tree"
  report_clock_trees -out_file $REPORT_DIR/05_cts.clock_trees.rpt
  report_skew_groups -out_file $REPORT_DIR/05_cts.skew_groups.rpt

  # Real clock tree from here on: shrink the setup uncertainty.
  set_interactive_constraint_modes [all_constraint_modes -active]
  set_clock_uncertainty -setup 0.03 [all_clocks]
  set_clock_uncertainty -hold  0.05 [all_clocks]
  set_interactive_constraint_modes {}

  set_analysis_view -update_timing

  time_design -post_cts -expanded_views       -report_dir $REPORT_DIR/05_cts.timing
  time_design -post_cts -expanded_views -hold -report_dir $REPORT_DIR/05_cts.timing

  log CTS "Optimizing post-CTS, setup and hold"
  opt_design -post_cts -setup -hold -report_dir $REPORT_DIR/05_cts.opt

  report_timing -nworst 10             > $REPORT_DIR/05_cts.timing_setup.rpt
  report_timing -nworst 10 -early      > $REPORT_DIR/05_cts.timing_hold.rpt
  report_area -detail                  > $REPORT_DIR/05_cts.area.rpt

  write_db $design(DB_DIR)/post_cts.db
}
