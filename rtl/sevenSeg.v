`timescale 1ns / 1ps
//==============================================================================
// sevenSeg : memory-mapped 4-digit seven-segment display (Basys 3)
//
//   Register (write with sw to 0x2000_000C, read back with lw):
//     bits [ 4: 0]  digit 0 code (rightmost)
//     bits [ 9: 5]  digit 1 code
//     bits [14:10]  digit 2 code
//     bits [19:15]  digit 3 code (leftmost)
//     bits [23:20]  decimal point of digit 3..0 (bit 20 = digit 0)
//
//   Digit codes: 0x00-0x0F = hex 0-F
//                0x10 blank   0x11 '-'   0x12 'r'   0x13 't'
//                0x14 'L'     0x15 'P'   others = blank
//
//   The processor only writes the register; this module does the scanning.
//   Basys 3 digits share one set of segment lines, so they are lit one at a
//   time: 1 MHz / 1024 = 977 Hz digit rate -> each digit refreshed at 244 Hz
//   (no visible flicker).  Segments, decimal point and anodes are active-low.
//==============================================================================
module sevenSeg (
    input             clk,          // processor clock (1 MHz)
    input             rst,
    input             we,
    input      [23:0] wdata,
    output reg [23:0] value,
    output reg [6:0]  seg,          // {g,f,e,d,c,b,a}, active low
    output reg        dp,           // active low
    output reg [3:0]  an            // active low, an[0] = rightmost digit
);
    localparam [23:0] ALL_BLANK = {4'b0000, 5'h10, 5'h10, 5'h10, 5'h10};

    initial value = ALL_BLANK;

    always @(posedge clk) begin
        if (rst)     value <= ALL_BLANK;
        else if (we) value <= wdata;
    end

    // ---------------- scan counter ----------------
    reg [9:0] refresh = 10'd0;
    always @(posedge clk) refresh <= refresh + 10'd1;
    wire [1:0] sel = refresh[9:8];

    // ---------------- select digit ----------------
    reg [4:0] code;
    always @(*) begin
        case (sel)
            2'd0: code = value[4:0];
            2'd1: code = value[9:5];
            2'd2: code = value[14:10];
            default: code = value[19:15];
        endcase
    end

    // ---------------- decode (1 = segment on, gfedcba) ----------------
    reg [6:0] on;
    always @(*) begin
        case (code)
            5'h00: on = 7'b0111111;  5'h01: on = 7'b0000110;
            5'h02: on = 7'b1011011;  5'h03: on = 7'b1001111;
            5'h04: on = 7'b1100110;  5'h05: on = 7'b1101101;
            5'h06: on = 7'b1111101;  5'h07: on = 7'b0000111;
            5'h08: on = 7'b1111111;  5'h09: on = 7'b1101111;
            5'h0A: on = 7'b1110111;  5'h0B: on = 7'b1111100;   // A b
            5'h0C: on = 7'b0111001;  5'h0D: on = 7'b1011110;   // C d
            5'h0E: on = 7'b1111001;  5'h0F: on = 7'b1110001;   // E F
            5'h11: on = 7'b1000000;                            // -
            5'h12: on = 7'b1010000;                            // r
            5'h13: on = 7'b1111000;                            // t
            5'h14: on = 7'b0111000;                            // L
            5'h15: on = 7'b1110011;                            // P
            default: on = 7'b0000000;                          // blank
        endcase
    end

    // registered outputs: no glitches on the pins
    always @(posedge clk) begin
        seg <= ~on;
        dp  <= ~value[20 + sel];
        an  <= ~(4'b0001 << sel);
    end
endmodule
