# All paths are anchored to this script's directory and src
cd [file dirname [file normalize [info script]]]/../src
set_device -name GW1NR-9C GW1NR-LV9QN88PC6/I5
foreach source {top.v button_counter.v spi_byte_tx.v counter_pixels.v lcd_st7789.v uart_tx.v uart_logger.v} {
    add_file -type verilog $source
}
add_file -type cst pins.cst
add_file -type sdc timing.sdc
set_option -top_module button_lcd_top
set_option -output_base_name button_lcd
set_option -verilog_std v2001
set_option -use_sspi_as_gpio 1
set_option -use_mspi_as_gpio 1
set_option -use_jtag_as_gpio 0
set_option -timing_driven 1
run all
