`timescale 1ns / 1ps
//==============================================================================
// File        : debouncer.v
//==============================================================================
module debouncer #(
    parameter integer COUNT_MAX = 2_000_000          // 20 ms @ 100 MHz
)(
    input  clk,
    input  pbin,
    output pbout
);

    localparam integer CW = (COUNT_MAX > 1) ? $clog2(COUNT_MAX) : 1;

    reg          sync0 = 1'b0;
    reg          sync1 = 1'b0;
    reg          state = 1'b0;                       // debounced value
    reg [CW-1:0] cnt   = {CW{1'b0}};

    always @(posedge clk) begin
        sync0 <= pbin;                               // 2-FF synchroniser
        sync1 <= sync0;

        if (sync1 == state) begin
            cnt <= {CW{1'b0}};                       // input agrees: restart
        end else if (cnt == COUNT_MAX - 1) begin
            state <= sync1;                          // stable long enough
            cnt   <= {CW{1'b0}};
        end else begin
            cnt   <= cnt + 1'b1;                     // input differs: count
        end
    end

    assign pbout = state;

endmodule
