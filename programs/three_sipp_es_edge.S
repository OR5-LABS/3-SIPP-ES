# ============================================================================
# three_sipp_es_edge.S — EDGE-CASE verification for the AstraV FLAGSHIP.
#   Complements three_sipp_es_smoke.S with corner cases each hand-computed
#   against three_sipp_es_core.sv datapaths:
#     * BSAT saturation boundaries (exact-max no-clamp, deep neg overflow,
#       fits-exactly no-clamp)
#     * BDOT maximum-magnitude signed product
#     * BRED empty lane mask (sum=0) and single-lane mask (negative lane)
#     * capability bounds fault on a LOAD (not just a store), and that a
#       suppressed (faulting) load leaves its destination register untouched
#     * capability word access straddling the exact end of the window (fault)
#       and the last fully-in-bounds word access (no fault)
#     * scoreboard hazard STALL: DIV long-op in flight, independent op retires,
#       then a RAW-dependent read interlocks on the busy scoreboard
#   PASS = store 1 to 0x2000_0000 ; FAIL = store 2 (with a distinct marker in s0
#   is not surfaced — every failure jumps to the single `fail` sink).
# ============================================================================
    .section .text.init, "ax"
    .globl _start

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
    .equ x_s2, 18
    .equ x_s3, 19

_start:
    j    real_start

# PC 0x04 : capability-fault trap vector. Records the fault (s1=1) and resumes
# at the address the test staged in s4, so several faulting accesses can share
# this one vector.
fault_handler:
    li   s1, 1
    jr   s4

real_start:
    li   sp, 0x80008000
    li   s0, 0

    # ============ BSAT saturation boundaries ============
    # exact max, NO clamp: 0x7FFFFFFE + 1 == 0x7FFFFFFF (sat_sum not > max)
    li   a1, 0x7FFFFFFE
    li   a2, 1
    BSAT x_a3, x_a1, x_a2
    li   a0, 0x7FFFFFFF
    bne  a3, a0, fail
    # deep negative overflow: 0x80000000 + 0x80000000 -> clamp to INT32_MIN
    li   a1, 0x80000000
    li   a2, 0x80000000
    BSAT x_a3, x_a1, x_a2
    li   a0, 0x80000000
    bne  a3, a0, fail
    # fits exactly, NO clamp: 0x40000000 + 0x3FFFFFFF == 0x7FFFFFFF
    li   a1, 0x40000000
    li   a2, 0x3FFFFFFF
    BSAT x_a3, x_a1, x_a2
    li   a0, 0x7FFFFFFF
    bne  a3, a0, fail
    # positive overflow by a large margin: 0x7FFFFFFF + 0x7FFFFFFF -> clamp max
    li   a1, 0x7FFFFFFF
    li   a2, 0x7FFFFFFF
    BSAT x_a3, x_a1, x_a2
    li   a0, 0x7FFFFFFF
    bne  a3, a0, fail

    # ============ BDOT maximum magnitude ============
    # lanes all -128; (-128)*(-128)=16384 per lane; *4 = 65536 = 0x00010000
    li   a1, 0x80808080
    li   a2, 0x80808080
    BDOT x_a3, x_a1, x_a2
    li   a0, 0x00010000
    bne  a3, a0, fail

    # ============ BRED empty lane mask ============
    # mask = 0 -> no active lanes -> sum = 0, regardless of rs1
    li   a1, 0x7F7F7F7F
    li   a2, 0
    BRED x_a3, x_a1, x_a2
    bnez a3, fail
    # single-lane mask (lane 2 only, byte 0xFC = -4): mask = 0b0100
    li   a1, 0x05FC03FE        # bytes: FE 03 FC 05 -> lane2 = 0xFC = -4
    li   a2, 0x00000004
    BRED x_a3, x_a1, x_a2
    li   a0, -4
    bne  a3, a0, fail

    # ============ capability bounds fault on a LOAD ============
    # We RECORD each fault outcome into s-registers, WIDEN the cap immediately,
    # then check the recorded results afterwards. That way the `fail` sink's
    # store to tohost is never itself capability-suppressed, and each check is a
    # clean, load-bearing comparison.
    # narrow cap to 16-byte window at 0x80007000
    li   a1, 0x80007000
    li   a2, 16
    BSETBND x_a0, x_a1, x_a2
    # last fully-in-bounds WORD: addr 0x8000700C, end 0x80007010 == base+len -> OK
    li   s1, 0
    li   t0, 0x8000700C
    lw   t2, 0(t0)             # must NOT fault
    mv   s0, s1                # s0 = in-bounds-load fault flag (expect 0)
    # WORD straddling the exact end: addr 0x80007010, end 0x80007014 > cap_end
    li   s1, 0
    la   s4, after_fault       # where the fault vector resumes
    li   t0, 0x80007010        # out of bounds by one word
    lw   t2, 0(t0)             # OUT OF BOUNDS LOAD -> capability fault
after_fault:
    mv   s2, s1                # s2 = out-of-bounds-load fault flag (expect 1)

    # A SUPPRESSED (faulting) load must not write its destination register:
    # the access never happens, so rd keeps its old value. Stage a sentinel in
    # t2, fault on a load into t2, and check the sentinel survived.
    li   s1, 0
    li   t2, 0x5A5A5A5A        # sentinel in the faulting load's rd
    la   s4, after_fault2
    li   t0, 0x80007040        # out of bounds
    lw   t2, 0(t0)             # OUT OF BOUNDS LOAD -> must not write t2
after_fault2:
    mv   s3, s1                # s3 = fault flag for the sentinel load (expect 1)

    # widen the capability back to all memory (now the fail sink is reachable)
    li   a1, 0
    li   a2, 0xFFFFFFFF
    BSETBND x_a0, x_a1, x_a2

    # check recorded fault outcomes
    bnez s0, fail              # in-bounds load must NOT have faulted
    li   a0, 1
    bne  s2, a0, fail          # out-of-bounds load MUST have faulted
    bne  s3, a0, fail          # the sentinel load MUST have faulted too
    li   a0, 0x5A5A5A5A
    bne  t2, a0, fail          # and must have left its rd untouched

    # ============ scoreboard hazard STALL (DIV long-op) ============
    # a4 = 100 / 7 = 14 (integer). While DIV is in flight, an INDEPENDENT add
    # retires; then a RAW-dependent read of a4 must interlock on the scoreboard.
    li   a1, 100
    li   a2, 7
    div  a4, a1, a2            # long op -> scoreboard busy on a4
    li   t0, 111              # independent single-cycle op retires under SB
    li   t1, 222
    add  t2, t0, t1            # t2 = 333, independent of a4
    li   a0, 333
    bne  t2, a0, fail         # independent op computed correctly
    li   a0, 14
    bne  a4, a0, fail         # RAW read of a4 interlocks -> correct DIV result

    # a second dependent chain: a4 = a4 * 3 via BMAC-into-zero style using MUL
    # (RAW through the scoreboard again). a4 = 14; 14 * 3 = 42.
    li   a1, 3
    mul  a4, a4, a1           # reads busy a4? a4 already retired; new long op
    li   a0, 42
    bne  a4, a0, fail

    # ============ all edge checks passed ============
    li   t0, 0x20000000
    li   t1, 1
    sw   t1, 0(t0)
1:  j    1b

fail:
    li   t0, 0x20000000
    li   t1, 2
    sw   t1, 0(t0)
2:  j    2b
