# Benchmark Reports

Detailed results from running CoreMark and Dhrystone 2.1 on the 3-SIPP-ES core. Measurements are taken in Verilator simulation at a 100 MHz equivalent clock.

Cycle counts are extracted directly from the benchmark output printed over the UART console. Per-second and per-MHz figures are derived from those cycle counts.

---

## Reproducing the Results

Build the Verilator simulator first (only needed once):

```bash
make          # or: ./build.sh
```

Then run the benchmarks:

```bash
cd coremark  && ./run_coremark.sh
cd dhrystone && ./run_dhrystone.sh
```

Or run all benchmarks via Makefile:

```bash
make bench
```

---

## CoreMark

CoreMark is an industry-standard benchmark designed to stress integer computation — it exercises list processing, matrix operations, and finite-state machine transitions without touching floating point. The score is normalized to clock frequency so cores can be compared regardless of how fast they are clocked.

The port uses the bare-metal `barebones` configuration, compiled at `-O2` with the RISC-V GCC toolchain.

| Metric | Simulation (100 MHz eq.) |
| :--- | :---: |
| Iterations run | 10 |
| Cycles per iteration | 372,523 |
| Total cycles (10 iterations) | 3,725,238 |
| Iterations / sec (at 100 MHz) | 268 |
| **CoreMark / MHz** | **2.68** |

### Compiler flags

```text
-O2 -march=rv32im_zicsr -mabi=ilp32 -nostartfiles -nostdlib -fno-builtin-memset -fno-builtin-memcpy -fno-pic -Wl,--no-relax
```

---

## Dhrystone 2.1

Dhrystone is a synthetic workload that focuses on integer and string operations and has historically been used as a proxy for general-purpose CPU performance. The DMIPS score is derived by dividing the Dhrystones/sec figure by 1757 (the VAX 11/780 reference), which gives DMIPS, then normalized to clock frequency.

| Metric | Simulation (100 MHz eq.) |
| :--- | :---: |
| Iterations run | 1,000 |
| Cycles per iteration | 399 |
| Dhrystones / sec (at 50 MHz) | 132,613 |
| DMIPS (at 50 MHz) | 75.48 |
| **DMIPS / MHz** | **1.509** |

### Compiler flags

```text
-O2 -march=rv32im_zicsr -mabi=ilp32 -nostdlib -fno-pic -Wl,--no-relax
```

---

## Notes

- Results are from Verilator simulation, which is cycle-accurate.
- Cycle counting uses the hardware `mcycle` CSR (`0xB00` / `0xC00`).
- Neither benchmark uses a cache — all accesses go to the single-cycle synchronous IMEM and DRAM in the SoC model.
- Dedicated hardware multiplier and non-blocking divider are active.
