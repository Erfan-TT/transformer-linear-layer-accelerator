# Small helpers shared by the Innovus scripts: logging, output directories
# and an up-front check that every input file exists.

proc log_stage {msg} {
  puts ""
  puts "############################################################################"
  puts "##  $msg"
  puts "##  [clock format [clock seconds] -format {%Y-%m-%d %H:%M:%S}]"
  puts "############################################################################"
  puts ""
}

proc log {tag msg} {
  puts "-- \[$tag\] $msg"
}

proc make_dirs {} {
  global design
  foreach d [list $design(REPORT_DIR) $design(DB_DIR) \
                  $design(EXPORT_DIR) $design(METRIC_DIR)] {
    file mkdir $d
  }
}

proc check_inputs {} {
  global design
  foreach f [list $design(netlist) $design(default_sdc)] {
    if {![file exists $f]} {
      error "missing $f -- run `make synth` in the repository root first"
    }
  }
  foreach f $design(ALL_LEFS) {
    if {![file exists $f]} { error "missing LEF $f -- check IHP_PDK_ROOT" }
  }
  foreach f [concat [list $design(lib_slow) $design(lib_typ) $design(lib_fast)] \
                    $design(lib_sram_slow) $design(lib_sram_typ) $design(lib_sram_fast)] {
    if {![file exists $f]} { error "missing Liberty $f -- check IHP_PDK_ROOT" }
  }
  foreach f $design(ALL_GDS) {
    if {![file exists $f]} { error "missing GDS $f -- check IHP_PDK_ROOT" }
  }
}
