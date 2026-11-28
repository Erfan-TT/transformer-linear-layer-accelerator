# Stage 7: post-route optimisation -- setup, then hold, then DRV repair.
# Runs in its own Innovus session (run_pnr_opt.tcl, enabled by
# PNR_POST_ROUTE_OPT=1) so the long routing step does not have to be redone.

if {![info exists ::env(PNR_POST_ROUTE_OPT)] || $::env(PNR_POST_ROUTE_OPT) == 0} {
  log_stage "Post-route optimisation SKIPPED (set PNR_POST_ROUTE_OPT=1 to enable)"
  log OPT "post-route setup / hold / DRV repair not run"
} else {

redirect -tee $REPORT_DIR/07_opt.log {

  log_stage "Post-route optimisation"

  foreach {what args} {
    setup {-setup}
    hold  {-hold}
    drv   {-drv}
  } {
    log OPT "post-route optimisation: $what"
    opt_design -post_route {*}$args -expanded_views \
               -report_dir $REPORT_DIR/07_opt.timing
  }

  extract_rc

  log OPT "Reporting post-optimisation"
  report_timing -nworst 10        > $REPORT_DIR/07_opt.timing_setup.rpt
  report_timing -nworst 10 -early > $REPORT_DIR/07_opt.timing_hold.rpt
  report_area -detail             > $REPORT_DIR/07_opt.area.rpt
  report_power                    > $REPORT_DIR/07_opt.power_estimate.rpt

  check_connectivity -type all -out_file $REPORT_DIR/07_opt.connectivity.rpt

  write_db $design(DB_DIR)/post_opt.db
}

}
