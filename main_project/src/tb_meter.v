`timescale 1ns/1ps

// Testbench for light_meter_top.
//  * BH1750 model on the I2C bus (can be "unplugged" through tranif1 switches)
//  * SPI decoder rebuilds every LCD frame (240x135 RGB565) from the real pins
//  * "OCR": the big lux digits are read back from the frame and compared with an
//    independent font table; the bar length, level colour and status colour are checked
//  * Every frame of interest is dumped as PPM (converted to PNG by simulate.ps1)
//  * UART lines are decoded, checked and written to sim_out/uart_log.txt; that file
//    is the input for the PC auto-brightness end-to-end test.
// Define NO_SENSOR to run without a sensor on the bus.
module tb_meter;
    reg clk = 0;
    always #18.5185 clk = ~clk; // 27 MHz

    // ---------------- I2C bus + sensor ----------------
    // FPGA pins pin31/pin32 -- wires (tranif1 switches) -- GY-302 module side m_scl/m_sda.
    // The pull-ups live on the module, exactly like the real GY-302: a broken wire leaves
    // the FPGA pin floating (modelled as a weak discharge to 0).
    wire pin31, pin32;
    wire m_scl, m_sda;
    pullup(m_scl);
    pullup(m_sda);
    assign (weak0, weak1) pin31 = 1'b0;
    assign (weak0, weak1) pin32 = 1'b0;

    reg        scl_wire = 1'b1;       // SCL wire intact
    reg        sda_wire = 1'b1;       // SDA wire intact
    reg        sda_short = 1'b0;      // SDA shorted to GND
    tranif1 sw_scl(pin31, m_scl, scl_wire);
    tranif1 sw_sda(pin32, m_sda, sda_wire);
    assign pin32 = sda_short ? 1'b0 : 1'bz;

    reg [15:0] sensor_data = 16'h01A4;
`ifndef NO_SENSOR
    bh1750_model #(.ADDR(7'h23)) sensor(.clk(clk), .data(sensor_data), .scl(m_scl), .sda(m_sda));
`endif

    // ---------------- DUT ----------------
    wire lcd_resetn, lcd_clk, lcd_cs, lcd_rs, lcd_data, ser_tx;
    wire [5:0] led;

    light_meter_top #(
        .CLK_HZ(27000000),
        .LCD_CLOCK_HZ(2000),   // LCD reset/sleep delays shortened for simulation only
        .BOOT_US(100),
        .FIRST_WAIT_US(300),
        .PERIOD_US(4000),
        .RETRY_US(4000)
    ) dut (
        .clk(clk), .scl(pin31), .sda(pin32),
        .lcd_resetn(lcd_resetn), .lcd_clk(lcd_clk), .lcd_cs(lcd_cs),
        .lcd_rs(lcd_rs), .lcd_data(lcd_data), .led(led), .ser_tx(ser_tx)
    );

    integer errors = 0;

    // ---------------- SPI / LCD decoder ----------------
    localparam integer W = 240, H = 135, NPIX = W * H;
    reg [15:0] fb [0:NPIX-1];
    reg [7:0]  spi_sh = 0;
    integer    spi_bits = 0;
    reg [7:0]  cur_cmd = 0;
    integer    argn = 0;
    reg        in_ramwr = 0;
    reg        hi_phase = 1;
    reg [7:0]  hi_byte = 0;
    integer    pix_idx = 0;
    integer    frames_done = 0;
    reg [7:0]  caset [0:3];
    reg [7:0]  raset [0:3];
    event      frame_ev;

    always @(negedge lcd_cs) spi_bits = 0;

    always @(posedge lcd_clk) if (!lcd_cs) begin
        spi_sh = {spi_sh[6:0], lcd_data};
        spi_bits = spi_bits + 1;
        if (spi_bits == 8) begin
            if (!lcd_rs) begin
                if (in_ramwr && pix_idx != 0 && pix_idx != NPIX) begin
                    $display("ERROR: frame interrupted after %0d pixels", pix_idx);
                    errors = errors + 1;
                end
                cur_cmd = spi_sh;
                argn = 0;
                in_ramwr = (spi_sh == 8'h2C);
                pix_idx = 0;
                hi_phase = 1;
            end else if (in_ramwr) begin
                if (hi_phase) hi_byte = spi_sh;
                else begin
                    if (pix_idx < NPIX) fb[pix_idx] = {hi_byte, spi_sh};
                    pix_idx = pix_idx + 1;
                    if (pix_idx == NPIX) begin
                        frames_done = frames_done + 1;
                        -> frame_ev;
                    end
                end
                hi_phase = !hi_phase;
            end else begin
                if (cur_cmd == 8'h2A && argn < 4) caset[argn] = spi_sh;
                if (cur_cmd == 8'h2B && argn < 4) raset[argn] = spi_sh;
                argn = argn + 1;
            end
        end
    end

    // ---------------- UART decoder ----------------
    localparam real BIT_NS = 234.0 * 37.037;
    reg [8*32-1:0] linev = 0;
    reg [8*25-1:0] last_line = 0;
    integer        ulen = 0;
    integer        line_count = 0;
    integer        ufd;
    integer        i;
    reg [7:0]      ch;
    event          line_ev;

    always begin
        @(negedge ser_tx);
        #(BIT_NS * 1.5);
        for (i = 0; i < 8; i = i + 1) begin
            ch[i] = ser_tx;
            #(BIT_NS);
        end
        if (ser_tx !== 1'b1) begin $display("ERROR: UART stop bit"); errors = errors + 1; end
        linev = {linev[8*31-1:0], ch};
        ulen = ulen + 1;
        if (ch == 8'h0A) begin
            if (ulen != 27 || linev[15:0] != 16'h0D0A) begin
                $display("ERROR: UART line length %0d", ulen);
                errors = errors + 1;
            end
            last_line = linev[8*27-1:16];
            $fdisplay(ufd, "%s", last_line);
            line_count = line_count + 1;
            ulen = 0;
            linev = 0;
            -> line_ev;
        end
    end

    // ---------------- Independent reference font (digits, '-', ' ') ----------------
    function [34:0] ref_font;
        input [7:0] c;
        begin
            case (c)
                "0": ref_font = 35'b01110_10001_10011_10101_11001_10001_01110;
                "1": ref_font = 35'b00100_01100_00100_00100_00100_00100_01110;
                "2": ref_font = 35'b01110_10001_00001_00010_00100_01000_11111;
                "3": ref_font = 35'b11111_00010_00100_00010_00001_10001_01110;
                "4": ref_font = 35'b00010_00110_01010_10010_11111_00010_00010;
                "5": ref_font = 35'b11111_10000_11110_00001_00001_10001_01110;
                "6": ref_font = 35'b00110_01000_10000_11110_10001_10001_01110;
                "7": ref_font = 35'b11111_00001_00010_00100_01000_01000_01000;
                "8": ref_font = 35'b01110_10001_10001_01110_10001_10001_01110;
                "9": ref_font = 35'b01110_10001_10001_01111_00001_00010_01100;
                "-": ref_font = 35'b00000_00000_00000_11111_00000_00000_00000;
                default: ref_font = 35'b0;
            endcase
        end
    endfunction

    localparam [15:0] C_BG = 16'h0821, C_DGRAY = 16'h2945, C_CYAN = 16'h07FF;
    localparam [15:0] C_GREEN = 16'h07E0, C_RED = 16'hF800;

    function [15:0] px_at;
        input integer xx, yy;
        begin px_at = fb[yy * W + xx]; end
    endfunction

    task check_frame;
        input [8*5-1:0] digits;   // expected big digits, e.g. "  350"
        input integer   bar;      // expected number of lit bar segments
        input [15:0]    level_c;  // expected level label colour
        input integer   kind;     // status: 0 "SENSOR: OK", 1 "SENSOR: ERROR", 2 "CHECK WIRING!"
        reg ok;
        integer ci, r, c, s, xx, yy, lit, found;
        reg [7:0] e;
        reg [34:0] g;
        reg on;
        begin
            ok = (kind == 0);
            // Last status character: 'R' (ERROR) has a lit bottom-left pixel, '!' does not
            if (kind == 1 && px_at(24 + 12*12, 116 + 6*2) != C_RED) begin
                $display("ERROR: status should read SENSOR: ERROR"); errors = errors + 1;
            end
            if (kind == 2 && px_at(24 + 12*12, 116 + 6*2) != C_BG) begin
                $display("ERROR: status should read CHECK WIRING!"); errors = errors + 1;
            end
            // Big digits "OCR"
            for (ci = 0; ci < 5; ci = ci + 1) begin
                e = digits[8*(4-ci) +: 8];
                g = ref_font(e);
                for (r = 0; r < 7; r = r + 1)
                    for (c = 0; c < 5; c = c + 1) begin
                        on = (px_at(24 + ci*30 + c*5 + 2, 30 + r*5 + 2) != C_BG);
                        if (on !== g[34 - r*5 - c]) begin
                            $display("ERROR: digit %0d ('%s') pixel r%0d c%0d mismatch", ci, e, r, c);
                            errors = errors + 1;
                            r = 7; c = 5; // report once per digit
                        end
                    end
            end
            // Bar: contiguous lit segments from the left
            lit = 0;
            for (s = 0; s < 16; s = s + 1)
                if (px_at(24 + s*12 + 5, 101) != C_DGRAY) begin
                    if (lit != s) begin $display("ERROR: bar not contiguous"); errors = errors + 1; end
                    lit = lit + 1;
                end
            if (lit != bar) begin
                $display("ERROR: bar segments %0d, expected %0d", lit, bar);
                errors = errors + 1;
            end
            // Level colour, status colour, header colour present
            found = 0;
            for (yy = 74; yy < 88; yy = yy + 1)
                for (xx = 24; xx < 216; xx = xx + 1)
                    if (px_at(xx, yy) == level_c) found = found + 1;
            if (found == 0) begin $display("ERROR: level colour %h not found", level_c); errors = errors + 1; end
            found = 0;
            for (yy = 116; yy < 130; yy = yy + 1)
                for (xx = 24; xx < 216; xx = xx + 1)
                    if (px_at(xx, yy) == (ok ? C_GREEN : C_RED)) found = found + 1;
            if (found == 0) begin $display("ERROR: status colour wrong"); errors = errors + 1; end
            found = 0;
            for (yy = 4; yy < 18; yy = yy + 1)
                for (xx = 48; xx < 192; xx = xx + 1)
                    if (px_at(xx, yy) == C_CYAN) found = found + 1;
            if (found == 0) begin $display("ERROR: header missing"); errors = errors + 1; end
        end
    endtask

    task dump_ppm;
        input [8*64-1:0] name;
        integer fd, k;
        reg [15:0] p;
        begin
            fd = $fopen(name, "w");
            $fwrite(fd, "P3\n%0d %0d\n255\n", W, H);
            for (k = 0; k < NPIX; k = k + 1) begin
                p = fb[k];
                $fwrite(fd, "%0d %0d %0d\n",
                        {p[15:11], p[15:13]}, {p[10:5], p[10:9]}, {p[4:0], p[4:2]});
            end
            $fclose(fd);
        end
    endtask

    // Wait for a UART line equal to `exp` (older lines are allowed first)
    task expect_line;
        input [8*25-1:0] exp;
        integer n;
        reg found;
        begin
            found = 0;
            for (n = 0; n < 12 && !found; n = n + 1) begin
                @(line_ev);
                if (last_line == exp) found = 1;
            end
            if (!found) begin
                $display("ERROR: UART never showed \"%s\" (last: \"%s\")", exp, last_line);
                errors = errors + 1;
            end else $display("  UART ok : %s", exp);
        end
    endtask

    // Wait until a frame that started after this call has been fully received
    task next_full_frame;
        begin
            @(posedge dut.frame_start);
            @(frame_ev);
        end
    endtask

    task step;
        input [15:0]     raw;
        input [8*25-1:0] uart_exp;
        input [8*5-1:0]  digits;
        input integer    bar;
        input [15:0]     level_c;
        input [8*64-1:0] ppm;
        begin
            $display("raw=0x%h", raw);
            sensor_data = raw;
            expect_line(uart_exp);
            next_full_frame;
            check_frame(digits, bar, level_c, 0);
            dump_ppm(ppm);
        end
    endtask

    initial begin
        ufd = $fopen("../sim_out/uart_log.txt", "w");
`ifdef NO_SENSOR
        $display("=== light meter, NO sensor ===");
        expect_line("LUX=----- STATUS=NOSENSOR");
        next_full_frame;
        check_frame("-----", 0, 16'h8410, 1);
        dump_ppm("../sim_out/frame_nosensor.ppm");
`else
        $display("=== light meter, sensor connected ===");
        //    raw       UART line                      digits   bar level colour  file
        step(16'h01A4, "LUX=00350 STATUS=OK      ", "  350",  9, 16'h07E0, "../sim_out/frame_00350.ppm");
        if (caset[0] != 8'h00 || caset[1] != 8'h28 || caset[2] != 8'h01 || caset[3] != 8'h17 ||
            raset[0] != 8'h00 || raset[1] != 8'h35 || raset[2] != 8'h00 || raset[3] != 8'hBB) begin
            $display("ERROR: LCD window"); errors = errors + 1;
        end
        step(16'h0003, "LUX=00002 STATUS=OK      ", "    2",  2, 16'h551F, "../sim_out/frame_00002.ppm");
        step(16'h0000, "LUX=00000 STATUS=OK      ", "    0",  0, 16'h551F, "../sim_out/frame_00000.ppm");
        step(16'h0F00, "LUX=03200 STATUS=OK      ", " 3200", 12, 16'hFD20, "../sim_out/frame_03200.ppm");
        step(16'hEA60, "LUX=50000 STATUS=OK      ", "50000", 16, 16'hF800, "../sim_out/frame_50000.ppm");
        sensor_data = 16'hFFFF;
        expect_line("LUX=54612 STATUS=OK      ");

        // Real fault seen on the board (07.11.2026): SDA reads 0 permanently.
        // Before the wiring check this produced a fake "OK, 0 lx".
        $display("SDA wire broken");
        sensor_data = 16'h01A4;
        sda_wire = 1'b0;
        expect_line("LUX=----- STATUS=BUSFAULT");
        next_full_frame;
        check_frame("-----", 0, 16'h8410, 2);
        dump_ppm("../sim_out/frame_busfault.ppm");
        $display("SDA wire repaired");
        sda_wire = 1'b1;
        expect_line("LUX=00350 STATUS=OK      ");

        $display("SDA shorted to GND");
        sda_short = 1'b1;
        expect_line("LUX=----- STATUS=BUSFAULT");
        sda_short = 1'b0;
        expect_line("LUX=00350 STATUS=OK      ");

        $display("whole module unplugged");
        scl_wire = 1'b0; sda_wire = 1'b0;
        expect_line("LUX=----- STATUS=BUSFAULT");
        $display("module plugged back");
        scl_wire = 1'b1; sda_wire = 1'b1;
        expect_line("LUX=00350 STATUS=OK      ");
`endif
        $fclose(ufd);
        $display("frames=%0d uart_lines=%0d", frames_done, line_count);
        if (errors == 0) $display("PASS");
        else $display("FAIL: %0d error(s)", errors);
        $finish;
    end

    initial begin
        #3_000_000_000;
        $display("FAIL: timeout");
        $finish;
    end
endmodule
