# Hand-written source list for running dc_script.tcl directly in dc_shell
# (set READ_SOURCES to this file). `make synth` uses the FuseSoC list instead.

set PROJ   ../..
set VENDOR ${PROJ}/vendor/pulp_platform

set search_path [concat [list ${VENDOR}/common_cells/include \
                              ${VENDOR}/register_interface/include \
                              ${VENDOR}/obi/include ] $search_path]

analyze -f sverilog -lib WORK ${VENDOR}/common_cells/src/cf_math_pkg.sv
analyze -f sverilog -lib WORK ${VENDOR}/common_cells/src/fifo_v3.sv
analyze -f sverilog -lib WORK ${VENDOR}/common_cells/src/credit_counter.sv

# Clock gate mapped to the IHP integrated clock-gating cell.
analyze -f sverilog -lib WORK ${PROJ}/implementation/tech/sg13g2/tc_clk_gating_sg13g2.sv

analyze -f sverilog -lib WORK ${VENDOR}/register_interface/src/reg_intf.sv
analyze -f sverilog -lib WORK ${VENDOR}/register_interface/vendor/lowrisc_opentitan/src/prim_subreg_arb.sv
analyze -f sverilog -lib WORK ${VENDOR}/register_interface/vendor/lowrisc_opentitan/src/prim_subreg.sv
analyze -f sverilog -lib WORK ${VENDOR}/register_interface/vendor/lowrisc_opentitan/src/prim_subreg_ext.sv

analyze -f sverilog -lib WORK ${VENDOR}/obi/src/obi_pkg.sv

# Accelerator RTL: packages first, then everything else in rtl/.
set RTL_PKGS [lsort [glob -nocomplain ${PROJ}/rtl/*_pkg.sv]]
set RTL_REST {}
foreach f [lsort [glob -nocomplain ${PROJ}/rtl/*.sv]] {
  if {[lsearch -exact $RTL_PKGS $f] < 0} { lappend RTL_REST $f }
}
if {[llength [concat $RTL_PKGS $RTL_REST]] == 0} {
  error "no sources in ${PROJ}/rtl/"
}
foreach f [concat $RTL_PKGS $RTL_REST] {
  analyze -f sverilog -lib WORK $f
}
