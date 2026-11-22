# Dhrystone on 3-SIPP-ES

This directory contains a bare-metal **Dhrystone 2.1** port for the **3-SIPP-ES RV32IM** processor.

## Toolchain & Environment

The benchmark is compiled for a 32-bit RISC-V target with the `IM` extensions (Integer, Multiply/Divide) and `Zicsr`.

- **Compiler**: RISC-V GCC Toolchain (`riscv64-unknown-elf-gcc` / `riscv-none-elf-gcc`)
- **Simulator**: Verilator `v5.020`
- **Architecture**: `RV32IM + Zicsr`
- **Compiler Flags**:
  
  ```bash
  -O2 -march=rv32im_zicsr -mabi=ilp32 -nostartfiles -nostdlib -fno-builtin-memset -fno-builtin-memcpy -fno-pic -Wl,--no-relax
  ```

## Performance Results

3-SIPP-ES achieves a score of **1.51 DMIPS/MHz** in simulation.

### Simulation
- **Environment**: Verilator testbench (`tb_three_sipp_es`)
- **Execution**: 10,000 iterations (default) / 1,000 iterations (quick test)
- **DMIPS**: 75.48 (at 50 MHz)
- **DMIPS/MHz**: 1.509

---

## Directory layout

```
dhrystone/
├── README.md                   This document
├── run_dhrystone.sh            Simulation run script (Verilator)
└── src/
    ├── dhry.h                  Dhrystone 2.1 header
    ├── dhry_1.c                Dhrystone 2.1 main body
    ├── dhry_2.c                Dhrystone 2.1 procedures
    ├── dhry_port.c             Bare-metal RISC-V port (UART + mcycle CSR)
    ├── string.h                Minimal bare-metal string header
    ├── start.S                 CRT0: stack setup, data copy, BSS clear, _start → main
    ├── link.ld                 Linker script (IMEM @ 0x0, DRAM @ 0x8000_0000)
    └── build_dhrystone.sh      Compiler driver (called by run script)
```

## Simulation flow

The simulation script compiles the firmware and runs it through the Verilator
`tb_three_sipp_es` model in one command. Results are printed to stdout.

### Quick start

> Before running the simulation benchmark on a fresh repository, you must first compile the Verilator simulator by running `./build.sh` in the root of the repository.

```bash
# Default run (10,000 iterations)
./run_dhrystone.sh

# Custom iteration count (e.g. 1,000 iterations)
./run_dhrystone.sh 1000
```
