# Timing constraints: a single clock on clk_i, 0.5 ns input / output delays,
# outputs loaded with one sg13g2_buf_4 input, reset treated as a false path.

if {![info exists CLK_PERIOD]} {
  if {[info exists ::env(CLK_PERIOD)]} {
    set CLK_PERIOD [string trim $::env(CLK_PERIOD)]
  } else {
    set CLK_PERIOD 10.0
  }
}
if {![info exists CLK_PORT]} { set CLK_PORT clk_i }

puts "constraints: clock ${CLK_PORT}, period ${CLK_PERIOD} ns"

create_clock -name MY_CLK -period ${CLK_PERIOD} [get_ports ${CLK_PORT}]

set_dont_touch_network MY_CLK

set_clock_uncertainty 0.07 [get_clocks MY_CLK]

set_input_delay  0.5 -max -clock MY_CLK [remove_from_collection [all_inputs] [get_ports ${CLK_PORT}]]
set_output_delay 0.5 -max -clock MY_CLK [all_outputs]

if {![info exists STDCELL_LIB]} { set STDCELL_LIB sg13g2_stdcell_slow_1p08V_125C }
set OLOAD [load_of ${STDCELL_LIB}/sg13g2_buf_4/A]
set_load $OLOAD [all_outputs]

if {[sizeof_collection [get_ports rst_ni -quiet]] > 0} {
  set_false_path -from [get_ports rst_ni]
}
