create_clock -name sys_clk -period 37.037 [get_ports {clk}]
set_false_path -from [get_ports {button_n}]
set_output_delay -clock sys_clk -max 5.000 [get_ports {lcd_resetn lcd_clk lcd_cs lcd_rs lcd_data ser_tx led[*]}]
set_output_delay -clock sys_clk -min 0.000 [get_ports {lcd_resetn lcd_clk lcd_cs lcd_rs lcd_data ser_tx led[*]}]
