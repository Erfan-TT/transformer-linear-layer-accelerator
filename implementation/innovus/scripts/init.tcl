# Stage 1: read libraries, MMMC views, LEFs and the synthesised netlist.

set REPORT_DIR $design(REPORT_DIR)

redirect -tee $REPORT_DIR/01_init.log {

  log_stage "Setup libraries and read design"

  check_inputs

  set_db init_power_nets  $design(all_power_nets)
  set_db init_ground_nets $design(all_ground_nets)

  # Node setting for the rule-based extraction (no QRC deck).
  set_db design_process_node 130

  set_multi_cpu_usage -local_cpu 8

  log INIT "Reading MMMC views"
  read_mmmc $design(mmmc_view_file)

  log INIT "Reading physical LEFs"
  read_physical -lefs $design(ALL_LEFS)

  log INIT "Reading netlist $design(netlist)"
  read_netlist $design(netlist)

  set_db design_flow_effort standard
  set_db init_design_uniquify true

  init_design

  delete_empty_hinsts
  delete_assigns -add_buffer

  # Pre-CTS clock uncertainty, replaced after the clock tree is built.
  set_interactive_constraint_modes [all_constraint_modes -active]
  set_clock_uncertainty -setup 0.10 [all_clocks]
  set_clock_uncertainty -hold  0.05 [all_clocks]
  set_interactive_constraint_modes {}

  log INIT "Checking the imported design"
  check_design -type all -out_file $REPORT_DIR/01_init.check_design.rpt
  check_timing -verbose            > $REPORT_DIR/01_init.check_timing.rpt

  report_timing -nworst 5 > $REPORT_DIR/01_init.timing_preplace.rpt

  log INIT "Import complete: [llength [get_db insts]] instances"
}
