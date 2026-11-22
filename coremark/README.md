# CoreMark on Brahmastra

This directory contains the scripts and source files to run the [EEMBC CoreMark](https://www.eembc.org/coremark/) benchmark on the Brahmastra RV32IM processor.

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

Brahmastra achieves a score of **2.68 CoreMark/MHz** in simulation.

### Simulation
- **Environment**: Verilator testbench (`tb_brahmastra`)
- **Execution**: 10 iterations (fast) / 1000 iterations (standard)
- **Cycles per Iteration**: ~372,523 cycles
- **CoreMark/MHz**: 2.68

## Usage

> Before running the simulation benchmark, you must first compile the Verilator simulator by running `./build.sh` in the root of the repository.

- To run a short 10-iteration test in Verilator simulation:
  ```bash
  ./run_coremark_10.sh
  ```

- To run full 1000-iteration test in the Verilator simulation:
  ```bash
  ./run_coremark.sh
  ```
