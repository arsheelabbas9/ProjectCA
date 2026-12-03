# =====================================================================
#  test_new_instructions.s : assembly-level verification of the project
#  instructions (andi, srli, bltu + slli used by the bonus display code)
#  and regression of the old ones.
#
#    Each check leaves its result in a register; see testbench/tb_new_instructions.v
#  reads the register file after the program reaches DONE and compares
#  every register with the expected value.
#
#  Result registers
#    andi : s2..s5     srli : s6..s9     bltu : a2..a7 (1 = taken, 0 = not)
#    bltu loop : s10   regression : s11, t3, t4   slli : a0, a1, t6
# =====================================================================
        .text
_start:
        addi  sp, zero, 1024

# ---------------- andi ----------------
        li    t0, 0x12345678
        andi  s2, t0, 0x0F0         # s2 = 0x00000070   (plain mask)
        andi  s3, t0, -1            # s3 = 0x12345678   (imm 0xFFF sign-extends to 0xFFFFFFFF)
        andi  s4, t0, -16           # s4 = 0x12345670   (imm 0xFF0 -> 0xFFFFFFF0: clears low 4 bits)
        andi  s5, t0, 0x7FF         # s5 = 0x00000678   (largest positive imm)

# ---------------- srli ----------------
        lui   t1, 0x80000           # t1 = 0x80000000
        srli  s6, t1, 31            # s6 = 0x00000001   (logical: zeros shifted in, not sign)
        li    t2, 0xF0F0F0F0
        srli  s7, t2, 4             # s7 = 0x0F0F0F0F
        srli  s8, t2, 0             # s8 = 0xF0F0F0F0   (shift by 0)
        srli  s9, t1, 1             # s9 = 0x40000000   (would be 0xC0000000 if arithmetic)

# ---------------- bltu ----------------
        addi  t5, zero, 1
        addi  t6, zero, 2
        addi  t4, zero, -1          # t4 = 0xFFFFFFFF (= 4294967295 unsigned, -1 signed)

        addi  a2, zero, 1           # 1 <u 2          -> taken
        bltu  t5, t6, B1
        addi  a2, zero, 0
B1:     addi  a3, zero, 1           # 2 <u 1          -> not taken
        bltu  t6, t5, B2
        addi  a3, zero, 0
B2:     addi  a4, zero, 1           # 2 <u 2 (equal)  -> not taken
        bltu  t6, t6, B3
        addi  a4, zero, 0
B3:     addi  a5, zero, 1           # 0xFFFFFFFF <u 1 -> NOT taken (signed blt WOULD take it)
        bltu  t4, t5, B4
        addi  a5, zero, 0
B4:     addi  a6, zero, 1           # 1 <u 0xFFFFFFFF -> taken
        bltu  t5, t4, B5
        addi  a6, zero, 0
B5:     addi  a7, zero, 1           # 0 <u 1 (x0)     -> taken
        bltu  zero, t5, B6
        addi  a7, zero, 0
B6:
        addi  s10, zero, 0          # backward bltu as a loop: count 0..9
LOOP:   addi  s10, s10, 1
        addi  t3, zero, 10
        bltu  s10, t3, LOOP         # s10 = 10 when the loop exits

# ---------------- regression ----------------
        addi  s11, sp, -16          # s11 = 1024 - 16 = 1008  (catches the funct7 / SUB trap)
        sub   t3, s11, t5           # t3  = 1007              (R-type SUB still works)
        sw    s11, -4(sp)           # word store / load to RAM
        lw    t4, -4(sp)            # t4  = 1008

# ---------------- slli ----------------
        addi  t0, zero, 3
        slli  a0, t0, 20            # a0 = 0x00300000
        slli  a1, t1, 1             # a1 = 0x00000000 (0x80000000 << 1, bit falls off)
        li    t2, 0x0000ABCD
        slli  t6, t2, 31            # t6 = 0x80000000 (bit 0 -> bit 31)

DONE:   j     DONE
