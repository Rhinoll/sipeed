`timescale 1ns/1ps
`default_nettype none

// Diagnostic controller for a GY-302 / BH1750 wired to FPGA pins 31 and 32.
// It repeats this cycle every PERIOD_US:
//   1. Line test. Both pins are pulled low for 10 us, then released, and are
//      sampled 50 us later. A released line reads HIGH only if a pull-up
//      resistor is connected to it. The GY-302 module has its own pull-ups,
//      so HIGH means the wire is connected and the module has power.
//      The FPGA pins have PULL_MODE=NONE so they cannot mask a fault.
//   2. I2C scan of addresses 0x08..0x77 with pin31=SCL and pin32=SDA.
//   3. If neither 0x23 nor 0x5C answered, 0x23 and 0x5C are probed again
//      with the two pins swapped. This detects SDA/SCL wires that are
//      crossed over.
//   4. If the BH1750 was found: Power On (0x01), One-Time H-Res (0x20),
//      wait MEAS_WAIT_US, then read 2 bytes. lux = raw / 1.2.
//   5. Pulse report_strobe and wait for report_done (from the UART reporter).
module bh1750_probe #(
    parameter integer CLK_HZ       = 27000000,
    parameter integer BOOT_US      = 50000,
    parameter integer MEAS_WAIT_US = 200000,
    parameter integer PERIOD_US    = 500000
)(
    input  wire        clk,
    input  wire        reset,

    // Physical pins: synchronized inputs and open-drain "pull low" requests
    input  wire        p31_in,
    input  wire        p32_in,
    output wire        p31_low,
    output wire        p32_low,

    // Results
    output reg  [15:0] cycle_cnt,
    output reg         p31_ok,      // pin 31 has a pull-up (released line reads 1)
    output reg         p32_ok,      // pin 32 has a pull-up
    output reg  [6:0]  ack_count,   // number of ACKing addresses in normal scan
    output reg         first_valid,
    output reg  [6:0]  first_addr,  // lowest ACKing address in normal scan
    output reg         dev_found,   // BH1750 (0x23 or 0x5C) answered
    output reg  [6:0]  dev_addr,
    output reg         swapped,     // device answered only with pins swapped
    output reg  [2:0]  result,
    output reg  [15:0] raw,
    output reg  [15:0] lux,

    output reg         report_strobe,
    input  wire        report_done
);
    localparam integer CYC_US    = CLK_HZ / 1000000;
    localparam integer BOOT_CYC  = CYC_US * BOOT_US;
    localparam integer LT_PULL   = CYC_US * 10;
    localparam integer LT_REL    = CYC_US * 50;
    localparam integer MEAS_CYC  = CYC_US * MEAS_WAIT_US;
    localparam integer PER_CYC   = CYC_US * PERIOD_US;

    // Result codes (must match probe_reporter)
    localparam [2:0] RES_OK     = 3'd0;
    localparam [2:0] RES_LINES  = 3'd1;
    localparam [2:0] RES_NODEV  = 3'd2;
    localparam [2:0] RES_NAKPWR = 3'd3;
    localparam [2:0] RES_NAKMOD = 3'd4;
    localparam [2:0] RES_NAKRD  = 3'd5;
    localparam [2:0] RES_WAIT   = 3'd7;

    // I2C master commands
    localparam [2:0] C_START = 3'd1;
    localparam [2:0] C_STOP  = 3'd2;
    localparam [2:0] C_WRITE = 3'd3;
    localparam [2:0] C_RACK  = 3'd4;
    localparam [2:0] C_RNACK = 3'd5;

    // ---------------------------------------------------------------
    // I2C master and pin multiplexing
    // ---------------------------------------------------------------
    reg        i2c_go  = 1'b0;
    reg  [2:0] i2c_cmd = 3'd0;
    reg  [7:0] i2c_din = 8'd0;
    wire [7:0] i2c_dout;
    wire       i2c_nack;
    wire       i2c_busy;
    wire       i2c_done;
    wire       m_scl;      // 1 = release SCL
    wire       m_sda_oe;   // 1 = pull SDA low
    wire       m_sda_unused;

    reg lt_active = 1'b0;  // line test owns the pins
    reg lt_pull   = 1'b0;

    wire log_scl_low = ~m_scl;
    wire log_sda_low = m_sda_oe;
    wire log_sda_in  = swapped ? p31_in : p32_in;

    assign p31_low = lt_active ? lt_pull : (swapped ? log_sda_low : log_scl_low);
    assign p32_low = lt_active ? lt_pull : (swapped ? log_scl_low : log_sda_low);

    i2c_master #(
        .CLK_HZ(CLK_HZ),
        .I2C_SPEED(100000)
    ) master (
        .clk(clk),
        .reset(reset),
        .start_cmd(i2c_go),
        .cmd(i2c_cmd),
        .din(i2c_din),
        .dout(i2c_dout),
        .ack_error(i2c_nack),
        .busy(i2c_busy),
        .done(i2c_done),
        .scl(m_scl),
        .sda_in(log_sda_in),
        .sda_out(m_sda_unused),
        .sda_oe(m_sda_oe)
    );

    // lux = raw / 1.2 = raw * 5 / 6, computed as raw * ceil(2^32 * 5 / 6) >> 32.
    // The result is exact for every 16-bit raw value.
    wire [47:0] lux_product = raw * 32'd3579139414;

    // ---------------------------------------------------------------
    // Main FSM
    // ---------------------------------------------------------------
    localparam [4:0]
        S_BOOT       = 5'd0,
        S_LT_PULL    = 5'd1,
        S_LT_REL     = 5'd2,
        S_SCAN_BEGIN = 5'd3,
        S_SCAN_START = 5'd4,
        S_SCAN_ADDR  = 5'd5,
        S_SCAN_CHK   = 5'd6,
        S_SCAN_NEXT  = 5'd7,
        S_SCAN_DONE  = 5'd8,
        S_PWR_S      = 5'd9,
        S_PWR_A      = 5'd10,
        S_PWR_C      = 5'd11,
        S_PWR_D      = 5'd12,
        S_MOD_S      = 5'd13,
        S_MOD_A      = 5'd14,
        S_MOD_C      = 5'd15,
        S_MOD_D      = 5'd16,
        S_MEAS_WAIT  = 5'd17,
        S_RD_S       = 5'd18,
        S_RD_A       = 5'd19,
        S_RD_M       = 5'd20,
        S_RD_L       = 5'd21,
        S_RD_E       = 5'd22,
        S_CALC       = 5'd23,
        S_FAIL_STOP  = 5'd24,
        S_REPORT     = 5'd25,
        S_REPORT_W   = 5'd26,
        S_PERIOD     = 5'd27,
        S_WAIT_I2C   = 5'd28;

    reg [4:0]  st  = S_BOOT;
    reg [4:0]  ret = S_BOOT;
    reg [31:0] timer = 0;
    reg [31:0] period_timer = 0;
    reg [6:0]  scan_addr = 0;
    reg        found23 = 0;
    reg        found5c = 0;
    reg [7:0]  msb = 0;

    always @(posedge clk) begin
        if (reset) begin
            st <= S_BOOT;
            ret <= S_BOOT;
            timer <= 0;
            period_timer <= 0;
            i2c_go <= 1'b0;
            i2c_cmd <= 3'd0;
            i2c_din <= 8'd0;
            lt_active <= 1'b0;
            lt_pull <= 1'b0;
            scan_addr <= 7'd0;
            found23 <= 1'b0;
            found5c <= 1'b0;
            msb <= 8'd0;
            cycle_cnt <= 16'd0;
            p31_ok <= 1'b0;
            p32_ok <= 1'b0;
            ack_count <= 7'd0;
            first_valid <= 1'b0;
            first_addr <= 7'd0;
            dev_found <= 1'b0;
            dev_addr <= 7'd0;
            swapped <= 1'b0;
            result <= RES_WAIT;
            raw <= 16'd0;
            lux <= 16'd0;
            report_strobe <= 1'b0;
        end else begin
            i2c_go <= 1'b0;
            report_strobe <= 1'b0;
            period_timer <= period_timer + 1'b1;

            case (st)
                S_BOOT: begin
                    if (timer >= BOOT_CYC) begin
                        timer <= 0;
                        period_timer <= 0;
                        lt_active <= 1'b1;
                        lt_pull <= 1'b1;
                        st <= S_LT_PULL;
                    end else timer <= timer + 1'b1;
                end

                // ---- 1. Pull-up test --------------------------------
                S_LT_PULL: begin
                    if (timer >= LT_PULL) begin
                        timer <= 0;
                        lt_pull <= 1'b0;
                        st <= S_LT_REL;
                    end else timer <= timer + 1'b1;
                end
                S_LT_REL: begin
                    if (timer >= LT_REL) begin
                        timer <= 0;
                        p31_ok <= p31_in;
                        p32_ok <= p32_in;
                        lt_active <= 1'b0;
                        swapped <= 1'b0;
                        st <= S_SCAN_BEGIN;
                    end else timer <= timer + 1'b1;
                end

                // ---- 2/3. Address scan ------------------------------
                S_SCAN_BEGIN: begin
                    scan_addr <= 7'h08;
                    ack_count <= 7'd0;
                    first_valid <= 1'b0;
                    first_addr <= 7'd0;
                    found23 <= 1'b0;
                    found5c <= 1'b0;
                    dev_found <= 1'b0;
                    st <= S_SCAN_START;
                end
                S_SCAN_START: begin
                    i2c_cmd <= C_START; i2c_go <= 1'b1;
                    ret <= S_SCAN_ADDR; st <= S_WAIT_I2C;
                end
                S_SCAN_ADDR: begin
                    i2c_cmd <= C_WRITE; i2c_din <= {scan_addr, 1'b0}; i2c_go <= 1'b1;
                    ret <= S_SCAN_CHK; st <= S_WAIT_I2C;
                end
                S_SCAN_CHK: begin
                    if (!i2c_nack) begin
                        if (!swapped) begin
                            ack_count <= ack_count + 1'b1;
                            if (!first_valid) begin
                                first_valid <= 1'b1;
                                first_addr <= scan_addr;
                            end
                        end
                        if (scan_addr == 7'h23) found23 <= 1'b1;
                        if (scan_addr == 7'h5C) found5c <= 1'b1;
                    end
                    i2c_cmd <= C_STOP; i2c_go <= 1'b1;
                    ret <= S_SCAN_NEXT; st <= S_WAIT_I2C;
                end
                S_SCAN_NEXT: begin
                    if (!swapped) begin
                        if (scan_addr == 7'h77) st <= S_SCAN_DONE;
                        else begin scan_addr <= scan_addr + 1'b1; st <= S_SCAN_START; end
                    end else begin
                        if (scan_addr == 7'h23) begin scan_addr <= 7'h5C; st <= S_SCAN_START; end
                        else st <= S_SCAN_DONE;
                    end
                end
                S_SCAN_DONE: begin
                    if (!(p31_ok && p32_ok)) begin
                        result <= RES_LINES;
                        st <= S_REPORT;
                    end else if (found23 || found5c) begin
                        dev_found <= 1'b1;
                        dev_addr <= found23 ? 7'h23 : 7'h5C;
                        st <= S_PWR_S;
                    end else if (!swapped) begin
                        swapped <= 1'b1;          // retry with SDA/SCL crossed
                        scan_addr <= 7'h23;
                        st <= S_SCAN_START;
                    end else begin
                        swapped <= 1'b0;
                        result <= RES_NODEV;
                        st <= S_REPORT;
                    end
                end

                // ---- 4. Power On (0x01) -----------------------------
                S_PWR_S: begin
                    i2c_cmd <= C_START; i2c_go <= 1'b1;
                    ret <= S_PWR_A; st <= S_WAIT_I2C;
                end
                S_PWR_A: begin
                    i2c_cmd <= C_WRITE; i2c_din <= {dev_addr, 1'b0}; i2c_go <= 1'b1;
                    ret <= S_PWR_C; st <= S_WAIT_I2C;
                end
                S_PWR_C: begin
                    if (i2c_nack) begin result <= RES_NAKPWR; st <= S_FAIL_STOP; end
                    else begin
                        i2c_cmd <= C_WRITE; i2c_din <= 8'h01; i2c_go <= 1'b1;
                        ret <= S_PWR_D; st <= S_WAIT_I2C;
                    end
                end
                S_PWR_D: begin
                    if (i2c_nack) begin result <= RES_NAKPWR; st <= S_FAIL_STOP; end
                    else begin
                        i2c_cmd <= C_STOP; i2c_go <= 1'b1;
                        ret <= S_MOD_S; st <= S_WAIT_I2C;
                    end
                end

                // ---- One-Time H-Resolution mode (0x20) ---------------
                S_MOD_S: begin
                    i2c_cmd <= C_START; i2c_go <= 1'b1;
                    ret <= S_MOD_A; st <= S_WAIT_I2C;
                end
                S_MOD_A: begin
                    i2c_cmd <= C_WRITE; i2c_din <= {dev_addr, 1'b0}; i2c_go <= 1'b1;
                    ret <= S_MOD_C; st <= S_WAIT_I2C;
                end
                S_MOD_C: begin
                    if (i2c_nack) begin result <= RES_NAKMOD; st <= S_FAIL_STOP; end
                    else begin
                        i2c_cmd <= C_WRITE; i2c_din <= 8'h20; i2c_go <= 1'b1;
                        ret <= S_MOD_D; st <= S_WAIT_I2C;
                    end
                end
                S_MOD_D: begin
                    if (i2c_nack) begin result <= RES_NAKMOD; st <= S_FAIL_STOP; end
                    else begin
                        i2c_cmd <= C_STOP; i2c_go <= 1'b1;
                        timer <= 0;
                        ret <= S_MEAS_WAIT; st <= S_WAIT_I2C;
                    end
                end
                S_MEAS_WAIT: begin
                    if (timer >= MEAS_CYC) begin timer <= 0; st <= S_RD_S; end
                    else timer <= timer + 1'b1;
                end

                // ---- Read 2 bytes -----------------------------------
                S_RD_S: begin
                    i2c_cmd <= C_START; i2c_go <= 1'b1;
                    ret <= S_RD_A; st <= S_WAIT_I2C;
                end
                S_RD_A: begin
                    i2c_cmd <= C_WRITE; i2c_din <= {dev_addr, 1'b1}; i2c_go <= 1'b1;
                    ret <= S_RD_M; st <= S_WAIT_I2C;
                end
                S_RD_M: begin
                    if (i2c_nack) begin result <= RES_NAKRD; st <= S_FAIL_STOP; end
                    else begin
                        i2c_cmd <= C_RACK; i2c_go <= 1'b1;
                        ret <= S_RD_L; st <= S_WAIT_I2C;
                    end
                end
                S_RD_L: begin
                    msb <= i2c_dout;
                    i2c_cmd <= C_RNACK; i2c_go <= 1'b1;
                    ret <= S_RD_E; st <= S_WAIT_I2C;
                end
                S_RD_E: begin
                    raw <= {msb, i2c_dout};
                    i2c_cmd <= C_STOP; i2c_go <= 1'b1;
                    ret <= S_CALC; st <= S_WAIT_I2C;
                end
                S_CALC: begin
                    lux <= lux_product[47:32];
                    result <= RES_OK;
                    st <= S_REPORT;
                end

                S_FAIL_STOP: begin
                    i2c_cmd <= C_STOP; i2c_go <= 1'b1;
                    ret <= S_REPORT; st <= S_WAIT_I2C;
                end

                // ---- 5. Report and wait for next period --------------
                S_REPORT: begin
                    report_strobe <= 1'b1;
                    st <= S_REPORT_W;
                end
                S_REPORT_W: begin
                    if (report_done) st <= S_PERIOD;
                end
                S_PERIOD: begin
                    if (period_timer >= PER_CYC) begin
                        period_timer <= 0;
                        cycle_cnt <= cycle_cnt + 1'b1;
                        timer <= 0;
                        lt_active <= 1'b1;
                        lt_pull <= 1'b1;
                        st <= S_LT_PULL;
                    end
                end

                S_WAIT_I2C: begin
                    if (i2c_done) st <= ret;
                end

                default: st <= S_BOOT;
            endcase
        end
    end
endmodule

`default_nettype wire
