# ===========================================================================
#  macro_plan.tcl -- where the twelve SRAMs go, and how big that makes the
#  die. Pure Tcl: no Innovus command in here, so the arithmetic can be
#  checked without the tool.
#
#  floorplan.tcl sources this and calls `macro_plan'. On its own:
#
#      tclsh scripts/macro_plan.tcl [stdcell_area_um2] [cols] [out.svg]
#
#  prints the plan and draws it.
#
#  ---------------------------------------------------------------------
#  The arrangement, for cols = 3 (the default):
#
#      +---------------------------------------------------------------+
#      | [ T1,0 bank0.3 ][ T1,1 bank2.0 ][ T1,2 bank2.1 ]   pins down v |
#      |                    channel                                    |
#      | [ T0,0 bank0.0 ][ T0,1 bank0.1 ][ T0,2 bank0.2 ]   pins down v |
#      |                                                               |
#      |        logic band: compute tree, readers, OBI, CSRs           |
#      |  inputs ->                                        -> outputs  |
#      | [ B0,0 bank1.0 ][ B0,1 bank1.1 ][ B0,2 bank1.2 ]   pins up   ^ |
#      |                    channel                                    |
#      | [ B1,0 bank1.3 ][ B1,1 bank2.2 ][ B1,2 bank2.3 ]   pins up   ^ |
#      +---------------------------------------------------------------+
#
#  Why this shape:
#    * Every pin of this macro is on ONE long edge (the bottom, in R0).
#      So the macros go in rows, top rows in R0 (pins face down) and bottom
#      rows in MX (pins face up): the inner rows' pins face the logic
#      directly.
#    * An outer row's pins face the back of the inner row, so there is a
#      routing channel between the two. Its signals run along the channel
#      to a column gap and down it to the logic -- they cannot cross the
#      inner macro below Metal5 (it obstructs Metal1..Metal4).
#    * The datapath reads banks 0 (A) and 1 (B, bias) every cycle, and its
#      critical path starts at their DOUT (5.3 ns clock-to-out at slow).
#      They get the inner rows, A on top and B below, so the compute tree
#      sits between its two operand banks. Bank 2 (C) is written once per
#      tile and takes what is left of the outer rows.
#
#  Coordinates are in microns, relative to the core's lower-left corner.
# ===========================================================================

# Round v up / to the nearest multiple of g.
# (+ 0.0 turns the -0.0 that ceil(-1e-9) gives into 0.0)
proc mp_ceil  {v g} { return [expr {ceil($v / $g - 1e-9) * $g + 0.0}] }

# macro_plan --
#   keys       list of {bank lane}, one per macro instance
#   mw mh      macro width / height (R0)
#   cfg        dict: cols channel gap_side gap_mid halo min_logic_h
#                    row_h site_w util stdcell_area
# Returns a dict:
#   core_w core_h          core size
#   logic_y0 logic_y1      the logic band
#   placements             list of {bank lane x y orient group row col}
#   util_band util_free    std-cell density in the band / in all free area
proc macro_plan {keys mw mh cfg} {
  set cols     [dict get $cfg cols]
  set ch       [dict get $cfg channel]
  set gs       [dict get $cfg gap_side]
  set gm       [dict get $cfg gap_mid]
  set minL     [dict get $cfg min_logic_h]
  set rowh     [dict get $cfg row_h]
  set sitew    [dict get $cfg site_w]
  set util     [dict get $cfg util]
  set area     [dict get $cfg stdcell_area]

  set n [llength $keys]
  if {$n == 0} { error "macro_plan: no macros" }
  # rows per group (top and bottom) so that 2 * cols * rows >= n
  set rows [expr {int(ceil(double($n) / (2 * $cols)))}]

  # --- x: columns, snapped to the site grid -----------------------------
  set xs {}
  set x $gs
  for {set c 0} {$c < $cols} {incr c} {
    set x [mp_ceil $x $sitew]
    lappend xs $x
    set x [expr {$x + $mw + $gm}]
  }
  set core_w [mp_ceil [expr {[lindex $xs end] + $mw + $gs}] $sitew]

  # --- logic band height -------------------------------------------------
  # Sized so the band alone holds the standard cells at the target
  # density. The channels and gaps take cells too (buffers, mostly), which
  # is margin, not something to count on.
  set L [expr {$area / ($util * $core_w)}]
  if {$L < $minL} { set L $minL }
  set L [mp_ceil $L $rowh]

  # --- y: rows, bottom group, logic band, top group ----------------------
  # Each row start is snapped up to the row grid, so every gap is at least
  # what was asked for.
  set ybot {}               ;# index 0 = inner row (next to the logic)
  set y 0.0
  for {set r [expr {$rows - 1}]} {$r >= 0} {incr r -1} {
    set y [mp_ceil $y $rowh]
    set ybot [linsert $ybot 0 $y]
    set y [expr {$y + $mh + $ch}]
  }
  # $y is one channel past the inner bottom row; the band starts at its top
  set logic_y0 [mp_ceil [expr {$y - $ch}] $rowh]
  set logic_y1 [expr {$logic_y0 + $L}]
  set ytop {}               ;# index 0 = inner row
  set y $logic_y1
  for {set r 0} {$r < $rows} {incr r} {
    set y [mp_ceil $y $rowh]
    lappend ytop $y
    set y [expr {$y + $mh + $ch}]
  }
  set core_h [mp_ceil [expr {$y - $ch}] $rowh]

  # --- slots, in fill order: inner row first, left to right --------------
  set slots(top) {}
  set slots(bot) {}
  for {set r 0} {$r < $rows} {incr r} {
    for {set c 0} {$c < $cols} {incr c} {
      lappend slots(top) [list top $r $c [lindex $xs $c] [lindex $ytop $r] R0]
      lappend slots(bot) [list bot $r $c [lindex $xs $c] [lindex $ybot $r] MX]
    }
  }

  # --- assign: bank 0 -> top, bank 1 -> bottom, the rest fill the gaps ---
  set placements {}
  set rest {}
  # bank-major, lane-minor order (lsort is stable: sort by the minor key first)
  foreach key [lsort -index 0 -integer [lsort -index 1 -integer $keys]] {
    lassign $key bank lane
    if {$bank == 0 && [llength $slots(top)]} {
      set s [lindex $slots(top) 0]; set slots(top) [lrange $slots(top) 1 end]
    } elseif {$bank == 1 && [llength $slots(bot)]} {
      set s [lindex $slots(bot) 0]; set slots(bot) [lrange $slots(bot) 1 end]
    } else {
      lappend rest $key
      continue
    }
    lassign $s g r c sx sy o
    lappend placements [list $bank $lane $sx $sy $o $g $r $c]
  }
  set free [concat $slots(top) $slots(bot)]
  foreach key $rest {
    if {![llength $free]} { error "macro_plan: more macros than slots" }
    lassign $key bank lane
    lassign [lindex $free 0] g r c sx sy o
    set free [lrange $free 1 end]
    lappend placements [list $bank $lane $sx $sy $o $g $r $c]
  }

  set macro_area [expr {$n * $mw * $mh}]
  set free_area  [expr {$core_w * $core_h - $macro_area}]
  return [dict create \
    core_w $core_w core_h $core_h \
    logic_y0 $logic_y0 logic_y1 $logic_y1 rows $rows \
    placements $placements \
    macro_area $macro_area \
    util_band [expr {$area / ($core_w * $L)}] \
    util_free [expr {$area / $free_area}]]
}

# Overlap and bounds check: no two macro halos may touch, and every macro
# stays inside the core. Returns a list of problems (empty = fine).
proc macro_plan_check {plan mw mh halo} {
  set errs {}
  set W [dict get $plan core_w]
  set H [dict get $plan core_h]
  set ps [dict get $plan placements]
  foreach p $ps {
    lassign $p b l x y
    if {$x < 0 || $y < 0 || $x + $mw > $W + 1e-6 || $y + $mh > $H + 1e-6} {
      lappend errs "bank$b.$l outside the core"
    }
  }
  for {set i 0} {$i < [llength $ps]} {incr i} {
    lassign [lindex $ps $i] b1 l1 x1 y1
    for {set j [expr {$i + 1}]} {$j < [llength $ps]} {incr j} {
      lassign [lindex $ps $j] b2 l2 x2 y2
      if {$x1 < $x2 + $mw + 2*$halo && $x2 < $x1 + $mw + 2*$halo &&
          $y1 < $y2 + $mh + 2*$halo && $y2 < $y1 + $mh + 2*$halo} {
        lappend errs "bank$b1.$l1 and bank$b2.$l2 overlap (with halo)"
      }
    }
  }
  return $errs
}

proc macro_plan_report {plan mw mh} {
  set out {}
  lappend out [format "core %.2f x %.2f um = %.3f mm2, %d rows of macros per side" \
      [dict get $plan core_w] [dict get $plan core_h] \
      [expr {[dict get $plan core_w] * [dict get $plan core_h] / 1e6}] [dict get $plan rows]]
  lappend out [format "logic band y %.2f .. %.2f (%.2f um)" \
      [dict get $plan logic_y0] [dict get $plan logic_y1] \
      [expr {[dict get $plan logic_y1] - [dict get $plan logic_y0]}]]
  lappend out [format "macros %.3f mm2; std-cell density %.2f in the band, %.2f over all free area" \
      [expr {[dict get $plan macro_area] / 1e6}] \
      [dict get $plan util_band] [dict get $plan util_free]]
  foreach p [lsort -index 0 -integer [lsort -index 1 -integer [dict get $plan placements]]] {
    lassign $p b l x y o g r c
    lappend out [format "  bank%d lane%d  %-3s row %d col %d  at (%8.2f, %8.2f) %s" $b $l $g $r $c $x $y $o]
  }
  return [join $out "\n"]
}

# SVG drawing of the plan, for a quick look without the tool.
proc macro_plan_svg {plan mw mh file} {
  set W [dict get $plan core_w]
  set H [dict get $plan core_h]
  set s [expr {900.0 / $W}]
  set fh [open $file w]
  puts $fh [format {<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" font-family="sans-serif" font-size="12">} \
      [expr {int($W*$s) + 20}] [expr {int($H*$s) + 20}]]
  puts $fh [format {<rect x="10" y="10" width="%.1f" height="%.1f" fill="#f4f4f4" stroke="#333"/>} [expr {$W*$s}] [expr {$H*$s}]]
  set y0 [dict get $plan logic_y0]; set y1 [dict get $plan logic_y1]
  puts $fh [format {<rect x="10" y="%.1f" width="%.1f" height="%.1f" fill="#dbeafe"/>} \
      [expr {10 + ($H - $y1)*$s}] [expr {$W*$s}] [expr {($y1 - $y0)*$s}]]
  puts $fh [format {<text x="%.1f" y="%.1f" text-anchor="middle">logic band</text>} \
      [expr {10 + $W*$s/2}] [expr {10 + ($H - ($y0+$y1)/2)*$s}]]
  set fill {0 "#fcd34d" 1 "#86efac" 2 "#fca5a5"}
  foreach p [dict get $plan placements] {
    lassign $p b l x y o
    set px [expr {10 + $x*$s}]
    set py [expr {10 + ($H - $y - $mh)*$s}]
    puts $fh [format {<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" fill="%s" stroke="#333"/>} \
        $px $py [expr {$mw*$s}] [expr {$mh*$s}] [dict get $fill $b]]
    # the pin edge: bottom in R0, top in MX
    set pe [expr {$o eq "R0" ? $py + $mh*$s - 3 : $py}]
    puts $fh [format {<rect x="%.1f" y="%.1f" width="%.1f" height="3" fill="#111"/>} $px $pe [expr {$mw*$s}]]
    puts $fh [format {<text x="%.1f" y="%.1f" text-anchor="middle">bank%d lane%d (%s)</text>} \
        [expr {$px + $mw*$s/2}] [expr {$py + $mh*$s/2 + 4}] $b $l $o]
  }
  puts $fh {</svg>}
  close $fh
}

# --- standalone ------------------------------------------------------------
if {[info exists argv0] && [file tail $argv0] eq [file tail [info script]]} {
  set area [expr {[llength $argv] > 0 ? [lindex $argv 0] : 400000.0}]
  set cols [expr {[llength $argv] > 1 ? [lindex $argv 1] : 3}]
  set svg  [expr {[llength $argv] > 2 ? [lindex $argv 2] : "macro_plan.svg"}]
  set keys {}
  for {set b 0} {$b < 3} {incr b} { for {set l 0} {$l < 4} {incr l} { lappend keys [list $b $l] } }
  set cfg [dict create cols $cols channel 50.0 gap_side 40.0 gap_mid 50.0 halo 5.0 \
               min_logic_h 120.0 row_h 3.78 site_w 0.48 util 0.60 stdcell_area $area]
  set plan [macro_plan $keys 702.83 136.97 $cfg]
  puts [macro_plan_report $plan 702.83 136.97]
  set errs [macro_plan_check $plan 702.83 136.97 5.0]
  puts [expr {[llength $errs] ? "PROBLEMS:\n  [join $errs "\n  "]" : "check: no overlaps, all inside the core"}]
  macro_plan_svg $plan 702.83 136.97 $svg
  puts "drawn: $svg"
}
