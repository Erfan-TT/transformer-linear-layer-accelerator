# Stage 2: floorplan. The die is sized by the SRAM arrangement computed in
# macro_plan.tcl; the twelve macros are placed and fixed, the I/O pins spread
# on the left (inputs) and right (outputs) edges.

redirect -tee $REPORT_DIR/02_floorplan.log {

  log_stage "Floorplan"

  set_db design_bottom_routing_layer $design(route_bottom_layer)
  set_db design_top_routing_layer    $design(route_top_layer)

  delete_relative_floorplan -all
  unplace_obj -all

  set m $design(core_to_die)

  if {!$design(HAS_MACROS)} {
    log FPLAN "aspect $design(aspect), utilisation $design(util), margin ${m} um"
    create_floorplan -site $design(site) \
      -core_density_size [list $design(aspect) $design(util) $m $m $m $m]
  } else {
    # --- the die is decided by the SRAMs ---------------------------------
    # Twelve 703 x 137 um macros are 1.16 mm2 before a single gate, so
    # -core_density_size (which sizes a square from the cell area) has no
    # say here. The arrangement, the reasons for it and the arithmetic are
    # in scripts/macro_plan.tcl; this part feeds it the real numbers out of
    # the loaded design and carries the result out.
    # The macros are placed explicitly and fixed; a halo keeps standard
    # cells off their edges so there is room to route.
    source scripts/macro_plan.tcl

    if {[llength $design(SRAM_MACROS)] != 1} {
      error "floorplan: macro_plan.tcl arranges one macro type, got $design(SRAM_MACROS)"
    }
    set mcell [lindex $design(SRAM_MACROS) 0]

    # The instances. DC flattened the hierarchy, but the names still carry
    # it -- u_sram/GEN_SRAM_<bank>__u_bank/GEN_DEPTH_0__GEN_WIDTH_<lane>__u_sram
    # or similar -- and that is what tells which bank and lane each one is.
    set macros [get_db insts -if ".base_cell.name == $mcell"]
    if {[llength $macros] != $design(SRAM_COUNT)} {
      error "floorplan: found [llength $macros] instances of $mcell, expected $design(SRAM_COUNT)"
    }
    set keys {}
    foreach inst $macros {
      set name [get_db $inst .name]
      if {![regexp {GEN_SRAM\D*(\d+)\D.*GEN_WIDTH\D*(\d+)} $name -> bank lane]} {
        error "floorplan: cannot read bank and lane from macro name '$name' -- fix the regexp here"
      }
      set key [list $bank $lane]
      if {[info exists inst_of($key)]} {
        error "floorplan: '$name' and '$inst_of($key)' both look like bank $bank lane $lane"
      }
      set inst_of($key) $name
      lappend keys $key
    }

    # The macro's real size, from the LEF that was loaded.
    lassign [join [get_db [get_db base_cells $mcell] .bbox]] bx0 by0 bx1 by1
    set mw [expr {$bx1 - $bx0}]
    set mh [expr {$by1 - $by0}]
    if {abs($mw - $design(sram_w)) > 0.01 || abs($mh - $design(sram_h)) > 0.01} {
      log FPLAN "WARNING: $mcell is $mw x $mh in the LEF, globals.tcl says $design(sram_w) x $design(sram_h) -- using the LEF"
    }

    # Standard-cell area: every instance that is not a block.
    set area 0.0
    foreach a [get_db [get_db insts -if {.base_cell.base_class != block}] .area] {
      set area [expr {$area + $a}]
    }
    log FPLAN [format "standard cells %.0f um2, target density %.2f" $area $design(util)]

    set cfg [dict create \
      cols        $design(fp_cols) \
      channel     $design(fp_channel) \
      gap_side    $design(fp_gap_side) \
      gap_mid     $design(fp_gap_mid) \
      halo        $design(fp_halo) \
      min_logic_h $design(fp_min_logic_h) \
      row_h       $design(row_h) \
      site_w      $design(site_w) \
      util        $design(util) \
      stdcell_area $area]
    set plan [macro_plan $keys $mw $mh $cfg]
    set errs [macro_plan_check $plan $mw $mh $design(fp_halo)]
    if {[llength $errs]} { error "floorplan: macro plan is broken:\n  [join $errs "\n  "]" }
    foreach line [split [macro_plan_report $plan $mw $mh] "\n"] { log FPLAN $line }

    # -core_size {width height left bottom right top}
    create_floorplan -site $design(site) \
      -core_size [list [dict get $plan core_w] [dict get $plan core_h] $m $m $m $m]

    # Macro coordinates are relative to the core's lower-left corner.
    if {[catch {join [get_db current_design .core_bbox]} cb] || [llength $cb] != 4} {
      set cb [list $m $m]
    }
    lassign $cb cx0 cy0

    set h $design(fp_halo)
    set rpt [open $REPORT_DIR/02_floorplan.macros.rpt w]
    puts $rpt [macro_plan_report $plan $mw $mh]
    puts $rpt ""
    foreach p [dict get $plan placements] {
      lassign $p bank lane x y orient
      set name $inst_of([list $bank $lane])
      set ax [format %.3f [expr {$cx0 + $x}]]
      set ay [format %.3f [expr {$cy0 + $y}]]
      # R0: pins on the bottom edge (top rows, facing down at the logic);
      # MX: mirrored, pins on the top edge (bottom rows, facing up).
      place_inst $name $ax $ay [string tolower $orient] -fixed
      create_place_halo -insts $name -halo_deltas [list $h $h $h $h]
      puts $rpt [format "bank%d lane%d  %-4s (%9.2f, %9.2f)  %s" $bank $lane $orient $ax $ay $name]
    }
    close $rpt

    # No standard-cell rows under the macros, so no followpins are drawn
    # through them in the power plan.
    if {[llength [info commands cut_rows]]} {
      cut_rows
    } else {
      log FPLAN "WARNING: no cut_rows command on this Innovus -- rows under the macros stay (check the followpins in 03_powergrid.drc.rpt)"
    }
  }

  # Block-level pins: inputs spread along the left edge, outputs along the
  # right, on Metal3.
  edit_pin -fix_overlap true -unit micron -spread_direction clockwise \
           -side Left -layer Metal3 -spread_type center -spacing 2 \
           -pin [get_db [get_db ports -if {.direction == in}] .name]
  edit_pin -fix_overlap true -unit micron -spread_direction clockwise \
           -side Right -layer Metal3 -spread_type center -spacing 2 \
           -pin [get_db [get_db ports -if {.direction == out}] .name]

  snap_floorplan -all

  report_area > $REPORT_DIR/02_floorplan.area.rpt
  set die [get_db current_design .bbox]
  log FPLAN "die bbox: $die"

  write_db $design(DB_DIR)/post_floorplan.db
}
