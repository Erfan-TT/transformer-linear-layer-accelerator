# Transformer linear-layer accelerator: build, verification and back-end flow.
#
#   make vendor regs     fetch the PULP IPs, generate the CSR block
#   make model-check     golden model vs the C kernels
#   make sim / questa    self-checking testbench (Verilator / QuestaSim)
#   make synth / pnr-all / power
#
# Requirements: python 3 with fusesoc and reggen's packages (hjson, mako),
# verilator 5, and (for `questa`) vsim on PATH. Synthesis, place and route
# and power need Synopsys Design Compiler, Cadence Innovus, PrimePower and
# the IHP SG13G2 PDK.

ROOT      := $(realpath .)
VENDOR    := vendor/pulp_platform

# --- Design -----------------------------------------------------------------
# ACCEL must match the top module, `name:` in data/accel.hjson and the
# toplevels in accel.core.
ACCEL      ?= basil_linear_accel
TB         ?= tb_$(ACCEL)
CORE       ?= isa:accel:$(ACCEL)
# Register description, and the testbench-facing vector directory.
REGS_HJSON ?= data/accel.hjson
VECDIR     ?= vectors

# --- Flow settings ---------------------------------------------------------
# Clock period in ns. util/run_sweep.sh sweeps it; the design closes down to
# 6.5 ns at the slow corner and is implemented at 7.0 ns.
CLK_PERIOD    ?= 10.0
# Sign-off corner for synthesis and P&R; power runs at the typical corner.
SG13G2_CORNER ?= slow_1p08V_125C
# Synthesis wire-load model (dc_script.tcl). The library would pick "500k"
# from the total area, macros included, and inflate every net; 10k matches the
# logic. Try 30k for margin.
WIRE_LOAD_MODEL ?= 10k
PWR_CORNER    ?= typ_1p20V_25C
IHP_PDK_ROOT  ?= /oss-tools/pdk/ihp-sg13g2
# P&R: target standard-cell density, 0..1 (with SRAMs: in the logic band)
PNR_UTIL      ?= 0.60
# core aspect ratio (width / height), only used without SRAM macros
PNR_ASPECT    ?= 1.00
# SRAM macros per row: 3 -> 2 rows above and below the logic, wide die;
# 2 -> 3 rows each side, squarer (implementation/innovus/scripts/macro_plan.tcl)
PNR_SRAM_COLS ?= 3
# Power-analysis clock in ps (defaults to the period in the SDC)
PWR_CLK_PS    ?=

SYNDIR    := implementation/design_compiler
PNRDIR    := implementation/innovus
PWRDIR    := implementation/power_analysis
BUILD     := build

PYTHON    ?= python3
FUSESOC   ?= fusesoc
REGTOOL   ?= $(VENDOR)/register_interface/vendor/lowrisc_opentitan/util/regtool.py

FUSESOC_FLAGS := --cores-root .

VERILATOR_ENV := $(if $(CONDA_PREFIX),CPLUS_INCLUDE_PATH=$(CONDA_PREFIX)/include$(if $(CPLUS_INCLUDE_PATH),:$(CPLUS_INCLUDE_PATH)))

.PHONY: help
help:
	@echo "Transformer linear-layer accelerator ($(ACCEL))"
	@echo ""
	@echo "  make vendor        fetch the pulp IPs into vendor/ (util/vendor.py)"
	@echo "  make regs          generate the CSR block from $(REGS_HJSON) (reggen)"
	@echo "  make vectors       golden-model vectors -> $(VECDIR)/"
	@echo "  make model-check   golden model vs the original C kernels (gcc, bit-exact)"
	@echo "  make sim           simulate on Verilator via FuseSoC"
	@echo "  make questa        simulate on QuestaSim via FuseSoC (same testbench)"
	@echo "  make lint          Verilator lint of the synthesisable RTL"
	@echo "  make adder-test    unit test of the hybrid adder (Verilator)"
	@echo "  make sram-test     unit test of the SRAM wrapper + readers/writer (Verilator)"
	@echo "  make synth         logic synthesis with Design Compiler via FuseSoC"
	@echo "  make synth-clean   remove synthesis outputs (netlist, reports, work)"
	@echo "  make pnr           place and route with Innovus (batch)"
	@echo "  make pnr-gui       the same scripts with the Innovus GUI open"
	@echo "  make pnr-opt       post-route optimisation + export (2nd Innovus session)"
	@echo "  make pnr-all       make pnr followed by make pnr-opt"
	@echo "  make pnr-clean     remove place-and-route outputs"
	@echo "  make gds           open the layout in KLayout (needs ssh -X)"
	@echo "  make power         gate-level sim + PrimePower switching-activity power"
	@echo "  make power-sim     just the gate-level simulation (writes the VCD)"
	@echo "  make power-postlayout  the same, on the Innovus netlist + SDF + SPEF"
	@echo "  make power-report  just PrimePower, on the post-synthesis VCD already there"
	@echo "  make power-clean   remove VCDs and power reports"
	@echo "  make waves         Verilator run with FST tracing"
	@echo "  make clean         remove build products (keeps vendor/ and generated CSRs)"
	@echo "  make distclean     also remove vendor/ and the generated CSR block"
	@echo ""
	@echo "  vars: ACCEL=$(ACCEL)  TB=$(TB)  CORE=$(CORE)"
	@echo "        VECDIR=$(VECDIR)  REGS_HJSON=$(REGS_HJSON)"
	@echo "        CLK_PERIOD=$(CLK_PERIOD)  WIRE_LOAD_MODEL=$(WIRE_LOAD_MODEL)  SG13G2_CORNER=$(SG13G2_CORNER)  PWR_CORNER=$(PWR_CORNER)"
	@echo "        IHP_PDK_ROOT=$(IHP_PDK_ROOT)"
	@echo "        PNR_UTIL=$(PNR_UTIL)  PNR_ASPECT=$(PNR_ASPECT)  PWR_CLK_PS=$(or $(PWR_CLK_PS),<from the SDC>)"

VENDOR_HJSON := $(wildcard $(VENDOR)/*.vendor.hjson)

.PHONY: vendor
vendor:
	@for f in $(VENDOR_HJSON); do \
	  echo "$(PYTHON) util/vendor.py $$f"; \
	  $(PYTHON) util/vendor.py $$f || exit 1; \
	done

# --- Register block ---------------------------------------------------------
# reggen turns the HJSON register description into the CSR block and the C
# header the software driver includes. Re-run it whenever $(REGS_HJSON) changes.
.PHONY: regs
regs:
	$(PYTHON) $(REGTOOL) -r -t rtl $(REGS_HJSON)
	@mkdir -p sw
	$(PYTHON) $(REGTOOL) -D -o sw/$(ACCEL)_regs.h $(REGS_HJSON)
	@echo "generated rtl/$(ACCEL)_reg_{pkg,top}.sv and sw/$(ACCEL)_regs.h"

# --- Golden model and vectors ------------------------------------------------
# The golden model is the reference; the RTL has to match it bit for bit.
# tb/generate_vectors.py builds the cases, model/linear_golden.py computes
# the expected outputs, and the testbench reads $(VECDIR)/vectors.hex
# (+VECTORS=). tb/cases.txt lists the case names by index.
.PHONY: vectors
vectors:
	PYTHONPATH="$(ROOT)/model:$(PYTHONPATH)" $(PYTHON) tb/generate_vectors.py
	@mkdir -p "$(VECDIR)"
	cp tb/vectors.hex "$(VECDIR)/vectors.hex"

# The golden model against the C kernels it came from (tinyformer's kernels.h,
# copied in model/c_ref/linear_ref.c): compiled with gcc, same cases through
# both, bit-exact or it fails. Needs gcc on PATH.
.PHONY: model-check
model-check:
	$(PYTHON) model/check_model.py

# --- Simulation --------------------------------------------------------------
.PHONY: sim
sim: vectors
	$(VERILATOR_ENV) $(FUSESOC) $(FUSESOC_FLAGS) run --target sim $(CORE) \
	  --run_options="+VECTORS=$(ROOT)/$(VECDIR)/vectors.hex"

.PHONY: questa
questa: vectors
	$(FUSESOC) $(FUSESOC_FLAGS) run --target sim_questa $(CORE) \
	  --vsim_options="+VECTORS=$(ROOT)/$(VECDIR)/vectors.hex"

.PHONY: lint
lint:
	$(VERILATOR_ENV) $(FUSESOC) $(FUSESOC_FLAGS) run --target lint $(CORE)

# Unit test of the hybrid adder alone (random + corner cases against +, both
# RCA_SET configurations). Plain Verilator, not part of accel.core.
ADDER_DIR  := rtl/hybrid-adder
ADDER_SRCS := $(addprefix $(ADDER_DIR)/,hyb_fa.sv RCA.sv pg_elem.sv G.sv PG.sv \
              carry_gen.sv carry_sel_adder.sv sum_gen.sv hyb_adder.sv tb_hyb_adder.sv)

.PHONY: adder-test
adder-test:
	@mkdir -p $(BUILD)
	verilator --binary --timing -Wall -Wno-fatal -Wno-DECLFILENAME \
	  --top-module tb_hyb_adder --Mdir $(BUILD)/adder_test -o tb_hyb_adder $(ADDER_SRCS)
	$(BUILD)/adder_test/tb_hyb_adder

# Unit test of the SRAM wrapper with the readers and the writer (transposes,
# byte enables, conflicts, stalls, range errors). Plain Verilator.
SRAM_SRCS := rtl/BASIL_linear_mem_pkg.sv rtl/tb/sram_macro_model.sv rtl/sram_bank.sv \
             rtl/sram_wrapper.sv $(wildcard rtl/readers_and_writer/*.sv) rtl/tb/tb_sram_wrapper.sv

.PHONY: sram-test
sram-test:
	@mkdir -p $(BUILD)
	verilator --binary --timing -Wall -Wno-fatal -Wno-DECLFILENAME \
	  --top-module tb_sram_wrapper --Mdir $(BUILD)/sram_test -o tb_sram_wrapper $(SRAM_SRCS)
	$(BUILD)/sram_test/tb_sram_wrapper

# --- Synthesis (Design Compiler) ---------------------------------------------
# FuseSoC resolves the source list and launches dc_shell with
# implementation/design_compiler/scripts/dc_script.tcl.
.PHONY: synth
synth:
	@rm -f $(SYNDIR)/netlist/$(ACCEL).v
	ACCEL=$(ACCEL) CLK_PERIOD=$(CLK_PERIOD) WIRE_LOAD_MODEL=$(WIRE_LOAD_MODEL) SG13G2_CORNER=$(SG13G2_CORNER) IHP_PDK_ROOT=$(IHP_PDK_ROOT) \
	  $(FUSESOC) $(FUSESOC_FLAGS) run --target synth $(CORE)
	@test -f $(SYNDIR)/netlist/$(ACCEL).v || { \
	  echo "synthesis produced no netlist -- see $(SYNDIR)/reports/synth.log"; exit 1; }
	@echo "netlist: $(SYNDIR)/netlist/$(ACCEL).v"
	@echo "reports: $(SYNDIR)/reports/ (synth.log is the full dc_shell transcript)"

.PHONY: synth-clean
synth-clean:
	rm -rf $(SYNDIR)/work $(SYNDIR)/reports $(SYNDIR)/netlist $(SYNDIR)/db \
	       $(SYNDIR)/*.log $(SYNDIR)/command.log $(SYNDIR)/default.svf

# --- Place and route (Innovus) -----------------------------------------------
# Two sessions: run_pnr_flow.tcl (floorplan -> route) and run_pnr_opt.tcl
# (post-route optimisation and export). pnr-gui runs the first with the GUI.
PNR_ENV := ACCEL=$(ACCEL) IHP_PDK_ROOT=$(IHP_PDK_ROOT) SG13G2_CORNER=$(SG13G2_CORNER) \
           PNR_UTIL=$(PNR_UTIL) PNR_ASPECT=$(PNR_ASPECT) PNR_SRAM_COLS=$(PNR_SRAM_COLS) \
           PROJ_ROOT=$(ROOT)

.PHONY: pnr
pnr: $(SYNDIR)/netlist/$(ACCEL).v
	@rm -rf $(PNRDIR)/artefacts/db/post_route.db
	-cd $(PNRDIR) && env -u DISPLAY $(PNR_ENV) \
	  innovus -stylus -batch -files scripts/run_pnr_flow.tcl -log artefacts/innovus
	@test -e $(PNRDIR)/artefacts/db/post_route.db || { \
	  echo "place and route did not finish -- see $(PNRDIR)/artefacts/innovus.log"; exit 1; }

.PHONY: pnr-gui
pnr-gui: $(SYNDIR)/netlist/$(ACCEL).v
	cd $(PNRDIR) && $(PNR_ENV) PNR_KEEP_GUI=1 \
	  innovus -stylus -log artefacts/innovus -files scripts/run_pnr_flow.tcl

.PHONY: pnr-opt
pnr-opt:
	@rm -f $(PNRDIR)/artefacts/export/$(ACCEL)_pnr.v
	-cd $(PNRDIR) && env -u DISPLAY $(PNR_ENV) PNR_POST_ROUTE_OPT=1 \
	  innovus -stylus -batch -files scripts/run_pnr_opt.tcl -log artefacts/pnr_opt
	@test -f $(PNRDIR)/artefacts/export/$(ACCEL)_pnr.v || { \
	  echo "post-route optimisation did not finish -- see $(PNRDIR)/artefacts/pnr_opt.log"; exit 1; }

.PHONY: pnr-all
pnr-all: pnr pnr-opt

$(SYNDIR)/netlist/$(ACCEL).v:
	@echo "no netlist yet -- run 'make synth' first"; exit 1

.PHONY: gds
gds: $(PNRDIR)/artefacts/export/$(ACCEL).gds
	@command -v klayout >/dev/null || { \
	  echo "klayout not on PATH"; exit 1; }
	klayout -l $(IHP_PDK_ROOT)/libs.tech/klayout/tech/sg13g2.lyp $<

$(PNRDIR)/artefacts/export/$(ACCEL).gds:
	@echo "no GDS yet -- run 'make pnr-all' first"; exit 1

.PHONY: pnr-clean
pnr-clean:
	rm -rf $(PNRDIR)/artefacts $(PNRDIR)/*.log $(PNRDIR)/*.cmd \
	       $(PNRDIR)/innovus.* $(PNRDIR)/.innovus* $(PNRDIR)/timingReports

# --- Power (QuestaSim + PrimePower) ------------------------------------------
# Gate-level simulation of the netlist records the switching activity (VCD),
# then PrimePower turns it into power. The `report_power` number from
# synthesis uses a guessed activity and is only a rough estimate.
PWR_ENV := ACCEL=$(ACCEL) TB=$(TB) CORE=$(CORE) IHP_PDK_ROOT=$(IHP_PDK_ROOT) \
           PWR_CORNER=$(PWR_CORNER) VECDIR=$(ROOT)/$(VECDIR)
PWR_CLK := $(if $(PWR_CLK_PS),--clk-ps $(PWR_CLK_PS))

.PHONY: power
power: $(SYNDIR)/netlist/$(ACCEL).v vectors
	cd $(PWRDIR) && $(PWR_ENV) bash ./run_pwr_flow.sh $(PWR_CLK)

.PHONY: power-sim
power-sim: $(SYNDIR)/netlist/$(ACCEL).v vectors
	cd $(PWRDIR) && $(PWR_ENV) bash ./run_pwr_flow.sh --sim-only $(PWR_CLK)

.PHONY: power-postlayout
power-postlayout: $(PNRDIR)/artefacts/export/$(ACCEL)_pnr.v vectors
	cd $(PWRDIR) && $(PWR_ENV) bash ./run_pwr_flow.sh --postlayout $(PWR_CLK)

$(PNRDIR)/artefacts/export/$(ACCEL)_pnr.v:
	@echo "no post-layout netlist yet -- run 'make pnr-all' first"; exit 1

.PHONY: power-report
power-report:
	cd $(PWRDIR) && $(PWR_ENV) bash ./run_pwr_flow.sh --skip-sim $(PWR_REPORT_ARGS)

.PHONY: power-clean
power-clean:
	rm -rf $(PWRDIR)/vcd $(PWRDIR)/reports $(PWRDIR)/*.log \
	       $(PWRDIR)/transcript $(PWRDIR)/vsim.wlf $(BUILD)/gate

# --- Housekeeping ------------------------------------------------------------
.PHONY: waves
waves: sim
	@find $(BUILD) -name '*.fst' -print

.PHONY: clean
clean:
	rm -rf $(BUILD) work transcript vsim.wlf *.fst *.vcd
	rm -f $(VECDIR)/*.hex $(VECDIR)/config.txt

.PHONY: distclean
distclean: clean
	rm -rf $(VENDOR)/common_cells $(VENDOR)/tech_cells_generic \
	       $(VENDOR)/register_interface $(VENDOR)/obi
	rm -f rtl/$(ACCEL)_reg_pkg.sv rtl/$(ACCEL)_reg_top.sv sw/$(ACCEL)_regs.h
