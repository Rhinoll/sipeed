`timescale 1ns/1ps
`default_nettype none

// Single-button counter for Pin 3.
// Pin 4 is NOT touched or referenced.
module button_counter #(
    parameter integer CLK_HZ = 27000000,
    parameter integer SAMPLE_DIV = 54000 // 2 ms
)(
    input wire clk,
    input wire reset,
    input wire button_n, // Pin 3 ONLY
    output reg [15:0] auto_digits,
    output reg [15:0] manual_digits,
    output wire s_raw,
    output reg click_event
);
    // Two-stage synchronizer
    reg s_meta, s_sync;

    assign s_raw = s_sync;

    // 1-second auto timer
    reg [24:0] sec_count;
    function [15:0] inc_bcd;
        input [15:0] val;
        begin
            if (val[3:0] != 9)
                inc_bcd = {val[15:4], val[3:0] + 4'd1};
            else if (val[7:4] != 9)
                inc_bcd = {val[15:8], val[7:4] + 4'd1, 4'd0};
            else if (val[11:8] != 9)
                inc_bcd = {val[15:12], val[11:8] + 4'd1, 8'd0};
            else if (val[15:12] != 9)
                inc_bcd = {val[15:12] + 4'd1, 12'd0};
            else
                inc_bcd = 16'h0000;
        end
    endfunction

    // 2 ms sample timer for debounce
    reg [19:0] sample_cnt;
    wire sample_tick = (sample_cnt == SAMPLE_DIV - 1);

    // 4-stage shift register (8 ms filter)
    reg [3:0] hist;
    reg state; // 0=pressed, 1=released
    reg prev_state;

    always @(posedge clk) begin
        if (reset) begin
            s_meta <= 1; s_sync <= 1;
            sec_count <= 0;
            auto_digits <= 16'h0000;
            manual_digits <= 16'h0000;
            sample_cnt <= 0;
            hist <= 4'b1111;
            state <= 1;
            prev_state <= 1;
            click_event <= 0;
        end else begin
            s_meta <= button_n; s_sync <= s_meta;

            // 1-second timer
            if (sec_count == CLK_HZ - 1) begin
                sec_count <= 0;
                auto_digits <= inc_bcd(auto_digits);
            end else begin
                sec_count <= sec_count + 1'b1;
            end

            // Debouncer sampling
            click_event <= 0;
            if (sample_tick) begin
                sample_cnt <= 0;
                hist <= {hist[2:0], s_sync};

                if (hist == 4'b0000) state <= 0;
                else if (hist == 4'b1111) state <= 1;
            end else begin
                sample_cnt <= sample_cnt + 1'b1;
            end

            prev_state <= state;

            // Falling edge: button pressed
            if (prev_state == 1 && state == 0) begin
                click_event <= 1;
                manual_digits <= inc_bcd(manual_digits);
            end
        end
    end
endmodule

`default_nettype wire
