# Stage 3: power grid. Core ring on TopMetal1/TopMetal2, vertical Metal4
# stripes over the logic, horizontal TopMetal2 stripes across the macros to
# reach their supply straps, then the Metal1 followpins.

redirect -tee $REPORT_DIR/03_powergrid.log {

  log_stage "Power plan"

  log POWER "Connecting global nets"
  connect_global_net VDD -type pg_pin -pin_base_name VDD -all -verbose
  connect_global_net VSS -type pg_pin -pin_base_name VSS -all -verbose

  # The SRAMs name their supplies differently: VDD!, VDDARRAY! and VSS!.
  # The VDD pattern above does not match them, and an SRAM with floating
  # supplies places, routes and exports without complaint until
  # check_connectivity at the end of this script.
  foreach {pin net} $design(macro_pg_pins) {
    connect_global_net $net -type pg_pin -pin_base_name $pin -all -verbose
  }

  create_pg_pin -name VDD -net VDD
  create_pg_pin -name VSS -net VSS

  # --- core ring and vertical Metal4 stripes ------------------------------
  log POWER "Adding core ring on $design(pg_ring_h_layer) / $design(pg_ring_v_layer)"
  add_ring -nets {VDD VSS} \
    -type core_rings \
    -follow core \
    -layer [list top    $design(pg_ring_h_layer) \
                 bottom $design(pg_ring_h_layer) \
                 left   $design(pg_ring_v_layer) \
                 right  $design(pg_ring_v_layer)] \
    -width  $design(pg_ring_width) \
    -spacing $design(pg_ring_spacing) \
    -offset  $design(pg_ring_spacing) \
    -center 0

  set_db add_stripes_stacked_via_top_layer    $design(pg_stripe_layer)
  set_db add_stripes_stacked_via_bottom_layer $design(pg_followpin_layer)
  set_db add_stripes_orthogonal_only true
  set_db add_stripes_skip_via_on_pin {standardcell}
  set_db add_stripes_skip_via_on_wire_shape {noshape}

  log POWER "Adding stripes on $design(pg_stripe_layer), pitch $design(pg_stripe_pitch) um"
  add_stripes -nets {VDD VSS} \
    -layer $design(pg_stripe_layer) \
    -direction vertical \
    -width   $design(pg_stripe_width) \
    -spacing $design(pg_stripe_spacing) \
    -set_to_set_distance $design(pg_stripe_pitch) \
    -start_from left \
    -switch_layer_over_obs false \
    -max_same_layer_jog_length 2 \
    -use_wire_group 0

  # --- 3b. horizontal stripes over everything, for the SRAMs -----------
  # The Metal4 stripes above stop at every macro: a macro obstructs Metal1
  # to Metal4. Inside, its supplies are vertical Metal4 straps (VDD!,
  # VDDARRAY!, VSS!), and the way to reach a vertical strap is a horizontal
  # wire above it with a via stack down. TopMetal2 is horizontal, thick and
  # free of signals, so the stripes go there, across the whole core:
  #   over a macro   each stripe crosses that net's straps -> stacked vias
  #                  TopMetal2 -> Metal4 onto the macro's own pins
  #   over logic     each stripe crosses the Metal4 stripe segments the
  #                  macro rows cut apart -> ties them into one grid
  #   at the edges   they land on the vertical TopMetal1 ring segments
  # add_stripes_skip_via_on_pin {standardcell} (set above) is what lets the
  # vias land on block pins: only standard-cell pins are skipped.
  if {$design(HAS_MACROS)} {
    set_db add_stripes_stacked_via_top_layer    $design(pg_hstripe_layer)
    set_db add_stripes_stacked_via_bottom_layer $design(pg_stripe_layer)

    log POWER "Adding stripes on $design(pg_hstripe_layer), pitch $design(pg_hstripe_pitch) um (macro supplies)"
    add_stripes -nets {VDD VSS} \
      -layer $design(pg_hstripe_layer) \
      -direction horizontal \
      -width   $design(pg_hstripe_width) \
      -spacing $design(pg_hstripe_spacing) \
      -set_to_set_distance $design(pg_hstripe_pitch) \
      -start_from bottom \
      -start_offset [expr {$design(pg_hstripe_pitch) / 2.0}] \
      -switch_layer_over_obs false \
      -max_same_layer_jog_length 2 \
      -use_wire_group 0

    # back to the followpin range for route_special below
    set_db add_stripes_stacked_via_top_layer    $design(pg_stripe_layer)
    set_db add_stripes_stacked_via_bottom_layer $design(pg_followpin_layer)
  }

  log POWER "Routing followpins and connecting to the grid"
  route_special -connect core_pin \
    -nets {VDD VSS} \
    -core_pin_target first_after_row_end \
    -allow_jogging 1 \
    -allow_layer_change 1 \
    -layer_change_range [list $design(pg_followpin_layer) $design(pg_stripe_layer)]

  deselect_obj -all
  select_routes -shapes {blockring blockwire corewire followpin stripe}
  edit_trim_routes -selected
  deselect_obj -all

  check_drc -check_only special -limit 100000 \
            -out_file $REPORT_DIR/03_powergrid.drc.rpt
  check_connectivity -type special -nets {VDD VSS} \
            -out_file $REPORT_DIR/03_powergrid.connectivity.rpt
  # For the SRAMs in particular, look for their instance names in that
  # report: an unconnected VDD!/VSS!/VDDARRAY! pin is a dead memory.

  log POWER "Power plan done -- read both reports before continuing"

  write_db $design(DB_DIR)/post_powergrid.db
}
