# Link libraries for PrimePower: standard cells and SRAM macros at PWR_CORNER.

if {![info exists PWR_CORNER]} { set PWR_CORNER typ_1p20V_25C }
if {![info exists PWR_DB]} {
  set PWR_DB $FLOW_ROOT/implementation/design_compiler/db/sg13g2_stdcell_${PWR_CORNER}.db
}

# The SRAM macros' .db, same corner. The twelve macros burn power like
# everything else -- every read and write is an internal-power event in
# their Liberty -- and a report without them is missing what is likely the
# biggest single consumer of this accelerator. run_pwr_flow.sh compiles it
# next to the standard-cell one. If the macros show up in
# *_not_annotated.rpt or as unlinked, this is the line to look at.
if {![info exists SRAM_MACROS]} { set SRAM_MACROS {RM_IHPSG13_2P_256x32_c2_bm_bist} }
set SRAM_DBS {}
foreach m $SRAM_MACROS {
  lappend SRAM_DBS $FLOW_ROOT/implementation/design_compiler/db/${m}_${PWR_CORNER}.db
}

set target_library [concat [list $PWR_DB] $SRAM_DBS]

foreach db $target_library {
  if {![file exists $db]} {
    error "missing $db -- run_pwr_flow.sh (make power) compiles it"
  }
}

set link_path "* $target_library"

puts "------------------------------------------------------------------"
puts "USED LIBRARIES ($PWR_CORNER)"
puts $link_path
puts "------------------------------------------------------------------"
