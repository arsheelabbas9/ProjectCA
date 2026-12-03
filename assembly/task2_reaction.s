# =====================================================================
#  Project Task 2a : REACTION-TIME GAME   (with 7-segment display bonus)
#  Single-cycle RV32I processor, 1 MHz clock (1 instruction = 1 us)
#
#  How to play (Basys 3)
#    1. Idle: the display shows "PrES". After a round it shows your LAST
#       result (SW0 = 0) or your BEST time (SW0 = 1). Press and release
#       BTNC to start a round.
#    2. LEDs go dark and the display shows "----" for a random 1.0 - 3.0 s.
#    3. One random LED lights up -> press BTNC as fast as you can.
#    4. The display shows your reaction time in milliseconds, e.g. "243.5"
#       (0.1 ms steps below 1 s, whole ms from 1000 ms). The LEDs show the
#       same time in whole ms, in binary.
#       New best time  -> display and LEDs flash 3 times
#       False start    -> "Err "  and LEDs 0xAAAA
#       Too slow (2 s) -> "LAtE"  and LEDs 0xF00F
#    BTNU = processor hardware reset (clears the best time).
#
#  Timing precision (the limit of this hardware, software timing only)
#    The measure loop polls BTNC every 4 cycles = 4 us and counts 0.1 ms
#    units of exactly 100 cycles. Exact microseconds (4 us resolution) are
#    also stored in RAM[LAST_US]. Other latencies are fixed and tiny:
#    lockout debouncer 20 ns, input synchroniser 2 us.
#    The 4-digit display can show 0.1 ms for times up to 999.9 ms.
#
#  Project instructions used
#    andi : LFSR bit test, random masks, LED index, SW0 test
#    srli : 16-bit Galois LFSR shift (pseudo-random generator)
#    bltu : timeout, new-record test, ms-counter bound, digit conversion
#    slli : microsecond arithmetic, packing 7-segment digit codes
#
#  Memory map
#    RAM 0x000 BEST_U    best time in 0.1 ms units (0 = no record yet)
#    RAM 0x004 SEED      LFSR state
#    RAM 0x008 LAST_LED  / 0x00C LAST_SEG : what idle shows for the last round
#    RAM 0x010 BEST_LED  / 0x014 BEST_SEG : what idle shows for the best time
#    RAM 0x018 LAST_US   exact last reaction time in microseconds
#    RAM 0x400 down      stack (sp starts at 0x400, grows downward)
#    0x2000_0000 LED (W)  0x2000_0004 SW (R)  0x2000_0008 BTNC (R)
#    0x2000_000C 7-SEG (W): 5-bit code per digit [19:15][14:10][9:5][4:0],
#                           decimal points [23:20]; 0-F hex, 0x10 blank,
#                           0x11 '-', 0x12 'r', 0x13 't', 0x14 'L', 0x15 'P'
#
#  Register conventions (standard RISC-V ABI)
#    s0 = I/O base 0x2000_0000 (set once, never changed)
#    a0-a2 = arguments / results, t0-t2 = temporaries
#    s1-s5 = saved registers, pushed by every routine that uses them
#
#  Call tree (nested stack frames, deepest = 4 levels below main)
#    main -> idle       -> lfsr_next
#         -> play_round -> lfsr_next, wait_ms_watch, measure, update_best
#                       -> format_result -> div10, to_seg -> div10
#                       -> celebrate     -> wait_ms_watch
#
#  Cycle-exact loops
#    1 ms   (wait_ms_watch): 1 + 1 + 4 x 249 + 2 = 1000 cycles
#    0.1 ms (measure)      : 1 + 1 + 4 x  24 + 2 =  100 cycles
#
#  Assemble (FPGA):  python miscellaneous/tools/rvasm.py assembly/task2_reaction.s -o miscellaneous/program-images/task2_reaction.mem
#  Fast simulation builds: see testbench/tb_task2_reaction.v header
# =====================================================================
        .equ  MS_LOOPS,    249      # inner iterations per millisecond (wait)
        .equ  U_LOOPS,     24       # inner iterations per 0.1 ms unit (measure)
        .equ  MIN_WAIT_MS, 1000     # shortest random wait (ms)
        .equ  RAND_MASK,   0x7FF    # random part of the wait: 0..2047 ms
        .equ  TIMEOUT_U,   20000    # "too slow" limit: 2.0 s in 0.1 ms units
        .equ  FINE_LIMIT,  10000    # below 1000.0 ms show one decimal
        .equ  FLASH_MS,    150      # flash period for a new record
        .equ  PAT_FALSE,   0xAAAA   # LEDs: false start
        .equ  PAT_SLOW,    0xF00F   # LEDs: too slow
        .equ  SEG_BLANKS,  0x84210  # "    "
        .equ  SEG_DASH,    0x8C631  # "----"
        .equ  SEG_ERR,     0x74A50  # "Err "
        .equ  SEG_LATE,    0xA2A6E  # "LAtE"
        .equ  SEG_PRES,    0xAC9C5  # "PrES"
        .equ  BLANK,       0x10     # blank digit code
        .equ  LFSR_POLY,   0xB400   # x^16 + x^14 + x^13 + x^11 + 1 (maximal length)
        .equ  LFSR_SEED,   0xACE1
        .equ  BEST_U,      0x000
        .equ  SEED,        0x004
        .equ  LAST_LED,    0x008
        .equ  LAST_SEG,    0x00C
        .equ  BEST_LED,    0x010
        .equ  BEST_SEG,    0x014
        .equ  LAST_US,     0x018
        .text

# ------------------------------------------------------------------
# main : initialise, then loop forever: idle -> play_round
# ------------------------------------------------------------------
_start:
        addi  sp, zero, 1024        # stack pointer = top of 1 KB RAM
        lui   s0, 0x20000           # s0 = 0x2000_0000 (memory-mapped I/O base)
        sw    zero, BEST_U(zero)    # no record yet
        sw    zero, LAST_LED(zero)
        sw    zero, BEST_LED(zero)
        sw    zero, LAST_US(zero)
        li    t0, SEG_PRES
        sw    t0, LAST_SEG(zero)    # idle shows "PrES" until there is a result
        sw    t0, BEST_SEG(zero)
        li    t0, LFSR_SEED
        sw    t0, SEED(zero)        # LFSR must start non-zero
MAIN:
        jal   ra, idle              # wait for the player to start a round
        jal   ra, play_round        # one complete round
        j     MAIN

# ------------------------------------------------------------------
# idle : show LAST (SW0 = 0) or BEST (SW0 = 1) on LEDs + display and wait
#        for a full press + release of BTNC. The LFSR is stepped all the
#        time, so the moment of the press decides the next random numbers.
#        non-leaf (calls lfsr_next) -> saves ra
# ------------------------------------------------------------------
idle:
        addi  sp, sp, -16
        sw    ra, 12(sp)
I_POLL:
        lw    t0, 4(s0)             # read switches
        andi  t0, t0, 1             # keep SW0                            [andi]
        lw    t1, LAST_LED(zero)
        lw    t2, LAST_SEG(zero)
        beqz  t0, I_SHOW
        lw    t1, BEST_LED(zero)    # SW0 = 1: best time
        lw    t2, BEST_SEG(zero)
I_SHOW:
        sw    t1, 0(s0)             # LEDs
        sw    t2, 12(s0)            # 7-segment display
        jal   ra, lfsr_next         # stir the random generator
        lw    t0, 8(s0)             # BTNC pressed?
        beqz  t0, I_POLL
I_REL:
        lw    t0, 8(s0)             # wait for release (round starts on release)
        bnez  t0, I_REL
        lw    ra, 12(sp)
        addi  sp, sp, 16
        ret

# ------------------------------------------------------------------
# play_round : dark random wait -> GO LED -> measure -> show result
#        non-leaf; s1 = time units, s2 = LED value, s3 = display code
#        -> saves ra, s1, s2, s3
# ------------------------------------------------------------------
play_round:
        addi  sp, sp, -16
        sw    ra, 12(sp)
        sw    s1, 8(sp)
        sw    s2, 4(sp)
        sw    s3, 0(sp)

        sw    zero, 0(s0)           # LEDs off
        li    t0, SEG_DASH
        sw    t0, 12(s0)            # display "----": get ready
        jal   ra, lfsr_next         # a0 = random 16-bit value
        andi  a0, a0, RAND_MASK     # 0 .. 2047                            [andi]
        addi  a0, a0, MIN_WAIT_MS   # 1000 .. 3047 ms
        jal   ra, wait_ms_watch     # a0 = 1 if BTNC pressed during the wait
        bnez  a0, PR_FALSE

        jal   ra, lfsr_next         # pick a random LED
        andi  t0, a0, 15            # index 0 .. 15                        [andi]
        addi  t1, zero, 1
        sll   t1, t1, t0            # one-hot: 1 << index
        sw    t1, 0(s0)             # GO!
        jal   ra, measure           # a0 = 0.1 ms units, a1 = extra 4 us ticks
        addi  s1, a0, 0
        addi  s2, a1, 0

        li    t0, TIMEOUT_U
        bltu  s1, t0, PR_TIME       # pressed before the timeout?          [bltu]
        li    s2, PAT_SLOW          # too slow
        li    s3, SEG_LATE
        j     PR_SHOW
PR_FALSE:
        li    s2, PAT_FALSE         # false start
        li    s3, SEG_ERR
        j     PR_SHOW
PR_TIME:
        # exact time in us = units * 100 + ticks * 4   (100 = 64 + 32 + 4)
        slli  t0, s1, 6             #                                      [slli]
        slli  t1, s1, 5
        add   t0, t0, t1
        slli  t1, s1, 2
        add   t0, t0, t1
        slli  t1, s2, 2
        add   t0, t0, t1
        sw    t0, LAST_US(zero)     # full precision kept in RAM

        addi  a0, s1, 0
        jal   ra, format_result     # a0 = display code, a1 = LED value (ms)
        addi  s3, a0, 0
        addi  s2, a1, 0
        addi  a0, s1, 0
        jal   ra, update_best       # a0 = 1 if this is a new record
        beqz  a0, PR_SHOW
        sw    s2, BEST_LED(zero)
        sw    s3, BEST_SEG(zero)
        addi  a0, s2, 0
        addi  a1, s3, 0
        jal   ra, celebrate         # flash LEDs + display
PR_SHOW:
        sw    s2, 0(s0)             # LEDs = result
        sw    s3, 12(s0)            # display = result
        sw    s2, LAST_LED(zero)    # remembered for idle
        sw    s3, LAST_SEG(zero)

        lw    s3, 0(sp)
        lw    s2, 4(sp)
        lw    s1, 8(sp)
        lw    ra, 12(sp)
        addi  sp, sp, 16
        ret

# ------------------------------------------------------------------
# lfsr_next : 16-bit Galois LFSR, state kept in RAM[SEED]
#        out: a0 = new state (1 .. 65535, period 65535)            leaf
# ------------------------------------------------------------------
lfsr_next:
        lw    a0, SEED(zero)
        andi  t0, a0, 1             # output bit                           [andi]
        srli  a0, a0, 1             # shift right, 0 shifted in            [srli]
        beqz  t0, LF_STORE
        li    t1, LFSR_POLY
        xor   a0, a0, t1            # apply feedback taps
LF_STORE:
        sw    a0, SEED(zero)
        ret

# ------------------------------------------------------------------
# wait_ms_watch : wait a0 milliseconds while watching BTNC
#        in : a0 = ms (>= 1)
#        out: a0 = 1 if BTNC was pressed (wait aborted), else 0      leaf
# ------------------------------------------------------------------
wait_ms_watch:
        addi  t2, a0, 0             # t2 = milliseconds left
W_MS:
        addi  t0, zero, MS_LOOPS    # 1 cycle
        nop                         # 1 cycle (pads each ms to exactly 1000 cycles)
W_LOOP:
        lw    t1, 8(s0)             # poll BTNC every 4 us
        bnez  t1, W_EARLY
        addi  t0, t0, -1
        bnez  t0, W_LOOP            # 4 x 249 = 996 cycles
        addi  t2, t2, -1
        bnez  t2, W_MS              # 2 cycles -> 1000 cycles per ms
        addi  a0, zero, 0
        ret
W_EARLY:
        addi  a0, zero, 1
        ret

# ------------------------------------------------------------------
# measure : count 0.1 ms units until BTNC is pressed
#        out: a0 = elapsed 0.1 ms units (TIMEOUT_U if never pressed)
#             a1 = 4 us ticks completed inside the last unit (0 .. 23)  leaf
# ------------------------------------------------------------------
measure:
        addi  a0, zero, 0
        li    t2, TIMEOUT_U
M_UNIT:
        addi  t0, zero, U_LOOPS     # 1 cycle
        nop                         # 1 cycle
M_LOOP:
        lw    t1, 8(s0)             # poll BTNC every 4 us
        bnez  t1, M_DONE
        addi  t0, t0, -1
        bnez  t0, M_LOOP            # 4 x 24 = 96 cycles
        addi  a0, a0, 1             # one more 0.1 ms
        bltu  a0, t2, M_UNIT        # 2 cycles -> 100 cycles per unit      [bltu]
        addi  a1, zero, 0
        ret
M_DONE:
        addi  t1, zero, U_LOOPS
        sub   a1, t1, t0            # iterations finished in this unit
        ret

# ------------------------------------------------------------------
# update_best : store a0 as the best time if it is a new record
#        in : a0 = time (0.1 ms units)   out: a0 = 1 new record / 0   leaf
# ------------------------------------------------------------------
update_best:
        lw    t0, BEST_U(zero)
        beqz  t0, UB_NEW            # no record yet
        bltu  a0, t0, UB_NEW        # faster than the record?              [bltu]
        addi  a0, zero, 0
        ret
UB_NEW:
        sw    a0, BEST_U(zero)
        addi  a0, zero, 1
        ret

# ------------------------------------------------------------------
# format_result : turn a time into what the display and LEDs show
#        in : a0 = time in 0.1 ms units
#        out: a0 = 7-segment code ("ddd.d" below 1000 ms, "dddd" above)
#             a1 = LED value = whole ms
#        non-leaf; s1 = units, s2 = ms -> saves ra, s1, s2
# ------------------------------------------------------------------
format_result:
        addi  sp, sp, -16
        sw    ra, 12(sp)
        sw    s1, 8(sp)
        sw    s2, 4(sp)
        addi  s1, a0, 0
        jal   ra, div10             # a0 = whole ms
        addi  s2, a0, 0
        li    t0, FINE_LIMIT
        bltu  s1, t0, FR_FINE       # below 1000.0 ms?                     [bltu]
        addi  a0, s2, 0             # "dddd" : whole ms, no decimal point
        addi  a1, zero, 0
        addi  a2, zero, 1
        j     FR_SEG
FR_FINE:
        addi  a0, s1, 0             # "ddd.d": 0.1 ms units, point on digit 1
        addi  a1, zero, 2
        addi  a2, zero, 2           # always show "0.x"
FR_SEG:
        jal   ra, to_seg
        addi  a1, s2, 0             # LED value = whole ms
        lw    s2, 4(sp)
        lw    s1, 8(sp)
        lw    ra, 12(sp)
        addi  sp, sp, 16
        ret

# ------------------------------------------------------------------
# to_seg : number -> packed 7-segment code with leading zeros blanked
#        in : a0 = n (0 .. 9999), a1 = decimal-point mask (bit k = digit k),
#             a2 = number of digits always shown (from the right)
#        out: a0 = packed code
#        non-leaf; s1 = n left, s2 = code, s3 = shift, s4 = digit index,
#        s5 = digits always shown -> saves ra, s1-s5 (32-byte frame)
# ------------------------------------------------------------------
to_seg:
        addi  sp, sp, -32
        sw    ra, 28(sp)
        sw    s1, 24(sp)
        sw    s2, 20(sp)
        sw    s3, 16(sp)
        sw    s4, 12(sp)
        sw    s5, 8(sp)
        addi  s1, a0, 0
        slli  s2, a1, 20            # decimal points go to bits [23:20]    [slli]
        addi  s3, zero, 0
        addi  s4, zero, 0
        addi  s5, a2, 0
TS_LOOP:
        bnez  s1, TS_DIGIT          # digits left -> real digit
        bltu  s4, s5, TS_DIGIT      # must show this digit ("0")           [bltu]
        addi  a1, zero, BLANK       # leading zero -> blank
        j     TS_PUT
TS_DIGIT:
        addi  a0, s1, 0
        jal   ra, div10             # a0 = n / 10, a1 = n % 10 (this digit)
        addi  s1, a0, 0
TS_PUT:
        sll   t0, a1, s3            # code << (5 * index)
        or    s2, s2, t0
        addi  s3, s3, 5
        addi  s4, s4, 1
        addi  t0, zero, 4
        bltu  s4, t0, TS_LOOP       # 4 digits                             [bltu]
        addi  a0, s2, 0
        lw    s5, 8(sp)
        lw    s4, 12(sp)
        lw    s3, 16(sp)
        lw    s2, 20(sp)
        lw    s1, 24(sp)
        lw    ra, 28(sp)
        addi  sp, sp, 32
        ret

# ------------------------------------------------------------------
# div10 : unsigned divide by 10 by repeated subtraction (no divider in RV32I)
#        in : a0 = n     out: a0 = n / 10, a1 = n % 10              leaf
# ------------------------------------------------------------------
div10:
        addi  t0, zero, 0           # quotient
        addi  t1, zero, 10
D_LOOP:
        bltu  a0, t1, D_DONE        # remainder < 10 -> done               [bltu]
        addi  a0, a0, -10
        addi  t0, t0, 1
        j     D_LOOP
D_DONE:
        addi  a1, a0, 0
        addi  a0, t0, 0
        ret

# ------------------------------------------------------------------
# celebrate : flash LEDs and display 3 times
#        in : a0 = LED value, a1 = display code to show between flashes
#        non-leaf; s1 = LED value, s2 = display code, s3 = counter
#        -> saves ra, s1, s2, s3
# ------------------------------------------------------------------
celebrate:
        addi  sp, sp, -16
        sw    ra, 12(sp)
        sw    s1, 8(sp)
        sw    s2, 4(sp)
        sw    s3, 0(sp)
        addi  s1, a0, 0
        addi  s2, a1, 0
        addi  s3, zero, 3
C_LOOP:
        li    t0, 0xFFFF
        sw    t0, 0(s0)             # all LEDs on
        li    t0, SEG_BLANKS
        sw    t0, 12(s0)            # display off
        addi  a0, zero, FLASH_MS
        jal   ra, wait_ms_watch
        sw    s1, 0(s0)             # show the time
        sw    s2, 12(s0)
        addi  a0, zero, FLASH_MS
        jal   ra, wait_ms_watch
        addi  s3, s3, -1
        bnez  s3, C_LOOP
        lw    s3, 0(sp)
        lw    s2, 4(sp)
        lw    s1, 8(sp)
        lw    ra, 12(sp)
        addi  sp, sp, 16
        ret
