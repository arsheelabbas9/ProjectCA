#!/usr/bin/env python3
"""
rvasm.py - tiny RV32I assembler for the EE/CE 321L/330L project processor.

    python miscellaneous/tools/rvasm.py assembly/task2_reaction.s -o miscellaneous/program-images/task2_reaction.mem
    python miscellaneous/tools/rvasm.py assembly/task2_reaction.s -D MS_LOOPS=2 -o miscellaneous/simulation/task2_reaction_sim.mem
    python miscellaneous/tools/rvasm.py assembly/prog.s -o out.mem

Output (.mem): one byte per line, little-endian, 2048 lines, ready for
    $readmemh("task2_reaction.mem", memory);   // reg [7:0] memory [0:2047]
Output (.lst): address, machine word and source line for every instruction
(useful for the report and for debugging in the Vivado waveform).

The assembler REFUSES any instruction that the project processor does not
decode (see PROCESSOR_SUPPORTS).  This catches the classic bug where e.g.
`ori` assembles fine but the hardware silently executes something else.

Supported syntax
    labels         name:
    comments       # ...    // ...
    directives     .text  .globl  .equ NAME, value   (.data is not supported)
    numbers        123  -5  0x1F  0b101   and .equ names, with + / - between terms
    pseudo-ops     li rd, imm   mv rd, rs   j label   jr rs   ret   nop
                   beqz/bnez rs, label   call label   not rd, rs (xori, only if supported)
"""
import re
import sys
import argparse

MEM_BYTES = 2048          # size of instructionMemory (512 instructions)

# Instructions the hardware decodes.  Keep this in sync with main_control /
# alu_control / TopLevelProcessor.  (andi, srli, bltu, slli = project additions)
PROCESSOR_SUPPORTS = {
    "add", "sub", "sll", "srl", "xor", "or", "and",          # R-type
    "addi", "andi", "srli", "slli",                            # I-type ALU
    "lw", "sw",                                                # memory (word only)
    "beq", "bne", "bltu",                                      # branches
    "jal", "jalr", "lui",                                      # jumps / upper imm
}

REGS = {f"x{i}": i for i in range(32)}
ABI = ["zero", "ra", "sp", "gp", "tp", "t0", "t1", "t2", "s0", "s1",
       "a0", "a1", "a2", "a3", "a4", "a5", "a6", "a7",
       "s2", "s3", "s4", "s5", "s6", "s7", "s8", "s9", "s10", "s11",
       "t3", "t4", "t5", "t6"]
REGS.update({n: i for i, n in enumerate(ABI)})
REGS["fp"] = 8

R_TYPE = {  # name: (funct7, funct3)
    "add": (0x00, 0), "sub": (0x20, 0), "sll": (0x00, 1), "slt": (0x00, 2),
    "sltu": (0x00, 3), "xor": (0x00, 4), "srl": (0x00, 5), "sra": (0x20, 5),
    "or": (0x00, 6), "and": (0x00, 7)}
I_ALU = {"addi": 0, "slti": 2, "sltiu": 3, "xori": 4, "ori": 6, "andi": 7}
I_SHIFT = {"slli": (0x00, 1), "srli": (0x00, 5), "srai": (0x20, 5)}
LOADS = {"lb": 0, "lh": 1, "lw": 2, "lbu": 4, "lhu": 5}
STORES = {"sb": 0, "sh": 1, "sw": 2}
BRANCH = {"beq": 0, "bne": 1, "blt": 4, "bge": 5, "bltu": 6, "bgeu": 7}


class AsmError(Exception):
    pass


def reg(tok):
    t = tok.strip().lower()
    if t not in REGS:
        raise AsmError(f"unknown register '{tok}'")
    return REGS[t]


def value(expr, syms):
    """Evaluate  term (+|- term)*  where term is a number or a symbol."""
    expr = expr.replace(" ", "")
    if not expr:
        raise AsmError("missing value")
    parts = re.findall(r"[+-]?[^+-]+", expr)
    total = 0
    for p in parts:
        sign = -1 if p[0] == "-" else 1
        p = p.lstrip("+-")
        if re.fullmatch(r"0[xX][0-9a-fA-F_]+|0[bB][01_]+|\d[\d_]*", p):
            v = int(p.replace("_", ""), 0)
        elif p in syms:
            v = syms[p]
        else:
            raise AsmError(f"unknown symbol '{p}'")
        total += sign * v
    return total


def check_range(v, bits, signed, what):
    lo, hi = (-(1 << (bits - 1)), (1 << (bits - 1)) - 1) if signed else (0, (1 << bits) - 1)
    if not lo <= v <= hi:
        raise AsmError(f"{what} {v} out of range [{lo}, {hi}]")


def enc_r(f7, rs2, rs1, f3, rd, op):
    return (f7 << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def enc_i(imm, rs1, f3, rd, op):
    check_range(imm, 12, True, "I-immediate")
    return ((imm & 0xFFF) << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def enc_s(imm, rs2, rs1, f3, op):
    check_range(imm, 12, True, "S-immediate")
    imm &= 0xFFF
    return ((imm >> 5) << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | ((imm & 0x1F) << 7) | op


def enc_b(off, rs2, rs1, f3):
    if off % 2:
        raise AsmError("branch offset must be even")
    check_range(off, 13, True, "branch offset")
    o = off & 0x1FFF
    return (((o >> 12) & 1) << 31) | (((o >> 5) & 0x3F) << 25) | (rs2 << 20) | (rs1 << 15) | \
           (f3 << 12) | (((o >> 1) & 0xF) << 8) | (((o >> 11) & 1) << 7) | 0x63


def enc_u(imm20, rd, op):
    check_range(imm20, 20, False, "U-immediate")
    return (imm20 << 12) | (rd << 7) | op


def enc_j(off, rd):
    if off % 2:
        raise AsmError("jump offset must be even")
    check_range(off, 21, True, "jump offset")
    o = off & 0x1FFFFF
    return (((o >> 20) & 1) << 31) | (((o >> 1) & 0x3FF) << 21) | (((o >> 11) & 1) << 20) | \
           (((o >> 12) & 0xFF) << 12) | (rd << 7) | 0x6F


def split_li(v):
    """li -> (hi20 for lui or None, lo12 for addi or None)."""
    v &= 0xFFFFFFFF
    sv = v - (1 << 32) if v & 0x80000000 else v
    if -2048 <= sv <= 2047:
        return None, sv
    hi = ((v + 0x800) >> 12) & 0xFFFFF
    lo = v - ((hi << 12) & 0xFFFFFFFF)
    lo = (lo + 0x800) % 0x1000 - 0x800          # sign-adjust to [-2048, 2047]
    return hi, (lo if lo != 0 else None)


def expand(mn, ops, syms):
    """Pseudo-instruction expansion -> list of (mnemonic, operands)."""
    if mn == "nop":
        return [("addi", ["zero", "zero", "0"])]
    if mn == "mv":
        return [("addi", [ops[0], ops[1], "0"])]
    if mn == "j":
        return [("jal", ["zero", ops[0]])]
    if mn == "call":
        return [("jal", ["ra", ops[0]])]
    if mn == "jr":
        return [("jalr", ["zero", f"0({ops[0]})"])]
    if mn == "ret":
        return [("jalr", ["zero", "0(ra)"])]
    if mn == "beqz":
        return [("beq", [ops[0], "zero", ops[1]])]
    if mn == "bnez":
        return [("bne", [ops[0], "zero", ops[1]])]
    if mn == "li":
        v = value(ops[1], syms)
        if not re.fullmatch(r"[+-]?(0[xX][0-9a-fA-F_]+|0[bB][01_]+|\d[\d_]*)", ops[1].replace(" ", "")):
            # symbolic constant: always lui+addi so that overriding it with -D
            # (fast simulation build) never changes the program layout
            v &= 0xFFFFFFFF
            hi = ((v + 0x800) >> 12) & 0xFFFFF
            lo = (v - ((hi << 12) & 0xFFFFFFFF) + 0x800) % 0x1000 - 0x800
            return [("lui", [ops[0], str(hi)]), ("addi", [ops[0], ops[0], str(lo)])]
        hi, lo = split_li(v)
        out = []
        if hi is not None:
            out.append(("lui", [ops[0], str(hi)]))
            if lo is not None:
                out.append(("addi", [ops[0], ops[0], str(lo)]))
        else:
            out.append(("addi", [ops[0], "zero", str(lo)]))
        return out
    if mn == "jal" and len(ops) == 1:
        return [("jal", ["ra", ops[0]])]
    return [(mn, ops)]


def mem_operand(tok, syms):
    m = re.fullmatch(r"\s*(.*)\(\s*(\w+)\s*\)\s*", tok)
    if not m:
        raise AsmError(f"expected offset(reg), got '{tok}'")
    off = value(m.group(1), syms) if m.group(1).strip() else 0
    return off, reg(m.group(2))


def encode(mn, ops, pc, syms, labels):
    def target(t):
        if t not in labels:
            raise AsmError(f"unknown label '{t}'")
        return labels[t] - pc

    def need(n):
        if len(ops) != n:
            raise AsmError(f"'{mn}' expects {n} operands, got {len(ops)}")

    if mn in R_TYPE:
        need(3); f7, f3 = R_TYPE[mn]
        return enc_r(f7, reg(ops[2]), reg(ops[1]), f3, reg(ops[0]), 0x33)
    if mn in I_ALU:
        need(3)
        return enc_i(value(ops[2], syms), reg(ops[1]), I_ALU[mn], reg(ops[0]), 0x13)
    if mn in I_SHIFT:
        need(3); f7, f3 = I_SHIFT[mn]
        sh = value(ops[2], syms); check_range(sh, 5, False, "shift amount")
        return enc_r(f7, sh, reg(ops[1]), f3, reg(ops[0]), 0x13)
    if mn in LOADS:
        need(2); off, rs1 = mem_operand(ops[1], syms)
        return enc_i(off, rs1, LOADS[mn], reg(ops[0]), 0x03)
    if mn in STORES:
        need(2); off, rs1 = mem_operand(ops[1], syms)
        return enc_s(off, reg(ops[0]), rs1, STORES[mn], 0x23)
    if mn in BRANCH:
        need(3)
        return enc_b(target(ops[2]), reg(ops[1]), reg(ops[0]), BRANCH[mn])
    if mn == "jal":
        need(2)
        return enc_j(target(ops[1]), reg(ops[0]))
    if mn == "jalr":
        if len(ops) == 2:
            off, rs1 = mem_operand(ops[1], syms)
        else:
            need(3); off, rs1 = value(ops[2], syms), reg(ops[1])
        return enc_i(off, rs1, 0, reg(ops[0]), 0x67)
    if mn == "lui":
        need(2)
        return enc_u(value(ops[1], syms), reg(ops[0]), 0x37)
    if mn == "auipc":
        need(2)
        return enc_u(value(ops[1], syms), reg(ops[0]), 0x17)
    raise AsmError(f"unknown instruction '{mn}'")


def parse(lines, defines):
    """Pass 1: labels, .equ, instruction sizes."""
    syms, labels, items = {}, {}, []
    pc = 0
    for ln, raw in enumerate(lines, 1):
        line = re.split(r"#|//", raw, maxsplit=1)[0].strip()
        try:
            while True:
                m = re.match(r"([A-Za-z_.][\w.]*)\s*:\s*(.*)", line)
                if not m:
                    break
                name = m.group(1)
                if name in labels:
                    raise AsmError(f"label '{name}' defined twice")
                labels[name] = pc
                line = m.group(2).strip()
            if not line:
                continue
            mn, _, rest = line.partition(" ")
            mn = mn.lower()
            ops = [o.strip() for o in rest.split(",")] if rest.strip() else []
            if mn == ".equ":
                name = ops[0]
                syms[name] = defines[name] if name in defines else value(ops[1], syms)
                continue
            if mn in (".text", ".globl", ".global", ".align", ".section"):
                continue
            if mn.startswith("."):
                raise AsmError(f"directive '{mn}' not supported")
            for emn, eops in expand(mn, ops, syms):
                items.append((pc, emn, eops, ln, raw.rstrip(), mn))
                pc += 4
        except AsmError as e:
            raise AsmError(f"line {ln}: {e}\n    {raw.rstrip()}")
    for k in defines:
        if k not in syms:
            raise AsmError(f"-D {k}: no .equ with that name in the source")
    return syms, labels, items


def assemble(src_text, defines=None, allow_unsupported=False):
    syms, labels, items = parse(src_text.splitlines(), defines or {})
    words, listing = [], []
    syms_and_labels = dict(syms)
    for pc, mn, ops, ln, raw, orig in items:
        try:
            if mn not in PROCESSOR_SUPPORTS and not allow_unsupported:
                raise AsmError(f"'{mn}' is NOT implemented in the processor "
                               f"(see PROCESSOR_SUPPORTS in rvasm.py)")
            w = encode(mn, ops, pc, syms_and_labels, labels)
        except AsmError as e:
            raise AsmError(f"line {ln}: {e}\n    {raw}")
        words.append(w)
        shown = f"{mn} {', '.join(ops)}"
        listing.append(f"{pc:03X}: {w:08X}   {shown:<28} | {raw.strip()}")
    if len(words) * 4 > MEM_BYTES:
        raise AsmError(f"program is {len(words) * 4} bytes, instruction memory holds {MEM_BYTES}")
    return words, listing, labels


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("source")
    ap.add_argument("-o", "--output", help="output .mem file (default: <source>.mem)")
    ap.add_argument("-D", action="append", default=[], metavar="NAME=VALUE",
                    help="override an .equ constant (e.g. for fast simulation)")
    ap.add_argument("--allow-unsupported", action="store_true")
    a = ap.parse_args()

    defines = {}
    for d in a.D:
        k, _, v = d.partition("=")
        defines[k] = int(v, 0)
    out = a.output or re.sub(r"\.s$", "", a.source) + ".mem"
    try:
        with open(a.source) as f:
            words, listing, labels = assemble(f.read(), defines, a.allow_unsupported)
    except AsmError as e:
        sys.exit(f"rvasm: error: {e}")

    with open(out, "w") as f:
        f.write(f"// {a.source}  ({len(words)} instructions, little-endian bytes)\n")
        for i in range(MEM_BYTES // 4):
            w = words[i] if i < len(words) else 0
            for b in range(4):
                f.write(f"{(w >> (8 * b)) & 0xFF:02X}\n")
    lst = re.sub(r"\.mem$", "", out) + ".lst"
    with open(lst, "w") as f:
        f.write(f"; {a.source}" + (f"   defines: {defines}" if defines else "") + "\n")
        f.write("\n".join(listing) + "\n\n; labels\n")
        for k, v in labels.items():
            f.write(f";   {v:03X}  {k}\n")
    print(f"rvasm: {len(words)} instructions ({len(words) * 4}/{MEM_BYTES} bytes) -> {out}, {lst}")


if __name__ == "__main__":
    main()
