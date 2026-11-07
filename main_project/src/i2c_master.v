`timescale 1ns/1ps
`default_nettype none

// Low-level I2C Master controller.
// At 27 MHz, 100 kHz I2C clock = 270 system cycles.
// Quarter-cycle timer = 67 cycles (270 / 4).
//
// One command per start_cmd pulse: START, STOP, WRITE (8 bits + slave ACK -> ack_error),
// READ_ACK / READ_NACK (8 bits + master ACK/NACK -> dout). `done` pulses when finished.
// Every bit takes 4 phases of a quarter period:
//   phase 0: SCL low, SDA changes   phase 1: SCL high
//   phase 2: SCL high, SDA sampled  phase 3: SCL low
// SDA is open drain (sda_oe=1 pulls low). `scl` is the logical level; the top level
// turns it into open drain too (scl=0 -> pull low, scl=1 -> release).
module i2c_master #(
    parameter integer CLK_HZ = 27000000,
    parameter integer I2C_SPEED = 100000
)(
    input wire clk,
    input wire reset,
    
    // Command interface
    input wire start_cmd,
    input wire [2:0] cmd,
    input wire [7:0] din,
    output reg [7:0] dout,
    output reg ack_error,
    output wire busy,
    output reg done,
    
    // Physical pins
    output reg scl,
    input wire sda_in,
    output wire sda_out,
    output reg sda_oe
);
    localparam integer QUARTER_TICKS = CLK_HZ / (4 * I2C_SPEED); // ~67

    // Commands
    localparam CMD_START     = 3'd1;
    localparam CMD_STOP      = 3'd2;
    localparam CMD_WRITE     = 3'd3;
    localparam CMD_READ_ACK  = 3'd4;
    localparam CMD_READ_NACK = 3'd5;

    // States
    localparam ST_IDLE       = 4'd0;
    localparam ST_START      = 4'd1;
    localparam ST_STOP       = 4'd2;
    localparam ST_WRITE_BIT  = 4'd3;
    localparam ST_WRITE_ACK  = 4'd4;
    localparam ST_READ_BIT   = 4'd5;
    localparam ST_READ_ACK   = 4'd6;

    reg [3:0] state = ST_IDLE;
    reg [7:0] q_counter = 0;
    reg [1:0] phase = 0;
    reg [2:0] bit_idx = 0;
    reg [7:0] shift_reg = 0;
    reg ack_bit = 0;

    assign busy = (state != ST_IDLE);
    assign sda_out = 1'b0; // Only pull low when sda_oe=1; float high when sda_oe=0

    wire q_tick = (q_counter == QUARTER_TICKS - 1);

    always @(posedge clk) begin
        if (reset) begin
            state <= ST_IDLE;
            q_counter <= 0;
            phase <= 0;
            bit_idx <= 0;
            scl <= 1'b1;
            sda_oe <= 1'b0; // Float high
            dout <= 8'd0;
            ack_error <= 1'b0;
            done <= 1'b0;
            shift_reg <= 8'd0;
            ack_bit <= 1'b0;
        end else begin
            done <= 1'b0;

            if (state == ST_IDLE) begin
                q_counter <= 0;
                phase <= 0;
                if (start_cmd) begin
                    case (cmd)
                        CMD_START: begin
                            state <= ST_START;
                        end
                        CMD_STOP: begin
                            state <= ST_STOP;
                        end
                        CMD_WRITE: begin
                            shift_reg <= din;
                            bit_idx <= 3'd7;
                            state <= ST_WRITE_BIT;
                        end
                        CMD_READ_ACK, CMD_READ_NACK: begin
                            ack_bit <= (cmd == CMD_READ_NACK); // 0=ACK, 1=NACK
                            bit_idx <= 3'd7;
                            state <= ST_READ_BIT;
                        end
                        default: begin
                            done <= 1'b1;
                        end
                    endcase
                end
            end else begin
                if (q_tick) begin
                    q_counter <= 0;
                    phase <= phase + 1'b1;

                    case (state)
                        // START / REPEATED START Condition
                        ST_START: begin
                            case (phase)
                                2'd0: begin
                                    scl <= 1'b0;
                                    sda_oe <= 1'b0; // Float SDA high while SCL is low
                                end
                                2'd1: begin
                                    scl <= 1'b1;    // SCL goes high while SDA is high
                                    sda_oe <= 1'b0;
                                end
                                2'd2: begin
                                    scl <= 1'b1;
                                    sda_oe <= 1'b1; // SDA drops while SCL is high -> START!
                                end
                                2'd3: begin
                                    scl <= 1'b0;    // SCL goes low, bus ready for data
                                    sda_oe <= 1'b1;
                                    state <= ST_IDLE;
                                    done <= 1'b1;
                                end
                            endcase
                        end

                        // STOP Condition
                        ST_STOP: begin
                            case (phase)
                                2'd0: begin
                                    scl <= 1'b0;
                                    sda_oe <= 1'b1; // Pull SDA low while SCL is low
                                end
                                2'd1: begin
                                    scl <= 1'b1;    // SCL goes high while SDA is low
                                    sda_oe <= 1'b1;
                                end
                                2'd2: begin
                                    scl <= 1'b1;
                                    sda_oe <= 1'b0; // SDA rises while SCL is high -> STOP!
                                end
                                2'd3: begin
                                    scl <= 1'b1;
                                    sda_oe <= 1'b0; // Bus idle high
                                    state <= ST_IDLE;
                                    done <= 1'b1;
                                end
                            endcase
                        end

                        // WRITE 8 bits
                        ST_WRITE_BIT: begin
                            case (phase)
                                2'd0: begin
                                    scl <= 1'b0;
                                    sda_oe <= !shift_reg[bit_idx]; // 0: oe=1 (pull low), 1: oe=0 (float high)
                                end
                                2'd1: scl <= 1'b1;
                                2'd2: scl <= 1'b1;
                                2'd3: begin
                                    scl <= 1'b0;
                                    if (bit_idx == 3'd0) begin
                                        state <= ST_WRITE_ACK;
                                    end else begin
                                        bit_idx <= bit_idx - 1'b1;
                                    end
                                end
                            endcase
                        end

                        // WRITE ACK bit from slave
                        ST_WRITE_ACK: begin
                            case (phase)
                                2'd0: begin
                                    scl <= 1'b0;
                                    sda_oe <= 1'b0; // Release SDA for slave ACK
                                end
                                2'd1: scl <= 1'b1;
                                2'd2: begin
                                    scl <= 1'b1;
                                    ack_error <= sda_in; // 0 = ACK, 1 = NACK
                                end
                                2'd3: begin
                                    scl <= 1'b0;
                                    state <= ST_IDLE;
                                    done <= 1'b1;
                                end
                            endcase
                        end

                        // READ 8 bits
                        ST_READ_BIT: begin
                            case (phase)
                                2'd0: begin
                                    scl <= 1'b0;
                                    sda_oe <= 1'b0; // Release SDA so slave can drive
                                end
                                2'd1: scl <= 1'b1;
                                2'd2: begin
                                    scl <= 1'b1;
                                    shift_reg[bit_idx] <= sda_in; // Sample data bit
                                end
                                2'd3: begin
                                    scl <= 1'b0;
                                    if (bit_idx == 3'd0) begin
                                        dout <= shift_reg; // bit 0 was sampled in phase 2
                                        state <= ST_READ_ACK;
                                    end else begin
                                        bit_idx <= bit_idx - 1'b1;
                                    end
                                end
                            endcase
                        end

                        // READ ACK/NACK sent by master
                        ST_READ_ACK: begin
                            case (phase)
                                2'd0: begin
                                    scl <= 1'b0;
                                    sda_oe <= !ack_bit; // 0 (ACK): oe=1 (pull low); 1 (NACK): oe=0 (float high)
                                end
                                2'd1: scl <= 1'b1;
                                2'd2: scl <= 1'b1;
                                2'd3: begin
                                    // SDA is NOT released here: changing SDA on the same edge
                                    // as SCL falls could look like a STOP. The next command
                                    // (READ/STOP) changes SDA in its phase 0 while SCL is low.
                                    scl <= 1'b0;
                                    state <= ST_IDLE;
                                    done <= 1'b1;
                                end
                            endcase
                        end

                        default: state <= ST_IDLE;
                    endcase
                end else begin
                    q_counter <= q_counter + 1'b1;
                end
            end
        end
    end
endmodule

`default_nettype wire
