`timescale 1ns/1ps
`default_nettype none

module button_lcd_top(
    input wire clk,
    input wire button_n, // Pin 3 ONLY
    output wire lcd_resetn,
    output wire lcd_clk,
    output wire lcd_cs,
    output wire lcd_rs,
    output wire lcd_data,
    output wire [5:0] led,
    output wire ser_tx
);
    // Initial power-on reset (~2.4 ms)
    reg [15:0] power_on = 0;
    wire reset = !(&power_on);
    always @(posedge clk)
        if (!(&power_on)) power_on <= power_on + 1'b1;

    wire [15:0] auto_digits;
    wire [15:0] manual_digits;
    wire s_raw;
    wire click_event;
    wire ready;

    button_counter counter(
        .clk(clk), .reset(reset),
        .button_n(button_n),
        .auto_digits(auto_digits), .manual_digits(manual_digits),
        .s_raw(s_raw),
        .click_event(click_event)
    );

    lcd_st7789 display(
        .clk(clk), .reset(reset),
        .auto_digits(auto_digits), .manual_digits(manual_digits),
        .s_raw(s_raw),
        .lcd_resetn(lcd_resetn), .lcd_clk(lcd_clk), .lcd_cs(lcd_cs),
        .lcd_rs(lcd_rs), .lcd_data(lcd_data), .ready(ready)
    );

    uart_logger logger(
        .clk(clk), .reset(reset),
        .click_event(click_event), .click_btn("B"),
        .digits(manual_digits), .lcd_frame_done(ready),
        .ser_tx(ser_tx)
    );

    // On-board 6 LEDs (active low, 0 = ON):
    // LED 0..3: binary representation of manual button count (1, 2, 3, 4...)
    // LED 4: lights up whenever the button is physically held down
    // LED 5: 1-second blinking heartbeat
    assign led[0] = ~manual_digits[0];
    assign led[1] = ~manual_digits[1];
    assign led[2] = ~manual_digits[2];
    assign led[3] = ~manual_digits[3];
    assign led[4] = s_raw;           // Active-low LED turns ON when s_raw == 0 (pressed)
    assign led[5] = ~auto_digits[0]; // 1-second blinking heartbeat

endmodule

`default_nettype wire
