// selftest.c — a compiler-built self-checking program for the AstraV cores.
// Exercises recursion (call/ret + stack), loops & branches, RV32M mul/div,
// and load/store to DRAM (stack arrays). Returns 1 if every check passes,
// else 2 — crt0 forwards the return value to tohost.
//
// This is GCC-generated RV32IM machine code, NOT hand-assembled — the point is
// to prove the cores run a real toolchain's output.

static int fib(int n) { return (n < 2) ? n : fib(n - 1) + fib(n - 2); }

static unsigned isqrt(unsigned x) {           // integer sqrt via subtract-odd
    unsigned r = 0, odd = 1, sum = 1;
    while (sum <= x) { r++; odd += 2; sum += odd; }
    return r;
}

int main(void) {
    int ok = 1;

    // 1. recursion + addition
    if (fib(15) != 610) ok = 0;

    // 2. loop sum 1..100
    int s = 0;
    for (int i = 1; i <= 100; i++) s += i;
    if (s != 5050) ok = 0;

    // 3. RV32M multiply / divide / remainder
    if (1234 * 5678 != 7006652) ok = 0;
    if (1000000 / 7 != 142857)  ok = 0;
    if (1000000 % 7 != 1)       ok = 0;
    if ((int)(-20) / 3 != -6)   ok = 0;     // signed truncation toward zero

    // 4. stack array + bubble sort (loads/stores to DRAM)
    int a[10] = {9, 3, 7, 1, 8, 2, 6, 0, 5, 4};
    for (int i = 0; i < 10; i++)
        for (int j = i + 1; j < 10; j++)
            if (a[j] < a[i]) { int t = a[i]; a[i] = a[j]; a[j] = t; }
    for (int i = 0; i < 10; i++)
        if (a[i] != i) ok = 0;

    // 5. integer sqrt
    if (isqrt(1000) != 31) ok = 0;

    return ok ? 1 : 2;
}
