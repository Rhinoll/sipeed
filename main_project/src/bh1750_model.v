`timescale 1ns/1ps

// Testbench-only: cycle-based behavioural model of a BH1750 I2C slave.
// Returns `data` (latched at the start of each read) once Power On + a measurement
// mode command (0x10 / 0x20) were received; before that it returns 0x0000.
module bh1750_model #(
    parameter [6:0] ADDR = 7'h23
)(
    input wire        clk,
    input wire [15:0] data,
    inout wire        scl,
    inout wire        sda
);
    reg sda_low = 1'b0;
    assign sda = sda_low ? 1'b0 : 1'bz;

    wire scl_v = (scl !== 1'b0);
    wire sda_v = (sda !== 1'b0);
    reg  scl_d = 1'b1, sda_d = 1'b1;

    localparam IDLE = 0, ADR = 1, ACK_A = 2, RECV = 3, ACK_R = 4, SEND = 5, MACK = 6;
    reg [2:0]  st = IDLE;
    reg [3:0]  bitcnt = 0;
    reg [7:0]  sh = 0;
    reg        rw = 0;
    reg        byte_sel = 0;
    reg        master_ack = 0;
    reg        powered = 0;
    reg        measured = 0;
    reg [15:0] out = 16'h0000;
    wire [15:0] snap = measured ? data : 16'h0000;
    wire [7:0]  cur = byte_sel ? out[7:0] : out[15:8];

    always @(posedge clk) begin
        scl_d <= scl_v;
        sda_d <= sda_v;
        if (scl_d && scl_v && sda_d && !sda_v) begin          // START
            st <= ADR; bitcnt <= 0; sda_low <= 1'b0;
        end else if (scl_d && scl_v && !sda_d && sda_v) begin // STOP
            st <= IDLE; sda_low <= 1'b0;
        end else if (!scl_d && scl_v) begin                   // SCL rising
            case (st)
                ADR, RECV: begin sh <= {sh[6:0], sda_v}; bitcnt <= bitcnt + 1'b1; end
                MACK: master_ack <= !sda_v;
                default: ;
            endcase
        end else if (scl_d && !scl_v) begin                   // SCL falling
            case (st)
                ADR: if (bitcnt == 8) begin
                    if (sh[7:1] == ADDR) begin sda_low <= 1'b1; rw <= sh[0]; st <= ACK_A; end
                    else st <= IDLE;
                end
                ACK_A: begin
                    bitcnt <= 0;
                    if (rw) begin out <= snap; byte_sel <= 0; sda_low <= !snap[15]; st <= SEND; end
                    else begin sda_low <= 1'b0; st <= RECV; end
                end
                RECV: if (bitcnt == 8) begin
                    sda_low <= 1'b1;
                    st <= ACK_R;
                    if (sh == 8'h01) powered <= 1'b1;
                    if ((sh == 8'h10 || sh == 8'h20) && powered) measured <= 1'b1;
                end
                ACK_R: begin sda_low <= 1'b0; bitcnt <= 0; st <= RECV; end
                SEND: begin
                    if (bitcnt == 7) begin sda_low <= 1'b0; st <= MACK; end
                    else begin bitcnt <= bitcnt + 1'b1; sda_low <= !cur[6 - bitcnt]; end
                end
                MACK: if (master_ack) begin
                    byte_sel <= 1'b1; bitcnt <= 0; sda_low <= !out[7]; st <= SEND;
                end else st <= IDLE;
                default: ;
            endcase
        end
    end
endmodule
