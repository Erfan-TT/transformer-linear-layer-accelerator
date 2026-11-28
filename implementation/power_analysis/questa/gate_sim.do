# Gate-level simulation for power analysis (QuestaSim). Compiles the
# testbench with +define+GATE_LEVEL, the SG13G2 cell models and the netlist,
# runs the full vector set and dumps the DUT's activity to vcd/<top>_*.vcd.
# Launched by run_pwr_flow.sh.

if {![info exists PROJ]}           { set PROJ          [file normalize ../..] }
if {![info exists TOP]} {
  if {[info exists ::env(ACCEL)]} { set TOP $::env(ACCEL) } else { set TOP basil_linear_accel }
}
if {![info exists TB]}            { set TB            tb_${TOP} }
if {![info exists DUT_INST]}      { set DUT_INST      i_dut }
if {![info exists CLK_PERIOD_PS]} { set CLK_PERIOD_PS 10000 }
if {![info exists EDA_DIR]}       { set EDA_DIR       ${PROJ}/build/gate/sim_questa-modelsim }
if {![info exists VECDIR]}        { set VECDIR        ${PROJ}/vectors/ }
if {![info exists PDK]} {
  if {[info exists ::env(IHP_PDK_ROOT)]} {
    set PDK $::env(IHP_PDK_ROOT)
  } else {
    set PDK /oss-tools/pdk/ihp-sg13g2
  }
}
set HERE [pwd]

if {![info exists POSTLAYOUT]} { set POSTLAYOUT 0 }
if {$POSTLAYOUT} {
  set NETLIST  ${PROJ}/implementation/innovus/artefacts/export/${TOP}_pnr.v
  set SDF      ${PROJ}/implementation/innovus/artefacts/export/${TOP}_pnr.sdf
  set VCD_NAME ${TOP}_pnr.vcd
} else {
  set NETLIST  ${PROJ}/implementation/design_compiler/netlist/${TOP}.v
  set SDF      ${PROJ}/implementation/design_compiler/netlist/${TOP}.sdf
  set VCD_NAME ${TOP}_syn.vcd
}
set CELLS    ${PDK}/libs.ref/sg13g2_stdcell/verilog/sg13g2_stdcell.v
set UDPS     ${PDK}/libs.ref/sg13g2_stdcell/verilog/sg13g2_udp.v
set TB_TCL   ${EDA_DIR}/edalize_build_rtl.tcl

foreach f [list $NETLIST $SDF $CELLS $UDPS $TB_TCL] {
  if {![file exists $f]} {
    echo "ERROR: missing $f"
    if {$f eq $NETLIST || $f eq $SDF} {
      if {$POSTLAYOUT} {
        echo "  -> run `make pnr-all` first (POSTLAYOUT is set)"
      } else {
        echo "  -> run `make synth` first"
      }
    }
    if {$f eq $CELLS}  { echo "  -> set IHP_PDK_ROOT" }
    if {$f eq $TB_TCL} { echo "  -> run `make power-sim` once: it writes the testbench compile script" }
    quit -f
  }
}

cd $EDA_DIR
file delete -force work
vlib work

# Reuse FuseSoC's sim_questa compile commands, with GATE_LEVEL defined.
echo "### compiling the testbench (FuseSoC's sim_questa file list)"
set fh [open $TB_TCL r]
foreach line [split [read $fh] "\n"] {
  if {[regexp {^\s*vlog\s} $line]} {
    eval $line +define+GATE_LEVEL
  }
}
close $fh

echo "### compiling SG13G2 cell models"
vlog -work work -quiet -timescale 1ns/1ps $UDPS
vlog -work work -quiet -timescale 1ns/1ps $CELLS

echo "### compiling the netlist: $NETLIST"
vlog -work work -quiet -timescale 1ns/1ps -suppress 2275 $NETLIST

# SDF annotation only post-layout: the post-synthesis run is zero-delay.
if {![info exists USE_SDF]} { set USE_SDF $POSTLAYOUT }

set sdf_args {}
if {$USE_SDF} {
  set sdf_args [list -sdftyp /${TB}/${DUT_INST}=${SDF} -sdfnoerror]
  echo "### SDF: annotating ${SDF}"
} else {
  echo "### SDF: NOT annotated (zero delay) -- glitch power is not included"
}

echo "### elaborating"
vsim -c -t 1ps \
     {*}$sdf_args \
     +notimingchecks \
     -g/${TB}/ClkPeriodPs=${CLK_PERIOD_PS} \
     +VECDIR=${VECDIR} \
     +VECTORS=${VECDIR}vectors.hex \
     -suppress 3009 \
     work.${TB}

file mkdir ${HERE}/vcd
echo "### recording VCD to vcd/${VCD_NAME}"
vcd file ${HERE}/vcd/${VCD_NAME}
vcd add -r /${TB}/${DUT_INST}/*

run -all

vcd flush
cd $HERE
quit -f
