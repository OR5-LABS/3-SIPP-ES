# Undefined custom-0 encodings are illegal instructions.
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
    .word 0x04c5868b        # custom-0 funct3=0 funct7=2
    .word 0x04c5968b        # custom-0 funct3=1 funct7=2
    .word 0x80c5968b        # custom-0 funct3=1 funct7=64
    .word 0x00c5c68b        # custom-0 funct3=4 funct7=0
    .word 0x00c5d68b        # custom-0 funct3=5 funct7=0
    .word 0x00c5e68b        # custom-0 funct3=6 funct7=0
    .word 0x00c5f68b        # custom-0 funct3=7 funct7=0
    li   t0, 7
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
