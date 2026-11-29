// programs/three_sipp_es_cov.S — coverage closure test for 3-SIPP-ES
// Exercises CSR writes, WFI, illegal instruction decode traps, and SoC PQC sponge/TRNG.

.section .text.init
.globl _start

_start:
    // Set up trap handler at mtvec
    la t0, trap_handler
    csrw mtvec, t0

    // 1. Write to CSRs that were not written by base tests
    li t1, 0x12345678
    csrw mcause, t1
    csrw mtval, t1
    csrw mcycle, t1
    csrw mcycleh, t1

    // 2. Execute WFI (retires as NOP)
    wfi

    // 3. Test SoC PQC Sponge and TRNG
    // Base address of PQC is 0x30000000
    li t2, 0x30000000
    lw t3, 0(t2)          // TRNG read (pqc_off == 0)
    li t4, 0xCAFEBABE
    sw t4, 8(t2)          // Sponge update (pqc_off == 8)
    sw t4, 12(t2)         // Sponge reset (pqc_off == 12 / 0xC)

    // 4. Trigger illegal instruction with funct3=4 in SYSTEM space
    // Expect trap_handler to be invoked
    la s0, resume_pt1
    .word 0x00004073      // SYSTEM opcode (0x73) with funct3=4

resume_pt1:
    // 5. Trigger illegal instruction with unknown funct7 in SRLI space
    la s0, resume_pt2
    .word 0x04005013      // OP-IMM with funct3=5, funct7=0x02

resume_pt2:
    // 6. Trigger illegal instruction with unknown funct7 in ADD space
    la s0, finish_pass
    .word 0x04000033      // OP with funct3=0, funct7=0x02

finish_pass:
    // Write 1 to tohost (0x20000000)
    li t0, 0x20000000
    li t1, 1
    sw t1, 0(t0)

spin:
    j spin

// Trap handler: advances mepc by 4 and returns
trap_handler:
    csrr t5, mepc
    addi t5, t5, 4
    csrw mepc, t5
    mret
