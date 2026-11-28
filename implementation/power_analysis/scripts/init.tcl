# PrimePower setup: libraries, netlist, constraints and (post-layout) SPEF.

set REPORTS_PATH ./reports

if {![info exists CONSTRAINTS]} {
  set CONSTRAINTS $FLOW_ROOT/implementation/design_compiler/netlist/${TOP_MODULE}.sdc
}

sh mkdir -p $REPORTS_PATH

source ./scripts/set_libs.tcl
read_db $target_library

puts "reading netlist: $NETLIST"
read_verilog $NETLIST

current_design ${TOP_MODULE}
link_design -verbose

if {[file exists $CONSTRAINTS]} {
  puts "reading constraints: $CONSTRAINTS"
  # PrimePower rejects current_design in the SDC: filter it out.
  set fh_in  [open $CONSTRAINTS r]
  set SDC_PT ${REPORTS_PATH}/[file tail $CONSTRAINTS].pt
  set fh_out [open $SDC_PT w]
  foreach line [split [read $fh_in] "\n"] {
    if {[regexp {^\s*current_design\s} $line]} { continue }
    puts $fh_out $line
  }
  close $fh_in
  close $fh_out
  read_sdc $SDC_PT
} else {
  error "missing $CONSTRAINTS -- run `make synth` in the repository root first"
}

if {[info exists SPEF_FILE] && $SPEF_FILE ne ""} {
  if {![file exists $SPEF_FILE]} {
    error "missing $SPEF_FILE -- run `make pnr-all` in the repository root first"
  }
  puts "reading parasitics: $SPEF_FILE"
  read_parasitics -format spef $SPEF_FILE
}
