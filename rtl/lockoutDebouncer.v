`timescale 1ns / 1ps
//==============================================================================
// lockoutDebouncer : "react on the first edge, then ignore the bounces"
//
//   The Lab 5/8 debouncer waits until the button has been STABLE for 5-20 ms
//   before changing its output.  That adds a delay of (bounce time + 5 ms),
//   and bounce time varies from press to press, so it adds jitter of several
//   milliseconds to every reaction time.
//
//   This debouncer changes its output on the FIRST edge it sees (2 flip-flops
//   = 20 ns at 100 MHz) and then ignores the input for LOCK_CYCLES (20 ms),
//   which is longer than any contact bounce.  Latency is therefore fixed and
//   tiny, so the processor's 4 us polling is the only timing limit left.
//
//   Runs on the 100 MHz board clock.
//==============================================================================
module lockoutDebouncer #(
    parameter integer LOCK_CYCLES = 2_000_000      // 20 ms @ 100 MHz
)(
    input  clk,
    input  pbin,
    output pbout
);
    localparam integer CW = (LOCK_CYCLES > 1) ? $clog2(LOCK_CYCLES + 1) : 1;

    reg          sync0 = 1'b0;
    reg          sync1 = 1'b0;
    reg          state = 1'b0;
    reg [CW-1:0] lock  = {CW{1'b0}};

    always @(posedge clk) begin
        sync0 <= pbin;                     // 2-FF synchroniser (metastability)
        sync1 <= sync0;

        if (lock != 0) begin
            lock <= lock - 1'b1;           // locked: ignore bounces
        end else if (sync1 != state) begin
            state <= sync1;                // first edge: follow immediately
            lock  <= LOCK_CYCLES[CW-1:0];
        end
    end

    assign pbout = state;
endmodule
