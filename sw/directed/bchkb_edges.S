# BCHKB at both edges of the capability, also for ranges at address 0 and up to 2^32.
# It must return 1 only for base <= rs1 < base + len, whatever its rs2 field holds.
    .option norvc
    .macro CHK base, len, addr, want
    li   t0, \base
    li   t1, \len
    .insn r 0x0B, 1, 0, x0, t0, t1  # BSETBND
    li   t2, \addr
    .insn r 0x0B, 1, 1, a1, t2, t1  # BCHKB
    li   t0, 0
    li   t1, 0xFFFFFFFF
    .insn r 0x0B, 1, 0, x0, t0, t1
    li   a2, \want
    addi a0, a0, 1
    bne  a1, a2, report
    .endm
    .section .text.init, "ax"
    .globl _start
_start:
    j    main
    li   a0, 99                     # TRAP_VECTOR (address 4): BCHKB never faults
    j    report
main:
    li   a0, 1
    CHK 0x80000100, 16, 0x800000FF, 0
    CHK 0x80000100, 16, 0x80000100, 1
    CHK 0x80000100, 16, 0x8000010E, 1
    CHK 0x80000100, 16, 0x8000010F, 1
    CHK 0x80000100, 16, 0x80000110, 0
    CHK 0x80000101, 1,  0x80000100, 0
    CHK 0x80000101, 1,  0x80000101, 1
    CHK 0x80000101, 1,  0x80000102, 0
    CHK 0x80000100, 0,  0x80000100, 0
    CHK 0, 1, 0, 1
    CHK 0, 1, 1, 0
    CHK 0, 1, 0xFFFFFFFF, 0
    CHK 0, 0, 0, 0
    CHK 0, 0xFFFFFFFF, 0xFFFFFFFE, 1
    CHK 0, 0xFFFFFFFF, 0xFFFFFFFF, 0
    CHK 0xFFFFFFFF, 1, 0xFFFFFFFF, 1
    CHK 0xFFFFFFFF, 1, 0xFFFFFFFE, 0
    CHK 0xFFFFFFFF, 1, 0, 0
    CHK 0xFFFFFFF0, 0x20, 0xFFFFFFFF, 1
    CHK 0xFFFFFFF0, 0x20, 0, 0      # a range does not wrap past 2^32
    li   a0, 1
report:
    li   t6, 0x20000000
    sw   a0, 0(t6)
1:  j    1b
