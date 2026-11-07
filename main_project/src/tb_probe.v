`timescale 1ns/1ps

// Testbench for sensor_probe_top. Select the scenario with a define:
//   SCEN_NORMAL - sensor wired correctly          -> RES=OK, LUX=00350
//   SCEN_SWAP   - SDA/SCL wires crossed           -> PINS=SWAP, RES=OK
//   SCEN_NODEV  - pull-ups present, no answer     -> RES=NODEV
//   SCEN_FLOAT  - nothing connected (no pull-ups) -> RES=LINES

module tb_probe;
    reg clk = 0;
    always #18.5185 clk = ~clk; // 27 MHz

    wire pin31, pin32;
`ifdef SCEN_FLOAT
    pulldown(pin31);  // floating line, discharged: reads 0 after being pulled low
    pulldown(pin32);
`else
    pullup(pin31);    // GY-302 on-board pull-ups
    pullup(pin32);
`endif

    wire [5:0] led;
    wire ser_tx;

    sensor_probe_top #(
        .CLK_HZ(27000000),
        .BOOT_US(100),
        .MEAS_WAIT_US(500),
        .PERIOD_US(30000)
    ) dut (
        .clk(clk), .scl(pin31), .sda(pin32), .led(led), .ser_tx(ser_tx)
    );

`ifdef SCEN_NORMAL
    bh1750_model #(.ADDR(7'h23)) sensor(.clk(clk), .data(16'h01A4), .scl(pin31), .sda(pin32));
    localparam [8*100-1:0] EXPECT = "#0000 P31(SCL)=OK P32(SDA)=OK ACKS=001 FIRST=0x23 DEV=0x23 PINS=OK   RES=OK     RAW=0x01A4 LUX=00350";
`elsif SCEN_SWAP
    bh1750_model #(.ADDR(7'h23)) sensor(.clk(clk), .data(16'h01A4), .scl(pin32), .sda(pin31));
    localparam [8*100-1:0] EXPECT = "#0000 P31(SCL)=OK P32(SDA)=OK ACKS=000 FIRST=---- DEV=0x23 PINS=SWAP RES=OK     RAW=0x01A4 LUX=00350";
`elsif SCEN_NODEV
    localparam [8*100-1:0] EXPECT = "#0000 P31(SCL)=OK P32(SDA)=OK ACKS=000 FIRST=---- DEV=---- PINS=OK   RES=NODEV  RAW=------ LUX=-----";
`else // SCEN_FLOAT
    localparam [8*100-1:0] EXPECT = "#0000 P31(SCL)=NO P32(SDA)=NO ACKS=112 FIRST=0x08 DEV=---- PINS=OK   RES=LINES  RAW=------ LUX=-----";
`endif

    // UART receiver (234 clocks per bit)
    localparam real BIT_NS = 234.0 * 37.037;
    reg [8*128-1:0] linev = 0;
    integer len = 0;
    integer lines = 0;
    integer errors = 0;
    integer i;
    reg [7:0] ch;

    always begin
        @(negedge ser_tx);
        #(BIT_NS * 1.5);
        for (i = 0; i < 8; i = i + 1) begin
            ch[i] = ser_tx;
            #(BIT_NS);
        end
        if (ser_tx !== 1'b1) begin
            $display("ERROR: bad stop bit");
            errors = errors + 1;
        end
        linev = {linev[8*127-1:0], ch};
        len = len + 1;
        if (ch == 8'h0A) begin
            $display("UART[%0d] len=%0d: %s", lines, len, linev[8*100+15:16]);
            if (lines == 0) begin
                if (len != 102 || linev[15:0] != 16'h0D0A || linev[8*100+15:16] != EXPECT) begin
                    $display("ERROR: expected   %s", EXPECT);
                    errors = errors + 1;
                end
            end
            lines = lines + 1;
            len = 0;
            linev = 0;
        end
    end

    initial begin
        wait (lines == 2);
        $display("LEDs (active low) = %b", led);
        if (errors == 0) $display("PASS");
        else $display("FAIL: %0d error(s)", errors);
        $finish;
    end

    initial begin
        #200_000_000;
        $display("FAIL: timeout");
        $finish;
    end
endmodule
