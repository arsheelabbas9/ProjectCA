`timescale 1ns / 1ps
//==================================================================
// TopLevelProcessor : modular single-cycle RV32I processor + Basys 3 I/O
//                     (Course Project version)
//
//   clk (100 MHz) -> clockDivider -> cpu_clk (1 MHz, project requirement)
//   PC -> instructionMemory -> main_control / immGen / RegisterFile
//   RegisterFile / immGen -> ALU -> dataMemory or memory-mapped I/O
//
//   btnC : memory-mapped button read by the program
//          (lockoutDebouncer: reacts on the first edge -> precise reaction times)
//   btnU : processor hardware reset (PC = 0), debounced with the Lab 5/8 debouncer
//   seg/dp/an : 4-digit 7-segment display, memory-mapped at 0x2000_000C
//
//   Parameters
//     MEM_FILE   : program loaded into instruction memory
//                  "task1_fsm.mem"       -> Task 1 (Lab 10 FSM)
//                  "task2_reaction.mem"  -> Task 2b (reaction-time game)
//     SIMULATION : 1 = no BUFG primitive and a short debounce time (testbench only)
//==================================================================
module TopLevelProcessor #(
    parameter MEM_FILE   = "task1_fsm.mem",
    parameter SIMULATION = 0
)(
    input         clk,
    input         btnC,
    input         btnU,
    input  [15:0] sw,
    output [15:0] led,
    output [6:0]  seg,          // 7-segment cathodes {g..a}, active low
    output        dp,
    output [3:0]  an            // 7-segment anodes, active low
);
    //---------------- 1 MHz processor clock ----------------
    wire cpu_clk;
    clockDivider #(.DIV(100), .USE_BUFG(SIMULATION ? 0 : 1)) u_clkdiv (
        .clk_in (clk),
        .clk_out(cpu_clk)
    );

    //---------------- hardware reset: debounce + synchronise ----------------
    wire btnU_db;
    debouncer #(.COUNT_MAX(SIMULATION ? 50 : 500_000)) u_db_rst (
        .clk(clk), .pbin(btnU), .pbout(btnU_db)
    );
    reg rst_m = 1'b0, rst_s = 1'b0;
    always @(posedge cpu_clk) begin
        rst_m <= btnU_db;
        rst_s <= rst_m;
    end

    //---------------- datapath wires ----------------
    wire [31:0] pc, pc_plus4, br_target, jalr_target;
    wire [31:0] pc_br_sel, pc_next, instr, imm;
    wire [31:0] rd1, rd2, alu_a, alu_b, alu_result;
    wire [31:0] mem_rdata, wb_alu_mem, wb_data;
    wire        zero, take_branch, PCSrc;

    //---------------- control wires ----------------
    wire        RegWrite, ALUSrc, MemRead, MemWrite, MemtoReg, Branch, Jal, Jalr, Lui;
    wire [1:0]  ALUOp;
    wire [3:0]  ALUCtrl;

    //---------------- fetch ----------------
    ProgramCounter u_pc   (.clk(cpu_clk), .reset(rst_s), .pc_next(pc_next), .pc(pc));
    pcAdder        u_pcp4 (.pc(pc), .pc_plus4(pc_plus4));

    instructionMemory #(.OPERAND_LENGTH(31), .MEM_FILE(MEM_FILE)) u_imem (
        .instAddress(pc),
        .instruction(instr)
    );

    //---------------- decode ----------------
    main_control u_ctrl (
        .opcode  (instr[6:0]),
        .RegWrite(RegWrite), .ALUSrc(ALUSrc), .MemRead(MemRead), .MemWrite(MemWrite),
        .MemtoReg(MemtoReg), .Branch(Branch), .Jal(Jal), .Jalr(Jalr), .Lui(Lui),
        .ALUOp   (ALUOp)
    );

    immGen u_imm (.instr(instr), .imm(imm));

    RegisterFile u_rf (
        .clk(cpu_clk), .rst(rst_s), .WriteEnable(RegWrite),
        .rs1(instr[19:15]), .rs2(instr[24:20]), .rd(instr[11:7]),
        .WriteData(wb_data), .ReadData1(rd1), .ReadData2(rd2)
    );

    //---------------- execute ----------------
    mux2 #(32) u_alua (.d0(rd1), .d1(32'd0), .sel(Lui),    .y(alu_a));   // lui: 0 + imm
    mux2 #(32) u_alub (.d0(rd2), .d1(imm),   .sel(ALUSrc), .y(alu_b));

    alu_control u_aluc (.ALUOp(ALUOp), .funct3(instr[14:12]), .funct7(instr[31:25]),
                        .ALUControl(ALUCtrl));

    ALU u_alu (.A(alu_a), .B(alu_b), .ALUControl(ALUCtrl), .ALUResult(alu_result), .Zero(zero));

    //---------------- next PC ----------------
    branchAdder u_br (.pc(pc), .imm(imm), .target(br_target));

    // Branch decision (funct3):
    //   beq  (000): ALU = rs1 - rs2,       taken when  Zero
    //   bne  (001): ALU = rs1 - rs2,       taken when !Zero
    //   bltu (110): ALU = (rs1 <u rs2),    taken when !Zero (result = 1)   <- project
    assign take_branch = Branch & (((instr[14:12] == 3'b000) &  zero) |
                                   ((instr[14:12] == 3'b001) & ~zero) |
                                   ((instr[14:12] == 3'b110) & ~zero));
    assign PCSrc       = take_branch | Jal;

    mux2 #(32) u_pcsrc (.d0(pc_plus4),  .d1(br_target),   .sel(PCSrc), .y(pc_br_sel));
    assign jalr_target = {alu_result[31:1], 1'b0};
    mux2 #(32) u_jalr  (.d0(pc_br_sel), .d1(jalr_target), .sel(Jalr),  .y(pc_next));

    //---------------- memory / I/O ----------------
    wire sel_ram, sel_led, sel_sw, sel_rst, sel_seg;
    addressDecoder u_dec (
        .addr(alu_result),
        .sel_ram(sel_ram), .sel_led(sel_led), .sel_sw(sel_sw), .sel_rst(sel_rst),
        .sel_seg(sel_seg)
    );

    wire [31:0] ramData;
    dataMemory u_dmem (
        .clk(cpu_clk), .memWrite(MemWrite & sel_ram),
        .address(alu_result), .writeData(rd2), .readData(ramData)
    );

    // Program button: lockout debouncer reacts on the first edge (20 ns) and
    // then ignores contact bounce for 20 ms.  A stable-time debouncer would
    // add (bounce + 5 ms) of variable delay to every measured reaction time.
    wire btnC_db;
    lockoutDebouncer #(.LOCK_CYCLES(SIMULATION ? 200 : 2_000_000)) u_db (
        .clk(clk), .pbin(btnC), .pbout(btnC_db)
    );

    wire [15:0] sw_sync, led_out;
    wire        btn_sync;
    ioInterface u_io (
        .clk(cpu_clk), .sw_in(sw), .btn_in(btnC_db),
        .ledWrite(MemWrite & sel_led), .ledData(rd2[15:0]),
        .sw_sync(sw_sync), .btn_sync(btn_sync), .led_out(led_out)
    );
    assign led = led_out;

    wire [23:0] seg_value;
    sevenSeg u_seg (
        .clk(cpu_clk), .rst(rst_s), .we(MemWrite & sel_seg), .wdata(rd2[23:0]),
        .value(seg_value), .seg(seg), .dp(dp), .an(an)
    );

    assign mem_rdata = sel_ram ? ramData :
                       sel_sw  ? {16'd0, sw_sync} :
                       sel_rst ? {31'd0, btn_sync} :
                       sel_led ? {16'd0, led_out} :
                       sel_seg ? {8'd0, seg_value} : 32'd0;

    //---------------- write back ----------------
    mux2 #(32) u_memtoreg (.d0(alu_result), .d1(mem_rdata), .sel(MemtoReg),   .y(wb_alu_mem));
    mux2 #(32) u_link     (.d0(wb_alu_mem), .d1(pc_plus4),  .sel(Jal | Jalr), .y(wb_data));
endmodule
