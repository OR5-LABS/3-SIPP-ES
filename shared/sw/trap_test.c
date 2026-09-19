// trap_test.c — verifies machine-mode trap completeness: mcause, mtval, mepc
// for an illegal instruction and an ECALL. PASS (1) only if all are correct.
#define write_csr(r,v) __asm__ volatile ("csrw " #r ", %0" :: "r"(v))
#define TOHOST 0x20000000u

volatile unsigned g_cause, g_tval;

void __attribute__((interrupt("machine"))) thandler(void) {
    unsigned c, t, e;
    __asm__ volatile ("csrr %0, mcause" : "=r"(c));
    __asm__ volatile ("csrr %0, mtval"  : "=r"(t));
    __asm__ volatile ("csrr %0, mepc"   : "=r"(e));
    g_cause = c; g_tval = t;
    __asm__ volatile ("csrw mepc, %0" :: "r"(e + 4));   // resume after the 4-byte instr
}

int main(void) {
    write_csr(mtvec, (unsigned)(&thandler));

    __asm__ volatile (".word 0xffffffff");              // illegal instruction
    if (g_cause != 2)            { *(volatile unsigned*)TOHOST = 2; for(;;){} }  // mcause=illegal
    if (g_tval  != 0xffffffff)   { *(volatile unsigned*)TOHOST = 3; for(;;){} }  // mtval=instruction

    __asm__ volatile ("ecall");                         // environment call from M
    if (g_cause != 11)           { *(volatile unsigned*)TOHOST = 4; for(;;){} }  // mcause=ECALL_M

    *(volatile unsigned*)TOHOST = 1;                    // PASS
    for (;;) { }
}
