`timescale 1ns/1ps
`default_nettype none

// SPI mode 0, MSB first. Data changes on falling edges, sampled on rising.
// One byte per CS assertion. At 27 MHz and HALF_PERIOD=2, SCLK is 6.75 MHz.
module spi_byte_tx #(
    parameter integer HALF_PERIOD = 2
)(
    input wire clk,
    input wire reset,
    input wire start,
    input wire [7:0] data,
    input wire data_mode,
    output reg busy,
    output reg done,
    output reg sclk,
    output reg cs_n,
    output reg mosi,
    output reg dc
);
    reg [7:0] divider;
    reg [7:0] shift;
    reg [2:0] bit_index;

    always @(posedge clk) begin
        if (reset) begin
            busy <= 0;
            done <= 0;
            sclk <= 0;
            cs_n <= 1;
            mosi <= 0;
            dc <= 1;
            divider <= 0;
            shift <= 0;
            bit_index <= 0;
        end else begin
            done <= 0;
            if (!busy) begin
                if (start) begin
                    busy <= 1;
                    cs_n <= 0;
                    sclk <= 0;
                    dc <= data_mode;
                    mosi <= data[7];
                    shift <= data;
                    bit_index <= 0;
                    divider <= 0;
                end
            end else if (divider == HALF_PERIOD - 1) begin
                divider <= 0;
                if (!sclk) begin
                    sclk <= 1;
                end else begin
                    sclk <= 0;
                    if (bit_index == 7) begin
                        busy <= 0;
                        done <= 1;
                        cs_n <= 1;
                    end else begin
                        bit_index <= bit_index + 1'b1;
                        shift <= {shift[6:0], 1'b0};
                        mosi <= shift[6];
                    end
                end
            end else begin
                divider <= divider + 1'b1;
            end
        end
    end
endmodule

`default_nettype wire
