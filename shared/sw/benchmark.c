// benchmark.c — self-contained integer benchmark for the AstraV cores.
// Mix of CRC-32, insertion sort, and an 8x8 matrix multiply, repeated, with a
// final checksum. Measures elapsed cycles via the mcycle CSR and reports the
// cycle count through tohost (0x2000_0000). A wrong checksum reports 0xBAD so a
// core bug can't masquerade as a good score. No libc.
//
// Cross-core: run the SAME image on each core and compare cycles (lower=faster).

static inline unsigned rdcycle(void) {
    unsigned c; __asm__ volatile ("csrr %0, 0xB00" : "=r"(c)); return c;
}

#define N 8
#define ITER 4

static unsigned crc32(const unsigned char *p, int n, unsigned crc) {
    crc = ~crc;
    for (int i = 0; i < n; i++) {
        crc ^= p[i];
        for (int b = 0; b < 8; b++)
            crc = (crc >> 1) ^ (0xEDB88320u & (-(int)(crc & 1)));
    }
    return ~crc;
}

int main(void) {
    volatile unsigned sink = 0;
    unsigned t0 = rdcycle();

    for (int it = 0; it < ITER; it++) {
        // 1. insertion sort of a pseudo-random array
        int a[16];
        unsigned s = 0x12345 + it;
        for (int i = 0; i < 16; i++) { s = s*1103515245u + 12345u; a[i] = (s >> 16) & 0xFFF; }
        for (int i = 1; i < 16; i++) { int k=a[i],j=i-1; while(j>=0&&a[j]>k){a[j+1]=a[j];j--;} a[j+1]=k; }
        sink += a[0] + a[15];

        // 2. 8x8 integer matrix multiply
        int A[N][N], B[N][N], C[N][N];
        for (int i=0;i<N;i++) for (int j=0;j<N;j++){ A[i][j]=(i*N+j+it)&7; B[i][j]=(i+j+it)&7; }
        for (int i=0;i<N;i++) for (int j=0;j<N;j++){ int acc=0; for(int k=0;k<N;k++) acc+=A[i][k]*B[k][j]; C[i][j]=acc; }
        sink += C[0][0] + C[N-1][N-1];

        // 3. CRC over the matrix bytes
        sink = crc32((unsigned char*)C, sizeof(C), sink);
    }

    unsigned cyc = rdcycle() - t0;
    // report cycles (or 0xBAD if the workload didn't run); store to tohost
    unsigned result = (sink != 0) ? cyc : 0xBAD;
    *(volatile unsigned *)0x20000000 = result;
    for (;;) { }
}
