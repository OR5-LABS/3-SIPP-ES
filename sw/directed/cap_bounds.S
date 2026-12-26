# Loads and stores at both edges of the capability, with positive and negative offsets
# and with addresses that wrap at 2^32. s0 counts capability faults.
    .option norvc
    .macro SETBND base, len
    li   t0, \base
    li   t1, \len
    .insn r 0x0B, 1, 0, x0, t0, t1
    .endm
    .macro OK insn:vararg           # must not fault
    addi a0, a0, 1
    la   s11, 8f
    \insn
8:  bnez s0, report
    .endm
    .macro BAD insn:vararg          # must fault exactly once
    addi a0, a0, 1
    la   s11, 8f
    \insn
8:  addi s0, s0, -1
    bnez s0, report
    .endm
    .section .text.init, "ax"
    .globl _start
_start:
    j    main
    addi s0, s0, 1                  # TRAP_VECTOR (address 4)
    jr   s11
main:
    li   s0, 0
    li   a0, 1                      # number of the check, plus one
    li   s1, 0x80000100
    li   s2, 0x80000900
    SETBND 0x80000100, 16
    OK   sw x0, 0(s1)
    OK   lw a1, 12(s1)
    OK   lh a1, 14(s1)
    OK   sb x0, 15(s1)
    BAD  lb a1, 16(s1)
    BAD  lh a1, 15(s1)
    BAD  lw a1, 13(s1)
    BAD  lw a1, 16(s1)
    BAD  sb x0, -1(s1)
    BAD  sw x0, -4(s1)
    BAD  lb a1, 0(x0)
    BAD  lb a1, -1(x0)
    OK   sw x0, -2048(s2)
    OK   lw a1, -2036(s2)
    BAD  lw a1, -2032(s2)
    SETBND 0, 16
    li   s1, -4
    OK   lw a1, 4(s1)               # wraps to 0
    OK   lw a1, 16(s1)
    BAD  lw a1, 20(s1)
    BAD  lw a1, 0(s1)
    SETBND 0xFFFFFFF0, 16           # ends exactly at 2^32
    OK   lb a1, -1(x0)
    OK   lw a1, 0(s1)
    BAD  lw a1, 4(s1)
    BAD  lh a1, 3(s1)
    BAD  lw a1, -16(s1)
    li   a0, 1
report:
    SETBND 0, 0xFFFFFFFF
    li   t6, 0x20000000
    sw   a0, 0(t6)
1:  j    1b
