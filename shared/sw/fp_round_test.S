// fp_round_test.S — directed, self-checking test of MIST-FE's RV32F DYNAMIC
// ROUNDING MODES and the reserved-mode illegal trap. The FPU rounding logic
// itself is proven exhaustively by the golden vectors; this checks the *core
// integration*: that the instruction rm field reaches the FPU, that rm=DYN
// resolves via the frm CSR, and that a reserved rm raises an illegal trap.
// Writes 1 to tohost on PASS, else the failing test number (>=2).
    .section .text.init, "ax"
    .globl _start
_start:
    li   sp, 0x80008000
    li   t0, 0x20000000          // tohost
    la   t1, trap_handler
    csrw mtvec, t1

    li   a1, 0x3F800000
    fmv.w.x f1, a1               // f1 = 1.0
    li   a2, 0x33000000
    fmv.w.x f2, a2               // f2 = 2^-25 (quarter ULP of 1.0)
    li   a5, 0xBF800000
    fmv.w.x f5, a5               // f5 = -1.0
    li   a6, 0xB3000000
    fmv.w.x f6, a6               // f6 = -2^-25
    li   a7, 0x33800000
    fmv.w.x f7, a7               // f7 = 2^-24 (exactly half a ULP of 1.0)

    // ---- static RUP: 1.0 + 2^-25 rounds UP to 1.0+2^-23 (0x3F800001) ----
    li   a0, 2
    fadd.s  f3, f1, f2, rup
    fmv.x.w a3, f3
    li   a4, 0x3F800001
    bne  a3, a4, fail

    // ---- static RTZ: same sum truncates to 1.0 (0x3F800000) ------------
    li   a0, 3
    fadd.s  f3, f1, f2, rtz
    fmv.x.w a3, f3
    li   a4, 0x3F800000
    bne  a3, a4, fail

    // ---- static RDN on negative: -(1+2^-25) -> toward -inf -> 0xBF800001
    li   a0, 4
    fadd.s  f3, f5, f6, rdn
    fmv.x.w a3, f3
    li   a4, 0xBF800001
    bne  a3, a4, fail

    // ---- static RUP on negative: toward +inf (toward 0) -> 0xBF800000 --
    li   a0, 5
    fadd.s  f3, f5, f6, rup
    fmv.x.w a3, f3
    li   a4, 0xBF800000
    bne  a3, a4, fail

    // ---- DYN uses frm: frm=RUP(3) -> rounds up (0x3F800001) ------------
    li   a0, 6
    li   t2, 3
    csrw frm, t2
    fadd.s  f3, f1, f2, dyn
    fmv.x.w a3, f3
    li   a4, 0x3F800001
    bne  a3, a4, fail

    // ---- DYN with frm=RTZ(1) -> truncates (0x3F800000) ----------------
    li   a0, 7
    li   t2, 1
    csrw frm, t2
    fadd.s  f3, f1, f2, dyn
    fmv.x.w a3, f3
    li   a4, 0x3F800000
    bne  a3, a4, fail

    // ---- RMM tie-away: 1.0 + half-ULP -> up (0x3F800001) --------------
    li   a0, 8
    fadd.s  f3, f1, f7, rmm
    fmv.x.w a3, f3
    li   a4, 0x3F800001
    bne  a3, a4, fail

    // ---- RNE tie-even: same tie stays 1.0 (0x3F800000) ---------------
    li   a0, 9
    fadd.s  f3, f1, f7, rne
    fmv.x.w a3, f3
    li   a4, 0x3F800000
    bne  a3, a4, fail

    // ---- reserved rm=101 must raise an illegal-instruction trap -------
    li   a0, 10
    li   s1, 0                   // trap-taken marker
    .word 0x0020D1D3            // fadd.s f3,f1,f2 with funct3=101 (reserved)
    li   a4, 1
    bne  s1, a4, fail            // handler must have set s1=1

    li   a0, 1                   // all good
fail:
    sw   a0, 0(t0)
1:  j    1b

    .align 2
trap_handler:
    csrr t3, mcause
    li   t4, 2                   // illegal instruction
    bne  t3, t4, fail
    li   s1, 1                   // mark trap taken
    csrr t5, mepc
    addi t5, t5, 4              // skip the faulting (32-bit) instruction
    csrw mepc, t5
    mret
