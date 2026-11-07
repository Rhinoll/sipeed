`timescale 1ns/1ps
`default_nettype none

// Pixel renderer for the 240x135 light meter screen (no framebuffer).
// Two pipeline stages: the pixel for (x, y) is valid 2 clocks after x/y change.
// Display values are latched on frame_start so a frame never mixes two readings.
//
//  y   4..17  "LIGHT SENSOR" (cyan, 5x7 font x2)             activity dot (right)
//  y  22      divider line
//  y  30..64  lux value, 5 digits, leading zeros blanked (5x7 font x5), "LX" (x3)
//  y  74..87  level label: DARK / DIM / INDOOR / BRIGHT / DAYLIGHT / SUNLIGHT
//  y  96..107 16-segment log2 bar (segment count = bit length of lux)
//  y 116..129 "SENSOR: OK" (green) / "SENSOR: ERROR" (red, no answer) /
//             "CHECK WIRING!" (red, SDA/SCL not pulled up)
module lux_pixels(
    input  wire        clk,
    input  wire        frame_start,
    input  wire [7:0]  x,
    input  wire [7:0]  y,
    input  wire [19:0] lux_bcd,
    input  wire [15:0] lux,
    input  wire        sensor_ok,
    input  wire        line_fault,
    input  wire        activity,
    output reg  [15:0] pixel
);
    // RGB565 palette
    localparam [15:0] C_BG     = 16'h0821; // dark navy
    localparam [15:0] C_DIV    = 16'h0210;
    localparam [15:0] C_WHITE  = 16'hFFFF;
    localparam [15:0] C_CYAN   = 16'h07FF;
    localparam [15:0] C_GRAY   = 16'h8410;
    localparam [15:0] C_DGRAY  = 16'h2945;
    localparam [15:0] C_BLUE   = 16'h551F;
    localparam [15:0] C_PURPLE = 16'hB29F;
    localparam [15:0] C_GREEN  = 16'h07E0;
    localparam [15:0] C_YELLOW = 16'hFFE0;
    localparam [15:0] C_ORANGE = 16'hFD20;
    localparam [15:0] C_RED    = 16'hF800;

    // ------------------------------------------------------------------
    // Per-frame latched values
    // ------------------------------------------------------------------
    reg [7:0]  f_big0 = " ", f_big1 = " ", f_big2 = " ", f_big3 = " ", f_big4 = "-";
    reg [2:0]  f_level = 3'd0;
    reg [4:0]  f_bar = 5'd0;
    reg        f_ok = 1'b0;
    reg        f_flt = 1'b0;
    reg        f_act = 1'b0;

    function [7:0] dch;
        input [3:0] d;
        begin dch = 8'h30 + {4'd0, d}; end
    endfunction

    function [4:0] bitlen;
        input [15:0] v;
        integer k;
        begin
            bitlen = 5'd0;
            for (k = 0; k < 16; k = k + 1)
                if (v[k]) bitlen = k + 1;
        end
    endfunction

    wire lead4 = (lux_bcd[19:16] == 4'd0);
    wire lead3 = lead4 && (lux_bcd[15:12] == 4'd0);
    wire lead2 = lead3 && (lux_bcd[11:8] == 4'd0);
    wire lead1 = lead2 && (lux_bcd[7:4] == 4'd0);

    always @(posedge clk) begin
        if (frame_start) begin
            f_ok  <= sensor_ok;
            f_flt <= line_fault;
            f_act <= activity;
            if (sensor_ok) begin
                f_big0 <= lead4 ? " " : dch(lux_bcd[19:16]);
                f_big1 <= lead3 ? " " : dch(lux_bcd[15:12]);
                f_big2 <= lead2 ? " " : dch(lux_bcd[11:8]);
                f_big3 <= lead1 ? " " : dch(lux_bcd[7:4]);
                f_big4 <= dch(lux_bcd[3:0]);
                f_bar  <= bitlen(lux);
                f_level <= (lux < 16'd10)    ? 3'd0 :
                           (lux < 16'd100)   ? 3'd1 :
                           (lux < 16'd500)   ? 3'd2 :
                           (lux < 16'd2000)  ? 3'd3 :
                           (lux < 16'd10000) ? 3'd4 : 3'd5;
            end else begin
                f_big0 <= "-"; f_big1 <= "-"; f_big2 <= "-"; f_big3 <= "-"; f_big4 <= "-";
                f_bar  <= 5'd0;
                f_level <= 3'd7;
            end
        end
    end

    function [15:0] level_color;
        input [2:0] l;
        begin
            case (l)
                3'd0: level_color = C_BLUE;
                3'd1: level_color = C_PURPLE;
                3'd2: level_color = C_GREEN;
                3'd3: level_color = C_YELLOW;
                3'd4: level_color = C_ORANGE;
                3'd5: level_color = C_RED;
                default: level_color = C_GRAY;
            endcase
        end
    endfunction

    function [7:0] level_char;
        input [2:0] l;
        input [3:0] i;
        reg [8*8-1:0] s;
        begin
            case (l)
                3'd0: s = "DARK    ";
                3'd1: s = "DIM     ";
                3'd2: s = "INDOOR  ";
                3'd3: s = "BRIGHT  ";
                3'd4: s = "DAYLIGHT";
                3'd5: s = "SUNLIGHT";
                default: s = "--------";
            endcase
            level_char = (i < 4'd8) ? s[8*(7-i) +: 8] : " ";
        end
    endfunction

    function [7:0] header_char;
        input [3:0] i;
        reg [8*12-1:0] s;
        begin
            s = "LIGHT SENSOR";
            header_char = (i < 4'd12) ? s[8*(11-i) +: 8] : " ";
        end
    endfunction

    function [7:0] status_char;
        input ok;
        input flt;
        input [3:0] i;
        reg [8*13-1:0] s;
        begin
            s = ok ? "SENSOR: OK   " : (flt ? "CHECK WIRING!" : "SENSOR: ERROR");
            status_char = (i < 4'd13) ? s[8*(12-i) +: 8] : " ";
        end
    endfunction

    function [15:0] seg_color;
        input [3:0] s;
        begin
            seg_color = (s < 4'd4)  ? C_BLUE :
                        (s < 4'd7)  ? C_GREEN :
                        (s < 4'd10) ? C_YELLOW :
                        (s < 4'd13) ? C_ORANGE : C_RED;
        end
    endfunction

    // ------------------------------------------------------------------
    // Stage 1: region, character, glyph cell coordinates
    // ------------------------------------------------------------------
    reg [7:0]  rx, ry, px;
    reg [3:0]  ci;
    reg [7:0]  ch;
    reg [2:0]  col, row;
    reg        ing;
    reg [15:0] fg, bg;

    reg [7:0]  s1_ch = " ";
    reg [2:0]  s1_col = 0, s1_row = 0;
    reg        s1_ing = 0;
    reg [15:0] s1_fg = 0, s1_bg = 0;

    always @* begin
        rx = 8'd0; ry = 8'd0; px = 8'd0; ci = 4'd0;
        ch = " "; col = 3'd0; row = 3'd0; ing = 1'b0;
        fg = C_WHITE; bg = C_BG;

        if (y >= 8'd4 && y < 8'd18 && x >= 8'd48 && x < 8'd192) begin
            // Header, scale 2, cell 12
            rx = x - 8'd48; ry = y - 8'd4;
            ci = rx / 8'd12; px = rx % 8'd12;
            ing = (px < 8'd10);
            col = px[3:1]; row = ry[3:1];
            ch = header_char(ci); fg = C_CYAN;
        end else if (y >= 8'd6 && y < 8'd14 && x >= 8'd224 && x < 8'd232) begin
            bg = f_act ? C_GREEN : C_DGRAY;   // toggles on every sensor reading
        end else if (y == 8'd22 && x >= 8'd8 && x < 8'd232) begin
            bg = C_DIV;
        end else if (y >= 8'd30 && y < 8'd65 && x >= 8'd24 && x < 8'd174) begin
            // Big digits, scale 5, cell 30
            rx = x - 8'd24; ry = y - 8'd30;
            ci = rx / 8'd30; px = rx % 8'd30;
            ing = (px < 8'd25);
            col = px / 8'd5; row = ry / 8'd5;
            case (ci)
                4'd0: ch = f_big0;
                4'd1: ch = f_big1;
                4'd2: ch = f_big2;
                4'd3: ch = f_big3;
                default: ch = f_big4;
            endcase
            fg = f_ok ? C_WHITE : C_GRAY;
        end else if (y >= 8'd44 && y < 8'd65 && x >= 8'd180 && x < 8'd216) begin
            // "LX", scale 3, cell 18
            rx = x - 8'd180; ry = y - 8'd44;
            ci = rx / 8'd18; px = rx % 8'd18;
            ing = (px < 8'd15);
            col = px / 8'd3; row = ry / 8'd3;
            ch = (ci == 4'd0) ? "L" : "X"; fg = C_GRAY;
        end else if (y >= 8'd74 && y < 8'd88 && x >= 8'd24 && x < 8'd216) begin
            // Level label, scale 2, cell 12
            rx = x - 8'd24; ry = y - 8'd74;
            ci = rx / 8'd12; px = rx % 8'd12;
            ing = (px < 8'd10);
            col = px[3:1]; row = ry[3:1];
            ch = level_char(f_level, ci); fg = level_color(f_level);
        end else if (y >= 8'd96 && y < 8'd108 && x >= 8'd24 && x < 8'd216) begin
            // Bar, 16 segments of 12 px (10 filled + 2 gap)
            rx = x - 8'd24;
            ci = rx / 8'd12; px = rx % 8'd12;
            if (px < 8'd10) bg = ({1'b0, ci} < f_bar) ? seg_color(ci) : C_DGRAY;
        end else if (y >= 8'd116 && y < 8'd130 && x >= 8'd24 && x < 8'd216) begin
            // Status, scale 2, cell 12
            rx = x - 8'd24; ry = y - 8'd116;
            ci = rx / 8'd12; px = rx % 8'd12;
            ing = (px < 8'd10);
            col = px[3:1]; row = ry[3:1];
            ch = status_char(f_ok, f_flt, ci); fg = f_ok ? C_GREEN : C_RED;
        end
    end

    always @(posedge clk) begin
        s1_ch <= ch; s1_col <= col; s1_row <= row; s1_ing <= ing;
        s1_fg <= fg; s1_bg <= bg;
    end

    // ------------------------------------------------------------------
    // Stage 2: font lookup
    // ------------------------------------------------------------------
    function [34:0] font;
        input [7:0] c;
        begin
            case (c)
                "0": font = {5'b01110,5'b10001,5'b10011,5'b10101,5'b11001,5'b10001,5'b01110};
                "1": font = {5'b00100,5'b01100,5'b00100,5'b00100,5'b00100,5'b00100,5'b01110};
                "2": font = {5'b01110,5'b10001,5'b00001,5'b00010,5'b00100,5'b01000,5'b11111};
                "3": font = {5'b11111,5'b00010,5'b00100,5'b00010,5'b00001,5'b10001,5'b01110};
                "4": font = {5'b00010,5'b00110,5'b01010,5'b10010,5'b11111,5'b00010,5'b00010};
                "5": font = {5'b11111,5'b10000,5'b11110,5'b00001,5'b00001,5'b10001,5'b01110};
                "6": font = {5'b00110,5'b01000,5'b10000,5'b11110,5'b10001,5'b10001,5'b01110};
                "7": font = {5'b11111,5'b00001,5'b00010,5'b00100,5'b01000,5'b01000,5'b01000};
                "8": font = {5'b01110,5'b10001,5'b10001,5'b01110,5'b10001,5'b10001,5'b01110};
                "9": font = {5'b01110,5'b10001,5'b10001,5'b01111,5'b00001,5'b00010,5'b01100};
                ":": font = {5'b00000,5'b00100,5'b00000,5'b00000,5'b00100,5'b00000,5'b00000};
                "-": font = {5'b00000,5'b00000,5'b00000,5'b11111,5'b00000,5'b00000,5'b00000};
                "!": font = {5'b00100,5'b00100,5'b00100,5'b00100,5'b00100,5'b00000,5'b00100};
                "W": font = {5'b10001,5'b10001,5'b10001,5'b10101,5'b10101,5'b11011,5'b10001};
                "A": font = {5'b01110,5'b10001,5'b10001,5'b11111,5'b10001,5'b10001,5'b10001};
                "B": font = {5'b11110,5'b10001,5'b10001,5'b11110,5'b10001,5'b10001,5'b11110};
                "C": font = {5'b01110,5'b10001,5'b10000,5'b10000,5'b10000,5'b10001,5'b01110};
                "D": font = {5'b11110,5'b10001,5'b10001,5'b10001,5'b10001,5'b10001,5'b11110};
                "E": font = {5'b11111,5'b10000,5'b10000,5'b11110,5'b10000,5'b10000,5'b11111};
                "G": font = {5'b01110,5'b10001,5'b10000,5'b10111,5'b10001,5'b10001,5'b01110};
                "H": font = {5'b10001,5'b10001,5'b10001,5'b11111,5'b10001,5'b10001,5'b10001};
                "I": font = {5'b01110,5'b00100,5'b00100,5'b00100,5'b00100,5'b00100,5'b01110};
                "K": font = {5'b10001,5'b10010,5'b10100,5'b11000,5'b10100,5'b10010,5'b10001};
                "L": font = {5'b10000,5'b10000,5'b10000,5'b10000,5'b10000,5'b10000,5'b11111};
                "M": font = {5'b10001,5'b11011,5'b10101,5'b10001,5'b10001,5'b10001,5'b10001};
                "N": font = {5'b10001,5'b11001,5'b10101,5'b10011,5'b10001,5'b10001,5'b10001};
                "O": font = {5'b01110,5'b10001,5'b10001,5'b10001,5'b10001,5'b10001,5'b01110};
                "R": font = {5'b11110,5'b10001,5'b10001,5'b11110,5'b10100,5'b10010,5'b10001};
                "S": font = {5'b01111,5'b10000,5'b10000,5'b01110,5'b00001,5'b00001,5'b11110};
                "T": font = {5'b11111,5'b00100,5'b00100,5'b00100,5'b00100,5'b00100,5'b00100};
                "U": font = {5'b10001,5'b10001,5'b10001,5'b10001,5'b10001,5'b10001,5'b01110};
                "X": font = {5'b10001,5'b10001,5'b01010,5'b00100,5'b01010,5'b10001,5'b10001};
                "Y": font = {5'b10001,5'b10001,5'b01010,5'b00100,5'b00100,5'b00100,5'b00100};
                default: font = 35'b0;
            endcase
        end
    endfunction

    wire [34:0] glyph = font(s1_ch);
    wire [5:0]  bit_idx = 6'd34 - (s1_row * 6'd5) - {3'd0, s1_col};
    wire        text_on = s1_ing && glyph[bit_idx];

    always @(posedge clk) begin
        pixel <= text_on ? s1_fg : s1_bg;
    end
endmodule

`default_nettype wire
