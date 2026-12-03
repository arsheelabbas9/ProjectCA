`timescale 1ns / 1ps
//==================================================================
// tb_new_instructions : verifies andi, srli, bltu on the full processor
//   Program : assembly/test_new_instructions.s  ->  test_new_instructions.mem
//   The testbench runs the processor until the PC reaches the DONE label,
//   then compares register-file contents with the expected values.
//==================================================================
module tb_new_instructions;
    localparam CYC = 100;                       // board clocks per CPU clock

    reg         clk  = 1'b0;
    reg         btnC = 1'b0;
    reg         btnU = 1'b0;
    reg  [15:0] sw   = 16'd0;
    wire [15:0] led;

    TopLevelProcessor #(.MEM_FILE("test_new_instructions.mem"), .SIMULATION(1)) dut (
        .clk(clk), .btnC(btnC), .btnU(btnU), .sw(sw), .led(led)
    );

    always #5 clk = ~clk;

    integer errors = 0;
    integer n;

    task check;
        input [4:0]   r;
        input [31:0]  expected;
        input [255:0] what;
        begin
            if (dut.u_rf.regs[r] === expected)
                $display("     PASS : %0s = 0x%08h", what, expected);
            else begin
                $display("**** FAIL : %0s = 0x%08h, expected 0x%08h", what, dut.u_rf.regs[r], expected);
                errors = errors + 1;
            end
        end
    endtask

    // print every new instruction as it executes (for the waveform / report)
    always @(posedge dut.cpu_clk)
        if (dut.instr[6:0] == 7'b0010011 && dut.instr[14:12] == 3'b111)
            $display("[pc %03h] andi  ALUCtrl=%b  A=%08h B(imm)=%08h -> %08h",
                     dut.pc, dut.ALUCtrl, dut.alu_a, dut.alu_b, dut.alu_result);
        else if (dut.instr[6:0] == 7'b0010011 && dut.instr[14:12] == 3'b101)
            $display("[pc %03h] srli  ALUCtrl=%b  A=%08h shamt=%0d   -> %08h",
                     dut.pc, dut.ALUCtrl, dut.alu_a, dut.alu_b[4:0], dut.alu_result);
        else if (dut.instr[6:0] == 7'b0010011 && dut.instr[14:12] == 3'b001)
            $display("[pc %03h] slli  ALUCtrl=%b  A=%08h shamt=%0d   -> %08h",
                     dut.pc, dut.ALUCtrl, dut.alu_a, dut.alu_b[4:0], dut.alu_result);
        else if (dut.instr[6:0] == 7'b1100011 && dut.instr[14:12] == 3'b110)
            $display("[pc %03h] bltu  ALUCtrl=%b  A=%08h B=%08h SLTU=%0d taken=%b",
                     dut.pc, dut.ALUCtrl, dut.alu_a, dut.alu_b, dut.alu_result, dut.take_branch);

    initial begin
        $display("=== New instruction verification : andi, srli, bltu (+ slli) ===");
        // run until the program sits on its final "j DONE" (jal x0, 0 = 0x0000006F)
        n = 0;
        while (dut.instr !== 32'h0000006F && n < 2000) begin
            @(posedge dut.cpu_clk); n = n + 1;
        end
        repeat (3) @(posedge dut.cpu_clk);
        $display("--- program finished after %0d CPU cycles", n);

        $display("--- andi");
        check(18, 32'h00000070, "andi s2, t0, 0x0F0");
        check(19, 32'h12345678, "andi s3, t0, -1   ");
        check(20, 32'h12345670, "andi s4, t0, -16  ");
        check(21, 32'h00000678, "andi s5, t0, 0x7FF");
        $display("--- srli");
        check(22, 32'h00000001, "srli s6, 0x80000000, 31");
        check(23, 32'h0F0F0F0F, "srli s7, 0xF0F0F0F0, 4 ");
        check(24, 32'hF0F0F0F0, "srli s8, 0xF0F0F0F0, 0 ");
        check(25, 32'h40000000, "srli s9, 0x80000000, 1 ");
        $display("--- bltu (1 = taken)");
        check(12, 32'd1, "bltu 1 <u 2              ");
        check(13, 32'd0, "bltu 2 <u 1              ");
        check(14, 32'd0, "bltu 2 <u 2              ");
        check(15, 32'd0, "bltu 0xFFFFFFFF <u 1     ");
        check(16, 32'd1, "bltu 1 <u 0xFFFFFFFF     ");
        check(17, 32'd1, "bltu x0 <u 1             ");
        check(26, 32'd10, "bltu backward loop count ");
        $display("--- slli (bonus display code)");
        check(10, 32'h00300000, "slli a0, 3, 20           ");
        check(11, 32'h00000000, "slli a1, 0x80000000, 1   ");
        check(31, 32'h80000000, "slli t6, 0xABCD, 31      ");
        $display("--- regression");
        check(27, 32'd1008, "addi s11, sp, -16 (not SUB)");
        check(28, 32'd1007, "sub  t3, s11, t5          ");
        check(29, 32'd1008, "sw/lw through RAM         ");

        if (errors == 0) $display("=== ALL TESTS PASSED ===");
        else             $display("=== %0d TEST(S) FAILED ===", errors);
        $finish;
    end

    initial begin
        $dumpfile("tb_new_instructions.vcd");
        $dumpvars(0, tb_new_instructions);
    end
endmodule
