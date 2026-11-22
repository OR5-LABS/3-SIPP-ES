# ============================================================================
# three_sipp_es_smoke.S — exercises the AstraV FLAGSHIP core end-to-end:
#   base RV32IM arithmetic, and each converged flagship capability against
#   hand-computed values. PASS = store 1 to 0x2000_0000; FAIL = store 2.
#
# Custom-0 (0x0B) flagship encodings (rd=x[11:7], rs1=x[19:15], rs2=x[24:20]):
#   BDOT    rd,rs1,rs2 : funct3=0 funct7=0  (int8x4 signed fused dot-product)
#   BSAT    rd,rs1,rs2 : funct3=0 funct7=1  (saturating signed 32-bit add)
#   BSETBND rd,rs1,rs2 : funct3=1 funct7=0  (cap_base<=rs1, cap_len<=rs2)
#   BCHKB   rd,rs1     : funct3=1 funct7=1  (rd<=1 if rs1 in bounds)
#   BRED    rd,rs1,rs2 : funct3=2           (masked int8x4 lane-reduce sum)
#   BMAC    rd,rs1,rs2 : funct3=3           (rd += rs1*rs2, multi-cycle)
# We hand-assemble these with .word using a small macro convention.
# ============================================================================
    .section .text.init, "ax"
    .globl _start

# ---- opcode-0x0B (custom-0) instruction encoder macros --------------------
# encoding: funct7[31:25] rs2[24:20] rs1[19:15] funct3[14:12] rd[11:7] 0x0B
.macro BDOT rd, rs1, rs2
    .word (0<<25)|(\rs2<<20)|(\rs1<<15)|(0<<12)|(\rd<<7)|0x0B
.endm
.macro BSAT rd, rs1, rs2
    .word (1<<25)|(\rs2<<20)|(\rs1<<15)|(0<<12)|(\rd<<7)|0x0B
.endm
.macro BSETBND rd, rs1, rs2
    .word (0<<25)|(\rs2<<20)|(\rs1<<15)|(1<<12)|(\rd<<7)|0x0B
.endm
.macro BCHKB rd, rs1
    .word (1<<25)|(0<<20)|(\rs1<<15)|(1<<12)|(\rd<<7)|0x0B
.endm
.macro BRED rd, rs1, rs2
    .word (0<<25)|(\rs2<<20)|(\rs1<<15)|(2<<12)|(\rd<<7)|0x0B
.endm
.macro BMAC rd, rs1, rs2
    .word (0<<25)|(\rs2<<20)|(\rs1<<15)|(3<<12)|(\rd<<7)|0x0B
.endm

# register numbers for the macros (ABI name -> x number)
    .equ x_t0, 5
    .equ x_t1, 6
    .equ x_t2, 7
    .equ x_a0, 10
    .equ x_a1, 11
    .equ x_a2, 12
    .equ x_a3, 13
    .equ x_a4, 14
    .equ x_a5, 15
    .equ x_s0, 8
    .equ x_s1, 9

# PC 0x00 : jump over the fault handler to the real entry
_start:
    j    real_start

# PC 0x04 : CAPABILITY-FAULT trap vector (three_sipp_es_core TRAP_VECTOR=0x4).
# An out-of-bounds load/store lands here. We record that the fault fired by
# setting s1=1 and returning to the instruction after the faulting access.
fault_handler:
    li   s1, 1
    j    cap_after_fault

real_start:
    li   sp, 0x80008000
    li   s0, 0                 # running fail flag stays 0

    # ================= base RV32IM arithmetic =================
    li   t0, 123
    li   t1, 456
    add  t2, t0, t1            # 579
    li   a0, 579
    bne  t2, a0, fail
    mul  t2, t0, t1            # 123*456 = 56088
    li   a0, 56088
    bne  t2, a0, fail
    sub  t2, t1, t0            # 333
    li   a0, 333
    bne  t2, a0, fail

    # ================= (c) BDOT int8x4 fused dot-product =================
    # rs1 lanes = [1,2,3,4], rs2 lanes = [5,6,7,8]  (bytes low->high)
    #   dot = 1*5 + 2*6 + 3*7 + 4*8 = 5+12+21+32 = 70
    li   a1, 0x04030201        # bytes: 01 02 03 04
    li   a2, 0x08070605        # bytes: 05 06 07 08
    BDOT x_a3, x_a1, x_a2
    li   a0, 70
    bne  a3, a0, fail
    # signed lanes: rs1=[-1,-1,-1,-1]=0xFFFFFFFF, rs2=[2,2,2,2]=0x02020202
    #   dot = 4 * (-1*2) = -8
    li   a1, 0xFFFFFFFF
    li   a2, 0x02020202
    BDOT x_a3, x_a1, x_a2
    li   a0, -8
    bne  a3, a0, fail

    # ================= (c) BSAT saturating signed add =================
    # 0x7FFFFFFF + 1 saturates to 0x7FFFFFFF (no wrap)
    li   a1, 0x7FFFFFFF
    li   a2, 1
    BSAT x_a3, x_a1, x_a2
    li   a0, 0x7FFFFFFF
    bne  a3, a0, fail
    # 0x80000000 + (-1) saturates to 0x80000000
    li   a1, 0x80000000
    li   a2, -1
    BSAT x_a3, x_a1, x_a2
    li   a0, 0x80000000
    bne  a3, a0, fail
    # normal (no saturation): 100 + 23 = 123
    li   a1, 100
    li   a2, 23
    BSAT x_a3, x_a1, x_a2
    li   a0, 123
    bne  a3, a0, fail

    # ================= (d) BRED masked lane reduce =================
    # rs1 lanes signed = [10,20,30,40] (0x281E140A), mask rs2[3:0]=0b1011
    #   sum active lanes 0,1,3 = 10 + 20 + 40 = 70
    li   a1, 0x281E140A        # bytes: 0A(10) 14(20) 1E(30) 28(40)
    li   a2, 0x0000000B        # mask = 1011 -> lanes 0,1,3
    BRED x_a3, x_a1, x_a2
    li   a0, 70
    bne  a3, a0, fail
    # all lanes with a negative: [-2,3,-4,5]; bytes FE 03 FC 05, mask=1111
    #   sum = -2 + 3 - 4 + 5 = 2
    li   a1, 0x05FC03FE
    li   a2, 0x0000000F
    BRED x_a3, x_a1, x_a2
    li   a0, 2
    bne  a3, a0, fail

    # ================= (a) BMAC + scoreboard =================
    # BMAC: rd += rs1*rs2 (multi-cycle). a4 = 1000; a4 += 7*11 = 1077.
    # While BMAC is in flight, an INDEPENDENT add (t2 = 5+6=11) must retire
    # out of order relative to the long op -> exercises the scoreboard.
    li   a4, 1000
    li   a1, 7
    li   a2, 11
    BMAC x_a4, x_a1, x_a2      # a4 = 1000 + 77 = 1077 (long op)
    add  t2, t0, t1            # independent op issues under the scoreboard
    li   a0, 1077
    bne  a4, a0, fail          # reading a4 here interlocks on the scoreboard
    # chain a second BMAC that DEPENDS on a4 (RAW through the scoreboard)
    BMAC x_a4, x_a1, x_a2      # a4 = 1077 + 77 = 1154
    li   a0, 1154
    bne  a4, a0, fail

    # ================= (b) CAPABILITY bounds-check + fault =================
    # Narrow the capability to a 16-byte window in DRAM starting at sp-64.
    li   a1, 0x80007000        # cap base
    li   a2, 16                # cap len (16 bytes)
    BSETBND x_a0, x_a1, x_a2   # install; a0 <- old base (don't care)
    # in-bounds probe: base itself is in bounds -> BCHKB returns 1
    BCHKB x_a3, x_a1
    li   a0, 1
    bne  a3, a0, fail
    # out-of-bounds probe: base+64 is outside [base,base+16) -> BCHKB returns 0
    li   t0, 0x80007040
    BCHKB x_a3, x_t0
    bnez a3, fail

    # in-bounds STORE must succeed
    li   t0, 0x80007000
    li   t1, 0xCAFEBABE
    sw   t1, 0(t0)             # in bounds -> writes DRAM
    lw   t2, 0(t0)
    bne  t2, t1, fail

    # out-of-bounds STORE must FAULT (jump to fault_handler @ 0x4), which sets
    # s1=1 and returns to cap_after_fault. Before the access, s1 must be 0.
    li   s1, 0
    li   t0, 0x80007040        # outside the 16-byte capability window
    li   t1, 0xDEADBEEF
    sw   t1, 0(t0)             # OUT OF BOUNDS -> capability fault
cap_after_fault:
    # the fault handler must have fired (s1==1)
    li   a0, 1
    bne  s1, a0, fail
    # widen the capability back to all memory (so the verify-load below and later
    # PQC MMIO are in bounds; while narrow, even reading 0x80007040 would fault)
    li   a1, 0
    li   a2, 0xFFFFFFFF
    BSETBND x_a0, x_a1, x_a2
    # the out-of-bounds store must NOT have landed: DRAM @0x80007040 still 0
    li   t0, 0x80007040
    lw   t2, 0(t0)
    bnez t2, fail

    # ================= (e) PQC MMIO (TRNG / capid / sponge) =================
    li   t0, 0x10000000        # PQC base
    # capability / ID register
    lw   t1, 4(t0)
    li   t2, 0x42520001
    bne  t1, t2, fail
    # TRNG: two consecutive reads must differ
    lw   a0, 0(t0)
    lw   a1, 0(t0)
    beq  a0, a1, fail
    # sponge digest must change after an absorb
    sw   zero, 12(t0)          # reset sponge to IV
    lw   a2, 8(t0)             # digest == IV
    li   a3, 0x11111111
    sw   a3, 8(t0)             # absorb
    lw   a4, 8(t0)             # new digest
    beq  a4, a2, fail

    # ================= all checks passed =================
    li   t0, 0x20000000
    li   t1, 1
    sw   t1, 0(t0)
1:  j    1b

fail:
    li   t0, 0x20000000
    li   t1, 2
    sw   t1, 0(t0)
2:  j    2b
