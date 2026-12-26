# Undefined load, store and JALR encodings are illegal instructions.
    .option norvc
    .section .text.init, "ax"
    .globl _start
_start:
    la   t0, handler
    csrw mtvec, t0
    li   s0, 0
    li   a1, 0x80000100
    li   a2, 0x5A5A5A5A
    sw   a2, 0(a1)
    li   a3, 0x1234
    .word 0x0005b683        # load with undefined width 3
    .word 0x0005e683        # load with undefined width 6
    .word 0x0005f683        # load with undefined width 7
    .word 0x00c5b023        # store with undefined width 3
    .word 0x00c5c023        # store with undefined width 4
    .word 0x00c5d023        # store with undefined width 5
    .word 0x00c5e023        # store with undefined width 6
    .word 0x00c5f023        # store with undefined width 7
    .word 0x000596e7        # JALR with funct3=1
    .word 0x0005d6e7        # JALR with funct3=5
    li   t0, 10
    bne  s0, t0, fail          # every one of them must trap
    li   t0, 0x1234
    bne  a3, t0, fail          # and none may write its rd
    lw   t1, 0(a1)
    bne  t1, a2, fail          # or memory
pass:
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
    addi s0, s0, 1
    csrr t5, mepc
    addi t5, t5, 4
    csrw mepc, t5
    mret
