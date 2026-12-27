<div align="center">

# 3-SIPP-ES

<p align="center">
  <img src="https://img.shields.io/badge/ISA-RV32IM-2ea44f" alt="ISA"/>
  <img src="https://img.shields.io/badge/CoreMark%2FMHz-3.74-0969da" alt="CoreMark/MHz"/>
  <img src="https://img.shields.io/badge/DMIPS%2FMHz-1.72-0969da" alt="DMIPS/MHz"/>
  <img src="https://img.shields.io/badge/Artix--7-105%20MHz-0969da" alt="Artix-7 clock"/>
  <img src="https://img.shields.io/badge/Certification-105%2F105-2ea44f" alt="Certification"/>
  <img src="https://img.shields.io/badge/License-MIT-lightgrey" alt="License"/>
</p>

<p align="center">
  <a href="#performance">Performance</a> ·
  <a href="#verification">Verification</a> ·
  <a href="#build--test">Build &amp; Test</a> ·
  <a href="tests.md">Test report</a> ·
  <a href="https://or5.org">or5.org</a> ·
  <a href="https://www.linkedin.com/company/open-risc-v/">LinkedIn</a>
</p>

</div>

**An RV32IM core with hardware capability bounds.** 3-SIPP-ES checks every bounded memory access against base and limit registers inside a 3-stage in-order pipeline and stops violations before they reach memory.

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV32IM_Zicsr` + Capability Bounding Extension |
| **Microarchitecture** | 3-stage in-order (`F` → `X` → `W`; divides run beside the pipeline and write back out of order), 128-entry BTB + 256-entry gshare + 8-entry return stack |
| **Memory Protection** | In-core capability bounding registers (`BSETBND` / `BCHKB`) with dedicated trap vector |
| **Privilege Modes** | Machine (M) |
| **Bus Interfaces** | Native instruction and data ports for synchronous-read memory (address one cycle before data); no wait states, no AXI/AHB bridge |
| **Debug** | None |
| **Target FPGA** | Digilent Arty A7-100T |

---

## Features

- **3-Stage Pipelined Execution:** Single-issue in-order `F → X → W`; multiplies are pipelined, divides complete out of order beside the pipeline
- **Full Standard Extension Coverage:** Complete support for `I` (base integer), `M` (hardware multiply/divide), and `Zicsr` (CSR access)
- **In-Core Capability Engine:** Hardware capability unit enforcing base and bound addresses (`cap_base`, `cap_len`); illegal references trap immediately before accessing memory
- **Privilege & Traps:** Full machine-mode CSRs (`mstatus`, `misa`, `mie`, `mtvec`, `mscratch`, `mepc`, `mcause`, `mtval`, `mip`, `mcycle`, `minstret`), `ECALL`, `EBREAK`, and `MRET`
- **Clean Synthesizable RTL:** Pure SystemVerilog with no proprietary IP, simulated with Verilator and run on the Digilent Arty A7-100T

---

## Performance

Measured on a Digilent Arty A7-100T, code and data in on-chip block RAM, GCC 14.2.0. CoreMark uses the unmodified EEMBC sources and runs for more than 10 seconds; Dhrystone is built without inlining.

| Benchmark | Default | at 105 MHz | Compact | at 110 MHz |
| :--- | :---: | :---: | :---: | :---: |
| CoreMark, `rv32im` | **3.735 CoreMark/MHz** | 392.2 CoreMark | **3.735 CoreMark/MHz** | 410.9 CoreMark |
| Dhrystone 2.1 | **1.719 DMIPS/MHz** | 180.5 DMIPS | **1.704 DMIPS/MHz** | 187.4 DMIPS |

Board logs: [fpga/arty_bench/results/](fpga/arty_bench/results/). Compiler flags: [tests.md](tests.md). To reproduce the scores: [fpga/arty_bench/](fpga/arty_bench/).

---

## FPGA Implementation

Core only, placed and routed with AMD Vivado 2023.2 for the Artix-7 `xc7a100tcsg324-1` (slowest speed grade).

| | Default | Compact |
| :--- | :---: | :---: |
| Clock (timing met) | 105 MHz | 110 MHz |
| LUTs | 3,702 | **2,834** |
| Registers | 1,546 | 1,276 |
| DSP blocks | 4 | 8 |
| Block RAM | 0 | 0 |

The compact configuration has its own guide: [docs/compact.md](docs/compact.md). 

---

## Verification

| Method | Result |
| :--- | :--- |
| RISC-V certification tests (`riscv-arch-test`, Sail reference) | **105 / 105** |
| Random-instruction lockstep against a reference model | 2 million instructions, 0 mismatches |
| Bounded formal verification (`riscv-formal`, default configuration) | **53 / 53** checks |
| Upstream `riscv-tests` | 64 / 67 |
| Regression suite | 3 / 3 scripts |
| Hardware | CoreMark and Dhrystone validated on the Arty A7-100T, both configurations |

The full test report, with the versions, configurations and logs behind each result, is in [tests.md](tests.md).

---

## Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| **Verilator** | 5.018 or later | Cycle-accurate RTL simulation |
| **Python** | 3.10 or later | Hex image conversion |
| **RISC-V GCC** | 13.0 or later (`riscv-none-elf-*` or `riscv64-unknown-elf-*`) | Compiling firmware and test programs |
| **Vivado** | 2023.2 *(optional)* | FPGA synthesis and implementation for Digilent Arty A7-100T (xc7a100tcsg324-1) |

Set `RISCV_TC=/path/to/toolchain/bin` to point at a non-`PATH` toolchain.

---

## Build & Test

A single top-level **Makefile** covers the most common workflows. For fine-grained control every action is also available directly through the shell runners.

### Makefile targets

```bash
make              # compile RTL + run self-checking smoke test
make edge         # run capability boundary edge tests
make directed     # directed tests for bugs found by random co-simulation
make test         # full regression battery checked against tests/expected.txt
make clean        # remove simulation and build artifacts
make help         # list all targets
```

### All shell actions

```bash
./build.sh            # smoke test: ALU, mul/div, CSRs, capability access
./run_directed.sh     # directed tests for bugs found by random co-simulation
./build_edge.sh       # capability boundary edge cases and trap firing
./run_tests.sh        # full regression battery checked against tests/expected.txt
./build.sh clean      # remove simulation build artifacts
```

Every action exits non-zero if the testbench reports `FAIL`, `TIMEOUT`, `MISMATCH`, or does not print its `PASS` verdict.

For in depth results and per-test details: **[tests.md](tests.md)**.

---

## Repository Layout

```
3-SIPP-ES/
├── Makefile                    top-level build & test entry point
├── build.sh                    Verilator smoke build & test driver
├── build_edge.sh               capability edge test runner
├── run_tests.sh                regression runner (checks against tests/expected.txt)
├── tests.md                    comprehensive verification & test report
├── rtl/
│   ├── three_sipp_fetch.sv     fetch, branch prediction, compressed-instruction alignment
│   ├── three_sipp_div.sv       iterative divider
│   ├── three_sipp_alu.sv       RV32I ALU
│   ├── three_sipp_es_core.sv   pipeline, custom instructions, CSRs
│   └── three_sipp_es_soc.sv    minimal SoC wrapper (IMEM, DRAM, tohost)
├── shared/
│   └── three_sipp_esr/rtl/     shared leaf cells (ALU, MulDiv, ImmGen, Pkg)
├── tb/                         testbenches (tb_three_sipp_es)
├── programs/                   assembly smoke test builders
├── tests/                      verdict checking helpers & expected.txt regression golden
└── docs/                       design notes & architectural specifications
```

---

## License

Released under the [MIT License](LICENSE) — free for commercial, research, and academic use.
