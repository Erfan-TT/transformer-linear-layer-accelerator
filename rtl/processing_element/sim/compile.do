# compile all sources
# usage: do compile.do      (run from the sim/ directory)
#
# There are no packages any more: the shared functions and types are include
# files (.svh), pasted inside the modules that need them so they follow each
# instance's parameters. They are not compiled on their own; +incdir+ tells
# vlog where to find them when a file says `include "...".

vlib work
vmap work work

set INC "+incdir+../rtl/common +incdir+../rtl/PE/dada_packages"

# basic cells
vlog -sv -work work ../rtl/common/fa.sv
vlog -sv -work work ../rtl/common/ha.sv

# one IN_W x IN_W multiplier: encoder, row generator, corrector
vlog -sv -work work ../rtl/PE/mul_block/booth_encoder.sv
vlog -sv -work work ../rtl/PE/mul_block/mux_and_shift.sv
vlog -sv -work work ../rtl/PE/mul_block/corrector.sv
vlog -sv -work work ../rtl/PE/mul_block/mul_block.sv

# partial products, tree, processing element
vlog -sv -work work {*}$INC ../rtl/PE/partial_generator.sv
vlog -sv -work work {*}$INC ../rtl/PE/dadda_tree.sv
vlog -sv -work work ../rtl/PE/PE.sv

# testbenches
vlog -sv -work work {*}$INC ../tb/tb_dadda_tree.sv
vlog -sv -work work ../tb/tb_PE.sv

quit -f
