// interrupt_test.c — exercises machine-mode TIMER interrupts via the CLINT.
// Sets mtvec, enables MIE+MTIE, programs mtimecmp, and spins. Each timer IRQ
// runs the handler (counts it, rearms mtimecmp). After 5 IRQs it stores 1 to
// tohost (PASS). If interrupts never fire, the spin loop hits the TB timeout.

#define MTIMECMP 0x02004000u
#define MTIME    0x0200BFF8u
#define TOHOST   0x20000000u

#define write_csr(reg,val) __asm__ volatile ("csrw " #reg ", %0" :: "r"(val))
#define set_csr(reg,val)   __asm__ volatile ("csrs " #reg ", %0" :: "r"(val))

volatile int irq_count = 0;

static unsigned long long rd_mtime(void) {
    unsigned hi, lo;
    do { hi = *(volatile unsigned*)(MTIME+4); lo = *(volatile unsigned*)MTIME; }
    while (hi != *(volatile unsigned*)(MTIME+4));
    return ((unsigned long long)hi << 32) | lo;
}
static void arm_timer(unsigned long long when) {
    *(volatile unsigned*)(MTIMECMP+4) = 0xFFFFFFFFu;       // avoid spurious fire
    *(volatile unsigned*)(MTIMECMP)   = (unsigned)when;
    *(volatile unsigned*)(MTIMECMP+4) = (unsigned)(when >> 32);
}

__attribute__((interrupt("machine")))
void trap_handler(void) {
    irq_count++;
    arm_timer(rd_mtime() + 400);   // rearm => clears the pending timer
}

int main(void) {
    write_csr(mtvec, (unsigned)(&trap_handler));
    arm_timer(rd_mtime() + 400);
    write_csr(mie, (1u << 7));      // MTIE
    set_csr(mstatus, (1u << 3));    // global MIE

    while (irq_count < 5) { __asm__ volatile ("" ::: "memory"); }

    *(volatile unsigned*)TOHOST = 1;   // PASS: 5 timer interrupts serviced
    for (;;) { }
}
