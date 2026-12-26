# minstret counts every instruction, also those retiring next to a multiply or divide,
# and a read sees all older instructions.
    .option norvc
    .section .text.init, "ax"
    .globl _start
_start:
    li   a1, 7
    li   a2, 9
    csrw minstret, x0
    mul  t1, a1, a2
    addi t2, x0, 1
    addi t2, t2, 1
    addi t2, t2, 1
    addi t2, t2, 1
    csrr t0, minstret
    li   t3, 5
    bne  t0, t3, fail
    csrw minstret, x0
    div  t1, a2, a1
    addi t2, x0, 1
    csrr t0, minstret          # the divide is still running
    li   t3, 2
    bne  t0, t3, fail
pass:
    li   a0, 1
    j    done
fail:
    li   a0, 2
done:
    li   t6, 0x20000000
    sw   a0, 0(t6)
1:  j    1b
