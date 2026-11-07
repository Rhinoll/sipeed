`timescale 1ns/1ps
`default_nettype none

// Continuous BH1750 reader for the final light meter.
//   init : Power On (0x01), Continuous H-Resolution mode (0x10), wait FIRST_WAIT_US
//   loop : every PERIOD_US read 2 bytes, lux = raw / 1.2 (exact integer result)
//   error: any NACK -> STOP, sensor_ok = 0, wait RETRY_US, re-init
// sample_valid pulses after every attempt (success or failure), so the UART/display
// also report a missing sensor.
//
// Wiring check before every init/read sequence: both lines are pulled low for 10 us,
// released, and must read HIGH 50 us later (GY-302 pull-ups). Without it a broken or
// grounded SDA wire reads as permanent ACK + data 0x0000, i.e. a fake "OK, 0 lx"
// (this exact fault happened on the real board, 07.11.2026). Failure -> line_fault = 1.
module bh1750_reader #(
    parameter integer CLK_HZ        = 27000000,
    parameter [6:0]   ADDR          = 7'h23,
    parameter integer BOOT_US       = 20000,
    parameter integer FIRST_WAIT_US = 180000,
    parameter integer PERIOD_US     = 250000,
    parameter integer RETRY_US      = 500000
)(
    input  wire        clk,
    input  wire        reset,
    input  wire        scl_in,      // synchronized pin levels
    input  wire        sda_in,
    output wire        scl_low,     // open-drain "pull low" requests
    output wire        sda_low,
    output reg         sensor_ok,
    output reg         line_fault,  // SDA/SCL not pulled up: wire broken or shorted
    output reg  [15:0] raw,
    output reg  [15:0] lux,
    output reg         sample_valid
);
    localparam integer CYC_US     = CLK_HZ / 1000000;
    localparam integer BOOT_CYC   = CYC_US * BOOT_US;
    localparam integer FIRST_CYC  = CYC_US * FIRST_WAIT_US;
    localparam integer PERIOD_CYC = CYC_US * PERIOD_US;
    localparam integer RETRY_CYC  = CYC_US * RETRY_US;
    localparam integer LT_PULL    = CYC_US * 10;
    localparam integer LT_REL     = CYC_US * 50;

    localparam [2:0] C_START = 3'd1, C_STOP = 3'd2, C_WRITE = 3'd3, C_RACK = 3'd4, C_RNACK = 3'd5;

    // Micro-program: {last, cmd[2:0], data[7:0]}
    localparam [3:0] PC_INIT = 4'd0, PC_INIT_END = 4'd7, PC_READ = 4'd8, PC_READ_END = 4'd12;
    function [11:0] prog;
        input [3:0] pc;
        begin
            case (pc)
                4'd0:  prog = {1'b0, C_START, 8'h00};
                4'd1:  prog = {1'b0, C_WRITE, ADDR, 1'b0};
                4'd2:  prog = {1'b0, C_WRITE, 8'h01};       // Power On
                4'd3:  prog = {1'b0, C_STOP,  8'h00};
                4'd4:  prog = {1'b0, C_START, 8'h00};
                4'd5:  prog = {1'b0, C_WRITE, ADDR, 1'b0};
                4'd6:  prog = {1'b0, C_WRITE, 8'h10};       // Continuous H-Res (1 lx, 120 ms)
                4'd7:  prog = {1'b1, C_STOP,  8'h00};
                4'd8:  prog = {1'b0, C_START, 8'h00};
                4'd9:  prog = {1'b0, C_WRITE, ADDR, 1'b1};  // Read address
                4'd10: prog = {1'b0, C_RACK,  8'h00};       // MSB
                4'd11: prog = {1'b0, C_RNACK, 8'h00};       // LSB
                4'd12: prog = {1'b1, C_STOP,  8'h00};
                default: prog = {1'b1, C_STOP, 8'h00};
            endcase
        end
    endfunction

    reg        i2c_go  = 1'b0;
    reg  [2:0] i2c_cmd = 3'd0;
    reg  [7:0] i2c_din = 8'd0;
    wire [7:0] i2c_dout;
    wire       i2c_nack, i2c_busy, i2c_done;
    wire       m_scl, m_sda_oe, m_sda_unused;

    reg lt_pull = 1'b0;   // line test: force both lines low
    assign scl_low = lt_pull | ~m_scl;
    assign sda_low = lt_pull | m_sda_oe;

    i2c_master #(.CLK_HZ(CLK_HZ), .I2C_SPEED(100000)) master (
        .clk(clk), .reset(reset),
        .start_cmd(i2c_go), .cmd(i2c_cmd), .din(i2c_din), .dout(i2c_dout),
        .ack_error(i2c_nack), .busy(i2c_busy), .done(i2c_done),
        .scl(m_scl), .sda_in(sda_in), .sda_out(m_sda_unused), .sda_oe(m_sda_oe)
    );

    reg  [7:0]  msb = 8'd0;
    reg  [7:0]  lsb = 8'd0;
    wire [47:0] lux_product = {msb, lsb} * 32'd3579139414; // ceil(2^32*5/6): exact raw/1.2

    localparam [3:0] S_BOOT = 4'd0, S_ISSUE = 4'd1, S_WAIT = 4'd2, S_FIRST = 4'd3,
                     S_PUBLISH = 4'd4, S_PERIOD = 4'd5, S_ERR_STOP = 4'd6, S_RETRY = 4'd7,
                     S_LT_PULL = 4'd8, S_LT_REL = 4'd9;
    reg [3:0]  st = S_BOOT;
    reg [3:0]  pc = 4'd0;
    reg [31:0] timer = 0;
    reg [31:0] period_timer = 0;
    reg        err_stop_sent = 1'b0;

    wire [11:0] op = prog(pc);

    always @(posedge clk) begin
        if (reset) begin
            st <= S_BOOT;
            pc <= PC_INIT;
            timer <= 0;
            period_timer <= 0;
            i2c_go <= 1'b0;
            i2c_cmd <= 3'd0;
            i2c_din <= 8'd0;
            msb <= 8'd0;
            lsb <= 8'd0;
            sensor_ok <= 1'b0;
            line_fault <= 1'b0;
            lt_pull <= 1'b0;
            raw <= 16'd0;
            lux <= 16'd0;
            sample_valid <= 1'b0;
            err_stop_sent <= 1'b0;
        end else begin
            i2c_go <= 1'b0;
            sample_valid <= 1'b0;
            period_timer <= period_timer + 1'b1;

            case (st)
                S_BOOT: begin
                    if (timer >= BOOT_CYC) begin timer <= 0; pc <= PC_INIT; lt_pull <= 1'b1; st <= S_LT_PULL; end
                    else timer <= timer + 1'b1;
                end
                // Wiring check before every sequence (pc = PC_INIT or PC_READ)
                S_LT_PULL: begin
                    if (timer >= LT_PULL) begin timer <= 0; lt_pull <= 1'b0; st <= S_LT_REL; end
                    else timer <= timer + 1'b1;
                end
                S_LT_REL: begin
                    if (timer >= LT_REL) begin
                        timer <= 0;
                        if (scl_in && sda_in) begin
                            line_fault <= 1'b0;
                            st <= S_ISSUE;
                        end else begin
                            line_fault <= 1'b1;
                            sensor_ok <= 1'b0;
                            sample_valid <= 1'b1;
                            pc <= PC_INIT;     // sensor may have lost power: re-init later
                            st <= S_RETRY;
                        end
                    end else timer <= timer + 1'b1;
                end
                S_ISSUE: begin
                    i2c_cmd <= op[10:8];
                    i2c_din <= op[7:0];
                    i2c_go <= 1'b1;
                    st <= S_WAIT;
                end
                S_WAIT: if (i2c_done) begin
                    if (op[10:8] == C_WRITE && i2c_nack) begin
                        st <= S_ERR_STOP;
                    end else begin
                        if (op[10:8] == C_RACK)  msb <= i2c_dout;
                        if (op[10:8] == C_RNACK) lsb <= i2c_dout;
                        if (op[11]) begin
                            timer <= 0;
                            st <= (pc == PC_INIT_END) ? S_FIRST : S_PUBLISH;
                        end else begin
                            pc <= pc + 1'b1;
                            st <= S_ISSUE;
                        end
                    end
                end
                S_FIRST: begin
                    if (timer >= FIRST_CYC) begin
                        timer <= 0; period_timer <= 0; pc <= PC_READ; lt_pull <= 1'b1; st <= S_LT_PULL;
                    end else timer <= timer + 1'b1;
                end
                S_PUBLISH: begin
                    raw <= {msb, lsb};
                    lux <= lux_product[47:32];
                    sensor_ok <= 1'b1;
                    sample_valid <= 1'b1;
                    st <= S_PERIOD;
                end
                S_PERIOD: begin
                    if (period_timer >= PERIOD_CYC) begin
                        timer <= 0; period_timer <= 0; pc <= PC_READ; lt_pull <= 1'b1; st <= S_LT_PULL;
                    end
                end
                S_ERR_STOP: begin
                    if (!err_stop_sent) begin
                        i2c_cmd <= C_STOP;
                        i2c_go <= 1'b1;
                        err_stop_sent <= 1'b1;
                    end else if (i2c_done) begin
                        err_stop_sent <= 1'b0;
                        sensor_ok <= 1'b0;
                        sample_valid <= 1'b1;
                        timer <= 0;
                        st <= S_RETRY;
                    end
                end
                S_RETRY: begin
                    if (timer >= RETRY_CYC) begin timer <= 0; pc <= PC_INIT; lt_pull <= 1'b1; st <= S_LT_PULL; end
                    else timer <= timer + 1'b1;
                end
                default: st <= S_BOOT;
            endcase
        end
    end
endmodule

`default_nettype wire
