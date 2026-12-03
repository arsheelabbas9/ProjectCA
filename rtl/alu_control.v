`timescale 1ns / 1ps
//==============================================================================
// alu_control.v
//   Project additions:
//     ALUOp = 11 (I-type ALU, new) : addi -> ADD, andi -> AND, srli -> SRL, slli -> SLL
//     ALUOp = 01 (branch)          : funct3 = 110 (bltu) -> SLTU
//
//   IMPORTANT (I-type): bits [31:25] of an I-type instruction are part of the
//   immediate, NOT funct7.  The R-type rule "funct7[5] = 1 -> SUB" must not be
//   applied, otherwise  addi sp, sp, -16  (imm = 0xFF0, bit 30 = 1) would
//   execute as a subtraction.  funct7 is only meaningful for shift-immediates,
//   where it separates srli (0000000) from srai (0100000, not implemented).
//==============================================================================
module alu_control (
    input  wire [1:0] ALUOp,
    input  wire [2:0] funct3,
    input  wire [6:0] funct7,
    output reg  [3:0] ALUControl
);

    localparam [3:0] ALU_AND  = 4'b0000;
    localparam [3:0] ALU_OR   = 4'b0001;
    localparam [3:0] ALU_ADD  = 4'b0010;
    localparam [3:0] ALU_SLL  = 4'b0011;
    localparam [3:0] ALU_SRL  = 4'b0100;
    localparam [3:0] ALU_XOR  = 4'b0101;
    localparam [3:0] ALU_SUB  = 4'b0110;
    localparam [3:0] ALU_SLTU = 4'b0111;   // project: unsigned less-than (bltu)

    always @(*) begin
        ALUControl = ALU_ADD;                 // safe default
        case (ALUOp)
            2'b00:   ALUControl = ALU_ADD;    // LW/SW/JALR/LUI address or value
            2'b01: begin                      // branches
                case (funct3)
                    3'b110:  ALUControl = ALU_SLTU;  // bltu : result = (rs1 <u rs2)
                    default: ALUControl = ALU_SUB;   // beq / bne : Zero = (rs1 == rs2)
                endcase
            end
            2'b10: begin                      // R-type
                case (funct3)
                    3'b000:  ALUControl = funct7[5] ? ALU_SUB : ALU_ADD;
                    3'b001:  ALUControl = ALU_SLL;
                    3'b100:  ALUControl = ALU_XOR;
                    3'b101:  ALUControl = ALU_SRL;
                    3'b110:  ALUControl = ALU_OR;
                    3'b111:  ALUControl = ALU_AND;
                    default: ALUControl = ALU_ADD;  // funct3 not supported
                endcase
            end
            2'b11: begin                      // I-type ALU (project)
                case (funct3)
                    3'b000:  ALUControl = ALU_ADD;  // addi  (funct7 ignored: it is imm[11:5])
                    3'b111:  ALUControl = ALU_AND;  // andi
                    3'b001:  ALUControl = (funct7 == 7'b0000000) ? ALU_SLL   // slli
                                                                 : ALU_ADD;
                    3'b101:  ALUControl = (funct7 == 7'b0000000) ? ALU_SRL   // srli
                                                                 : ALU_ADD;  // srai: not implemented
                    default: ALUControl = ALU_ADD;  // other OP-IMM: not implemented
                endcase
            end
        endcase
    end

endmodule
