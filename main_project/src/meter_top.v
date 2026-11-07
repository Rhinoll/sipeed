`timescale 1ns/1ps
`default_nettype none

// Tang Nano 9K light meter: GY-302 (BH1750) -> 1.14" ST7789 LCD + UART line for the PC.
//
// On-board LEDs (active low, 0 = ON):
//   LED0 - heartbeat (~1 Hz)            LED3 - lux >= 100  (INDOOR or brighter)
//   LED1 - sensor OK                    LED4 - lux >= 500  (BRIGHT or brighter)
//   LED2 - toggles on every reading     LED5 - lux >= 2000 (DAYLIGHT or brighter)
module light_meter_top #(
    parameter integer CLK_HZ        = 27000000,
    parameter integer LCD_CLOCK_HZ  = 27000000, // only scales LCD init delays (testbench speed-up)
    parameter integer BOOT_US       = 20000,
    parameter integer FIRST_WAIT_US = 180000,
    parameter integer PERIOD_US     = 250000,
    parameter integer RETRY_US      = 500000
)(
    input  wire       clk,
    inout  wire       scl,        // Pin 31
    inout  wire       sda,        // Pin 32
    output wire       lcd_resetn, // Pin 47
    output wire       lcd_clk,    // Pin 76
    output wire       lcd_cs,     // Pin 48
    output wire       lcd_rs,     // Pin 49
    output wire       lcd_data,   // Pin 77
    output wire [5:0] led,
    output wire       ser_tx      // Pin 17
);
    // Power-on reset (~2.4 ms)
    reg [15:0] power_on = 16'd0;
    wire reset = !(&power_on);
    always @(posedge clk)
        if (!(&power_on)) power_on <= power_on + 1'b1;

    // ---- I2C pins: open drain + input synchronizers ----
    reg [1:0] s_scl = 2'b11;
    reg [1:0] s_sda = 2'b11;
    always @(posedge clk) begin
        s_scl <= {s_scl[0], scl};
        s_sda <= {s_sda[0], sda};
    end
    wire scl_low, sda_low;
    assign scl = scl_low ? 1'b0 : 1'bz;
    assign sda = sda_low ? 1'b0 : 1'bz;

    // ---- Sensor ----
    wire        sensor_ok;
    wire        line_fault;
    wire [15:0] raw, lux;
    wire        sample_valid;

    bh1750_reader #(
        .CLK_HZ(CLK_HZ), .ADDR(7'h23),
        .BOOT_US(BOOT_US), .FIRST_WAIT_US(FIRST_WAIT_US),
        .PERIOD_US(PERIOD_US), .RETRY_US(RETRY_US)
    ) reader (
        .clk(clk), .reset(reset),
        .scl_in(s_scl[1]), .sda_in(s_sda[1]),
        .scl_low(scl_low), .sda_low(sda_low),
        .sensor_ok(sensor_ok), .line_fault(line_fault),
        .raw(raw), .lux(lux), .sample_valid(sample_valid)
    );

    // ---- Binary -> BCD, then publish a consistent snapshot ----
    wire [19:0] bcd;
    wire        bcd_done;
    bin_to_bcd conv(.clk(clk), .reset(reset), .start(sample_valid), .bin_val(lux),
                    .bcd(bcd), .done(bcd_done));

    reg [19:0] shown_bcd = 20'd0;
    reg [15:0] shown_lux = 16'd0;
    reg        shown_ok  = 1'b0;
    reg        shown_flt = 1'b0;
    reg        activity  = 1'b0;
    reg        publish   = 1'b0;
    always @(posedge clk) begin
        publish <= 1'b0;
        if (reset) begin
            shown_bcd <= 20'd0; shown_lux <= 16'd0; shown_ok <= 1'b0; shown_flt <= 1'b0; activity <= 1'b0;
        end else if (bcd_done) begin
            shown_bcd <= bcd;
            shown_lux <= lux;
            shown_ok  <= sensor_ok;
            shown_flt <= line_fault;
            activity  <= ~activity;
            publish   <= 1'b1;
        end
    end

    // ---- UART line for the PC ----
    lux_uart #(.CLK_HZ(CLK_HZ), .BAUD(115200)) uart_out (
        .clk(clk), .reset(reset), .start(publish),
        .lux_bcd(shown_bcd), .sensor_ok(shown_ok), .line_fault(shown_flt), .ser_tx(ser_tx)
    );

    // ---- LCD ----
    wire [7:0]  px_x, px_y;
    wire        frame_start;
    wire [15:0] pixel;
    wire        lcd_ready;

    lux_pixels renderer (
        .clk(clk), .frame_start(frame_start), .x(px_x), .y(px_y),
        .lux_bcd(shown_bcd), .lux(shown_lux), .sensor_ok(shown_ok), .line_fault(shown_flt),
        .activity(activity),
        .pixel(pixel)
    );

    lcd_st7789 #(.CLOCK_HZ(LCD_CLOCK_HZ), .SPI_HALF_PERIOD(2), .PIPE_WAIT(3)) display (
        .clk(clk), .reset(reset),
        .x(px_x), .y(px_y), .frame_start(frame_start), .pixel(pixel),
        .lcd_resetn(lcd_resetn), .lcd_clk(lcd_clk), .lcd_cs(lcd_cs),
        .lcd_rs(lcd_rs), .lcd_data(lcd_data), .ready(lcd_ready)
    );

    // ---- LEDs ----
    reg [24:0] hb = 25'd0;
    always @(posedge clk) hb <= hb + 1'b1;

    assign led[0] = ~hb[24];
    assign led[1] = ~shown_ok;
    assign led[2] = ~activity;
    assign led[3] = ~(shown_ok && shown_lux >= 16'd100);
    assign led[4] = ~(shown_ok && shown_lux >= 16'd500);
    assign led[5] = ~(shown_ok && shown_lux >= 16'd2000);
endmodule

`default_nettype wire
