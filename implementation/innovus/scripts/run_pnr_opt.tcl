# Second Innovus session (make pnr-opt): reload the routed database, run the
# post-route optimisation and export.

source scripts/globals.tcl
source scripts/helpers.tcl

make_dirs
set REPORT_DIR $design(REPORT_DIR)

set db $design(DB_DIR)/post_route.db
if {![file isdirectory $db] && ![file exists $db]} {
  error "no $db -- run `make pnr' first"
}

log_stage "Resuming from post_route.db for optimisation and export"
read_db $db

set ::env(PNR_POST_ROUTE_OPT) 1

source scripts/opt.tcl
source scripts/export.tcl

log_stage "Post-route optimisation and export complete"

if {[info exists ::env(PNR_KEEP_GUI)]} {
  if {[catch {gui_show; gui_fit} e]} {
    puts "note: could not open the GUI ($e) -- is DISPLAY set?"
  }
} else {
  exit
}
