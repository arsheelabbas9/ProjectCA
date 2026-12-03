# EE/CE 321L/330L Course Project: Assembly Programs on a Single-Cycle RISC-V Processor

**Group:** Hatim Shabbir, Arsheel Abbas
**Board:** Digilent Basys 3 (Artix-7 XC7A35T) · **Processor clock:** 1 MHz · **ISA:** RV32I subset

The Lab 11 single-cycle processor, extended with three new instructions (`andi`, `srli`, `bltu`), plus `slli` and a memory-mapped **7-segment display** as bonus work, runs:

* **Task 1:** the Lab 10 FSM (switch value → LED countdown, BTNC reset) at 1 MHz.
* **Task 2a/2b:** a **reaction-time game** that uses the stack (nested procedure calls), all the new instructions, data memory, and memory-mapped I/O. It measures to **4 µs** and shows the time on the 7-segment display to **0.1 ms** (e.g. `243.5`).

---

## 1. Folder layout

| Folder | Contents |
|---|---|
| `rtl/` | Processor RTL. Top module: `TopLevelProcessor.v` |
| `testbench/` | Self-checking Verilog testbench modules |
| `constraints/` | `project_basys3.xdc` (pins + 100 MHz clock + 1 MHz generated clock) |
| `assembly/` | Assembly source files (`.s`) |
| `miscellaneous/` | Program images/listings, simulation runner, assembler/Vivado scripts, and the complete Vivado project/build output |

The generated Vivado files are retained in `miscellaneous/vivado/`; regenerate the project with `miscellaneous/tools/setup_vivado.tcl`. The assembler in `miscellaneous/tools/` writes `.mem` files and **rejects instructions the processor does not implement**.

## 2. Memory map (unchanged from Lab 10/11)

| Address | Device | Access |
|---|---|---|
| `0x0000_0000 – 0x0000_03FF` | Data RAM, 1 KB (game variables at 0x000–0x018, stack grows down from 0x400) | R/W word |
| `0x2000_0000` | LEDs [15:0] | W (R returns current value) |
| `0x2000_0004` | Switches [15:0] | R |
| `0x2000_0008` | BTNC (debounced), bit 0 | R |
| `0x2000_000C` | 7-segment display (bonus): 5-bit code per digit in bits [19:0], decimal points in [23:20] | R/W |

The program reaches the I/O only through `lw`/`sw` to these addresses: `lui s0, 0x20000` and then `sw t1, 0(s0)` or `lw t0, 8(s0)`. Nothing is wired from the register file to the peripherals, as the project guidelines require.

> Note for the report: Lab 8 used a different map (`address[9:8]` device select). From Lab 10 onward we use the full-address decoder above. The project manual's `lui x5, 0x10000` example is only an illustration.

## 3. Processor changes made for the project

### 3.1 Platform changes (Task 1)
| Module | Change |
|---|---|
| `clockDivider.v` | `DIV` 10 → **100**: 100 MHz / 100 = **1 MHz** CPU clock, on a BUFG |
| `project_basys3.xdc` | `create_generated_clock ... -divide_by 100`, so that timing analysis covers the 1 MHz domain |
| `instructionMemory.v` | 256 B → **2 KB** (512 instructions), loaded with `$readmemh(MEM_FILE)` instead of hand-typed bytes. Same little-endian byte organisation as the Lab 10 reference. The game uses 964 bytes |
| `TopLevelProcessor.v` | `MEM_FILE` parameter selects the program. BTNU (reset) passes through the **Lab 5/8 `debouncer`**. BTNC passes through the new `lockoutDebouncer` (see 3.3) |
| `task1_fsm.s` | Delay constant 2,500,000 → **250,000** (4 instructions × 250,000 = 1 s at 1 MHz). Nothing else changed |

### 3.2 New instructions (Task 2, 3 × 5 %)

The base processor decodes `add sub sll srl xor or and addi lw sw beq bne jal jalr lui`. **Bug found in the base processor:** every OP-IMM instruction was given `ALUOp = 00`, which means ADD, so `andi`, `ori`, `srli` and the rest all silently executed as `addi`.

| Instruction | Encoding | Modules modified | What changed |
|---|---|---|---|
| **`andi`** | I-type, op `0010011`, f3 `111` | `main_control.v`, `alu_control.v` | OP-IMM now gets its own **`ALUOp = 11`**. `alu_control` decodes funct3 for I-type: `111` → `ALU_AND`. The datapath is unchanged: the immediate already reaches the ALU through `ALUSrc` |
| **`srli`** | I-type, op `0010011`, f3 `101`, imm[11:5] = `0000000` | `alu_control.v` | Under `ALUOp = 11`: f3 `101` **and** funct7 `0000000` → `ALU_SRL`. The ALU shifts by `B[4:0]` = shamt |
| **`bltu`** | B-type, op `1100011`, f3 `110` | `ALU.v`, `alu_control.v`, `TopLevelProcessor.v` (branch logic) | New ALU op **`ALU_SLTU`** (`A < B ? 1 : 0`, unsigned). `alu_control` selects it when `ALUOp = 01` and f3 = `110`. Branch logic: `take_branch` now also includes `(f3 == 110) & ~Zero`. Target address uses the existing `immGen`/`branchAdder` |

**Design pitfall we avoided (good viva point):** in an I-type instruction, bits [31:25] belong to the immediate, not funct7. Reusing the R-type rule `funct7[5] = 1 → SUB` for I-type would make `addi sp, sp, -16` (imm = `0xFF0`, bit 30 = 1) execute as a **subtraction**. The I-type decode therefore ignores funct7 except for shifts, and the regression test checks exactly this case.

**Bonus, `slli`** (I-type, f3 `001`, funct7 `0000000`): one more line in the same `alu_control` I-type decode → `ALU_SLL`. The display code uses it to pack digit codes and to compute exact microseconds. It is extra; the three graded instructions are `andi`, `srli`, `bltu`.

Code snippets for the report (`alu_control.v`):
```verilog
2'b01: case (funct3)                      // branches
         3'b110:  ALUControl = ALU_SLTU;   // bltu
         default: ALUControl = ALU_SUB;    // beq / bne
       endcase
2'b11: case (funct3)                      // I-type ALU (new)
         3'b000:  ALUControl = ALU_ADD;    // addi  (funct7 ignored)
         3'b111:  ALUControl = ALU_AND;    // andi
         3'b101:  ALUControl = (funct7 == 7'b0000000) ? ALU_SRL : ALU_ADD; // srli
         3'b001:  ALUControl = (funct7 == 7'b0000000) ? ALU_SLL : ALU_ADD; // slli (bonus)
         default: ALUControl = ALU_ADD;
       endcase
```
`ALU.v`: `ALU_SLTU: ALUResult = (A < B) ? 32'd1 : 32'd0;`
`TopLevelProcessor.v`: `| ((instr[14:12] == 3'b110) & ~zero)` in `take_branch`.
`main_control.v`: `OP_ITYPE: ... ALUOp = 2'b11;`

### 3.3 Bonus hardware: 7-segment display and precise button input
| Module | What it does |
|---|---|
| `sevenSeg.v` (new) | Memory-mapped display register at `0x2000_000C`. Each digit has a 5-bit code (0–F, blank, `-`, `r`, `t`, `L`, `P`) and its own decimal point. The module scans the 4 digits itself: 1 MHz / 1024 = 977 Hz digit rate, 244 Hz per digit, no flicker. The processor only does `sw` to the register |
| `addressDecoder.v` | New select line `sel_seg` for `0x2000_000C` |
| `TopLevelProcessor.v` | Wires `sevenSeg` to the store path (`MemWrite & sel_seg`, `rd2`) and to the load mux (read-back). New ports `seg[6:0]`, `dp`, `an[3:0]` |
| `lockoutDebouncer.v` (new) | For BTNC. Follows the **first** edge (20 ns), then ignores the input for 20 ms. The Lab 5 debouncer waits for 5 ms of stability, which adds (bounce time + 5 ms) of **variable** delay to every reaction time. With this module, button latency is fixed and tiny |
| `project_basys3.xdc` | Pins for `seg`, `dp`, `an` |

The display is driven by the processor through memory-mapped I/O. Decimal conversion (binary → digits) is done **in assembly** (`div10`, `to_seg`), not in hardware.

## 4. The reaction-time game (Task 2a/2b)

**Play:** the display shows `PrES`. Press and release **BTNC**. The LEDs go dark and the display shows `----` for a random 1.0–3.0 s, then one random LED lights up. Press BTNC as fast as you can.
* The display shows your time in ms: `243.5` (0.1 ms steps below 1 s), `1050` (whole ms from 1 s). The LEDs show the same time in whole ms, in binary.
* New best time → LEDs and display flash 3×. **SW0** = 1 shows the best time while idle, SW0 = 0 shows the last result.
* Pressing during the dark wait is a **false start** → display `Err`, LEDs `0xAAAA`. No press within 2 s is **too slow** → display `LAtE`, LEDs `0xF00F`.
* **BTNU** = processor reset (clears the best time).

| Requirement | How the program meets it |
|---|---|
| Stack usage | Nested non-leaf calls, up to 4 levels below `main`: `play_round → format_result → to_seg → div10`. Each non-leaf routine pushes `ra` and **only** the saved registers it uses (`to_seg` uses s1–s5 → 32-byte frame), in 16-byte aligned frames. The testbench checks `sp` is back to `0x3F0` after every round |
| `andi` | LFSR output bit, random wait mask (`& 0x7FF`), random LED index (`& 15`), SW0 test |
| `srli` | 16-bit Galois LFSR shift (pseudo-random generator, period 65,535) |
| `bltu` | Timeout, new-record test, the 0.1 ms counter bound, divide-by-10, digit loop |
| `slli` (bonus) | Exact µs = units × 100 (= ×64 + ×32 + ×4), placing digit codes and decimal points |
| Delays in assembly only | Cycle-exact loops: **1 ms = 1000 cycles** (`addi` + `nop` + 4 × 249 + 2) and **0.1 ms = 100 cycles** (`addi` + `nop` + 4 × 24 + 2) |
| Data memory | `0x000` best (0.1 ms units), `0x004` LFSR state, `0x008/0x00C` last LED/display, `0x010/0x014` best LED/display, `0x018` exact µs |
| Randomness | The LFSR is stepped continuously while idle, so the moment the player presses decides the next wait and LED |

**Timing precision (the limit of this hardware with software-only timing):**
* The processor polls BTNC every 4 cycles = **4 µs**. That is the measurement resolution, and the exact µs value is kept in `RAM[0x018]`.
* Other latencies are fixed and tiny: lockout debouncer 20 ns, ioInterface synchroniser 2 µs.
* Simulated error over several press times: **±2 µs**.
* The 4-digit display can show **0.1 ms** for times up to 999.9 ms, then whole ms.
* A hardware timer could count faster, but the project rule says program timing must come from assembly loops, not hardware delay modules.

## 5. Building in Vivado

1. **Create Project** → RTL project → part **xc7a35tcpg236-1**.
2. **Add design sources:** every file in `rtl/`, **plus** `miscellaneous/program-images/task1_fsm.mem` and `miscellaneous/program-images/task2_reaction.mem`. Adding the `.mem` files to the project is what lets `$readmemh` find them in synthesis and simulation.
3. **Add constraints:** `constraints/project_basys3.xdc`. Set **top = `TopLevelProcessor`**.
4. **Choose the program:** *Settings → General → Generics/Parameters* → `MEM_FILE = task1_fsm.mem` (Task 1 demo) or `task2_reaction.mem` (Task 2b demo). The default in the code is `task1_fsm.mem`.
5. Run Synthesis → Implementation → Generate Bitstream → program the board.
6. For the report, collect the timing summary (WNS on `cpu_clk` / `sys_clk_pin`), the utilization report, and the RTL schematic.

Changing a program: edit its `.s` file in `assembly/`, then assemble it with `python miscellaneous/tools/rvasm.py assembly/<file>.s -o miscellaneous/program-images/<file>.mem` and re-run synthesis.

On Windows with Vivado installed, the project can also be created and synthesized from the repository root with `vivado.bat -mode batch -source miscellaneous/tools/setup_vivado.tcl`. The generated project is saved under `miscellaneous/vivado/ProjectCA/ProjectCA.xpr`.

## 6. Simulation

| Testbench | Program image | What it checks |
|---|---|---|
| `tb_task1_fsm.v` | `task1_fsm_sim.mem` | 1 MHz clock period; FSM idle, capture, countdown, switches ignored, BTNC reset, re-arm, BTNU (8 checks) |
| `tb_new_instructions.v` | `test_new_instructions.mem` | `andi` (incl. sign-extended masks), `srli` (logical vs arithmetic), `bltu` (unsigned edge cases incl. `0xFFFFFFFF <u 1` not taken, backward loop), `slli`, and the regression `addi sp, sp, -16` ≠ SUB (21 checks) |
| `tb_task2_reaction.v` | `task2_reaction_sim.mem` | 6 rounds: record, no record, false start, timeout, over-1-s format, new record. Checks the **display at the pins** (follows the anode scan and decodes the segments into text such as `243.5`, `Err `, `LAtE`), LEDs, SW0 best/last, RAM values, stack balance after every round, GO LED varies, BTNU |
| `tb_task2_reaction.v` with define `TIMING_TEST` | `task2_reaction_timing.mem` | **Real** loop constants: a press 123,456 cycles after GO → RAM holds 123,456 µs, display `123.4`, LEDs 123. Add `PRESS_US=<n>` to try other delays (error stays within ±2 µs) |

The fast-simulation images are the **same program**, assembled with smaller constants (`-D`). The instruction layout is identical; only the constants differ. The exact commands are in each testbench header.

**Vivado xsim:** add the matching `testbench/*.v` module and its `.mem` image from `miscellaneous/simulation/` as simulation sources, set it as simulation top, and *Run All*. For the timing test, add `TIMING_TEST` under *Simulation Settings → Verilog options → Defines*. The game testbenches simulate up to 0.5 s of board time, which can take several minutes in xsim.
**Icarus (optional):** run `sh miscellaneous/simulation/run_sim.sh tb_task1_fsm`, `sh miscellaneous/simulation/run_sim.sh tb_new_instructions`, `sh miscellaneous/simulation/run_sim.sh tb_task2_reaction`, or `sh miscellaneous/simulation/run_sim.sh tb_task2_reaction -DTIMING_TEST`.

## 7. Demo script for the evaluation

1. **Task 1** (bitstream with `MEM_FILE = task1_fsm.mem`): set the switches to 5 → LEDs count 5…0 at 1 s per step. Change the switches mid-count (ignored). Press BTNC mid-count → LEDs clear immediately.
2. **Task 2b** (bitstream with `task2_reaction.mem`): play 3–4 rounds and read the times on the display. Show a record flash, a false start (`Err`), a timeout (`LAtE`), and SW0 switching between best and last. Invite the evaluator to play.
3. Show `tb_new_instructions` waveforms for each new instruction (ALUControl, ALU result, `take_branch`).

## 8. Bonus work (done)
* 4-digit 7-segment display as a memory-mapped device, driven only through `sw`.
* `slli`, a fourth new instruction.
* Lockout debouncer for precise reaction times.
