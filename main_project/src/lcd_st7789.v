`timescale 1ns/1ps
`default_nettype none

// ST7789 SPI LCD driver with continuous ~10 FPS refresh.
// Screen is 240x135, SPI mode 0, 6.75 MHz. Based on the verified test_project driver.
// The renderer is external: the driver outputs x/y, pulses frame_start before each
// frame and samples `pixel` PIPE_WAIT clocks after x/y change (pipelined renderer).
module lcd_st7789 #(
    parameter integer CLOCK_HZ = 27000000,
    parameter integer SPI_HALF_PERIOD = 2,
    parameter integer PIPE_WAIT = 3
)(
    input wire clk,
    input wire reset,
    output reg [7:0] x,
    output reg [7:0] y,
    output reg frame_start,
    input wire [15:0] pixel,
    output reg lcd_resetn,
    output wire lcd_clk,
    output wire lcd_cs,
    output wire lcd_rs,
    output wire lcd_data,
    output reg ready
);
    localparam ST_RESET = 0, ST_RECOVER = 1, ST_WAKE = 2, ST_SLEEP = 3,
               ST_INIT = 4, ST_INIT_NEXT = 5, ST_FRAME = 6,
               ST_WINDOW = 7, ST_WINDOW_NEXT = 8, ST_PIXEL = 9,
               ST_LOW = 10, ST_ADVANCE = 11, ST_PAUSE = 12,
               ST_SEND = 13, ST_WAIT = 14, ST_PIX_WAIT = 15;
    reg [3:0] state;
    reg [3:0] return_state;
    reg [23:0] delay_count;
    reg [5:0] init_index;
    reg [3:0] window_index;
    reg [3:0] pipe_count;

    reg [15:0] saved_pixel;
    reg [7:0] tx_data;
    reg tx_dc;
    reg tx_start;
    wire tx_busy;
    wire tx_done;
    wire [8:0] init_value = init_command(init_index);
    wire [8:0] window_value = window_command(window_index);

    spi_byte_tx #(.HALF_PERIOD(SPI_HALF_PERIOD)) transmitter(
        .clk(clk), .reset(reset), .start(tx_start), .data(tx_data),
        .data_mode(tx_dc), .busy(tx_busy), .done(tx_done),
        .sclk(lcd_clk), .cs_n(lcd_cs), .mosi(lcd_data), .dc(lcd_rs)
    );

    function [8:0] init_command;
        input [5:0] index;
        begin
            case (index)
                 0: init_command=9'h036;  1: init_command=9'h170;
                 2: init_command=9'h03A;  3: init_command=9'h105;
                 4: init_command=9'h0B2;  5: init_command=9'h10C;
                 6: init_command=9'h10C;  7: init_command=9'h100;
                 8: init_command=9'h133;  9: init_command=9'h133;
                10: init_command=9'h0B7; 11: init_command=9'h135;
                12: init_command=9'h0BB; 13: init_command=9'h119;
                14: init_command=9'h0C0; 15: init_command=9'h12C;
                16: init_command=9'h0C2; 17: init_command=9'h101;
                18: init_command=9'h0C3; 19: init_command=9'h112;
                20: init_command=9'h0C4; 21: init_command=9'h120;
                22: init_command=9'h0C6; 23: init_command=9'h10F;
                24: init_command=9'h0D0; 25: init_command=9'h1A4;
                26: init_command=9'h1A1; 27: init_command=9'h0E0;
                28: init_command=9'h1D0; 29: init_command=9'h104;
                30: init_command=9'h10D; 31: init_command=9'h111;
                32: init_command=9'h113; 33: init_command=9'h12B;
                34: init_command=9'h13F; 35: init_command=9'h154;
                36: init_command=9'h14C; 37: init_command=9'h118;
                38: init_command=9'h10D; 39: init_command=9'h10B;
                40: init_command=9'h11F; 41: init_command=9'h123;
                42: init_command=9'h0E1; 43: init_command=9'h1D0;
                44: init_command=9'h104; 45: init_command=9'h10C;
                46: init_command=9'h111; 47: init_command=9'h113;
                48: init_command=9'h12C; 49: init_command=9'h13F;
                50: init_command=9'h144; 51: init_command=9'h151;
                52: init_command=9'h12F; 53: init_command=9'h11F;
                54: init_command=9'h11F; 55: init_command=9'h120;
                56: init_command=9'h123; 57: init_command=9'h021;
                58: init_command=9'h029;
                default: init_command=9'h000;
            endcase
        end
    endfunction

    function [8:0] window_command;
        input [3:0] index;
        begin
            case (index)
                0: window_command=9'h02A; // CASET: columns 40..279
                1: window_command=9'h100;
                2: window_command=9'h128;
                3: window_command=9'h101;
                4: window_command=9'h117;
                5: window_command=9'h02B; // RASET: rows 53..187
                6: window_command=9'h100;
                7: window_command=9'h135;
                8: window_command=9'h100;
                9: window_command=9'h1BB;
               10: window_command=9'h02C; // RAMWR
                default: window_command=9'h000;
            endcase
        end
    endfunction

    // Sequence:
    //   ST_RESET/RECOVER/WAKE/SLEEP : hardware reset 100 ms, wait 200 ms, Sleep Out (0x11), wait 120 ms
    //   ST_INIT                     : 59 bytes of init_command() (MADCTL, colour format, gamma, Display On)
    //   ST_FRAME -> ST_WINDOW       : frame_start pulse, address window 240x135 + RAMWR (window_command())
    //   ST_PIX_WAIT/PIXEL/LOW/ADVANCE : for every x/y: wait for the renderer, send 2 bytes RGB565
    //   ST_PAUSE                    : 10 ms, then the next frame (continuous ~10 FPS refresh)
    //   ST_SEND/ST_WAIT             : "subroutine" sending one byte, returns to return_state
    always @(posedge clk) begin
        if (reset) begin
            state <= ST_RESET;
            return_state <= ST_RESET;
            delay_count <= 0;
            init_index <= 0;
            window_index <= 0;
            x <= 0;
            y <= 0;
            frame_start <= 0;
            pipe_count <= 0;
            saved_pixel <= 0;
            lcd_resetn <= 0;
            ready <= 0;
            tx_data <= 0;
            tx_dc <= 0;
            tx_start <= 0;
        end else begin
            tx_start <= 0;
            frame_start <= 0;
            case (state)
                ST_RESET: begin
                    if (delay_count == CLOCK_HZ / 10 - 1) begin
                        lcd_resetn <= 1;
                        delay_count <= 0;
                        state <= ST_RECOVER;
                    end else delay_count <= delay_count + 1'b1;
                end
                ST_RECOVER: begin
                    if (delay_count == CLOCK_HZ / 5 - 1) begin
                        delay_count <= 0;
                        tx_data <= 8'h11; // Sleep out
                        tx_dc <= 0;
                        return_state <= ST_WAKE;
                        state <= ST_SEND;
                    end else delay_count <= delay_count + 1'b1;
                end
                ST_WAKE: begin
                    delay_count <= 0;
                    state <= ST_SLEEP;
                end
                ST_SLEEP: begin
                    if (delay_count == (CLOCK_HZ / 1000) * 120 - 1) begin
                        delay_count <= 0;
                        state <= ST_INIT;
                    end else delay_count <= delay_count + 1'b1;
                end
                ST_INIT: begin
                    tx_data <= init_value[7:0];
                    tx_dc <= init_value[8];
                    return_state <= ST_INIT_NEXT;
                    state <= ST_SEND;
                end
                ST_INIT_NEXT: begin
                    if (init_index == 58) state <= ST_FRAME;
                    else begin
                        init_index <= init_index + 1'b1;
                        state <= ST_INIT;
                    end
                end
                ST_FRAME: begin
                    frame_start <= 1; // renderer latches the values shown in this frame
                    window_index <= 0;
                    x <= 0;
                    y <= 0;
                    state <= ST_WINDOW;
                end
                ST_WINDOW: begin
                    tx_data <= window_value[7:0];
                    tx_dc <= window_value[8];
                    return_state <= ST_WINDOW_NEXT;
                    state <= ST_SEND;
                end
                ST_WINDOW_NEXT: begin
                    if (window_index == 10) begin
                        pipe_count <= 0;
                        state <= ST_PIX_WAIT;
                    end else begin
                        window_index <= window_index + 1'b1;
                        state <= ST_WINDOW;
                    end
                end
                ST_PIXEL: begin
                    saved_pixel <= pixel;
                    tx_data <= pixel[15:8];
                    tx_dc <= 1;
                    return_state <= ST_LOW;
                    state <= ST_SEND;
                end
                ST_LOW: begin
                    tx_data <= saved_pixel[7:0];
                    tx_dc <= 1;
                    return_state <= ST_ADVANCE;
                    state <= ST_SEND;
                end
                ST_ADVANCE: begin
                    if (x == 239) begin
                        x <= 0;
                        if (y == 134) begin
                            ready <= 1;
                            delay_count <= 0;
                            state <= ST_PAUSE;
                        end else begin
                            y <= y + 1'b1;
                            pipe_count <= 0;
                            state <= ST_PIX_WAIT;
                        end
                    end else begin
                        x <= x + 1'b1;
                        pipe_count <= 0;
                        state <= ST_PIX_WAIT;
                    end
                end
                ST_PIX_WAIT: begin
                    // Let the pipelined renderer settle for the new x/y
                    if (pipe_count >= PIPE_WAIT - 1) state <= ST_PIXEL;
                    else pipe_count <= pipe_count + 1'b1;
                end
                ST_PAUSE: begin
                    // ~10 ms pause between frames (270,000 cycles) -> ~10 FPS continuous refresh
                    if (delay_count == CLOCK_HZ / 100 - 1) begin
                        delay_count <= 0;
                        state <= ST_FRAME;
                    end else begin
                        delay_count <= delay_count + 1'b1;
                    end
                end
                ST_SEND: if (!tx_busy) begin
                    tx_start <= 1;
                    state <= ST_WAIT;
                end
                ST_WAIT: if (tx_done) state <= return_state;
                default: state <= ST_RESET;
            endcase
        end
    end
endmodule

`default_nettype wire
