`timescale 1ns/1ps
`default_nettype none

// Formats one fixed-length diagnostic line and sends it over UART (8N1).
// Example:
// #0003 P31(SCL)=OK P32(SDA)=OK ACKS=001 FIRST=0x23 DEV=0x23 PINS=OK   RES=OK     RAW=0x01A4 LUX=00350\r\n
module probe_reporter #(
    parameter integer CLK_HZ = 27000000,
    parameter integer BAUD   = 115200
)(
    input  wire        clk,
    input  wire        reset,
    input  wire        start,
    output reg         done,

    input  wire [15:0] cycle_cnt,
    input  wire        p31_ok,
    input  wire        p32_ok,
    input  wire [6:0]  ack_count,
    input  wire        first_valid,
    input  wire [6:0]  first_addr,
    input  wire        dev_found,
    input  wire [6:0]  dev_addr,
    input  wire        swapped,
    input  wire [2:0]  result,
    input  wire [15:0] raw,
    input  wire [15:0] lux,

    output wire        ser_tx
);
    localparam integer LEN = 102;

    function [7:0] hx;
        input [3:0] n;
        begin
            hx = (n < 4'd10) ? (8'h30 + {4'd0, n}) : (8'h41 + {4'd0, n} - 8'd10);
        end
    endfunction

    function [47:0] res_str;
        input [2:0] r;
        begin
            case (r)
                3'd0: res_str = "OK    ";
                3'd1: res_str = "LINES ";
                3'd2: res_str = "NODEV ";
                3'd3: res_str = "NAKPWR";
                3'd4: res_str = "NAKMOD";
                3'd5: res_str = "NAKRD ";
                default: res_str = "WAIT  ";
            endcase
        end
    endfunction

    // ---- BCD converters ----
    reg         bcd_go = 1'b0;
    wire [19:0] lux_bcd;
    wire [19:0] ack_bcd;
    wire        lux_bcd_done;
    wire        ack_bcd_done;

    bin_to_bcd conv_lux(.clk(clk), .reset(reset), .start(bcd_go), .bin_val(lux),
                        .bcd(lux_bcd), .done(lux_bcd_done));
    bin_to_bcd conv_ack(.clk(clk), .reset(reset), .start(bcd_go), .bin_val({9'd0, ack_count}),
                        .bcd(ack_bcd), .done(ack_bcd_done));

    wire res_ok = (result == 3'd0);

    wire [8*LEN-1:0] line = {
        "#", hx(cycle_cnt[15:12]), hx(cycle_cnt[11:8]), hx(cycle_cnt[7:4]), hx(cycle_cnt[3:0]),
        " P31(SCL)=", (p31_ok ? "OK" : "NO"),
        " P32(SDA)=", (p32_ok ? "OK" : "NO"),
        " ACKS=", hx(ack_bcd[11:8]), hx(ack_bcd[7:4]), hx(ack_bcd[3:0]),
        " FIRST=", (first_valid ? {"0x", hx({1'b0, first_addr[6:4]}), hx(first_addr[3:0])} : "----"),
        " DEV=", (dev_found ? {"0x", hx({1'b0, dev_addr[6:4]}), hx(dev_addr[3:0])} : "----"),
        " PINS=", ((dev_found && swapped) ? "SWAP" : "OK  "),
        " RES=", res_str(result),
        " RAW=", (res_ok ? {"0x", hx(raw[15:12]), hx(raw[11:8]), hx(raw[7:4]), hx(raw[3:0])} : "------"),
        " LUX=", (res_ok ? {hx(lux_bcd[19:16]), hx(lux_bcd[15:12]), hx(lux_bcd[11:8]),
                            hx(lux_bcd[7:4]), hx(lux_bcd[3:0])} : "-----"),
        8'h0D, 8'h0A
    };

    // ---- UART ----
    reg        uart_go = 1'b0;
    reg  [7:0] uart_byte = 8'd0;
    wire       uart_busy;

    uart_tx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) utx(
        .clk(clk), .reset(reset), .start(uart_go), .data(uart_byte),
        .tx(ser_tx), .busy(uart_busy)
    );

    localparam [1:0] R_IDLE = 2'd0, R_BCD = 2'd1, R_SEND = 2'd2;
    reg [1:0] st = R_IDLE;
    reg [6:0] idx = 7'd0;

    always @(posedge clk) begin
        if (reset) begin
            st <= R_IDLE;
            idx <= 7'd0;
            bcd_go <= 1'b0;
            uart_go <= 1'b0;
            uart_byte <= 8'd0;
            done <= 1'b0;
        end else begin
            bcd_go <= 1'b0;
            uart_go <= 1'b0;
            done <= 1'b0;
            case (st)
                R_IDLE: if (start) begin
                    bcd_go <= 1'b1;
                    st <= R_BCD;
                end
                R_BCD: if (lux_bcd_done) begin
                    idx <= 7'd0;
                    st <= R_SEND;
                end
                R_SEND: if (!uart_busy && !uart_go) begin
                    if (idx < LEN) begin
                        uart_byte <= line[8*(LEN-1-idx) +: 8];
                        uart_go <= 1'b1;
                        idx <= idx + 1'b1;
                    end else begin
                        done <= 1'b1;
                        st <= R_IDLE;
                    end
                end
                default: st <= R_IDLE;
            endcase
        end
    end
endmodule

`default_nettype wire
