# Light meter (main firmware). Paths are anchored to this script's directory.
cd [file dirname [file normalize [info script]]]/../src
set_device -name GW1NR-9C GW1NR-LV9QN88PC6/I5
foreach source {meter_top.v bh1750_reader.v i2c_master.v bin_to_bcd.v lux_uart.v uart_tx.v lux_pixels.v lcd_st7789.v spi_byte_tx.v} {
    add_file -type verilog $source
}
add_file -type cst pins_meter.cst
add_file -type sdc timing_meter.sdc
set_option -top_module light_meter_top
set_option -output_base_name light_meter
set_option -verilog_std v2001
set_option -use_sspi_as_gpio 1
set_option -use_mspi_as_gpio 1
set_option -use_jtag_as_gpio 0
set_option -timing_driven 1
run all
