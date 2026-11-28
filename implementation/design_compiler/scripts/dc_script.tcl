# Logic synthesis of basil_linear_accel with Design Compiler (IHP SG13G2).
#
#   libraries -> read + elaborate -> link SRAM macros -> constraints
#   -> compile_ultra -gate_clock -> reports -> netlist / SDF / SDC export
#
# Driven by `make synth`; settings come from the environment: ACCEL,
# CLK_PERIOD, SG13G2_CORNER, WIRE_LOAD_MODEL, IHP_PDK_ROOT.

proc die {msg} {
  puts "ERROR: $msg"
  exit 1
}

if {![info exists TOP_MODULE]} {
  if {[info exists ::env(ACCEL)]} {
    set TOP_MODULE [string trim $::env(ACCEL)]
  } else {
    set TOP_MODULE basil_linear_accel
  }
}
if {![info exists SCRIPT_DIR]}  { set SCRIPT_DIR  scripts }
if {![info exists REPORT_DIR]}  { set REPORT_DIR  reports }
if {![info exists NETLIST_DIR]} { set NETLIST_DIR ${REPORT_DIR}/../netlist }

sh mkdir -p ${REPORT_DIR} ${NETLIST_DIR} work

# --- Libraries ----------------------------------------------------------------

remove_design -all

if {[info exists ::env(IHP_PDK_ROOT)]} {
  set PDK [string trim $::env(IHP_PDK_ROOT)]
} else {
  set PDK /oss-tools/pdk/ihp-sg13g2
}
set PDK_LIB ${PDK}/libs.ref

if {[info exists ::env(SG13G2_CORNER)]} {
  set CORNER [string trim $::env(SG13G2_CORNER)]
} else {
  set CORNER slow_1p08V_125C
}
set STDCELL_LIB sg13g2_stdcell_${CORNER}

set DB_DIR ${SCRIPT_DIR}/../db
sh mkdir -p ${DB_DIR}

# The PDK ships Liberty only: compile each .lib to .db once and cache it.
proc ensure_db {lib_name lib_path db_dir} {
  set db ${db_dir}/${lib_name}.db
  if {[file exists $db]} {
    puts "libraries: using cached $db"
    return $db
  }
  if {![file exists $lib_path]} {
    die "cannot find $lib_path -- is IHP_PDK_ROOT set correctly?"
  }
  puts "libraries: compiling $lib_path -> $db (needs a Library Compiler licence)"
  if {[catch {enable_write_lib_mode} msg]} {
    puts "libraries: enable_write_lib_mode said: $msg"
  }
  read_lib $lib_path
  write_lib $lib_name -format db -output $db
  if {![file exists $db]} {
    die "failed to write $db.\n\
         Compile it outside dc_shell instead:\n\
         lc_shell -x \"read_lib $lib_path; write_lib $lib_name -format db -output $db; quit\""
  }
  return $db
}

set STDCELL_DB [ensure_db ${STDCELL_LIB} \
                          ${PDK_LIB}/sg13g2_stdcell/lib/${STDCELL_LIB}.lib \
                          ${DB_DIR}]

# --- SRAM macros ----------------------------------------------------------
# rtl/sram_bank.sv instantiates the PDK macro by name: 3 banks x 4 lanes =
# 12 instances of RM_IHPSG13_2P_256x32_c2_bm_bist (dual port, 256 x 32,
# bit mask). The `synth' target of accel.core does NOT compile
# rtl/tb/sram_macro_model.sv, so after elaboration the macro is an empty
# reference, and `link' resolves it from the .db below: a black box with
# the macro's timing (read 5.3 ns clock-to-DOUT at slow!), its area, and its
# pins. It lands on the "macro" line of report_area.
# link_library only, never target_library: the tool must use the memory
# the RTL asked for, not invent memories of its own.
# The corner has to be the standard cells' corner. The SRAM Liberty uses the
# same names for slow and typ, but its fast corner is characterised at
# -55 C, not -40 C, so fast maps to the nearest file there is.
set SRAM_MACROS {RM_IHPSG13_2P_256x32_c2_bm_bist}
set SRAM_COUNT  12  ;# expected instances, checked after link

proc sram_corner {corner} {
  if {$corner eq "fast_1p32V_m40C"} { return fast_1p32V_m55C }
  return $corner
}

set MACRO_DBS [list]
foreach m $SRAM_MACROS {
  set lib_name ${m}_[sram_corner $CORNER]
  lappend MACRO_DBS [ensure_db ${lib_name} \
                               ${PDK_LIB}/sg13g2_sram/lib/${lib_name}.lib \
                               ${DB_DIR}]
}

set search_path [concat [list . ${DB_DIR} \
                              /eda/synopsys/2021-22/RHELx86/SYN_2021.06-SP4/libraries/syn ] \
                        $search_path]

set target_library    [list ${STDCELL_DB}]
set link_library      [concat [list "*" ${STDCELL_DB} "dw_foundation.sldb"] ${MACRO_DBS}]
set synthetic_library [list "dw_foundation.sldb"]

if {[llength $target_library] == 0} {
  die "target_library is empty -- dc_shell would silently synthesise to gtech"
}

puts "technology: IHP SG13G2, corner ${CORNER}"

set power_preserve_rtl_hier_names true

# --- Read, elaborate, link -----------------------------------------------------

define_design_lib WORK -path ./work

if {[info exists READ_SOURCES]} {
  source ${READ_SOURCES}.tcl
} else {
  source ${SCRIPT_DIR}/analyze_sources.tcl
}

elaborate ${TOP_MODULE}
uniquify
link

# Every SRAM must be a linked macro. If the .db is missing from
# link_library, DC keeps going with unresolved black boxes: no timing
# through the memories, no macro area, and a netlist Innovus cannot place.
foreach m $SRAM_MACROS {
  set n [sizeof_collection [get_cells -hierarchical -quiet -filter "ref_name == $m"]]
  if {$n != $SRAM_COUNT} {
    die "found $n instances of $m, expected $SRAM_COUNT -- check MACRO_DBS and the link log"
  }
  if {[sizeof_collection [get_lib_cells -quiet */$m]] == 0} {
    die "$m is instantiated but not in any linked library -- check MACRO_DBS"
  }
  puts "macros: $n x $m linked"
}

source ${SCRIPT_DIR}/set_constraints.tcl

# --- Wire-load model -------------------------------------------------------
# Before placement DC guesses every net's wire from a wire-load model, and by
# default the library picks the model from the design's total cell area
# (wire_load_selection "4_metls_routing"). The 12 SRAM macros alone are
# 1.16 mm2, so the whole design lands in the largest bracket, "500k", and in
# mode `top' (compile_ultra ungroups everything anyway) every net gets it:
#     500k   fanout 1: 0.38 pF   fanout 5: 2.29 pF   (a nand2 input: 0.005 pF)
# Every gate then took 7-10 ns instead of ~0.2 ns and the first run reported
# a 230 ns critical path, 23k max-transition violations, 245k um2 of buffers
# and 70 mW of fake clock-net power. The macros are hard blocks and add no
# wire to the logic, so choose the model by hand from what the logic needs:
#     10k    fanout 1: 0.004 pF  fanout 5: 0.027 pF  fanout 20: 0.11 pF
# which is the right order for nets inside a few-hundred-um logic band.
# Override with  make synth WIRE_LOAD_MODEL=30k  for more margin; the real
# answer is the post-route timing in Innovus.
if {[info exists ::env(WIRE_LOAD_MODEL)] && [string trim $::env(WIRE_LOAD_MODEL)] ne ""} {
  set WIRE_LOAD_MODEL [string trim $::env(WIRE_LOAD_MODEL)]
} else {
  set WIRE_LOAD_MODEL 10k
}
set auto_wire_load_selection false
set_wire_load_mode  top
set_wire_load_model -name ${WIRE_LOAD_MODEL} -library ${STDCELL_LIB}
puts "wire load: model ${WIRE_LOAD_MODEL} (mode top), automatic selection off"

report_clocks > ${REPORT_DIR}/clocks.rpt

# --- Compile and report ---------------------------------------------------------
compile_ultra -gate_clock

report_timing -nosplit                  > ${REPORT_DIR}/timing.rpt
report_timing -nosplit -max_paths 10    > ${REPORT_DIR}/timing_top10.rpt
report_area   -hierarchy -nosplit       > ${REPORT_DIR}/area.rpt
report_power  -nosplit                  > ${REPORT_DIR}/power_estimate.rpt
report_qor                              > ${REPORT_DIR}/qor.rpt
report_resources -hierarchy             > ${REPORT_DIR}/resources.rpt
report_reference -hierarchy             > ${REPORT_DIR}/reference.rpt

# Clock gating coverage, and the nets behind DC's power estimate.
report_clock_gating -nosplit > ${REPORT_DIR}/clock_gating.rpt
report_power -net -nosplit -nworst 20 -sort_mode net_switching_power > ${REPORT_DIR}/power_nets.rpt

# --- Netlist export -------------------------------------------------------------
ungroup -all -flatten

change_names -hierarchy -rules verilog

write -f verilog -hierarchy -output ${NETLIST_DIR}/${TOP_MODULE}.v
write_sdf                           ${NETLIST_DIR}/${TOP_MODULE}.sdf
write_sdc                           ${NETLIST_DIR}/${TOP_MODULE}.sdc
write -f ddc -hierarchy -output     ${NETLIST_DIR}/${TOP_MODULE}.ddc

puts "synthesis done: netlist in ${NETLIST_DIR}, reports in ${REPORT_DIR}"
