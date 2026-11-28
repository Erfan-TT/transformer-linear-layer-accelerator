# run a testbench
# usage: do sim.do
#
# No configurations here: SV has one body per module, so the top is simply
# the testbench module.

# which testbench to simulate
set TOP work.tb_PE
# set TOP work.tb_dadda_tree

# the size to simulate: the testbench parameters, empty for the defaults (8 x 8, 4 lanes, 32-bit accumulator)
set SIZE ""
# set SIZE "-gIN_W=16 -gNUM_MUL=2 -gACC_W=40"

vsim -voptargs=+acc {*}$SIZE $TOP

if {$TOP eq "work.tb_PE"} {
  add wave                    /tb_PE/clk
  add wave                    /tb_PE/rst
  add wave                    /tb_PE/load_bias
  add wave -radix hexadecimal /tb_PE/A
  add wave -radix hexadecimal /tb_PE/B
  add wave -radix hexadecimal /tb_PE/bias
  add wave -radix hexadecimal /tb_PE/S
  add wave -radix hexadecimal /tb_PE/Carry
  add wave -radix hexadecimal /tb_PE/acc_ref
  # add wave -radix hexadecimal /tb_PE/uut/pp_array_t
} else {
  add wave -radix hexadecimal /tb_dadda_tree/PP
  add wave -radix hexadecimal /tb_dadda_tree/C
  add wave -radix hexadecimal /tb_dadda_tree/S
  # add wave -radix hexadecimal /tb_dadda_tree/uut/layer
}

run -all
quit -f
