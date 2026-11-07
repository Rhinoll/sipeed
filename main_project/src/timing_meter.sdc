create_clock -name sys_clk -period 37.037 [get_ports {clk}]
set_false_path -from [get_ports {scl sda}]
set_false_path -to [get_ports {scl sda ser_tx led[*] lcd_resetn lcd_clk lcd_cs lcd_rs lcd_data}]
