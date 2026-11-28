#!/bin/bash
# Gate-level power analysis: QuestaSim simulation of the netlist running the
# testbench (writes a VCD), then PrimePower on that activity.
#
#   run_pwr_flow.sh [--postlayout] [--clk-ps N] [--sim-only | --skip-sim]
#
#   default       post-synthesis netlist, zero-delay simulation
#   --postlayout  Innovus netlist + SDF + SPEF
#
# Environment: ACCEL, TB, CORE, PWR_CORNER, IHP_PDK_ROOT, VECDIR.
# Called by `make power`, `make power-postlayout` and friends.
set -euo pipefail

SKIP_SIM=0
SIM_ONLY=0
POSTLAYOUT=0
CLK_PS=
TOP_MODULE=${ACCEL:-basil_linear_accel}
TB=${TB:-tb_${TOP_MODULE}}
CORE=${CORE:-isa:accel:${TOP_MODULE}}
PWR_CORNER=${PWR_CORNER:-typ_1p20V_25C}
export IHP_PDK_ROOT=${IHP_PDK_ROOT:-/oss-tools/pdk/ihp-sg13g2}
DUT_INST=i_dut

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-sim)   SKIP_SIM=1; shift ;;
    --sim-only)   SIM_ONLY=1; shift ;;
    --postlayout) POSTLAYOUT=1; shift ;;
    --clk-ps)   CLK_PS="$2"; shift 2 ;;
    --top)      TOP_MODULE="$2"; shift 2 ;;
    *) echo "unknown option: $1"; exit 1 ;;
  esac
done

export FLOW_ROOT=$(cd ../.. && pwd)
PWR_DIR=$FLOW_ROOT/implementation/power_analysis
cd "$PWR_DIR"

if [[ $POSTLAYOUT -eq 1 ]]; then
  EXPORT=$FLOW_ROOT/implementation/innovus/artefacts/export
  NETLIST=$EXPORT/${TOP_MODULE}_pnr.v
  CONSTRAINTS=$EXPORT/${TOP_MODULE}_pnr.sdc
  SPEF_FILE=$EXPORT/${TOP_MODULE}_pnr.spef
  VCD_FILE=$PWR_DIR/vcd/${TOP_MODULE}_pnr.vcd
  RPT=${TOP_MODULE}_pnr
  BUILD_HINT="run 'make pnr-all' first"
else
  NETLIST=$FLOW_ROOT/implementation/design_compiler/netlist/${TOP_MODULE}.v
  CONSTRAINTS=$FLOW_ROOT/implementation/design_compiler/netlist/${TOP_MODULE}.sdc
  SPEF_FILE=""
  VCD_FILE=$PWR_DIR/vcd/${TOP_MODULE}_syn.vcd
  RPT=${TOP_MODULE}
  BUILD_HINT="run 'make synth' first"
fi

STRIP_PATH=${TB}/${DUT_INST}

if [[ ! -f "$NETLIST" ]]; then
  echo "ERROR: no netlist at $NETLIST"
  echo "       $BUILD_HINT"
  exit 1
fi

# Clock period: from --clk-ps, else from the netlist SDC.
if [[ -z "$CLK_PS" ]]; then
  CLK_NS=$(grep -m1 -o 'create_clock.*-period *[0-9.]*' "$CONSTRAINTS" 2>/dev/null \
           | grep -o '[0-9.]*$' || true)
  [[ -n "$CLK_NS" ]] || { echo "ERROR: no create_clock -period in $CONSTRAINTS"; exit 1; }
  CLK_PS=$(awk -v ns="$CLK_NS" 'BEGIN { printf "%d", ns * 1000 + 0.5 }')
  echo "    clock period from $(basename "$CONSTRAINTS"): ${CLK_NS} ns"
fi

if [[ $SKIP_SIM -eq 0 ]]; then
  echo "### [1/2] gate-level simulation at ${CLK_PS} ps clock period"
  command -v vsim >/dev/null || { echo "ERROR: vsim not on PATH"; exit 1; }
  command -v fusesoc >/dev/null || { echo "ERROR: fusesoc not on PATH"; exit 1; }
  EDA_DIR=$FLOW_ROOT/build/gate/sim_questa-modelsim
  (cd "$FLOW_ROOT" && fusesoc --cores-root . run --setup --build-root build/gate \
     --target sim_questa "$CORE") > "$PWR_DIR/fusesoc_setup.log" 2>&1 \
    || { echo "ERROR: fusesoc setup failed -- read $PWR_DIR/fusesoc_setup.log"; exit 1; }
  rm -f "$VCD_FILE"
  vsim -c -do "set PROJ $FLOW_ROOT; set EDA_DIR $EDA_DIR; set TOP $TOP_MODULE; \
               set TB $TB; set DUT_INST $DUT_INST; set VECDIR ${VECDIR:-$FLOW_ROOT/vectors}/; \
               set POSTLAYOUT ${POSTLAYOUT}; set CLK_PERIOD_PS ${CLK_PS}; \
               do questa/gate_sim.do"
else
  echo "### [1/2] skipped, reusing $VCD_FILE"
fi

[[ -f "$VCD_FILE" ]] || { echo "ERROR: no VCD at $VCD_FILE"; exit 1; }
echo "    VCD: $(du -h "$VCD_FILE" | cut -f1)"
[[ $SIM_ONLY -eq 0 ]] || { echo "### done (--sim-only)"; exit 0; }

# PrimePower needs libodbc.so.2; borrow the copy shipped with VCS if the
# system has none.
ODBC_SRC=/eda/synopsys/2021-22/RHELx86/VCS_2021.09-SP1/doc/UserGuide/python3.6.1_smartsearch/lib/libodbc.so.2
if ! ldconfig -p 2>/dev/null | grep -q 'libodbc\.so\.2'; then
  if [[ -f "$ODBC_SRC" ]]; then
    mkdir -p "$HOME/.local/eda-libs"
    ln -sf "$ODBC_SRC" "$HOME/.local/eda-libs/libodbc.so.2"
    export LD_LIBRARY_PATH="$HOME/.local/eda-libs${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    echo "    (using libodbc.so.2 shim from the VCS install)"
  fi
fi

# Standard-cell .db for the power corner (compiled once, cached).
LIB_DIR=$IHP_PDK_ROOT/libs.ref/sg13g2_stdcell/lib
PWR_DB=$FLOW_ROOT/implementation/design_compiler/db/sg13g2_stdcell_${PWR_CORNER}.db
if [[ ! -f "$PWR_DB" ]]; then
  echo "### compiling the ${PWR_CORNER} Liberty to a .db (once, cached)"
  command -v lc_shell >/dev/null || { echo "ERROR: lc_shell not on PATH"; exit 1; }
  mkdir -p "$(dirname "$PWR_DB")"
  lc_shell -x "read_lib $LIB_DIR/sg13g2_stdcell_${PWR_CORNER}.lib; \
               write_lib sg13g2_stdcell_${PWR_CORNER} -format db -output $PWR_DB; quit" \
    > "$PWR_DIR/lc_shell.log" 2>&1
  [[ -f "$PWR_DB" ]] || { echo "ERROR: lc_shell wrote no $PWR_DB -- read $PWR_DIR/lc_shell.log"; exit 1; }
fi

# The SRAM macros, same corner, same cache (scripts/set_libs.tcl links them).
# Their fast corner is -55 C rather than -40 C; slow and typ match the cells.
SRAM_MACROS=${SRAM_MACROS:-RM_IHPSG13_2P_256x32_c2_bm_bist}
SRAM_CORNER=$PWR_CORNER
[[ $SRAM_CORNER == fast_1p32V_m40C ]] && SRAM_CORNER=fast_1p32V_m55C
for m in $SRAM_MACROS; do
  SRAM_DB=$FLOW_ROOT/implementation/design_compiler/db/${m}_${PWR_CORNER}.db
  SRAM_LIB=$IHP_PDK_ROOT/libs.ref/sg13g2_sram/lib/${m}_${SRAM_CORNER}.lib
  if [[ ! -f "$SRAM_DB" ]]; then
    echo "### compiling $(basename "$SRAM_LIB") to a .db (once, cached)"
    command -v lc_shell >/dev/null || { echo "ERROR: lc_shell not on PATH"; exit 1; }
    [[ -f "$SRAM_LIB" ]] || { echo "ERROR: no $SRAM_LIB -- check IHP_PDK_ROOT"; exit 1; }
    mkdir -p "$(dirname "$SRAM_DB")"
    lc_shell -x "read_lib $SRAM_LIB; \
                 write_lib ${m}_${SRAM_CORNER} -format db -output $SRAM_DB; quit" \
      > "$PWR_DIR/lc_shell_${m}.log" 2>&1
    [[ -f "$SRAM_DB" ]] || { echo "ERROR: lc_shell wrote no $SRAM_DB -- read $PWR_DIR/lc_shell_${m}.log"; exit 1; }
  fi
done

echo "### [2/2] PrimePower"
rm -f "$PWR_DIR/reports/${RPT}_power.rpt"
if command -v pwr_shell >/dev/null; then
  SHELL_BIN=pwr_shell
elif command -v pt_shell >/dev/null; then
  SHELL_BIN=pt_shell
else
  echo "ERROR: neither pwr_shell nor pt_shell on PATH"
  exit 1
fi

$SHELL_BIN \
  -x "set FLOW_ROOT $FLOW_ROOT; \
      set VCD_FILE $VCD_FILE; \
      set NETLIST $NETLIST; \
      set CONSTRAINTS $CONSTRAINTS; \
      set SPEF_FILE \"$SPEF_FILE\"; \
      set TOP_MODULE $TOP_MODULE; \
      set PWR_CORNER $PWR_CORNER; \
      set PWR_DB $PWR_DB; \
      set RPT $RPT; \
      set STRIP_PATH $STRIP_PATH" \
  -file scripts/pwr_script.tcl \
  -output_log_file ${SHELL_BIN}_${RPT}.log

if [[ ! -f "$PWR_DIR/reports/${RPT}_power.rpt" ]]; then
  echo "ERROR: PrimePower wrote no ${RPT}_power.rpt -- read ${SHELL_BIN}_${RPT}.log"
  exit 1
fi

echo "### done -- reports in $PWR_DIR/reports/"
