// zba_zbs_test.S — directed, self-checking test of the Zba (SH1/2/3ADD) and
// Zbs (BSET/BCLR/BINV/BEXT + immediate forms) bit-manipulation ops.
// Writes 1 to tohost (0x2000_0000) on full PASS, else the failing check number.
    .section .text.init, "ax"
    .globl _start
_start:
    li   t6, 0x20000000              // tohost

    // ---- Zba: (rs1 << {1,2,3}) + rs2, rs1=3, rs2=0x10 ----
    li   gp, 2
    li   a0, 0x00000003
    li   a1, 0x00000010
    sh1add a2, a0, a1               // (3<<1)+0x10 = 0x16
    li   a3, 0x00000016
    bne  a2, a3, fail
    sh2add a2, a0, a1               // (3<<2)+0x10 = 0x1C
    li   a3, 0x0000001C
    bne  a2, a3, fail
    sh3add a2, a0, a1               // (3<<3)+0x10 = 0x28
    li   a3, 0x00000028
    bne  a2, a3, fail

    // ---- Zbs register: rs1=0x5, index in rs2[4:0] ----
    li   gp, 3
    li   a0, 0x00000005
    li   a1, 1
    bset a2, a0, a1                 // 5 | (1<<1) = 7
    li   a3, 0x00000007
    bne  a2, a3, fail
    li   a1, 0
    bclr a2, a0, a1                 // 5 & ~(1<<0) = 4
    li   a3, 0x00000004
    bne  a2, a3, fail
    li   a1, 2
    binv a2, a0, a1                 // 5 ^ (1<<2) = 1
    li   a3, 0x00000001
    bne  a2, a3, fail
    bext a2, a0, a1                 // (5>>2)&1 = 1
    li   a3, 0x00000001
    bne  a2, a3, fail
    li   a1, 1
    bext a2, a0, a1                 // (5>>1)&1 = 0
    li   a3, 0x00000000
    bne  a2, a3, fail

    // ---- Zbs high-index register (>= 32-wrap not allowed; idx from low 5 bits) ----
    li   gp, 4
    li   a0, 0x00000000
    li   a1, 31
    bset a2, a0, a1                 // 1<<31
    li   a3, 0x80000000
    bne  a2, a3, fail

    // ---- Zbs immediate: BSETI/BCLRI/BINVI/BEXTI ----
    li   gp, 5
    li   a0, 0x00000000
    bseti a2, a0, 31               // 1<<31
    li   a3, 0x80000000
    bne  a2, a3, fail
    li   a0, 0xFFFFFFFF
    bclri a2, a0, 31               // clear bit 31
    li   a3, 0x7FFFFFFF
    bne  a2, a3, fail
    li   a0, 0x00000000
    binvi a2, a0, 5                // 0 ^ (1<<5) = 0x20
    li   a3, 0x00000020
    bne  a2, a3, fail
    li   a0, 0x80000000
    bexti a2, a0, 31               // (0x80000000>>31)&1 = 1
    li   a3, 0x00000001
    bne  a2, a3, fail
    li   a0, 0x80000000
    bexti a2, a0, 30               // bit 30 = 0
    li   a3, 0x00000000
    bne  a2, a3, fail

    li   a0, 1                      // all good
    sw   a0, 0(t6)
1:  j    1b
fail:
    sw   gp, 0(t6)
2:  j    2b
