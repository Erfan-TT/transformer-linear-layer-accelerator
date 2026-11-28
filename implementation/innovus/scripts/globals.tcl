# Shared settings for the Innovus flow: design and PDK paths, the SRAM macro
# views, cell lists, power-grid geometry and floorplan parameters.
# Sourced first by run_pnr_flow.tcl and run_pnr_opt.tcl.

global design

# --- Design and inputs ----------------------------------------------------------

if {[info exists ::env(ACCEL)]} {
  set design(TOPLEVEL) [string trim $::env(ACCEL)]
} else {
  set design(TOPLEVEL) basil_linear_accel
}

# The project root, two levels up from implementation/innovus/.
if {[info exists ::env(PROJ_ROOT)]} {
  set design(PROJ_ROOT) [string trim $::env(PROJ_ROOT)]
} else {
  set design(PROJ_ROOT) [file normalize ../..]
}

set design(SYN_DIR)     $design(PROJ_ROOT)/implementation/design_compiler
set design(netlist)     $design(SYN_DIR)/netlist/$design(TOPLEVEL).v
set design(default_sdc) $design(SYN_DIR)/netlist/$design(TOPLEVEL).sdc

if {[info exists ::env(IHP_PDK_ROOT)]} {
  set design(PDK) [string trim $::env(IHP_PDK_ROOT)]
} else {
  set design(PDK) /oss-tools/pdk/ihp-sg13g2
}
set design(PDK_LIB) $design(PDK)/libs.ref

if {![file isdirectory $design(PDK_LIB)]} {
  error "cannot find $design(PDK_LIB) -- set IHP_PDK_ROOT to the PDK"
}

if {[info exists ::env(SG13G2_CORNER)]} {
  set design(CORNER) [string trim $::env(SG13G2_CORNER)]
} else {
  set design(CORNER) slow_1p08V_125C
}

set design(LIB_DIR)  $design(PDK_LIB)/sg13g2_stdcell/lib
set design(lib_slow) $design(LIB_DIR)/sg13g2_stdcell_slow_1p08V_125C.lib
set design(lib_typ)  $design(LIB_DIR)/sg13g2_stdcell_typ_1p20V_25C.lib
set design(lib_fast) $design(LIB_DIR)/sg13g2_stdcell_fast_1p32V_m40C.lib

# Operating conditions {voltage temperature} for the three corners.

set design(opcond_slow) {1.08 125}
set design(opcond_typ)  {1.20  25}
set design(opcond_fast) {1.32 -40}

set design(mmmc_view_file) [file normalize [file dirname [info script]]/mmmc.view]

set design(ALL_LEFS) {}
lappend design(ALL_LEFS) $design(PDK_LIB)/sg13g2_stdcell/lef/sg13g2_tech.lef
lappend design(ALL_LEFS) $design(PDK_LIB)/sg13g2_stdcell/lef/sg13g2_stdcell.lef

set design(ALL_GDS) {}
lappend design(ALL_GDS) $design(PDK_LIB)/sg13g2_stdcell/gds/sg13g2_stdcell.gds

# --- physical: the SRAM macros ------------------------------------------
# rtl/sram_bank.sv instantiates RM_IHPSG13_2P_256x32_c2_bm_bist directly:
# 3 banks x 4 lanes = 12 instances. Three views of it, all three needed:
#   LEF      outline, pins, blockages        -> placement and routing
#   Liberty  timing, per corner              -> mmmc.view
#   GDS      the layout                      -> write_stream -merge
# What the LEF says (and the floorplan is built around):
#   SIZE 702.83 x 136.97 um, CLASS BLOCK, SYMMETRY X Y R90
#   all 372 signal pins on the BOTTOM edge, Metal2, spread over the whole
#     703 um width (data/mask bits) with address/control in the middle
#   supplies VDD!, VSS!, VDDARRAY! as vertical Metal4 straps; obstructions
#     on Metal1..Metal4, so Metal5 and up may cross the macro
# The SRAM Liberty corners are slow_1p08V_125C, typ_1p20V_25C and
# fast_1p32V_m55C -- the fast one is -55 C, the standard cells' is -40 C.
# There is no -40 C file, so the hold view uses the -55 C one: slightly
# faster than the cells around it, i.e. pessimistic for hold.
set design(SRAM_MACROS) {RM_IHPSG13_2P_256x32_c2_bm_bist}
set design(SRAM_COUNT)  12
set design(SRAM_DIR)    $design(PDK_LIB)/sg13g2_sram

set design(lib_sram_slow) {}
set design(lib_sram_typ)  {}
set design(lib_sram_fast) {}
foreach m $design(SRAM_MACROS) {
  lappend design(ALL_LEFS)      $design(SRAM_DIR)/lef/${m}.lef
  lappend design(ALL_GDS)       $design(SRAM_DIR)/gds/${m}.gds
  lappend design(lib_sram_slow) $design(SRAM_DIR)/lib/${m}_slow_1p08V_125C.lib
  lappend design(lib_sram_typ)  $design(SRAM_DIR)/lib/${m}_typ_1p20V_25C.lib
  lappend design(lib_sram_fast) $design(SRAM_DIR)/lib/${m}_fast_1p32V_m55C.lib
}
set design(HAS_MACROS) [expr {[llength $design(SRAM_MACROS)] > 0}]

# The macros' supply pins, and the design net each one joins. VDDARRAY! is
# the bit-cell array supply; this block has a single 1.2 V domain, so it
# goes to VDD with the periphery.
set design(macro_pg_pins) {VDD! VDD  VDDARRAY! VDD  VSS! VSS}

# Single always-on supply domain.
set design(all_power_nets)  {VDD}
set design(all_ground_nets) {VSS}

# --- Cells used by the flow ------------------------------------------------------
set design(fillers)  {sg13g2_fill_8 sg13g2_fill_4 sg13g2_fill_2 sg13g2_fill_1}
set design(decaps)   {sg13g2_decap_8 sg13g2_decap_4}
set design(tie_cells) {sg13g2_tiehi:L_HI sg13g2_tielo:L_LO}
set design(antenna_cell) sg13g2_antennanp

set design(tap_cells) {}

set design(cts_buffers)   {sg13g2_buf_4 sg13g2_buf_8 sg13g2_buf_16}
set design(cts_inverters) {sg13g2_inv_4 sg13g2_inv_8 sg13g2_inv_16}

# --- Routing and power grid -----------------------------------------------------
set design(route_bottom_layer) Metal1
set design(route_top_layer)    Metal5

set design(pg_ring_h_layer)    TopMetal2
set design(pg_ring_v_layer)    TopMetal1
set design(pg_stripe_layer)    Metal4
set design(pg_followpin_layer) Metal1

set design(pg_ring_width)      3.00
set design(pg_ring_spacing)    2.00
set design(pg_stripe_width)    1.00
set design(pg_stripe_spacing)  1.00
set design(pg_stripe_pitch)    50.00

# Horizontal TopMetal2 stripes over the WHOLE core, macros included. They
# are what feeds the SRAMs: the macro supply pins are vertical Metal4
# straps, the Metal4 core stripes cannot run over a macro (it obstructs
# Metal1..Metal4), so a horizontal layer above has to cross the straps and
# drop stacked vias onto them. Over the logic the same stripes tie the
# Metal4 stripe segments together, which the macro rows otherwise cut into
# pieces. Width and spacing are the ring's, which are DRC clean on this
# layer. The pitch is what matters for the macros: a VDD and a VSS stripe
# every 40 um puts at least three pairs across each 137 um tall macro, and
# one inside every strap -- the shortest, VDD! at the macro's bottom, is
# 47 um long.
set design(pg_hstripe_layer)   TopMetal2
set design(pg_hstripe_width)   3.00
set design(pg_hstripe_spacing) 2.00
set design(pg_hstripe_pitch)   40.00

# --- Floorplan --------------------------------------------------------------------
# With the SRAMs in, utilisation is measured on the area the macros leave
# free: the die is sized by the macro arrangement (see macro_plan.tcl) plus
# a logic band tall enough for the standard cells at this density.
if {[info exists ::env(PNR_UTIL)]}   { set design(util)   [string trim $::env(PNR_UTIL)] }   else { set design(util)   0.60 }
# Only used when there are no macros (create_floorplan -core_density_size).
if {[info exists ::env(PNR_ASPECT)]} { set design(aspect) [string trim $::env(PNR_ASPECT)] } else { set design(aspect) 1.00 }

# Macro arrangement, in microns (scripts/macro_plan.tcl draws it):
#   sram_cols    macros side by side per row. 3 -> two rows above the logic
#                band and two below, a 2290 x ~950 um core (for 0.4 mm2 of
#                standard cells); 2 -> three rows each side, a squarer
#                1536 x ~1470 um core with one more row of macros to route
#                past. Same area either way, about 2.2 mm2.
#   channel      gap between two macro rows: the outer row's pins face the
#                inner row's back, and every one of its signals escapes
#                through here, then down a column gap to the logic.
#   gap_side     core edge to the first / last macro column
#   gap_mid      between macro columns -- the vertical routing paths from
#                the outer rows to the logic band
#   halo         placement keep-out around every macro
#   min_logic_h  floor for the logic band height
if {[info exists ::env(PNR_SRAM_COLS)]} { set design(fp_cols) [string trim $::env(PNR_SRAM_COLS)] } else { set design(fp_cols) 3 }
set design(fp_channel)     50.0
set design(fp_gap_side)    40.0
set design(fp_gap_mid)     50.0
set design(fp_halo)         5.0
set design(fp_min_logic_h) 120.0
# The macro footprint, from the LEF. floorplan.tcl reads the real numbers
# from the loaded library and stops if they disagree.
set design(sram_w)        702.83
set design(sram_h)        136.97
# Row height and site width of CoreSite (sg13g2_tech.lef). Macro positions
# are snapped to them so the macro edges line up with the rows.
set design(row_h)           3.78
set design(site_w)          0.48

set design(core_to_die) [expr {2 * ($design(pg_ring_width) + $design(pg_ring_spacing)) + 5.0}]

set design(site) CoreSite

# --- Clock tree targets (ns) -----------------------------------------------------
set design(cts_target_skew)      0.10
set design(cts_target_max_trans) 0.40

# --- Output directories ---------------------------------------------------------
set design(REPORT_DIR) artefacts/reports
set design(DB_DIR)     artefacts/db
set design(EXPORT_DIR) artefacts/export
set design(METRIC_DIR) artefacts/metrics
