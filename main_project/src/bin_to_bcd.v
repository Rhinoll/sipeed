`timescale 1ns/1ps
`default_nettype none

// 16-bit binary -> 5 BCD digits (sequential double dabble, 16 cycles).
// bcd[19:16] = ten-thousands ... bcd[3:0] = ones. `done` pulses for one cycle.
module bin_to_bcd(
    input  wire        clk,
    input  wire        reset,
    input  wire        start,
    input  wire [15:0] bin_val,
    output reg  [19:0] bcd,
    output reg         done
);
    reg [15:0] sh;
    reg [19:0] acc;
    reg [4:0]  cnt;
    reg        busy;
    reg [19:0] adj;

    function [3:0] add3;
        input [3:0] d;
        begin
            add3 = (d >= 4'd5) ? (d + 4'd3) : d;
        end
    endfunction

    always @(posedge clk) begin
        if (reset) begin
            sh <= 16'd0;
            acc <= 20'd0;
            cnt <= 5'd0;
            busy <= 1'b0;
            bcd <= 20'd0;
            done <= 1'b0;
        end else begin
            done <= 1'b0;
            if (start) begin
                sh <= bin_val;
                acc <= 20'd0;
                cnt <= 5'd0;
                busy <= 1'b1;
            end else if (busy) begin
                adj = {add3(acc[19:16]), add3(acc[15:12]), add3(acc[11:8]),
                       add3(acc[7:4]), add3(acc[3:0])};
                acc <= {adj[18:0], sh[15]};
                sh <= {sh[14:0], 1'b0};
                if (cnt == 5'd15) begin
                    busy <= 1'b0;
                    done <= 1'b1;
                    bcd <= {adj[18:0], sh[15]};
                end else begin
                    cnt <= cnt + 1'b1;
                end
            end
        end
    end
endmodule

`default_nettype wire
