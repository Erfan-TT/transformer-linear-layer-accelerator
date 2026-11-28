# PrimePower: averaged power from the gate-level VCD, reported per group,
# per hierarchy and per cell, plus a CSV export.

if {![info exists PWR_CORNER]} { set PWR_CORNER typ_1p20V_25C }

if {![info exists RPT]} { set RPT $TOP_MODULE }

set power_enable_analysis        true
set power_enable_timing_analysis true
set power_analysis_mode          averaged

puts "VCD FILE:    $VCD_FILE"
puts "NETLIST:     $NETLIST"
puts "TOP_MODULE:  $TOP_MODULE"
puts "STRIP_PATH:  $STRIP_PATH"

source ./scripts/init.tcl

puts "reading VCD: $VCD_FILE (strip $STRIP_PATH)"
read_vcd $VCD_FILE -strip_path $STRIP_PATH

report_switching_activity -list_not_annotated -show_pin \
  > ${REPORTS_PATH}/${RPT}_not_annotated.rpt

update_power

report_power -nosplit              > ${REPORTS_PATH}/${RPT}_power.rpt
report_power -nosplit -hierarchy   > ${REPORTS_PATH}/${RPT}_hier.rpt
report_power -nosplit -cell_power -leaf > ${REPORTS_PATH}/${RPT}_leaf.rpt

report_clock_gating -nosplit       > ${REPORTS_PATH}/${RPT}_clock_gating.rpt

source ./scripts/gen_pwr_csv.tcl
set fp [open ${REPORTS_PATH}/${RPT}_power.csv w]
puts $fp "cell,internal,switching,leakage,total,relative"
gen_pwr_csv $fp $TOP_MODULE
close $fp

puts ""
puts "power reports in ${REPORTS_PATH}/"
puts "  ${RPT}_power.rpt          the total -- start here"
puts "  ${RPT}_hier.rpt           where it goes"
puts "  ${RPT}_leaf.rpt           per cell"
puts "  ${RPT}_clock_gating.rpt   how much of the design is gated"
puts "  ${RPT}_not_annotated.rpt  what the VCD did NOT cover"
puts "  ${RPT}_power.csv          the same numbers, for a plot"
puts ""

exit
