#!/usr/bin/env python3
"""Checks a trace file from the runners (--trace-out) against the ROMs:
every line matches the trace format ('PC:....  OP:.. [operands]  <mnemonic>'
then a tab, then 'AF:.... BC:.... DE:.... HL:.... SP:.... LY:..', with a
P1..P4 prefix on a link machine), the OP bytes are the ROM's own bytes at
that PC, and the mnemonic is this file's own decoding of those bytes -
written independently of the core's, so the two decoders check each other.

usage: check-trace.py <trace.txt> <rom> [<rom2> ...]

With several ROMs, P1's lines are checked against the first, P2's against
the second (and so on). Prints "ok", or where it went wrong.
"""
import re
import sys

REG = ["B", "C", "D", "E", "H", "L", "(HL)", "A"]
PAIR = ["BC", "DE", "HL", "SP"]
PAIR2 = ["BC", "DE", "HL", "AF"]
COND = ["NZ", "Z", "NC", "C"]
ALU = ["ADD", "ADC", "SUB", "SBC", "AND", "XOR", "OR", "CP"]
CBROT = ["RLC", "RRC", "RL", "RR", "SLA", "SRA", "SWAP", "SRL"]


def d8(v):
    return "$%02X" % v


def d16(lo, hi):
    return "$%04X" % (lo | hi << 8)


def signed(b):
    return "%+d" % (b - 256 if b >= 128 else b)


def jr_target(pc, first):
    rel = first - 256 if first >= 128 else first
    return "$%04X" % ((pc + 2 + rel) & 0xFFFF)


def mnemonic(pc, ops):
    op = ops[0]
    first = ops[1] if len(ops) > 1 else 0
    second = ops[2] if len(ops) > 2 else 0
    if op == 0xCB:
        b, r, bit, g = first, first & 7, (first >> 3) & 7, first >> 6
        if g == 0:
            return "%s %s" % (CBROT[bit], REG[r])
        return "%s %d,%s" % (["BIT", "RES", "SET"][g - 1], bit, REG[r])
    exact = {
        0x00: "NOP", 0x10: "STOP", 0x76: "HALT",
        0x07: "RLCA", 0x0F: "RRCA", 0x17: "RLA", 0x1F: "RRA",
        0x27: "DAA", 0x2F: "CPL", 0x37: "SCF", 0x3F: "CCF",
        0x02: "LD (BC),A", 0x12: "LD (DE),A", 0x22: "LD (HL+),A", 0x32: "LD (HL-),A",
        0x0A: "LD A,(BC)", 0x1A: "LD A,(DE)", 0x2A: "LD A,(HL+)", 0x3A: "LD A,(HL-)",
        0xE9: "JP HL", 0xC9: "RET", 0xD9: "RETI",
        0xE2: "LDH (C),A", 0xF2: "LDH A,(C)",
        0xF9: "LD SP,HL", 0xF3: "DI", 0xFB: "EI",
    }
    if op in exact:
        return exact[op]
    if op == 0x08:
        return "LD (%s),SP" % d16(first, second)
    if op == 0x18:
        return "JR %s" % jr_target(pc, first)
    if op == 0xC3:
        return "JP %s" % d16(first, second)
    if op == 0xCD:
        return "CALL %s" % d16(first, second)
    if op == 0xE0:
        return "LDH (%s),A" % d8(first)
    if op == 0xF0:
        return "LDH A,(%s)" % d8(first)
    if op == 0xEA:
        return "LD (%s),A" % d16(first, second)
    if op == 0xFA:
        return "LD A,(%s)" % d16(first, second)
    if op == 0xE8:
        return "ADD SP,%s" % signed(first)
    if op == 0xF8:
        return "LD HL,SP%s" % signed(first)
    if op & 0xC0 == 0x40:
        return "LD %s,%s" % (REG[(op >> 3) & 7], REG[op & 7])
    if op & 0xC0 == 0x80:
        a = (op >> 3) & 7
        return "%s %s" % (ALU[a], REG[op & 7] if a == 7 else "A," + REG[op & 7])
    if op & 0xC7 == 0x06:
        return "LD %s,%s" % (REG[(op >> 3) & 7], d8(first))
    if op & 0xC7 in (0x04, 0x05):
        return "%s %s" % ("INC" if op & 0xC7 == 0x04 else "DEC", REG[(op >> 3) & 7])
    if op & 0xCF == 0x01:
        return "LD %s,%s" % (PAIR[(op >> 4) & 3], d16(first, second))
    if op & 0xCF == 0x03:
        return "INC %s" % PAIR[(op >> 4) & 3]
    if op & 0xCF == 0x0B:
        return "DEC %s" % PAIR[(op >> 4) & 3]
    if op & 0xCF == 0x09:
        return "ADD HL,%s" % PAIR[(op >> 4) & 3]
    if op & 0xE7 == 0x20:
        return "JR %s,%s" % (COND[(op >> 3) & 3], jr_target(pc, first))
    if op & 0xE7 == 0xC0:
        return "RET %s" % COND[(op >> 3) & 3]
    if op & 0xCF == 0xC1:
        return "POP %s" % PAIR2[(op >> 4) & 3]
    if op & 0xCF == 0xC5:
        return "PUSH %s" % PAIR2[(op >> 4) & 3]
    if op & 0xE7 == 0xC2:
        return "JP %s,%s" % (COND[(op >> 3) & 3], d16(first, second))
    if op & 0xE7 == 0xC4:
        return "CALL %s,%s" % (COND[(op >> 3) & 3], d16(first, second))
    if op & 0xC7 == 0xC7:
        return "RST %s" % d8(op & 0x38)
    if op & 0xC7 == 0xC6:
        a = (op >> 3) & 7
        return "%s %s" % (ALU[a], d8(first) if a == 7 else "A," + d8(first))
    return "DB %s" % d8(op)


PAT = re.compile(
    r"^(?:P([1-4]) )?PC:([0-9A-F]{4})  OP:([0-9A-F]{2}(?: [0-9A-F]{2}){0,2})  ([^\t]+)"
    r"\tAF:([0-9A-F]{4}) BC:([0-9A-F]{4}) DE:([0-9A-F]{4}) HL:([0-9A-F]{4}) SP:([0-9A-F]{4}) LY:([0-9A-F]{2})$")


def main():
    roms = [open(p, "rb").read() for p in sys.argv[2:]]
    bad = n = 0
    counts = {}
    for line in open(sys.argv[1]):
        m = PAT.match(line.rstrip("\n"))
        n += 1
        if not m:
            bad += 1
            continue
        pfx, pc_s, ops_s, mnem = m.group(1), m.group(2), m.group(3), m.group(4)
        pc = int(pc_s, 16)
        ops = [int(x, 16) for x in ops_s.split()]
        player = int(pfx) if pfx else 1
        counts[player] = counts.get(player, 0) + 1
        rom = roms[player - 1] if player <= len(roms) else None
        if rom is not None and pc < 0x8000 and pc + len(ops) <= len(rom):
            if ops != list(rom[pc:pc + len(ops)]):
                bad += 1
                continue
        if mnem != mnemonic(pc, ops):
            bad += 1
    prefixed = any(k != 1 or len(roms) > 1 for k in counts)
    count_ok = (counts.get(1, 0) >= 1000 and counts.get(2, 0) >= 1000) if prefixed and len(counts) > 1 else True
    print("ok" if bad == 0 and n > 0 and count_ok else "bad=%d lines=%d counts=%s" % (bad, n, counts))
    return 0 if bad == 0 and n > 0 and count_ok else 1


if __name__ == "__main__":
    sys.exit(main())
