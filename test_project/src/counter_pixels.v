`timescale 1ns/1ps
`default_nettype none

module counter_pixels(
    input wire [7:0] x,
    input wire [7:0] y,
    input wire [15:0] auto_digits,
    input wire [15:0] manual_digits,
    input wire s_raw,
    output reg [15:0] pixel
);
    function [34:0] font;
        input [7:0] ch;
        begin
            case (ch)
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
                "=": font = {5'b00000,5'b11111,5'b00000,5'b11111,5'b00000,5'b00000,5'b00000};
                "!": font = {5'b00100,5'b00100,5'b00100,5'b00100,5'b00100,5'b00000,5'b00100};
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
                "P": font = {5'b11110,5'b10001,5'b10001,5'b11110,5'b10000,5'b10000,5'b10000};
                "R": font = {5'b11110,5'b10001,5'b10001,5'b11110,5'b10100,5'b10010,5'b10001};
                "S": font = {5'b01111,5'b10000,5'b10000,5'b01110,5'b00001,5'b00001,5'b11110};
                "T": font = {5'b11111,5'b00100,5'b00100,5'b00100,5'b00100,5'b00100,5'b00100};
                "U": font = {5'b10001,5'b10001,5'b10001,5'b10001,5'b10001,5'b10001,5'b01110};
                "W": font = {5'b10001,5'b10001,5'b10001,5'b10101,5'b10101,5'b11011,5'b10001};
                default: font = 35'b0;
            endcase
        end
    endfunction

    function [7:0] hex2ascii;
        input [3:0] nibble;
        begin
            hex2ascii = 8'h30 + {4'd0, nibble};
        end
    endfunction

    reg [7:0] ch;
    reg [34:0] glyph;
    reg text_on;
    reg [1:0] line_id;
    reg [4:0] char_idx;
    reg [3:0] px_in_char;
    reg [3:0] py_in_line;

    always @* begin
        pixel = 16'h0821; // Dark navy background
        if (y == 32 || y == 62 || y == 92 || y == 122)
            pixel = 16'h0210; // Divider lines

        text_on = 0;
        ch = " ";
        glyph = 35'b0;
        line_id = 0;
        char_idx = 0;
        px_in_char = 0;
        py_in_line = 0;

        if (x >= 24 && x < 216) begin
            char_idx = ((x - 8'd24) / 8'd12); // 0..15 chars
            px_in_char = (((x - 8'd24) % 8'd12) >> 1); // 0..5 (divide by 2)

            if (y >= 10 && y < 24) begin
                line_id = 0;
                py_in_line = ((y - 8'd10) >> 1); // 0..6
                case (char_idx)
                    0:  ch = "T"; 1:  ch = "I"; 2:  ch = "M"; 3:  ch = "E"; 4:  ch = "R";
                    5:  ch = ":"; 6:  ch = " "; 7:  ch = " "; 8:  ch = " "; 9:  ch = " ";
                    10: ch = " "; 11: ch = " ";
                    12: ch = hex2ascii(auto_digits[15:12]);
                    13: ch = hex2ascii(auto_digits[11:8]);
                    14: ch = hex2ascii(auto_digits[7:4]);
                    15: ch = hex2ascii(auto_digits[3:0]);
                    default: ch = " ";
                endcase
            end else if (y >= 40 && y < 54) begin
                line_id = 1;
                py_in_line = ((y - 8'd40) >> 1);
                case (char_idx)
                    0:  ch = "B"; 1:  ch = "T"; 2:  ch = "N"; 3:  ch = " "; 4:  ch = "C";
                    5:  ch = "N"; 6:  ch = "T"; 7:  ch = ":"; 8:  ch = " "; 9:  ch = " ";
                    10: ch = " "; 11: ch = " ";
                    12: ch = hex2ascii(manual_digits[15:12]);
                    13: ch = hex2ascii(manual_digits[11:8]);
                    14: ch = hex2ascii(manual_digits[7:4]);
                    15: ch = hex2ascii(manual_digits[3:0]);
                    default: ch = " ";
                endcase
            end else if (y >= 70 && y < 84) begin
                line_id = 2;
                py_in_line = ((y - 8'd70) >> 1);
                case (char_idx)
                    0:  ch = "B"; 1:  ch = "U"; 2:  ch = "T"; 3:  ch = "T"; 4:  ch = "O";
                    5:  ch = "N"; 6:  ch = ":"; 7:  ch = " "; 8:  ch = " ";
                    9:  ch = s_raw ? "H" : "L";
                    10: ch = s_raw ? "I" : "O";
                    11: ch = s_raw ? "G" : "W";
                    12: ch = s_raw ? "H" : " ";
                    default: ch = " ";
                endcase
            end else if (y >= 100 && y < 114) begin
                line_id = 3;
                py_in_line = ((y - 8'd100) >> 1);
                case (char_idx)
                    0:  ch = "P"; 1:  ch = "R"; 2:  ch = "E"; 3:  ch = "S"; 4:  ch = "S";
                    5:  ch = " "; 6:  ch = "T"; 7:  ch = "O"; 8:  ch = " "; 9:  ch = "C";
                    10: ch = "O"; 11: ch = "U"; 12: ch = "N"; 13: ch = "T"; 14: ch = "!";
                    default: ch = " ";
                endcase
            end

            glyph = font(ch);
            if (px_in_char < 5 && py_in_line < 7) begin
                text_on = glyph[34 - py_in_line * 5 - px_in_char];
            end

            if (text_on) begin
                case (line_id)
                    0: pixel = 16'h07FF; // Cyan timer
                    1: pixel = 16'hFFE0; // Bright yellow button count
                    2: pixel = s_raw ? 16'h07E0 : 16'hF800; // Green HIGH, Red LOW (pressed)
                    3: pixel = 16'hFFFF; // White hint
                endcase
            end
        end
    end
endmodule

`default_nettype wire
