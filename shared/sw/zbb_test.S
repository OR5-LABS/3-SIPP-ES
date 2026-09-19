// zbb_test.S — directed, self-checking test of the Zbb bit-manipulation ops
// (ANDN/ORN/XNOR, MIN/MAX/MINU/MAXU, CLZ/CTZ/CPOP, SEXT.B/H + ZEXT.H, ROL/ROR/
// RORI, REV8, ORC.B). Writes 1 to tohost (0x2000_0000) on full PASS, else the
// failing check number (>=2).
    .section .text.init, "ax"
    .globl _start
_start:
    li   t6, 0x20000000              // tohost

    // ANDN 0xF0F0F0F0, 0x0F0F0F0F -> 0xF0F0F0F0
    li   a0, 0xF0F0F0F0
    li   a1, 0x0F0F0F0F
    andn a2, a0, a1
    li   a3, 0xF0F0F0F0
    li   gp, 2
    bne  a2, a3, fail
    // ORN 0x00000000, 0x0F0F0F0F -> 0xF0F0F0F0
    orn  a2, x0, a1
    bne  a2, a3, fail
    // XNOR 0xFF00FF00, 0x0F0F0F0F -> 0x0FF00FF0
    li   gp, 3
    li   a0, 0xFF00FF00
    xnor a2, a0, a1
    li   a3, 0x0FF00FF0
    bne  a2, a3, fail

    // MIN/MAX signed (-5, 3) ; MINU/MAXU (0xFFFFFFFB, 3)
    li   gp, 4
    li   a0, -5
    li   a1, 3
    min  a2, a0, a1
    bne  a2, a0, fail               // min = -5
    max  a2, a0, a1
    bne  a2, a1, fail               // max = 3
    minu a2, a0, a1
    bne  a2, a1, fail               // minu = 3 (a0 huge unsigned)
    maxu a2, a0, a1
    bne  a2, a0, fail               // maxu = 0xFFFFFFFB

    // CLZ/CTZ 0x00010000 ; CPOP 0x00000007
    li   gp, 5
    li   a0, 0x00010000
    clz  a2, a0
    li   a3, 15
    bne  a2, a3, fail
    ctz  a2, a0
    li   a3, 16
    bne  a2, a3, fail
    li   a0, 0x00000007
    cpop a2, a0
    li   a3, 3
    bne  a2, a3, fail

    // SEXT.B 0xFF -> -1 ; SEXT.H 0x8000 -> 0xFFFF8000 ; ZEXT.H 0xFFFF1234 -> 0x1234
    li   gp, 6
    li   a0, 0x000000FF
    sext.b a2, a0
    li   a3, 0xFFFFFFFF
    bne  a2, a3, fail
    li   a0, 0x00008000
    sext.h a2, a0
    li   a3, 0xFFFF8000
    bne  a2, a3, fail
    li   a0, 0xFFFF1234
    zext.h a2, a0
    li   a3, 0x00001234
    bne  a2, a3, fail

    // ROL/ROR 0x80000001 by 1 ; RORI 0x00000003 by 1
    li   gp, 7
    li   a0, 0x80000001
    li   a1, 1
    rol  a2, a0, a1
    li   a3, 0x00000003
    bne  a2, a3, fail
    ror  a2, a0, a1
    li   a3, 0xC0000000
    bne  a2, a3, fail
    li   a0, 0x00000003
    rori a2, a0, 1
    li   a3, 0x80000001
    bne  a2, a3, fail

    // REV8 0x01020304 -> 0x04030201 ; ORC.B 0x00FF0001 -> 0x00FF00FF
    li   gp, 8
    li   a0, 0x01020304
    rev8 a2, a0
    li   a3, 0x04030201
    bne  a2, a3, fail
    li   a0, 0x00FF0001
    orc.b a2, a0
    li   a3, 0x00FF00FF
    bne  a2, a3, fail

    li   a0, 1                      // all good
    sw   a0, 0(t6)
1:  j    1b
fail:
    sw   gp, 0(t6)
2:  j    2b
