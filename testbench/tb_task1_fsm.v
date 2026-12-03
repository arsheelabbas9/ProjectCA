`timescale 1ns / 1ps
//==================================================================
// tb_task1_fsm : self-checking testbench for Project Task 1
//   Runs the Lab 10 FSM program on the processor at the real 1 MHz CPU clock.
//   Program image: task1_fsm_sim.mem = task1_fsm.s assembled with
//   DELAY_ITERS = 40, so each countdown step lasts ~170 CPU cycles instead
//   of 1 s.  Everything else (layout, instructions) is identical to the FPGA
//   image.  Build:  python miscellaneous/tools/rvasm.py assembly/task1_fsm.s -D DELAY_ITERS=40 -o miscellaneous/simulation/task1_fsm_sim.mem
//
//   Test 1 : sw = 0           -> FSM stays in INPUT_WAIT, LEDs = 0
//   Test 2 : sw = 5           -> LEDs 5,4,3,2,1,0 ; later switch changes ignored
//   Test 3 : reset (btnC) during countdown -> LEDs cleared immediately
//   Test 4 : second countdown after reset (FSM re-armed)
//   Test 5 : processor hardware reset (btnU) during countdown
//==================================================================
module tb_task1_fsm;
    localparam CYC = 100;          // board clocks per CPU clock (100 MHz / 1 MHz)
    reg         clk  = 1'b0;
    reg         btnC = 1'b0;      // memory-mapped FSM reset button
    reg         btnU = 1'b0;      // processor hardware reset
    reg  [15:0] sw   = 16'd0;
    wire [15:0] led;

    TopLevelProcessor #(.MEM_FILE("task1_fsm_sim.mem"), .SIMULATION(1)) dut (
        .clk (clk),
        .btnC(btnC),
        .btnU(btnU),
        .sw  (sw),
        .led (led)
    );

    always #5 clk = ~clk;                       // 100 MHz board clock

    integer errors = 0;

    // print every change of the LEDs
    always @(led) $display("[%0t ns] LED = %0d (0x%h)", $time, led, led);

    // wait until the LEDs show 'expected' (timeout = 2000 CPU clocks)
    task wait_for_led;
        input [15:0] expected;
        integer n;
        begin
            n = 0;
            while ((led !== expected) && (n < 2000*CYC)) begin
                @(posedge clk);
                n = n + 1;
            end
            if (led !== expected) begin
                $display("**** FAIL : timeout waiting for LED = %0d (LED = %0d)", expected, led);
                errors = errors + 1;
            end
        end
    endtask

    task check_led;
        input [15:0] expected;
        input [511:0] msg;
        begin
            if (led !== expected) begin
                $display("**** FAIL : %0s  (expected %0d, got %0d)", msg, expected, led);
                errors = errors + 1;
            end else
                $display("     PASS : %0s", msg);
        end
    endtask

    // the value 9 must never appear in test 2 (switch input ignored during countdown)
    reg watch9 = 1'b0;
    always @(led) if (watch9 && led === 16'd9) begin
        $display("**** FAIL : switch change was not ignored during countdown");
        errors = errors + 1;
    end

    initial begin
        $display("=== Project Task 1 : Lab 10 FSM on 1 MHz processor ===");
        repeat (20*CYC) @(posedge clk);

        // ---------------- Test 0 : processor clock ----------------
        begin : clk_check
            time t0, t1;
            @(posedge dut.cpu_clk); t0 = $time;
            @(posedge dut.cpu_clk); t1 = $time;
            if (t1 - t0 == 1000) $display("     PASS : cpu_clk period = %0d ns (1 MHz)", (t1 - t0));
            else begin
                $display("**** FAIL : cpu_clk period = %0d ns, expected 1000 ns", (t1 - t0));
                errors = errors + 1;
            end
        end

        // ---------------- Test 1 ----------------
        $display("--- Test 1 : switches = 0 -> remain in INPUT_WAIT");
        repeat (200*CYC) @(posedge clk);
        check_led(16'd0, "LEDs are 0 while switches are 0");

        // ---------------- Test 2 ----------------
        $display("--- Test 2 : switches = 5 -> countdown 5..0");
        sw = 16'd5;
        wait_for_led(16'd5);
        check_led(16'd5, "captured value shown on LEDs");
        watch9 = 1'b1;
        sw = 16'd9;                              // must be ignored
        wait_for_led(16'd4);
        wait_for_led(16'd3);
        sw = 16'd0;
        wait_for_led(16'd2);
        wait_for_led(16'd1);
        wait_for_led(16'd0);
        watch9 = 1'b0;
        repeat (300*CYC) @(posedge clk);
        check_led(16'd0, "returned to INPUT_WAIT, LEDs = 0");

        // ---------------- Test 3 ----------------
        $display("--- Test 3 : reset button during countdown");
        sw = 16'd7;
        wait_for_led(16'd7);
        wait_for_led(16'd6);
        wait_for_led(16'd5);
        btnC = 1'b1;                             // press reset
        repeat (40*CYC) @(posedge clk);             // 40 CPU cycles >> debounce + sync + poll latency
        check_led(16'd0, "reset cleared LEDs immediately");
        sw   = 16'd0;
        btnC = 1'b0;                             // release reset
        repeat (1000*CYC) @(posedge clk);
        check_led(16'd0, "FSM idle after reset (no further counting)");

        // ---------------- Test 4 ----------------
        $display("--- Test 4 : FSM re-armed after reset");
        sw = 16'd3;
        wait_for_led(16'd3);
        sw = 16'd0;
        wait_for_led(16'd2);
        wait_for_led(16'd1);
        wait_for_led(16'd0);
        repeat (300*CYC) @(posedge clk);
        check_led(16'd0, "second countdown finished, LEDs = 0");

        // ---------------- Test 5 ----------------
        $display("--- Test 5 : processor hardware reset (btnU)");
        sw = 16'd6;
        wait_for_led(16'd6);
        wait_for_led(16'd5);
        sw   = 16'd0;
        btnU = 1'b1;
        repeat (10*CYC) @(posedge clk);
        btnU = 1'b0;
        repeat (300*CYC) @(posedge clk);
        check_led(16'd0, "processor restarted, FSM in INPUT_WAIT, LEDs = 0");

        if (errors == 0) $display("=== ALL TESTS PASSED ===");
        else             $display("=== %0d TEST(S) FAILED ===", errors);
        $finish;
    end
endmodule
