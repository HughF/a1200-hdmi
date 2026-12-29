create_clock -name c28out     -period 35.24 [get_ports {c28out}]
create_clock -name c28out_mem -period 35.24 [get_ports {c28out_mem}]
create_clock -name clk_pix    -period 6.734 [get_ports {clk_pix_in}]
create_generated_clock -name clk28   -source [get_ports {c28out}]     -master_clock c28out     -multiply_by 1 [get_pins {u_pll_cap/CLKOUTP}]
create_generated_clock -name clk_mem -source [get_ports {c28out_mem}] -master_clock c28out_mem -multiply_by 4 [get_pins {u_pll_mem/CLKOUT}]
# The capture and memory clocks come from the same Amiga clock through two buffer
# channels, but the design treats them as unrelated; every crossing goes through
# a synchroniser in framestore.
set_clock_groups -asynchronous -group [get_clocks {c28out clk28}] -group [get_clocks {c28out_mem clk_mem}] -group [get_clocks {clk_pix}]
