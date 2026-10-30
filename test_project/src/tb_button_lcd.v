`timescale 1ns/1ps
`default_nettype none

module tb_button_lcd;
    reg clk = 0;
    always #18.518 clk = !clk; // 27 MHz

    reg reset = 1;
    reg button_n = 1;

    wire [15:0] auto_digits;
    wire [15:0] manual_digits;
    wire s_raw, click_event;

    button_counter #(
        .CLK_HZ(100),
        .SAMPLE_DIV(10)
    ) counter(
        .clk(clk), .reset(reset),
        .button_n(button_n),
        .auto_digits(auto_digits), .manual_digits(manual_digits),
        .s_raw(s_raw),
        .click_event(click_event)
    );

    wire lcd_resetn, lcd_clk, lcd_cs, lcd_rs, lcd_data, ready;
    lcd_st7789 #(.CLOCK_HZ(1000), .SPI_HALF_PERIOD(2)) display(
        .clk(clk), .reset(reset),
        .auto_digits(auto_digits), .manual_digits(manual_digits),
        .s_raw(s_raw),
        .lcd_resetn(lcd_resetn), .lcd_clk(lcd_clk), .lcd_cs(lcd_cs),
        .lcd_rs(lcd_rs), .lcd_data(lcd_data), .ready(ready)
    );

    task cycles;
        input integer count;
        begin repeat (count) @(negedge clk); end
    endtask

    initial begin
        cycles(10);
        reset = 0;
        cycles(50);

        // Click button
        button_n = 0; cycles(50); button_n = 1; cycles(50);
        if (manual_digits != 16'h0001) $fatal(1, "Click 1 failed: %h", manual_digits);
        $display("PASS Click 1: %h", manual_digits);

        // Click button again
        button_n = 0; cycles(50); button_n = 1; cycles(50);
        if (manual_digits != 16'h0002) $fatal(1, "Click 2 failed: %h", manual_digits);
        $display("PASS Click 2: %h", manual_digits);

        // Auto timer check
        cycles(200);
        if (auto_digits == 0) $fatal(1, "Auto timer failed: %h", auto_digits);
        $display("PASS Auto timer: %h", auto_digits);

        $display("ALL TESTS PASSED");
        $finish;
    end
endmodule

`default_nettype wire
