`timescale 1ns/1ps
`default_nettype none

// Tang Nano 9K - GY-302 (BH1750) wiring / connectivity probe.
// Pin 31 = SCL, pin 32 = SDA (open-drain, pull-ups are on the GY-302 module).
// Report line over UART (pin 17 -> onboard BL702 -> COM port), 115200 8N1.
//
// On-board LEDs (active low, 0 = ON):
//   LED0 - heartbeat (~1 Hz blink): FPGA bitstream is running
//   LED1 - pin 31 (SCL) has a pull-up -> wire + sensor power OK
//   LED2 - pin 32 (SDA) has a pull-up -> wire + sensor power OK
//   LED3 - BH1750 answered (ACK at 0x23 or 0x5C)
//   LED4 - measurement read successfully
//   LED5 - "dark": lux < 10 (cover the sensor with a finger to test)
module sensor_probe_top #(
    parameter integer CLK_HZ       = 27000000,
    parameter integer BOOT_US      = 50000,
    parameter integer MEAS_WAIT_US = 200000,
    parameter integer PERIOD_US    = 500000
)(
    input  wire       clk,
    inout  wire       scl,     // Pin 31
    inout  wire       sda,     // Pin 32
    output wire [5:0] led,
    output wire       ser_tx   // Pin 17
);
    // Power-on reset (~2.4 ms)
    reg [15:0] power_on = 16'd0;
    wire reset = !(&power_on);
    always @(posedge clk)
        if (!(&power_on)) power_on <= power_on + 1'b1;

    // Input synchronizers
    reg [1:0] s31 = 2'b11;
    reg [1:0] s32 = 2'b11;
    always @(posedge clk) begin
        s31 <= {s31[0], scl};
        s32 <= {s32[0], sda};
    end

    wire p31_low, p32_low;
    assign scl = p31_low ? 1'b0 : 1'bz;
    assign sda = p32_low ? 1'b0 : 1'bz;

    wire [15:0] cycle_cnt;
    wire        p31_ok, p32_ok;
    wire [6:0]  ack_count;
    wire        first_valid;
    wire [6:0]  first_addr;
    wire        dev_found;
    wire [6:0]  dev_addr;
    wire        swapped;
    wire [2:0]  result;
    wire [15:0] raw, lux;
    wire        rep_strobe, rep_done;

    bh1750_probe #(
        .CLK_HZ(CLK_HZ),
        .BOOT_US(BOOT_US),
        .MEAS_WAIT_US(MEAS_WAIT_US),
        .PERIOD_US(PERIOD_US)
    ) probe (
        .clk(clk), .reset(reset),
        .p31_in(s31[1]), .p32_in(s32[1]),
        .p31_low(p31_low), .p32_low(p32_low),
        .cycle_cnt(cycle_cnt), .p31_ok(p31_ok), .p32_ok(p32_ok),
        .ack_count(ack_count), .first_valid(first_valid), .first_addr(first_addr),
        .dev_found(dev_found), .dev_addr(dev_addr), .swapped(swapped),
        .result(result), .raw(raw), .lux(lux),
        .report_strobe(rep_strobe), .report_done(rep_done)
    );

    probe_reporter #(.CLK_HZ(CLK_HZ), .BAUD(115200)) reporter (
        .clk(clk), .reset(reset),
        .start(rep_strobe), .done(rep_done),
        .cycle_cnt(cycle_cnt), .p31_ok(p31_ok), .p32_ok(p32_ok),
        .ack_count(ack_count), .first_valid(first_valid), .first_addr(first_addr),
        .dev_found(dev_found), .dev_addr(dev_addr), .swapped(swapped),
        .result(result), .raw(raw), .lux(lux),
        .ser_tx(ser_tx)
    );

    // Heartbeat
    reg [24:0] hb = 25'd0;
    always @(posedge clk) hb <= hb + 1'b1;

    wire res_ok = (result == 3'd0);

    assign led[0] = ~hb[24];
    assign led[1] = ~p31_ok;
    assign led[2] = ~p32_ok;
    assign led[3] = ~dev_found;
    assign led[4] = ~res_ok;
    assign led[5] = ~(res_ok && (lux < 16'd10));
endmodule

`default_nettype wire
