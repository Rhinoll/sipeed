`timescale 1ns/1ps
`default_nettype none

// UART transmitter, 8N1. At 27 MHz, 115200 baud -> 234.375 cycles per bit
// (234 used: 0.16 % fast, well inside the UART tolerance).
// Pulse `start` with `data` while busy=0; frame = start bit 0, 8 data bits LSB first, stop bit 1.
// tx goes to FPGA pin 17 -> on-board BL702 USB bridge -> COM port on the PC.
module uart_tx #(
    parameter integer CLK_HZ = 27000000,
    parameter integer BAUD = 115200
)(
    input wire clk,
    input wire reset,
    input wire start,
    input wire [7:0] data,
    output reg tx,
    output wire busy
);
    localparam integer BIT_TICKS = CLK_HZ / BAUD; // 234
    reg [3:0] state = 0;
    reg [11:0] baud_count = 0;
    reg [7:0] shift = 0;
    reg [2:0] bit_index = 0;

    localparam ST_IDLE  = 0;
    localparam ST_START = 1;
    localparam ST_DATA  = 2;
    localparam ST_STOP  = 3;

    assign busy = (state != ST_IDLE);

    always @(posedge clk) begin
        if (reset) begin
            state <= ST_IDLE;
            tx <= 1'b1;
            baud_count <= 0;
            shift <= 0;
            bit_index <= 0;
        end else begin
            case (state)
                ST_IDLE: begin
                    tx <= 1'b1;
                    baud_count <= 0;
                    if (start) begin
                        shift <= data;
                        state <= ST_START;
                    end
                end
                ST_START: begin
                    tx <= 1'b0; // start bit
                    if (baud_count == BIT_TICKS - 1) begin
                        baud_count <= 0;
                        bit_index <= 0;
                        state <= ST_DATA;
                    end else begin
                        baud_count <= baud_count + 1'b1;
                    end
                end
                ST_DATA: begin
                    tx <= shift[bit_index];
                    if (baud_count == BIT_TICKS - 1) begin
                        baud_count <= 0;
                        if (bit_index == 7) begin
                            state <= ST_STOP;
                        end else begin
                            bit_index <= bit_index + 1'b1;
                        end
                    end else begin
                        baud_count <= baud_count + 1'b1;
                    end
                end
                ST_STOP: begin
                    tx <= 1'b1; // stop bit
                    if (baud_count == BIT_TICKS - 1) begin
                        baud_count <= 0;
                        state <= ST_IDLE;
                    end else begin
                        baud_count <= baud_count + 1'b1;
                    end
                end
                default: state <= ST_IDLE;
            endcase
        end
    end
endmodule

`default_nettype wire
