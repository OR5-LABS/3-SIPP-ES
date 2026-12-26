# minstret is writable; the written value is what the next instruction reads.
    .option norvc
    .section .text.init, "ax"
    .globl _start
_start:
    li   t0, 1000
    csrw minstret, t0
    csrr t1, minstret
    bne  t1, t0, fail
    csrw minstret, x0
    nop
    mul  t2, t0, t0
    lw   t3, 0(x0)
    csrr t1, minstret
    li   t0, 3
    bne  t1, t0, fail
pass:
    li   a0, 1
    j    done
fail:
    li   a0, 2
done:
    li   t6, 0x20000000
    sw   a0, 0(t6)
1:  j    1b
