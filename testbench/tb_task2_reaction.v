`timescale 1ns / 1ps
//==================================================================
// tb_task2_reaction : self-checking testbench for the reaction-time game
//                     (LEDs + 7-segment display + timing precision)
//
//   The processor always runs at the real 1 MHz CPU clock. The display is
//   checked at the PINS: the testbench follows the anode scan, decodes the
//   segment lines and rebuilds the text a person would read, e.g. "243.5".
//
//   Functional build (default)  ->  task2_reaction_sim.mem
//     python miscellaneous/tools/rvasm.py assembly/task2_reaction.s -o miscellaneous/simulation/task2_reaction_sim.mem \
//       -D MS_LOOPS=4 -D U_LOOPS=1 -D MIN_WAIT_MS=10 -D RAND_MASK=0x1F \
//       -D TIMEOUT_U=12000 -D FLASH_MS=3
//     one wait "ms" = 20 CPU cycles, one 0.1 ms unit = 8 CPU cycles
//
//   Timing build (define TIMING_TEST)  ->  task2_reaction_timing.mem
//     python miscellaneous/tools/rvasm.py assembly/task2_reaction.s -o miscellaneous/simulation/task2_reaction_timing.mem \
//       -D MIN_WAIT_MS=1 -D RAND_MASK=0 -D FLASH_MS=1
//     REAL measure loop (U_LOOPS = 24): 0.1 ms = 100 CPU cycles = 100 us
//
//   Run:  sh miscellaneous/simulation/run_sim.sh tb_task2_reaction
//         sh miscellaneous/simulation/run_sim.sh tb_task2_reaction -DTIMING_TEST
//   Vivado xsim: add TIMING_TEST under Simulation > Verilog options > Defines
//==================================================================
`ifndef PRESS_US
  `define PRESS_US 123456
`endif
`ifdef TIMING_TEST
  `define TB_MEM "task2_reaction_timing.mem"
  `define TB_TIMING 1
`else
  `define TB_MEM "task2_reaction_sim.mem"
  `define TB_TIMING 0
`endif
module tb_task2_reaction;
    localparam TIMING = `TB_TIMING;
    localparam MS_CYC = TIMING ? 1000 : 20;     // CPU cycles per wait "ms"
    localparam U_CYC  = TIMING ? 100  : 8;      // CPU cycles per 0.1 ms unit

    reg         clk  = 1'b0;
    reg         btnC = 1'b0;
    reg         btnU = 1'b0;
    reg  [15:0] sw   = 16'd0;
    wire [15:0] led;
    wire [6:0]  seg;
    wire        dp;
    wire [3:0]  an;

    TopLevelProcessor #(.MEM_FILE(`TB_MEM), .SIMULATION(1)) dut (
        .clk(clk), .btnC(btnC), .btnU(btnU), .sw(sw), .led(led),
        .seg(seg), .dp(dp), .an(an)
    );

    always #5 clk = ~clk;

    integer errors = 0;
    integer go_index [0:7];
    integer rounds = 0;
    integer best_u = 0;
    integer last_u = 0;
    reg     flashed = 1'b0;                      // saw all LEDs on (record flash)
    always @(led) if (led === 16'hFFFF) flashed = 1'b1;

    // CPU cycle counter + the cycle at which a GO LED (one-hot) appeared
    integer cyc = 0, go_cyc = 0;
    reg     was_onehot = 1'b0;
    always @(posedge dut.cpu_clk) begin
        cyc = cyc + 1;
        if (is_onehot(led) && !was_onehot) go_cyc = cyc;
        was_onehot = is_onehot(led);
    end

    // ---------------- helpers ----------------
    task cpu_cycles; input integer n; begin repeat (n) @(posedge dut.cpu_clk); end endtask
    task fail; input [511:0] m; begin $display("**** FAIL : %0s", m); errors = errors + 1; end endtask
    task pass; input [511:0] m; begin $display("     PASS : %0s", m); end endtask

    function is_onehot; input [15:0] v; begin is_onehot = (v != 0) && ((v & (v - 1)) == 0); end endfunction
    function integer log2_16; input [15:0] v; integer k; begin
        log2_16 = -1; for (k = 0; k < 16; k = k + 1) if (v[k]) log2_16 = k; end endfunction

    // active-low segment pins -> character
    function [7:0] seg_char; input [6:0] s; begin
        case (~s)
            7'h3F: seg_char = "0"; 7'h06: seg_char = "1"; 7'h5B: seg_char = "2";
            7'h4F: seg_char = "3"; 7'h66: seg_char = "4"; 7'h6D: seg_char = "5";
            7'h7D: seg_char = "6"; 7'h07: seg_char = "7"; 7'h7F: seg_char = "8";
            7'h6F: seg_char = "9"; 7'h77: seg_char = "A"; 7'h7C: seg_char = "b";
            7'h39: seg_char = "C"; 7'h5E: seg_char = "d"; 7'h79: seg_char = "E";
            7'h71: seg_char = "F"; 7'h40: seg_char = "-"; 7'h50: seg_char = "r";
            7'h78: seg_char = "t"; 7'h38: seg_char = "L"; 7'h73: seg_char = "P";
            7'h00: seg_char = " ";
            default: seg_char = "?";
        endcase
    end endfunction

    // read the display at the pins: follow the scan from digit 3 to digit 0
    task read_display; output [63:0] text; integer k; reg [63:0] t; begin
        t = 0;
        for (k = 3; k >= 0; k = k - 1) begin
            while (an !== ~(4'b0001 << k)) @(posedge dut.cpu_clk);
            @(negedge dut.cpu_clk);
            t = (t << 8) | seg_char(seg);
            if (dp === 1'b0) t = (t << 8) | ".";
        end
        text = t;
    end endtask

    // reference model of what the display must show for u (0.1 ms units)
    function [63:0] expect_text; input integer u; integer n, d, k, mind, dpk; reg [63:0] t; reg [7:0] c;
    begin
        if (u < 10000) begin n = u;      dpk = 1; mind = 2; end
        else           begin n = u / 10; dpk = -1; mind = 1; end
        t = 0;
        for (k = 3; k >= 0; k = k - 1) begin
            d = (n / (10 ** k)) % 10;
            if (k >= mind && n < 10 ** k) c = " "; else c = "0" + d;
            t = (t << 8) | c;
            if (k == dpk) t = (t << 8) | ".";
        end
        expect_text = t;
    end endfunction

    task check_display; input [63:0] want; input [255:0] what; reg [63:0] got; begin
        read_display(got);
        if (got === want) $display("     PASS : display shows \"%0s\" (%0s)", got, what);
        else begin
            $display("**** FAIL : display shows \"%0s\", expected \"%0s\" (%0s)", got, want, what);
            errors = errors + 1;
        end
    end endtask

    task click; begin btnC = 1'b1; cpu_cycles(100); btnC = 1'b0; cpu_cycles(5); end endtask

    task wait_dark; integer k; begin
        k = 0; while (led !== 16'd0 && k < 50) begin cpu_cycles(1); k = k + 1; end
        if (led !== 16'd0) fail("LEDs did not go dark at round start");
    end endtask

    task wait_go; output integer cycles; integer k; begin
        k = 0; while (!is_onehot(led) && k < 4000 * MS_CYC) begin cpu_cycles(1); k = k + 1; end
        cycles = k;
        if (!is_onehot(led)) fail("GO LED never appeared");
    end endtask

    // until the program is back in idle (LEDs + display steady)
    task wait_idle; integer k; reg [15:0] l; reg [23:0] v; begin
        l = led; v = dut.seg_value; k = 0;
        while (k < 40000) begin   // > longest decimal conversion (~10k cycles)
            cpu_cycles(1);
            if (led !== l || dut.seg_value !== v) begin l = led; v = dut.seg_value; k = 0; end
            else k = k + 1;
        end
    end endtask

    task check_idle_stack; begin
        if (dut.u_rf.regs[2] === 32'h3F0) pass("stack balanced (sp = 0x3F0 inside idle)");
        else begin $display("     sp = 0x%h", dut.u_rf.regs[2]); fail("stack not balanced"); end
    end endtask

    // one normal round, reacting 'react_u' 0.1 ms units after the GO LED
    task round_react; input integer react_u; input expect_flash;
        integer dark, u, us; begin
        flashed = 1'b0;
        click;
        wait_dark;
        cpu_cycles(20);
        check_display("----", "dark wait");
        wait_go(dark);
        go_index[rounds] = log2_16(led); rounds = rounds + 1;
        $display("     GO : LED %0d lit", log2_16(led));
        while (cyc < go_cyc + react_u * U_CYC) @(posedge dut.cpu_clk);   // exact delay from GO
        btnC = 1'b1; cpu_cycles(30); btnC = 1'b0;
        wait_idle;
        us = dut.u_dmem.mem[6];                          // RAM[0x018] = exact us
        u  = us / 100;
        $display("     measured: %0d us exact, %0d units (pressed after %0d units)", us, u, react_u);
        if (u >= react_u && u <= react_u + 1) pass("measured time matches the press");
        else fail("measured time does not match the press");
        if (led === u / 10) pass("LEDs show whole ms in binary"); else fail("LED value wrong");
        check_display(expect_text(u), "reaction time");
        if (flashed !== expect_flash) fail(expect_flash ? "expected record flash" : "unexpected flash");
        else pass(expect_flash ? "new record -> flashed" : "no record -> no flash");
        if (expect_flash) best_u = u;
        last_u = u;
        if (dut.u_dmem.mem[0] === best_u) pass("best time stored in RAM[0x000]");
        else fail("best time in RAM wrong");
        check_idle_stack;
    end endtask

    integer k, g, us;
    initial begin
        if (TIMING) $display("=== Task 2 reaction game : REAL timing (100 cycles per 0.1 ms) ===");
        else        $display("=== Task 2 reaction game : functional ===");
        cpu_cycles(300);
        check_display("PrE5", "start screen");
        if (led === 16'd0) pass("LEDs = 0 at start"); else fail("LEDs not 0 at start");

        if (TIMING) begin
            $display("--- press %0d CPU cycles (= %0d us) after GO", `PRESS_US, `PRESS_US);
            flashed = 1'b0;
            click; wait_dark; wait_go(g);
            while (cyc < go_cyc + `PRESS_US) @(posedge dut.cpu_clk);
            btnC = 1'b1; cpu_cycles(30); btnC = 1'b0;
            wait_idle;
            us = dut.u_dmem.mem[6];
            $display("     exact time in RAM : %0d us (press was %0d us after GO, error %0d us)",
                     us, `PRESS_US, us - `PRESS_US);
            if (us - `PRESS_US >= -4 && us - `PRESS_US <= 8) pass("exact time within 4 us polling + 2 us sync");
            else fail("exact time outside the expected window");
            check_display("123.4", "0.1 ms resolution on the display");
            if (led === 16'd123) pass("LEDs show 123 ms"); else fail("LEDs wrong");
        end else begin
            $display("--- Round 1 : first result is always a record");
            round_react(2435, 1'b1);                 // 243.5 ms

            $display("--- Round 2 : slower -> no record");
            round_react(4007, 1'b0);                 // 400.7 ms

            $display("--- SW0 selects BEST / LAST in idle");
            sw = 16'h0001; cpu_cycles(300);
            check_display(expect_text(best_u), "SW0 = 1 : best time");
            sw = 16'h0000; cpu_cycles(300);
            check_display(expect_text(last_u), "SW0 = 0 : last result");

            $display("--- Round 3 : false start (press while dark)");
            click; wait_dark;
            cpu_cycles(3 * MS_CYC);
            btnC = 1'b1; cpu_cycles(30); btnC = 1'b0;
            wait_idle;
            if (led === 16'hAAAA) pass("false start -> LEDs 0xAAAA"); else fail("false start LEDs");
            check_display("Err ", "false start");
            check_idle_stack;

            $display("--- Round 4 : no press -> too slow");
            click; wait_dark; wait_go(g);
            go_index[rounds] = log2_16(led); rounds = rounds + 1;
            k = 0;
            while (led !== 16'hF00F && k < 13000 * U_CYC) begin cpu_cycles(1); k = k + 1; end
            $display("     timeout after %0d units", k / U_CYC);
            if (led === 16'hF00F) pass("too slow -> LEDs 0xF00F"); else fail("timeout LEDs");
            wait_idle;
            check_display("LAtE", "too slow");
            check_idle_stack;

            $display("--- Round 5 : over 1 s -> whole-ms format");
            round_react(10507, 1'b0);                // 1050.7 ms -> "1050"

            $display("--- Round 6 : faster -> new record");
            round_react(1234, 1'b1);                 // 123.4 ms

            g = 0;
            for (k = 1; k < rounds; k = k + 1) if (go_index[k] != go_index[0]) g = 1;
            if (g) pass("GO LED position varies between rounds"); else fail("GO LED never varies");

            $display("--- BTNU : processor reset");
            btnU = 1'b1; cpu_cycles(5); btnU = 1'b0; cpu_cycles(300);
            if (led === 16'd0 && dut.u_dmem.mem[0] === 0) pass("LEDs = 0, best cleared");
            else fail("BTNU did not restart the game");
            check_display("PrE5", "start screen after reset");
        end

        if (errors == 0) $display("=== ALL TESTS PASSED ===");
        else             $display("=== %0d TEST(S) FAILED ===", errors);
        $finish;
    end
endmodule
