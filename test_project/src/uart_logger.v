`timescale 1ns/1ps
`default_nettype none

// Formats and sends diagnostic text over UART pin at 115200 baud.
module uart_logger(
    input wire clk,
    input wire reset,
    input wire click_event,
    input wire [7:0] click_btn,
    input wire [15:0] digits,
    input wire lcd_frame_done,
    output wire ser_tx
);
    reg uart_start = 0;
    reg [7:0] uart_byte = 0;
    wire uart_busy;

    uart_tx #(.CLK_HZ(27000000), .BAUD(115200)) utx(
        .clk(clk), .reset(reset), .start(uart_start),
        .data(uart_byte), .tx(ser_tx), .busy(uart_busy)
    );

    // Message buffer: up to 32 characters
    reg [7:0] msg_buf [0:31];
    reg [5:0] msg_len = 0;
    reg [5:0] msg_idx = 0;
    reg sending = 0;

    // Trigger flags
    reg boot_sent = 0;
    reg prev_frame_done = 0;

    function [7:0] hex_to_ascii;
        input [3:0] val;
        begin
            hex_to_ascii = (val < 10) ? (8'h30 + {4'd0, val}) : (8'h41 + {4'd0, val - 4'd10});
        end
    endfunction

    always @(posedge clk) begin
        if (reset) begin
            uart_start <= 0;
            uart_byte <= 0;
            msg_len <= 0;
            msg_idx <= 0;
            sending <= 0;
            boot_sent <= 0;
            prev_frame_done <= 0;
        end else begin
            uart_start <= 0;
            prev_frame_done <= lcd_frame_done;

            if (!sending) begin
                if (!boot_sent) begin
                    boot_sent <= 1;
                    // "Tang Nano 9K: READY\r\n" (21 chars)
                    msg_buf[0] <= "T"; msg_buf[1] <= "a"; msg_buf[2] <= "n"; msg_buf[3] <= "g";
                    msg_buf[4] <= " "; msg_buf[5] <= "N"; msg_buf[6] <= "a"; msg_buf[7] <= "n";
                    msg_buf[8] <= "o"; msg_buf[9] <= " "; msg_buf[10]<= "9"; msg_buf[11]<= "K";
                    msg_buf[12]<= ":"; msg_buf[13]<= " "; msg_buf[14]<= "R"; msg_buf[15]<= "E";
                    msg_buf[16]<= "A"; msg_buf[17]<= "D"; msg_buf[18]<= "Y"; msg_buf[19]<= 8'h0D;
                    msg_buf[20]<= 8'h0A;
                    msg_len <= 21;
                    msg_idx <= 0;
                    sending <= 1;
                end else if (click_event) begin
                    // "S1: COUNT=0001\r\n" (16 chars)
                    msg_buf[0] <= "S";
                    msg_buf[1] <= click_btn;
                    msg_buf[2] <= ":";
                    msg_buf[3] <= " ";
                    msg_buf[4] <= "C";
                    msg_buf[5] <= "O";
                    msg_buf[6] <= "U";
                    msg_buf[7] <= "N";
                    msg_buf[8] <= "T";
                    msg_buf[9] <= "=";
                    msg_buf[10]<= hex_to_ascii(digits[15:12]);
                    msg_buf[11]<= hex_to_ascii(digits[11:8]);
                    msg_buf[12]<= hex_to_ascii(digits[7:4]);
                    msg_buf[13]<= hex_to_ascii(digits[3:0]);
                    msg_buf[14]<= 8'h0D;
                    msg_buf[15]<= 8'h0A;
                    msg_len <= 16;
                    msg_idx <= 0;
                    sending <= 1;
                end else if (!prev_frame_done && lcd_frame_done) begin
                    // "LCD: DRAWN\r\n" (12 chars)
                    msg_buf[0] <= "L"; msg_buf[1] <= "C"; msg_buf[2] <= "D"; msg_buf[3] <= ":";
                    msg_buf[4] <= " "; msg_buf[5] <= "D"; msg_buf[6] <= "R"; msg_buf[7] <= "A";
                    msg_buf[8] <= "W"; msg_buf[9] <= "N"; msg_buf[10]<= 8'h0D; msg_buf[11]<= 8'h0A;
                    msg_len <= 12;
                    msg_idx <= 0;
                    sending <= 1;
                end
            end else begin
                // Sending message bytes
                if (!uart_busy && !uart_start) begin
                    if (msg_idx < msg_len) begin
                        uart_byte <= msg_buf[msg_idx];
                        uart_start <= 1;
                        msg_idx <= msg_idx + 1'b1;
                    end else begin
                        sending <= 0;
                    end
                end
            end
        end
    end
endmodule

`default_nettype wire
