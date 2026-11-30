# Design Report — Transformer Linear-Layer Accelerator

This report documents the design, verification and implementation of
`basil_linear_accel`, an int8 linear-layer accelerator for the
**tinyformer** tiny transformer, taken from a profiled C kernel to a placed
and routed block in IHP SG13G2 130 nm.

Every number is reproducible from a file in this repository: `sweep/` for
synthesis, `implementation/innovus/artefacts/reports/` for place and route.
Unless stated otherwise, timing and area are at the **slow** corner,
`slow_1p08V_125C`.

---

## 1. Motivation and scope

### 1.1 The kernel

The accelerator implements the int8 linear layer `k_linear_i8`
(`sw/external/kernels.h` of the software baseline). It computes
`y = x · Wᵀ + bias` with int8 `x` and `W`, an int32 bias and int32 outputs,
and does the actual multiply in `k_matmul_i8_bt`. In **tinyformer** this one
kernel does the Q, K, V and output projections, both feed-forward layers and
the classifier. The accelerator can also apply `k_requant_i8` on the way out,
which is what tinyformer does right after the Q, K and V projections.

### 1.2 Profiling

The software baseline was profiled on a RISC-V core in cycle-accurate
simulation:

| | |
|---|---|
| Share of tinyformer runtime | 80.368 % (976,644 of 1,215,208 cycles) |
| Amdahl ceiling for the application | 5.094 × |
| Other uses | tinydnn uses `k_linear_i8` for its two fully connected layers (3.786 %). Inside tinyformer, Q·Kᵀ is computed by the bias-free `k_matmul_i8_bt` (5 %), which is the same operation with `CFG.BIAS_EN = 0` |

### 1.3 Design decisions

The first estimate assumed a single pipelined MAC producing one output at a
time. The final design differs in three ways.

**Compute.** A 4 × 4 output-stationary array of 16 PEs, each doing four int8
MACs per cycle: 64 MACs per cycle in total. One START computes a whole
4 × 4 output tile.

**Fused requantization.** In tinyformer the Q, K and V projections (three of
the six linear calls in each layer) go straight into `k_requant_i8`, and
FFN 1 does too after a ReLU. With requant in hardware those calls return
int8 and write four times fewer output words, and the unit is small next to
the PE array. The requant unit already has a ReLU input; the CSR map has no
bit for it yet, so it is tied off.

**Local memory.** Instead of fetching operands from system RAM, the OBI port
is a subordinate that opens onto a 12 KB local SRAM, which the CPU (or a DMA)
fills and reads back. Section 1.4 explains why.

### 1.4 Interface split: CSRs for control, OBI for data

Through the CSRs, the driver sets `CFG` (requant enable, bias enable) and
`DIMENSION` (R = C = 4, K a multiple of 4 up to 252), one offset each for A,
B, the bias and C (a 16-bit byte address into the local SRAM), and the
requant shift in `RQ_SHIFT`. It then writes `CTRL.START` and polls
`STATUS.DONE`. `STATUS.ERROR` flags bad dimensions or a bus error.

The OBI port is a window onto three 4 KB SRAM banks: A in bank 0, B and the
bias in bank 1, C in bank 2. Software writes A (transposed), B and the bias
there and reads C back afterwards. The accelerator reads the operands over
its own 128-bit internal ports and never issues an OBI transaction itself.
One invocation covers one 4 × 4 tile: 2K + 4 input words (K for A, K for B,
4 for the bias) and 4 (int8) or 16 (int32) output words.

The split follows from the shape of the kernel at tinyformer's sizes. A tile
is short: at K = 16 the accelerator is busy for 16 cycles (3.4), and the
whole linear workload is 2,098 cycles of compute against 6,388 words of
operands and results (7.1). Moving data is the expensive part. But most of
that data is reused: a layer's weights (2 KB for Q/K/V/O and the FFN of one
layer) fit in bank 1 and can stay there while the activations change, and
each activation tile is used by every column tile of the same rows. A local
memory filled once and read by the array at 2 × 128 bit per cycle exploits
that, compared with pulling every operand over a 32-bit bus for every tile.

### 1.5 Scope

**In hardware:** C (4 × 4) = A (4 × K) · B (K × 4) + bias, with int8
operands, an int32 bias and int32 accumulation, for K a multiple of 4
between 4 and 252. The bias is optional (`CFG.BIAS_EN`), and so is
requantization to int8 (`CFG.REQUANT_EN`): an arithmetic shift by 0–31
followed by saturation.

**In software:** tiling (one START per 4 × 4 tile), padding (K up to a
multiple of 4, rows and columns up to 4; tinyformer's classifier has a
single row), splitting K above 252 and adding the partial int32 sums,
packing the operands (A transposed, so word p is column p of A; B
column-wise, so word p is row p of B, i.e. column p of `W`), and picking the
requant shift for each layer.

---

## 2. Golden model

### 2.1 What it computes

`linear_model` in `model/linear_golden.py` is a direct translation of
`k_linear_i8` (and `k_matmul_i8_bt`, which it calls), with the
`k_requant_i8` step added as an option.

For every output, the model starts from the bias (or zero) and adds the K
products `x[i][p] · w[j][p]`, wrapping the sum to 32 bits after each
addition, exactly like the int32 accumulator in C. If requantization is on,
it then shifts right and clips to int8. `mode` uses the same encoding as the
`CFG` register: bit 0 enables requantization, bit 1 the bias. The model
accepts any shape from 1 to 255 in each dimension.

### 2.2 Number format

| | |
|---|---|
| Inputs | `x` (A) and `W` (B): int8, two's complement, plain integers (scaling is handled in software). Bias: int32, two's complement |
| Internal | Signed 32-bit accumulator wrapping modulo 2³², like `int32_t`. The RTL holds the same sum in carry-save form (S and Carry, 32 bits each) and adds the two only at readout, so the result is identical |
| Output | Without requant: one int32 per output. With requant: one int8 per output, packed four to a 32-bit word (one word per tile row, column j in byte j) |
| Rounding / saturation | The int32 result wraps and is never saturated, as in C. Requant is an arithmetic right shift by `RQ_SHIFT` (0–31) followed by saturation to [−128, 127] |

### 2.3 Validating the model against C

`model/c_ref/linear_ref.c` contains `k_matmul_i8_bt`, `k_linear_i8` and
`k_requant_i8` copied unchanged from the software baseline, plus a small
`main` that reads cases from stdin. `make model-check`
(`model/check_model.py`) compiles it with gcc and compares its results with
the Python model, case by case, on three sets:

- the 17 testbench cases (2.4);
- 20 cases with tinyformer's real layer shapes, each in all four modes:
  8×16→16, 8×16→32, 8×32→16, 1×16→4, and the bias-free 8×8→8 of Q·Kᵀ;
- 1,000 random cases with rows 1–8, n_in 1–255, n_out 1–8, every mode and
  every shift, with a quarter of the operands forced to int8 or int32
  extremes so that overflow and saturation happen often.

**All 1,037 cases match.** To confirm the check can actually catch a
mistake, it was also run against two deliberately wrong models: one that
rounds instead of flooring in the requant fails 256 cases, and one without
the 32-bit wrap fails 305.

### 2.4 Test vectors

`tb/generate_vectors.py` (`make vectors`) generates 17 cases and computes
the expected result of each with `linear_model`. Case names are in
`tb/cases.txt`.

| Cases | What they test |
|---|---|
| 0–1 | Zero activations: bias off, then bias only |
| 2–5 | One non-symmetric 4 × 8 × 4 product in all four modes, so a transposed or swapped lane gives a wrong result |
| 6 | int8 extremes: −128 and 127 in every combination, including −128 · −128 |
| 7 | int32 overflow: biases at INT32_MAX and INT32_MIN, so the sum wraps |
| 8–11 | Requant: saturation with no shift (−129 and 128), negative values under the arithmetic shift (−3 >> 1 = −2), saturation after a shift, and the largest shift, 31 |
| 12–16 | Random full-range operands and biases at K = 64 and K = 252 (the largest K supported), in all four modes and with several shifts |

Every case checks all 16 outputs of the tile: 272 outputs in total, at
K = 4, 8, 64 and 252.

---

## 3. Architecture and verification

### 3.1 Block diagrams

Dataflow view: the three SRAM banks around the PE array, with every pipeline
register: the input stage, one register between neighbouring PEs on each
activation row, and 1 / 2 / 3 / 4 registers on the weight path of columns
0 / 1 / 2 / 3.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../figures/architecture_concept_dark.svg">
  <img src="../figures/architecture_concept.svg" alt="Dataflow">
</picture>

RTL view: the modules of `basil_linear_accel` and how they connect.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../figures/block_diagram_dark.svg">
  <img src="../figures/block_diagram.svg" alt="Block diagram">
</picture>

### 3.2 Microarchitecture

**Memory.** The local SRAM is three banks of 256 × 128 bit. Each bank is
four `RM_IHPSG13_2P_256x32` dual-port macros side by side: twelve macros.
Port A (32 bit) of every bank connects to OBI through `linear_obi_to_sram`.
Port B (128 bit) connects to the datapath: bank 0 to `activation_reader`,
bank 1 to `weight_and_bias_reader`, bank 2 to `output_writer`. One 128-bit
word of A holds four consecutive values of k for all four rows (16 int8);
one word of B does the same for the four columns. The readers handshake with
their bank and split each word into 4 × 4 int8 values.

**Datapath.** All of `compute_tree` runs on a gated clock. The reader
outputs are registered first, which keeps the SRAM access time (over 5 ns)
out of the PE path. Then comes the 4 × 4 output-stationary array: every
cycle, PE (i, j) adds the four-term dot product of row i and column j to its
accumulator, 64 MACs per cycle. Inside a PE, four radix-4 Booth multipliers
feed a Dadda tree whose last two rows are the accumulator itself, kept in
carry-save form (S and Carry), so **the accumulation loop has no carry
propagation in it**.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../figures/pe_schematic_dark.svg">
  <img src="../figures/pe_schematic.svg" alt="PE schematic">
</picture>
 At the start of a tile, `load_bias` sets S to the bias
and Carry to 0.

Column j receives its inputs j cycles after column 0 through a short
register chain, so the columns finish one cycle apart. The readout exploits
that: in readout cycle c, `col_sel = c` sends column c to the four
`row_requant_unit`s. Each one adds S and Carry with a 32-bit hybrid
(carry-select / sparse-tree) adder, optionally shifts and saturates, and
shifts the result into its packing register. After four cycles the packing
registers hold the whole tile.

**Control.** `controller.sv` handles one tile per START:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../figures/controller_fsm_dark.svg">
  <img src="../figures/controller_fsm.svg" alt="Controller FSM">
</picture>

| State | Cycles | What happens |
|---|---|---|
| IDLE | — | On START, check R = C = 4 and K ∈ {4, 8, …, 252}. Bad dimensions set ERROR and DONE |
| BIAS | 1 | Read the bias word (if `BIAS_EN`); `load_bias` follows |
| READ | K/4 | Read one A word and one B word per cycle, only when both readers are ready, so the two streams stay aligned |
| DRAIN | 2 | Wait for the last response and the input register that separates the memory read from the PE logic |
| READOUT | 4 | One column per cycle into the requant units |
| WRITE | 1 or 4 | Requant: one 128-bit word (4 rows × 4 int8). int32: four words, one per row |
| WRESP | 1 | Wait for the last write response, set DONE |

START is a one-cycle pulse from the register block. The readers and the
writer use valid/ready with their SRAM ports. DONE and ERROR stay set until
the next START, CLEAR or RESET. The datapath clock gate is open only while
the controller is busy (or on START and RESET).

**Parallel vs sequential.** The 16 PEs, and the four multipliers in each,
work in parallel. The reduction over K (K/4 cycles), the readout (one column
per cycle) and the int32 write-back (one row per cycle) are sequential.
Inside the accelerator, the bottleneck is the fixed cost of a tile — 12
cycles with int32 outputs, 9 with requant — against K/4 cycles of useful
work: MAC utilisation is 4/16 = 25 % at tinyformer's K = 16 and
63/75 = 84 % at K = 252. Outside the accelerator, the bottleneck is moving
data over OBI: 2K + 4 input words and 4 or 16 output words through a 32-bit
port, against K/4 + 12 cycles of compute.

### 3.3 CSR map

Generated by reggen from `data/accel.hjson`. Control and status only; no
register carries payload.

| offset | name | bits | access | meaning |
|---|---|---|---|---|
| 0x00 | CTRL | [0] START, [1] CLEAR, [2] RESET | WO | START begins one tile (ignored while busy); CLEAR clears DONE and ERROR; RESET returns the FSM to IDLE and clears the status, from any state |
| 0x04 | CFG | [0] REQUANT_EN, [1] BIAS_EN, [2] TRANSPOSE_OUTPUT | WO | Output mode. TRANSPOSE_OUTPUT is reserved (ignored) |
| 0x08 | STATUS | [0] BUSY, [1] DONE, [2] READY, [3] ERROR | RO | BUSY: a tile is running. DONE: last tile finished (sticky). READY = !BUSY. ERROR: bad dimensions or bus error (sticky) |
| 0x0C | DIMENSION | [7:0] R, [15:8] C, [23:16] K | WO | Tile shape. R and C must be 4, K a multiple of 4 from 4 to 252 |
| 0x10 | SRC_A_OFFSET | [15:0] ADDRESS, [17:16] SRAM_ID | WO | Byte address of A in the local SRAM (bank 0, 16-byte aligned); SRAM_ID reserved |
| 0x14 | SRC_B_OFFSET | [15:0] ADDRESS, [17:16] SRAM_ID | WO | Byte address of B (bank 1) |
| 0x18 | DST_C_OFFSET | [15:0] ADDRESS, [17:16] SRAM_ID | WO | Byte address of C (bank 2) |
| 0x1C | SRC_BIAS_OFFSET | [15:0] ADDRESS, [17:16] SRAM_ID | WO | Byte address of the four int32 biases (bank 1) |
| 0x20 | RQ_SHIFT | [7:0] DISTANCE | WO | Requant shift; bits [4:0] used (0 to 31) |

The configuration registers are write-only, so software cannot read its
configuration back; making them `rw` would cost little and help debugging.

### 3.3b Data path

| | |
|---|---|
| Words read over OBI per invocation | 4 (requant, int8) or 16 (int32): the C tile |
| Words written over OBI per invocation | 2K + 4: K words of A, K of B and 4 of bias (if enabled). 36 at K = 16, 508 at K = 252 |
| Payload through CSRs | None. 8 configuration writes and START per tile, then STATUS polls |
| Who issues the OBI transactions | The CPU or a DMA. The accelerator is an OBI **subordinate** and issues none |
| Outstanding transactions | 1. Every request is granted at once and answered in the next cycle, so back-to-back requests run at one word per cycle |
| Completion | Polling `STATUS.DONE` (no interrupt) |

The operands of a linear layer are reused across tiles, so they are worth
keeping in a local memory that the array reads at 2 × 128 bit per cycle —
eight times what a 32-bit OBI manager could fetch. A subordinate port also
needs no bus-manager logic or address generator, which kept this version
small. The price is that the CPU (or a DMA) has to carry every payload word;
removing that is the first item in 7.2.

### 3.4 Performance in cycles (measured in simulation)

| | |
|---|---|
| Cycles per tile | One item is one 4 × 4 output tile (16 outputs). Busy for **K/4 + 12 cycles** with int32 outputs and **K/4 + 9** with requant: 16 at K = 16, 75 / 72 at K = 252 |
| Fixed overhead per tile | **12 cycles** with int32 outputs (BIAS 1 + DRAIN 2 + READOUT 4 + WRITE 4 + WRESP 1), **9** with requant. START write to DONE readable adds 2 cycles. CSR writes and OBI transfers not included |
| Testbench run | 17 tiles, one per vector case: **448** cycles START → DONE in total, 414 of them busy. The whole simulation including OBI transfers and CSR setup is **7,749** cycles |

Per case (from `make sim`):

| K | mode | busy | START → DONE | OBI load (words) | CSR setup | OBI readback |
|---|---|---|---|---|---|---|
| 4 | int32 | 13 | 15 | 84 (28) | 14 | 48 |
| 4 | requant | 10 | 12 | 48 (16) | 14 | 12 |
| 8 | int32 | 14 | 16 | 108 (36) | 14 | 48 |
| 8 | requant | 11 | 13 | 72 (24) | 14 | 12 |
| 64 | int32 | 28 | 30 | 444 (148) | 14 | 48 |
| 64 | requant | 25 | 27 | 408 (136) | 14 | 12 |
| 252 | int32 | 75 | 77 | 1,572 (524) | 14 | 48 |
| 252 | requant | 72 | 74 | 1,536 (512) | 14 | 12 |

The busy count matches the FSM table in every case. The testbench moves data
slower than the port allows (3 cycles per word instead of 1, one access at a
time), and the load column includes pre-filling C, which only the testbench
needs. Even at one word per cycle, the K = 252 tile needs 508 + 16 words of
transfers against 75 cycles of compute.

### 3.5 Reused IP and what is custom

- **reggen + `register_interface`** generate the whole CSR block
  (`basil_linear_accel_reg_top`), its package and the C header
  `sw/basil_linear_accel_regs.h`.
- **`tc_clk_gating`** gates the whole `compute_tree`. In synthesis it maps
  to a single `sg13g2_slgcp_1` integrated clock-gating cell through
  `implementation/tech/sg13g2/tc_clk_gating_sg13g2.sv`, avoiding a
  hand-written latch-based gate.
- The memory is the PDK's **IHP SRAM macro**
  (`RM_IHPSG13_2P_256x32_c2_bm_bist`), with a custom behavioural model for
  simulation (`rtl/tb/sram_macro_model.sv`). `linear_obi_to_sram` follows
  the structure of X-HEEP's `obi_to_sram` adapter, extended to three banks
  and with an error response for out-of-range addresses.
- The testbench drives the CSR and OBI ports with its own small tasks
  (`csr_write`, `csr_read`, `obi_access`).

All the arithmetic is custom structural RTL: the radix-4 Booth multipliers,
the Dadda reduction tree with carry-save accumulation, and the hybrid adder.

### 3.6 Verification

| | |
|---|---|
| Verilator (`make sim`) | `TEST PASSED`, 17 / 17 cases (Verilator 5.040 and 5.042: 7,749 cycles, `$finish` at 77 µs). Also passes with `+define+GATE_LEVEL`, the DUT instantiation used by the gate-level runs |
| QuestaSim (`make questa`) | Compiles and optimises with no errors; same testbench |
| Vectors checked | 17 cases × 16 outputs = 272 outputs. K = 4, 8, 64 and 252, all four modes |
| Bit-exact against the model? | Yes. Every output is compared with `!==` against the expected value, and the model matches the original C code exactly (2.3) |

For each case the testbench resets the DUT, writes A (transposed), B and the
bias over OBI, and fills C with the bitwise inverse of the expected result,
so a write that never happens cannot pass by accident. It then programs the
CSRs, pulses START and polls STATUS, failing on ERROR or after 1,000 cycles.
Finally it reads C back over OBI and compares. All inputs are driven on the
falling clock edge, so they never change while the DUT samples them.

The memory in simulation is not a register model. The DUT instantiates the
twelve SRAM macros exactly as in synthesis, with the same banks and address
decoding; only the inside of each macro comes from the behavioural model, a
256 × 32 array with the macro's ports, bit masks and one-cycle read latency.
The gate-level simulations use the same model, because the netlist keeps the
macros as cells. The model does not reproduce the macro's access time.

### 3.7 Coverage gaps

**Error and control paths.** The controller rejects invalid dimensions
(R or C ≠ 4, K = 0, K not a multiple of 4), but no test sends any. The OBI
out-of-range error and unmapped CSR accesses are not exercised. No test
writes CLEAR or RESET, or sends START while a tile is running, and since the
DUT is reset before every case, back-to-back STARTs are not checked.

**Back-pressure.** No test accesses OBI while a tile is running. If one did,
port A would win a conflict in the SRAM wrapper and the readers would stall;
the controller is designed for that (it reads only when both readers are
ready), but it is not tested. The OBI grant is never withheld.

**Configurations.** Every OBI access writes all four bytes, so partial
writes are untested. Each operand is always at the same address, so other
placements, and operands near the end of a bank, are not covered.
`TRANSPOSE_OUTPUT` and `SRAM_ID` are never set. Only K = 4, 8, 64 and 252
are tested.

---

## 4. Synthesis

Synopsys Design Compiler, `compile_ultra -gate_clock`, 10k wire-load model,
`slow_1p08V_125C`.

### 4.1 Clock sweep

"Cell area" is the total from `qor.rpt` including the 12 SRAM macros
(1,155,200 µm² at every point); the standard-cell part is in brackets.
"Cells" includes the macros. The flip-flop count is the same at every point:
147 at the top level and 2,372 in `compute_tree`.

| clock period (ns) | frequency (MHz) | worst slack (ns) | met? | cell area (µm²) | cells | flip-flops |
|---|---|---|---|---|---|---|
| 10.0 | 100 | 0.00 | yes | 1,563,609 (408,409) | 32,070 | 2,519 |
| 9.0 | 111 | 0.00 | yes | 1,566,391 (411,191) | 32,357 | 2,519 |
| 8.0 | 125 | 0.00 | yes | 1,571,248 (416,048) | 33,009 | 2,519 |
| 7.0 | 143 | 0.00 | yes | 1,584,164 (428,965) | 34,538 | 2,519 |
| **6.5** | **154** | **0.00** | **yes** | 1,604,220 (449,021) | 36,793 | 2,519 |
| 6.0 | 167 | −0.23 | no | 1,624,122 (468,922) | 38,001 | 2,519 |
| 5.5 | 182 | −0.73 | no | 1,623,790 (468,591) | 37,617 | 2,519 |
| 5.0 | 200 | −1.23 | no | 1,628,767 (473,568) | 38,265 | 2,519 |

Full reports for each point are in `sweep/<period>/`, the QoR summaries in
`sweep/qor_<period>.rpt`, and the table in `sweep/summary.csv`
(`bash util/sweep_table.sh`). Periods below 6.0 ns are not explored further:
no period below 6.23 ns can close (4.5).

### 4.2 Area vs clock period

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../figures/synth_sweep_dark.png">
  <img src="../figures/synth_sweep.png" alt="Synthesis sweep">
</picture>

Plotted from `sweep/summary.csv` by `util/plot_sweep.py`. Only the
standard-cell area is shown; the macro area is constant and would flatten
the curve.

### 4.3 The knee

The curve bends at about **7 ns**. Compared with 10 ns, the standard-cell
area grows by 0.7 % at 9 ns and 1.9 % at 8 ns, then by 5.0 % at 7 ns and
9.9 % at 6.5 ns. Below 7 ns, every 0.5 ns costs roughly another 5 %.

It is not a change of adder architecture: `resources.rpt` lists the same
DesignWare implementations at every point. The arithmetic that matters
(Booth multipliers, Dadda trees, hybrid adder) is custom structural RTL, so
DC has no architecture to swap; DesignWare only covers the requant shifters,
comparators and a few counters. It is not duplicated logic either — the
number of flip-flops and clock gates never changes.

What changes is cell sizing and restructuring (`reference.rpt`, summed over
the hierarchy):

| | 10 ns | 8 ns | 7 ns | 6.5 ns | 6 ns |
|---|---|---|---|---|---|
| Combinational cells | 24,563 | 24,913 | 25,814 | 27,422 | 28,455 |
| … area in drive ×2 or larger (µm²) | 3,429 | 4,968 | 11,877 | 23,036 | 45,356 |
| Buffer and inverter area (µm²) | 29,566 | 33,419 | 37,754 | 42,495 | 47,931 |
| … in drive ×2 or larger (µm²) | 1,549 | 2,948 | 5,862 | 9,235 | 18,222 |

Below 8 ns, the area in larger drive strengths roughly doubles at every
step. Between 8 and 6.5 ns, DC also breaks up complex cells: about 1,000
`a22oi_1`, 600 `o21ai_1` and 360 `xor2_1` (the Booth selection muxes and
the Dadda full adders) are replaced by faster two-input cells, and `nand2_2`
alone goes from 174 to 1,039 — which is why the cell count grows by 10 % for
the same logic. Buffering grows by 27 % in area from 8 to 6.5 ns, for
example on the readout select `col_sel` (4.5).

### 4.4 Maximum frequency

| | |
|---|---|
| f_max | **154 MHz** (period 6.5 ns) |
| Corner | `slow_1p08V_125C` (10k wire load) |
| Slack at that point | 0.00 ns (`sweep/qor_6.5.rpt`) |
| Area at that point | 1,604,220 µm²: 449,021 µm² standard cells + 1,155,200 µm² SRAM macros |

The true limit lies between 6.23 ns (4.5) and 6.5 ns.

### 4.5 Critical path

At f_max (`sweep/6.5/timing.rpt`) the critical path is the readout, from the
controller's column counter (`col_cnt_q_reg[1]`) to a packing register in
the last requant unit (`pack_q_reg[24]`). About 1.4 ns of it is the fan-out
of `col_sel`: one counter bit selects the S / Carry of four rows × 64 bits
through a buffer tree. Then come the 4:1 multiplexer and the 32-bit hybrid
adder that resolves S and Carry (about 3 ns), and about 1 ns of requant
shift and saturation. The PE path (input register → Booth → Dadda →
S / Carry) is also at 0.00 ns of slack at this period, so the two are
balanced.

Below 6.5 ns a different path takes over, and synthesis cannot shorten it:
from an SRAM macro's clock to its data output (5.16 ns), through the
read-data multiplexer (0.50 ns), to the `obi_rsp_o` output port. With the
0.5 ns output delay and 0.07 ns of clock uncertainty it needs **6.23 ns**
whatever the period, which is why the slack drops by exactly the period step
(−0.23 / −0.73 / −1.23 ns at 6.0 / 5.5 / 5.0 ns). At 6.0 ns about 390
internal endpoints fail too. Going faster needs a register on the OBI read
data and another stage in the readout path.

### 4.6 Clock gating

| | |
|---|---|
| Registers gated by `-gate_clock` | 640 of 2,519 (25.4 %), behind 16 inserted `sg13g2_slgcp_1` (`clock_gating.rpt`) |
| Not behind an inserted gate | 1,879 (74.6 %). 1,860 of them are in `compute_tree`, behind the architectural gate, leaving 19 flops on the free-running clock |
| Architectural clock gate | 2,372 flip-flops: all of `compute_tree` (`u_ct_clk_gate`, open only while a tile runs) |

`clock_gating.rpt` only counts gates DC inserted itself, so registers behind
`u_ct_clk_gate` show up there as ungated. The 2,372 flops of `compute_tree`
are 1,024 PE accumulator bits, 836 input and stagger register bits and 512
packing register bits. Two of the 16 inserted gates are on the packing
registers; the other 14 are in the CSR block, the controller and the SRAM
banks. When the accelerator is idle the whole datapath stops, and the 19
remaining free-running flops are under 1 % of the total.

---

## 5. Place and route

Cadence Innovus, implemented at **7.0 ns (142.9 MHz)**, the period the
netlist was synthesised at.

At 6.5 ns the readout and PE paths are already at 0.00 ns of slack in
synthesis, and the SRAM → OBI output path has only 0.27 ns left; layout
makes that path worse (late clock arrival at the macros, long wires to the
pins). 7.0 ns is the knee of the curve (4.3): 5 % more standard-cell area
than at 10 ns instead of 9.9 % at 6.5 ns, with 0.77 ns of slack on the OBI
path in synthesis.

After routing and optimisation, **every flop-to-flop path meets 7.0 ns
(+0.015 ns)**, but 35 OBI read-data outputs fail by up to 1.053 ns (5.3) —
a structural problem of that path that more optimisation cannot fix. The
hold fix also left 563 short paths inside the PE array open (5.4). The
layout is reported as it is, with both failures explained.

The worst output path arrives at 7.52 ns and must arrive 0.53 ns before the
edge, so with the same layout the outputs alone would need about 8.05 ns
while the internal logic runs at 7.0 ns. The fix is to register the read
data (7.2).

### 5.1 Results

From `implementation/innovus/artefacts/reports/08_export.*`.

| | |
|---|---|
| Core size | 2289.60 × 971.46 µm (2.224 mm²), set by the macros (`02_floorplan.macros.rpt`) |
| Target utilisation (`PNR_UTIL`) | 0.60 in the logic band between the macro rows (0.40 over the whole free core area) |
| Achieved density | 55.2 % of the placeable core area (48.4 % before the hold fix); 99.6 % with filler cells |
| Gate count | 309,032 NAND2 equivalents (5.4432 µm² each), 96,804 of them standard cells; 40,855 instances including the 12 macros |
| Total area | 1,682,123 µm²: 526,924 µm² standard cells + 1,155,200 µm² SRAM macros |
| Setup slack (WNS) | −1.053 ns, all on SRAM → `obi_rsp_o` paths; flop to flop **+0.015 ns** (`setup_slow`) |
| Hold slack (WNS) | −0.564 ns, flop to flop inside `compute_tree` (`hold_fast`) |
| Violating paths (setup / hold) | 35 / 563 |
| DRC violations | 7: six Metal5 shorts between signal nets and one Metal1 minimum-overlap on VSS (198 before the final ECO route) |

The twelve macros (703 × 137 µm each) sit in two rows above and two rows
below a 314 µm-tall band for the standard cells. Bank 0 is on top, bank 1 at
the bottom, and bank 2 is split between the two.

### 5.2 Layout

![Layout](../figures/layout.png)

The GDS of the 7.0 ns run, drawn by KLayout in batch mode
(`util/render_gds.py`): four rows of SRAM macros at the top and bottom, the
standard-cell band between them, and the I/O pins on the right edge.

### 5.3 Synthesis vs layout timing

Synthesis at 7.0 ns closed setup with 0.00 ns of slack
(`sweep/qor_7.0.rpt`). It also left 128 hold violations of about −0.5 ns on
the SRAM macro inputs, which is expected: Design Compiler does not fix hold;
Innovus does after clock-tree synthesis.

Worst setup slack after each P&R stage (ns):

| Stage | all paths | flop to flop | I/O paths | Notes |
|---|---|---|---|---|
| Placement | −0.311 | −0.009 | −0.311 | |
| After CTS | −0.336 | +0.071 | −0.336 | hold −0.126 ns on 22 paths |
| After routing | −9.064 | −9.064 | −2.962 | hold −1.079 ns on 2,315 paths |
| After setup optimisation | −1.011 | +0.102 | −1.011 | |
| Final, after hold optimisation | −1.053 | +0.015 | −1.053 | hold −0.564 ns on 563 paths |

The −9 ns after routing is the routed design before any optimisation, with
small cells driving long wires; setup optimisation fixes it. The internal
logic then meets 7.0 ns, just: the 4,980 delay cells added by the hold fix
use up most of the margin (+0.102 → +0.015 ns).

The I/O paths do not close. All failing paths go from an SRAM macro to an
`obi_rsp_o` read-data pin. The worst one:

| | synthesis | layout |
|---|---|---|
| Clock arrival at the macro | 0 (ideal) | 0.37 ns |
| Macro clock → data out | 5.16 ns | 5.46 ns |
| Read-data mux and wire to the pin | 0.50 ns | about 1.65 ns |
| Arrival | 5.66 ns | 7.48 ns |
| Required (7.0 − 0.5 output delay − uncertainty) | 6.43 ns | 6.47 ns |
| Slack | +0.77 ns | −1.01 ns |

The clock tree costs about 0.7 ns (later arrival and a slower edge at the
macro), and the wires from the macro rows to the pins, on a die 2.3 mm wide,
cost more than 1 ns. Since the output delay is measured from the ideal
clock, none of this can be balanced out. Flop-to-flop paths, whose launch
and capture clocks both come through the tree, do not have this problem.

### 5.4 Open issues

| | 7.0 ns run |
|---|---|
| Setup | −1.053 ns on 35 paths, all SRAM → `obi_rsp_o` (5.3) |
| Hold | −0.564 ns on 563 paths, all flop to flop inside `compute_tree` |
| DRC | 7: 6 metal shorts and 1 minimum-overlap violation |
| Connectivity | 655 opens, all on the VDD / VSS rails, none on a signal net |

After routing, 2,343 flop-to-flop paths violated hold by up to −1.08 ns. The
hold fix added 4,980 delay cells, bringing that down to 563, and then found
no legal place (or no routable space) for more. The remaining paths are
inside the PE array (e.g. a PE's Carry register to its S register) and in
the column stagger registers: very short (0.31 ns), with the capture clock
arriving 0.22 ns after launch. The standard-cell band between the macro rows
is too full for the delay cells; a lower `PNR_UTIL`, giving a taller band,
would fix it. Hold does not depend on the clock period.

The six shorts are single 0.2 µm overlaps between signal wires on Metal5
that the final ECO route did not clear (down from 198). The opens are pieces
of the standard-cell power rails in the narrow columns between and beside
the macros, which the power stripes do not reach. No signal net is open.

---

## 6. Power

The repository contains the full gate-level power flow
(`implementation/power_analysis/`): a QuestaSim simulation of the
post-synthesis or post-layout netlist with SDF back-annotation running the
same 17-case testbench, which records switching activity into a VCD, and
PrimePower converting that activity into a per-group power breakdown
(`make power`, `make power-postlayout`, at `typ_1p20V_25C`,
`PWR_CLK_PS=7000`). Design Compiler's own `power_estimate.rpt` is not used:
96 % of it is the unbuffered gated-clock net, which DC charges at 1 pF per
sink.

---

## 7. Summary

| | value | corner | source |
|---|---|---|---|
| f_max | **154 MHz** (synthesis) | slow_1p08V_125C | `sweep/qor_6.5.rpt` |
| Implemented clock period | 7.0 ns (142.9 MHz). Flop to flop closes (+0.015 ns); 35 SRAM → OBI output paths fail by up to −1.053 ns | slow_1p08V_125C | section 5, `08_export.timing_setup.rpt` |
| Area, post-synthesis | 1,584,164 µm² (428,965 µm² standard cells + 1,155,200 µm² SRAM) | slow_1p08V_125C | `sweep/7.0/area.rpt` |
| Area, post-layout | 1,682,123 µm² (526,924 µm² standard cells + 1,155,200 µm² SRAM) | — | `08_export.area.rpt` |
| Cells / flip-flops | 34,538 / 2,519 | — | `sweep/7.0/qor.rpt`, `reference.rpt` |
| Throughput | 64 int8 MACs / cycle | — | architecture |
| Cycles per tile | K/4 + 12 per 4 × 4 tile (16 at K = 16, 75 at K = 252) | — | simulation (3.4) |

### 7.1 Speedup

Compute cycles only; the cost of moving data is discussed below.

| | |
|---|---|
| Software cycles for the kernel | 976,644 (tinyformer, all `k_linear_i8` calls) |
| Accelerator cycles, same work | 2,098: 113 tiles at K/4 + 14 cycles each (START to DONE, 3.4) |
| Kernel speedup | **466 ×** |
| Application speedup (Amdahl) | **5.05 ×** (ceiling 5.094 ×) |

The 2,098 cycles are computed by `python3 util/speedup_tinyformer.py`. Per
layer:

| Call | rows × K × n_out | Tiles | Cycles per tile |
|---|---|---|---|
| Q, K, V, O projections (each) | 8 × 16 × 16 | 8 | 18 |
| FFN 1 | 8 × 16 × 32 | 16 | 18 |
| FFN 2 | 8 × 32 × 16 | 8 | 22 |

There are two layers, plus the classifier (1 × 16 × 4, padded to one tile).
At these sizes the array is mostly idle: the 32,832 useful MACs would take
513 cycles at 64 MACs per cycle, only 24 % of the 2,098. With K = 16, each
tile computes for 4 cycles and spends 12 on overhead.

Data movement is not small. Without any reuse, the 113 tiles need **6,388
OBI words**, three times the compute cycles. At one word per cycle the
application speedup drops to 4.92 ×, and at 5 CPU cycles per word to
4.46 ×. Keeping the weights in the SRAM and reusing activation tiles reduces
the word count.

### 7.2 Next steps

1. **Move data without the CPU.** Make the OBI port a manager that fetches
   its own operands, or let a DMA fill the SRAM, and loop over tiles in
   hardware so one START covers a whole layer. At tinyformer's sizes, data
   movement and per-tile overhead cost about three times more than the
   compute.
2. **Remove the two timing limits.** Register the OBI read data and pipeline
   the readout adder. The first sets the 6.23 ns floor in synthesis and is
   the only setup failure after layout at 7.0 ns (−1.05 ns), while the
   internal logic closes.
3. **Size the memory to the workload.** About 2 KB of the 12 KB is used, and
   the twelve dual-port macros are 73 % of the area and set the 2.3 mm die
   width. Fewer banks, or single-port macros, would shrink it substantially.

A smaller item: add a CFG bit for the ReLU the requant unit already has, so
FFN 1 can also run its ReLU and requant in hardware.

---

## 8. Reproducing the results

| | |
|---|---|
| Model and RTL | `make vendor regs vectors`, `make model-check` (needs gcc), `make lint`, `make sim`, `make questa` |
| Synthesis sweep | `bash util/run_sweep.sh` (9.0 → 5.0 ns; 10.0 ns is a plain `make synth`), then `bash util/sweep_table.sh` and `python3 util/plot_sweep.py` |
| Implementation | `make synth CLK_PERIOD=7.0`, `make pnr-all`, `make gds` (and `klayout -zz -r util/render_gds.py` for the layout figure), `make power PWR_CLK_PS=7000`, `make power-postlayout PWR_CLK_PS=7000` |
| Figures and speedup | `python3 util/draw_diagrams.py`, `python3 util/speedup_tinyformer.py` |
| Not reproducible here | The software cycle counts (1.2, 7.1) come from profiling tinyformer on the RISC-V platform |
| Known limitations | `TRANSPOSE_OUTPUT` and `SRAM_ID` are ignored by the RTL. The OBI port is a subordinate, not a manager (1.4) |
