# Place-and-route flow, floorplan to export, in one Innovus session.
#   make pnr        batch run
#   make pnr-gui    same flow, GUI left open at the end
# Every stage writes a checkpoint to artefacts/db/ and its reports to
# artefacts/reports/<NN>_<stage>.*

source scripts/globals.tcl
source scripts/helpers.tcl

make_dirs
set REPORT_DIR $design(REPORT_DIR)

set t_start [clock seconds]

source scripts/init.tcl

source scripts/floorplan.tcl

source scripts/powergrid.tcl

source scripts/place.tcl

source scripts/cts.tcl

source scripts/route.tcl

source scripts/opt.tcl

source scripts/export.tcl

log_stage "Flow finished in [expr {[clock seconds] - $t_start}] s"

if {[info exists ::env(PNR_KEEP_GUI)]} {
  if {[catch {gui_show; gui_fit} e]} {
    puts "note: could not open the GUI ($e) -- is DISPLAY set?"
  }
} else {
  exit
}
