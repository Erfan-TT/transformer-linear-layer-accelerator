<div align="center">

# Transformer Linear-Layer Accelerator

**A 64-MAC/cycle INT8 matrix engine for tiny-transformer inference, from C kernel to placed-and-routed silicon in IHP 130 nm**

![SystemVerilog](https://img.shields.io/badge/RTL-SystemVerilog-1f6feb)
![PDK](https://img.shields.io/badge/PDK-IHP%20SG13G2%20130nm-2f9e5b)
![fmax](https://img.shields.io/badge/f__max-154%20MHz-d9822b)
![Verification](https://img.shields.io/badge/verification-bit--exact-8250df)
![Flow](https://img.shields.io/badge/flow-DC%20%E2%86%92%20Innovus%20%E2%86%92%20PrimePower-57606a)

</div>

---

The linear layers of **tinyformer** (Q, K, V and output projections, both
feed-forward layers and the classifier) take **80 %** of its runtime on a
RISC-V core. This accelerator moves that kernel into hardware: a 4 × 4
output-stationary array of Booth/Dadda processing elements, fed from banked
on-chip SRAM, with optional requantization to int8 on the way out. It is
designed as an SoC peripheral (OBI data port, reggen CSRs) and taken through
synthesis, place and route and gate-level power analysis.

Project for the **Integrated Systems Architecture** course (Prof. Masera),
Politecnico di Torino.

<table>
<tr>
<td align="center"><b>154 MHz</b><br><sub>f<sub>max</sub>, slow corner</sub></td>
<td align="center"><b>64</b><br><sub>int8 MACs / cycle</sub></td>
<td align="center"><b>466 ×</b><br><sub>kernel speedup (compute)</sub></td>
<td align="center"><b>5.05 ×</b><br><sub>application speedup (Amdahl, max 5.09 ×)</sub></td>
<td align="center"><b>1,037 / 1,037</b><br><sub>bit-exact model checks</sub></td>
</tr>
</table>

## Architecture

The three SRAM banks sit around the array: **activations** stream in from the
left, **weights and bias** from the top, and **results** leave to the right
through the requantization stage.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="figures/architecture_concept_dark.svg">
    <img src="figures/architecture_concept.svg" alt="Dataflow: three SRAM banks around the 4x4 PE array" width="100%">
  </picture>
</p>

- **4 × 4 output-stationary PE array.** Every cycle, PE (i, j) adds a
  four-term dot product of row i of A and column j of B to its accumulator.
  One START computes a whole 4 × 4 output tile, for K up to 252.
- **Booth / Dadda PEs with carry-save accumulation.** Four radix-4 Booth
  multipliers feed a Dadda tree whose last two rows are the accumulator
  itself (S and C), so no carry propagates around the accumulation loop.
  The Dadda schedule is generated at elaboration time.
- **Skewed columns, one readout adder per row.** Column j starts j cycles
  late, so the columns finish one cycle apart and a single 32-bit hybrid
  adder per row resolves S + C, one column per cycle.
- **Fused requantization.** Optional arithmetic shift (0–31) and int8
  saturation, packing four results per 32-bit word: four times less
  write-back for the Q/K/V projections.
- **Banked local SRAM.** 12 KB in three banks of twelve IHP dual-port macros.
  The 32-bit port A faces the OBI bus; the 128-bit port B feeds the
  datapath at 2 × 128 bit per cycle, so weights stay resident across tiles.
- **Clock-gated datapath.** All 2,372 flip-flops of the compute tree sit
  behind one integrated clock gate that opens only while a tile runs.

Every register on the operand paths is drawn: one input register per row
and per column lane, a register between neighbouring PEs on each activation
row, and a skew chain of 1, 2, 3 and 4 registers on the weight columns, so
column j sees its operands exactly j cycles after column 0.

### Processing element

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="figures/pe_schematic_dark.svg">
    <img src="figures/pe_schematic.svg" alt="PE internal schematic" width="100%">
  </picture>
</p>

Four radix-4 Booth `mul_block`s produce 5 rows each; together with the S and
Carry feedback that is 22 rows, which a Dadda tree (7 levels of full and half
adders, its schedule computed at elaboration) reduces to two. A `load_bias`
mux loads S = bias, C = 0 at the start of a tile. The carry-save pair is only
resolved later, by the per-row hybrid adder during readout.

### Controller

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="figures/controller_fsm_dark.svg">
    <img src="figures/controller_fsm.svg" alt="Controller state machine" width="100%">
  </picture>
</p>

### RTL block diagram

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="figures/block_diagram_dark.svg">
    <img src="figures/block_diagram.svg" alt="RTL block diagram of basil_linear_accel" width="100%">
  </picture>
</p>

| Module | Role |
|---|---|
| [`basil_linear_accel`](rtl/basil_linear_accel.sv) | Top level: CSR slave, OBI slave, SRAM, datapath, clock gate |
| [`controller`](rtl/controller/controller.sv) | Tile FSM: IDLE → BIAS → READ (K/4) → DRAIN → READOUT → WRITE → WRESP |
| [`compute_tree`](rtl/compute_tree/compute_tree.sv) | Input registers, column skew, PE array, readout select |
| [`PE`](rtl/processing_element/rtl/PE/PE.sv) | Booth encoders, partial-product generator, Dadda tree, S/C accumulator |
| [`hyb_adder`](rtl/hybrid-adder/hyb_adder.sv) | 32-bit sparse-tree carry-select adder |
| [`row_requant_array`](rtl/requant_project/row_requant_array.sv) | Per-row S + C resolve, shift, saturate, pack |
| [`sram_wrapper`](rtl/sram_wrapper.sv) | Three banks of 4 × `RM_IHPSG13_2P_256x32`, port arbitration |
| [`linear_obi_to_sram`](rtl/linear_obi_to_mem.sv) | OBI → bank decode, error response on bad addresses |
| [readers / writer](rtl/readers_and_writer/) | Port-B access: activation reader, weight & bias reader, output writer |

### Register map

| Offset | Register | Fields |
|---|---|---|
| `0x00` | CTRL | START · CLEAR · RESET |
| `0x04` | CFG | REQUANT_EN · BIAS_EN |
| `0x08` | STATUS | BUSY · DONE · READY · ERROR |
| `0x0C` | DIMENSION | R, C (= 4) · K (4 … 252, multiple of 4) |
| `0x10`–`0x1C` | SRC_A / SRC_B / DST_C / SRC_BIAS | byte offsets in local SRAM |
| `0x20` | RQ_SHIFT | 0 … 31 |

Generated by reggen from [`data/accel.hjson`](data/accel.hjson), which also
produces the C header for the driver.

## Results

| Metric | Value | Corner / source |
|---|---|---|
| f<sub>max</sub> (synthesis) | **154 MHz** (6.5 ns) | `slow_1p08V_125C` · [`sweep/qor_6.5.rpt`](sweep/qor_6.5.rpt) |
| Implemented clock | 7.0 ns (142.9 MHz), flop-to-flop **+0.015 ns** after P&R | `slow_1p08V_125C` |
| Area, post-synthesis | 1.584 mm² (0.429 mm² logic + 1.155 mm² SRAM) | [`sweep/7.0/area.rpt`](sweep/7.0/area.rpt) |
| Area, post-layout | 1.682 mm² · 309 k NAND2-eq. | `08_export.area.rpt` |
| Cycles per 4 × 4 tile | K/4 + 12 (int32 out) · K/4 + 9 (requant) | RTL simulation |
| Kernel speedup | **466 ×** (976,644 → 2,098 cycles) | tinyformer linear layers |

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="figures/synth_sweep_dark.png">
    <img src="figures/synth_sweep.png" alt="Synthesis area vs clock period" width="58%">
  </picture>
  &nbsp;
  <img src="figures/layout.png" alt="Placed and routed layout" width="60%">
</p>

The sweep's knee sits at 7 ns; below 6.5 ns the SRAM → OBI read path
(5.16 ns macro access) sets a hard floor of 6.23 ns. The layout puts the
twelve macros in four rows with the logic band between the two operand banks.

The full analysis — critical paths, the synthesis knee, clock gating, P&R
timing per stage, open issues and next steps — is in
**[docs/DESIGN_REPORT.md](docs/DESIGN_REPORT.md)**.

## Verification

- **Golden model** ([`model/linear_golden.py`](model/linear_golden.py)), a
  bit-accurate translation of the C kernel, is cross-checked against the
  original C code compiled with gcc: **1,037 / 1,037** cases match, including
  1,000 random cases biased towards overflow and saturation.
- **Self-checking testbench** ([`tb/tb_basil_linear_accel.sv`](tb/tb_basil_linear_accel.sv))
  drives the real CSR and OBI ports: 17 cases, 272 outputs, K = 4 to 252,
  all four modes. It pre-fills C with the inverted expected result, so a
  write that never happens cannot pass. It passes on Verilator; compiled with
  `+define+GATE_LEVEL`, the same testbench drives the netlist in the
  gate-level power flow.
- **Unit testbenches** for the PE, the Dadda tree, the hybrid adder, the
  requant array and the SRAM wrapper.

## Getting started

```bash
make vendor        # fetch the PULP IPs (common_cells, register_interface, obi, ...)
make regs          # CSR block + C header from data/accel.hjson
make model-check   # golden model vs the C kernels (needs gcc)
make sim           # testbench on Verilator (≥ 5.040)
make questa        # same testbench on QuestaSim
```

Back end (Synopsys DC, Cadence Innovus, PrimePower, IHP SG13G2 PDK):

```bash
make synth CLK_PERIOD=7.0              # logic synthesis
bash util/run_sweep.sh                 # clock sweep → sweep/
make pnr-all                           # floorplan → place → CTS → route → optimise → export
make power-postlayout PWR_CLK_PS=7000  # SDF-annotated gate-level power
```

`make help` lists every target.

## Repository layout

```
rtl/                 SystemVerilog sources (top, controller, compute tree, PE, adders, SRAM)
tb/                  testbench and vector generator
model/               Python golden model + C reference cross-check
data/accel.hjson     CSR description
implementation/      Design Compiler, Innovus and PrimePower scripts; IHP tech cells
sweep/               synthesis reports for every clock period (5.0 – 10.0 ns)
docs/                design report
figures/             diagrams, sweep plot, layout
util/                sweep, plotting, layout rendering, speedup and vendoring scripts
```

Third-party IP is fetched by `make vendor` and not stored here: PULP Platform
`common_cells`, `register_interface`, `obi` and `tech_cells_generic`.
