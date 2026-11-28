# Stage 6: detailed signal routing, RC extraction and post-route timing.

redirect -tee $REPORT_DIR/06_route.log {

  log_stage "Signal routing"

  set_db design_bottom_routing_layer $design(route_bottom_layer)
  set_db design_top_routing_layer    $design(route_top_layer)

  # Replace single vias with multi-cut vias where there is room.
  set_db route_design_detail_post_route_swap_via multicut

  # Antenna repair by layer hopping (no diode insertion).
  set_db route_design_detail_fix_antenna true

  check_place $REPORT_DIR/06_route.check_place.rpt

  log ROUTE "Running route_design"
  route_design

  set_db timing_analysis_type ocv

  # Rule-based extraction from the technology LEF (no QRC deck).
  extract_rc

  log ROUTE "Reporting post-route"
  time_design -post_route -expanded_views       -report_dir $REPORT_DIR/06_route.timing
  time_design -post_route -expanded_views -hold -report_dir $REPORT_DIR/06_route.timing

  report_timing -nworst 10        > $REPORT_DIR/06_route.timing_setup.rpt
  report_timing -nworst 10 -early > $REPORT_DIR/06_route.timing_hold.rpt

  check_drc -limit 100000 -out_file $REPORT_DIR/06_route.drc.rpt

  write_db $design(DB_DIR)/post_route.db
}
