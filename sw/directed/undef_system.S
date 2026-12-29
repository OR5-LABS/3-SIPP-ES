# ECALL, EBREAK, MRET and WFI with a non-zero rd or rs1 field do not exist: each is an illegal
# instruction with the instruction in mtval, not the instruction it resembles.
    .option norvc
    .section .text.init, "ax"
    .globl _start
_start:
    la   t0, handler
    csrw mtvec, t0
    la   t0, fail
    csrw mepc, t0              # where an executed MRET would go
    li   s0, 0
    li   ra, 0x1234
    .irp code, 0x000000f3, 0x00008073, 0x001000f3, 0x00108073, 0x302000f3, 0x30208073, 0x105000f3, 0x10508073
    li   s1, \code
    li   s2, 0
    .word \code
    li   t0, 1
    bne  s2, t0, fail          # trapped once
    la   t0, fail
    csrw mepc, t0
    .endr
    li   t0, 8
    bne  s0, t0, fail
    li   t0, 0x1234
    bne  ra, t0, fail          # rd not written
    li   a0, 1
    j    done
fail:
    li   a0, 2
done:
    li   t6, 0x20000000
    sw   a0, 0(t6)
1:  j    1b
    .align 4
handler:
    csrr t5, mcause
    li   t6, 2
    bne  t5, t6, fail
    csrr t5, mtval
    bne  t5, s1, fail
    addi s0, s0, 1
    addi s2, s2, 1
    csrr t5, mepc
    addi t5, t5, 4
    csrw mepc, t5
    mret
