# Revision DE1 (core compile check): 50 MHz, same clock as DE10
create_clock -period 20.0 [get_ports clk]
derive_clock_uncertainty
