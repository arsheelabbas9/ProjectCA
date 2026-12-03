`timescale 1ns / 1ps
//==================================================================
// instructionMemory : byte-addressed ROM (2 KB = 512 instructions)
//
//   Organisation follows the Lab 10 reference: reg [7:0] memory[],
//   little-endian, so the instruction at address A is
//       {memory[A+3], memory[A+2], memory[A+1], memory[A]}
//
//   Contents come from a .mem file produced by miscellaneous/tools/rvasm.py
//   (one hex byte per line).  Add the .mem file to the Vivado project
//   as a design source so synthesis and simulation both find it.
//==================================================================
module instructionMemory #(
    parameter OPERAND_LENGTH = 31,
    parameter MEM_FILE       = "task1_fsm.mem"
)(
    input      [OPERAND_LENGTH:0] instAddress,
    output     [31:0]             instruction
);
    reg [7:0] memory [0:2047];

    initial $readmemh(MEM_FILE, memory);

    wire [10:0] a = {instAddress[10:2], 2'b00};   // word-aligned byte address
    assign instruction = {memory[a + 11'd3], memory[a + 11'd2],
                          memory[a + 11'd1], memory[a]};
endmodule
