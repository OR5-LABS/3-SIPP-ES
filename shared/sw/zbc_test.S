// zbc_test.S — directed, self-checking test of the Zbc (carry-less multiply)
// ops CLMUL / CLMULH / CLMULR.
// clmul_full(a,b) = XOR over i in 0..31 of (a<<i) when b[i]==1 (<=63 bits).
//   CLMUL  = result[31:0]   CLMULH = result[63:32]   CLMULR = result[62:31]
// Writes 1 to tohost (0x2000_0000) on full PASS, else the failing check number.
//
// Emitted via raw `.insn r` so the test builds even if the assembler lacks the
// clmul/clmulh/clmulr mnemonics.  Encoding: opcode 0x33, funct7 0x05,
//   funct3 001 = CLMUL, 010 = CLMULR, 011 = CLMULH.
    .section .text.init, "ax"
    .globl _start

    .macro CLMUL  rd, rs1, rs2
    .insn r 0x33, 0x1, 0x05, \rd, \rs1, \rs2
    .endm
    .macro CLMULR rd, rs1, rs2
    .insn r 0x33, 0x2, 0x05, \rd, \rs1, \rs2
    .endm
    .macro CLMULH rd, rs1, rs2
    .insn r 0x33, 0x3, 0x05, \rd, \rs1, \rs2
    .endm

_start:
    li   t6, 0x20000000              // tohost

    // ---- check 2: a=3, b=3 ----
    li   gp, 2
    li   a0, 0x00000003
    li   a1, 0x00000003
    CLMUL  a2, a0, a1               // 0x5
    li   a3, 0x00000005
    bne  a2, a3, fail
    CLMULH a2, a0, a1               // 0x0
    li   a3, 0x00000000
    bne  a2, a3, fail
    CLMULR a2, a0, a1               // 0x0
    li   a3, 0x00000000
    bne  a2, a3, fail

    // ---- check 3: a=0xFFFFFFFF, b=2 ----
    li   gp, 3
    li   a0, 0xFFFFFFFF
    li   a1, 0x00000002
    CLMUL  a2, a0, a1               // 0xFFFFFFFE
    li   a3, 0xFFFFFFFE
    bne  a2, a3, fail
    CLMULH a2, a0, a1               // 0x1
    li   a3, 0x00000001
    bne  a2, a3, fail
    CLMULR a2, a0, a1               // 0x3
    li   a3, 0x00000003
    bne  a2, a3, fail

    // ---- check 4: a=0xF, b=0xF ----
    li   gp, 4
    li   a0, 0x0000000F
    li   a1, 0x0000000F
    CLMUL  a2, a0, a1               // 0x55
    li   a3, 0x00000055
    bne  a2, a3, fail
    CLMULH a2, a0, a1               // 0x0
    li   a3, 0x00000000
    bne  a2, a3, fail

    // ---- check 5: a=0x80000000, b=2 (high overflow) ----
    li   gp, 5
    li   a0, 0x80000000
    li   a1, 0x00000002
    CLMUL  a2, a0, a1               // 0x0 (low word)
    li   a3, 0x00000000
    bne  a2, a3, fail
    CLMULH a2, a0, a1               // 0x1
    li   a3, 0x00000001
    bne  a2, a3, fail
    CLMULR a2, a0, a1               // 0x2
    li   a3, 0x00000002
    bne  a2, a3, fail

    // ---- check 6: a=b=0xFFFFFFFF (all-ones, distinguishes H vs R) ----
    li   gp, 6
    li   a0, 0xFFFFFFFF
    li   a1, 0xFFFFFFFF
    CLMUL  a2, a0, a1               // 0x55555555
    li   a3, 0x55555555
    bne  a2, a3, fail
    CLMULH a2, a0, a1               // 0x55555555
    li   a3, 0x55555555
    bne  a2, a3, fail
    CLMULR a2, a0, a1               // 0xAAAAAAAA
    li   a3, 0xAAAAAAAA
    bne  a2, a3, fail

    // ---- check 7: identity a*1 = a ----
    li   gp, 7
    li   a0, 0xDEADBEEF
    li   a1, 0x00000001
    CLMUL  a2, a0, a1               // 0xDEADBEEF
    li   a3, 0xDEADBEEF
    bne  a2, a3, fail
    CLMULH a2, a0, a1               // 0x0
    li   a3, 0x00000000
    bne  a2, a3, fail
    CLMULR a2, a0, a1               // 0x1
    li   a3, 0x00000001
    bne  a2, a3, fail

    // ---- check 8: multiply by zero ----
    li   gp, 8
    li   a0, 0x12345678
    li   a1, 0x00000000
    CLMUL  a2, a0, a1               // 0x0
    li   a3, 0x00000000
    bne  a2, a3, fail

    // ---- check 9: alternating bit patterns ----
    li   gp, 9
    li   a0, 0xAAAAAAAA
    li   a1, 0x55555555
    CLMUL  a2, a0, a1               // 0x22222222
    li   a3, 0x22222222
    bne  a2, a3, fail
    CLMULH a2, a0, a1               // 0x22222222
    li   a3, 0x22222222
    bne  a2, a3, fail
    CLMULR a2, a0, a1               // 0x44444444
    li   a3, 0x44444444
    bne  a2, a3, fail

    // ---- check 10: b = 0x80000000 (top bit only) ----
    li   gp, 10
    li   a0, 0x00000001
    li   a1, 0x80000000
    CLMUL  a2, a0, a1               // 0x80000000
    li   a3, 0x80000000
    bne  a2, a3, fail
    CLMULH a2, a0, a1               // 0x0
    li   a3, 0x00000000
    bne  a2, a3, fail
    CLMULR a2, a0, a1               // 0x1
    li   a3, 0x00000001
    bne  a2, a3, fail

    li   a0, 1                      // all good
    sw   a0, 0(t6)
1:  j    1b
fail:
    sw   gp, 0(t6)
2:  j    2b
