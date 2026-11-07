`timescale 1ns/1ps
`default_nettype none

// Sends one line per sensor reading (115200 8N1), parsed by the PC auto-brightness app:
//   "LUX=00350 STATUS=OK      \r\n"
//   "LUX=----- STATUS=NOSENSOR\r\n"   sensor does not answer (NACK)
//   "LUX=----- STATUS=BUSFAULT\r\n"   SDA/SCL not pulled up: wire broken / shorted
// A start request while a line is still being sent is ignored (the next one is sent).
module lux_uart #(
    parameter integer CLK_HZ = 27000000,
    parameter integer BAUD   = 115200
)(
    input  wire        clk,
    input  wire        reset,
    input  wire        start,
    input  wire [19:0] lux_bcd,
    input  wire        sensor_ok,
    input  wire        line_fault,
    output wire        ser_tx
);
    localparam integer LEN = 27;

    function [7:0] dg;
        input [3:0] d;
        begin dg = 8'h30 + {4'd0, d}; end
    endfunction

    // Snapshot so the line cannot change while it is being sent
    reg [19:0] q_bcd = 20'd0;
    reg        q_ok  = 1'b0;
    reg        q_flt = 1'b0;

    wire [8*LEN-1:0] line = {
        "LUX=",
        (q_ok ? {dg(q_bcd[19:16]), dg(q_bcd[15:12]), dg(q_bcd[11:8]), dg(q_bcd[7:4]), dg(q_bcd[3:0])}
              : "-----"),
        " STATUS=",
        (q_ok ? "OK      " : (q_flt ? "BUSFAULT" : "NOSENSOR")),
        8'h0D, 8'h0A
    };

    reg        uart_go = 1'b0;
    reg  [7:0] uart_byte = 8'd0;
    wire       uart_busy;

    uart_tx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) utx(
        .clk(clk), .reset(reset), .start(uart_go), .data(uart_byte),
        .tx(ser_tx), .busy(uart_busy)
    );

    reg       sending = 1'b0;
    reg [4:0] idx = 5'd0;

    always @(posedge clk) begin
        if (reset) begin
            sending <= 1'b0;
            idx <= 5'd0;
            uart_go <= 1'b0;
            uart_byte <= 8'd0;
            q_bcd <= 20'd0;
            q_ok <= 1'b0;
            q_flt <= 1'b0;
        end else begin
            uart_go <= 1'b0;
            if (!sending) begin
                if (start) begin
                    q_bcd <= lux_bcd;
                    q_ok <= sensor_ok;
                    q_flt <= line_fault;
                    idx <= 5'd0;
                    sending <= 1'b1;
                end
            end else if (!uart_busy && !uart_go) begin
                if (idx < LEN) begin
                    uart_byte <= line[8*(LEN-1-idx) +: 8];
                    uart_go <= 1'b1;
                    idx <= idx + 1'b1;
                end else begin
                    sending <= 1'b0;
                end
            end
        end
    end
endmodule

`default_nettype wire
