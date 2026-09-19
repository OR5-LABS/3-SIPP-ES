/* AstraV bare-metal CoreMark port: mcycle CSR timing, tohost result reporting. */
#include "coremark.h"
#include "core_portme.h"

#if VALIDATION_RUN
volatile ee_s32 seed1_volatile = 0x3415;
volatile ee_s32 seed2_volatile = 0x3415;
volatile ee_s32 seed3_volatile = 0x66;
#endif
#if PERFORMANCE_RUN
volatile ee_s32 seed1_volatile = 0x0;
volatile ee_s32 seed2_volatile = 0x0;
volatile ee_s32 seed3_volatile = 0x66;
#endif
#if PROFILE_RUN
volatile ee_s32 seed1_volatile = 0x8;
volatile ee_s32 seed2_volatile = 0x8;
volatile ee_s32 seed3_volatile = 0x8;
#endif
volatile ee_s32 seed4_volatile = ITERATIONS;
volatile ee_s32 seed5_volatile = 0;

static ee_u32 rdmcycle(void){ ee_u32 c; __asm__ volatile("csrr %0, mcycle":"=r"(c)); return c; }

#define GETMYTIME(_t)        (*_t = rdmcycle())
#define MYTIMEDIFF(fin, ini) ((fin) - (ini))
#define TIMER_RES_DIVIDER    1
#define EE_TICKS_PER_SEC     (CLOCKS_PER_SEC / TIMER_RES_DIVIDER)

static CORETIMETYPE start_time_val, stop_time_val;
void start_time(void){ GETMYTIME(&start_time_val); }
void stop_time(void){  GETMYTIME(&stop_time_val); }
CORE_TICKS get_time(void){ return (CORE_TICKS)(MYTIMEDIFF(stop_time_val, start_time_val)); }
secs_ret time_in_secs(CORE_TICKS ticks){ return ((secs_ret)ticks) / (secs_ret)EE_TICKS_PER_SEC; }

ee_u32 default_num_contexts = 1;

void portable_init(core_portable *p, int *argc, char *argv[]){ (void)argc;(void)argv; p->portable_id=1; }
void portable_fini(core_portable *p){
    p->portable_id=0;
    /* report elapsed cycles to the AstraV tohost so the testbench finishes */
    *(volatile ee_u32 *)0x20000000 = (ee_u32)get_time();
    for(;;){}
}

int ee_printf(const char *fmt, ...){ (void)fmt; return 0; }
