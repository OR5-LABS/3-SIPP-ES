<div align="center">

# 3-SIPP-ES

<p align="center">
  <img src="https://img.shields.io/badge/ISA-RV32IM-green" alt="ISA"/>
  <img src="https://img.shields.io/badge/Extensions-Zicsr%20%2B%20Capability-blue" alt="Extensions"/>
  <img src="https://img.shields.io/badge/License-MIT-green" alt="License"/>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5" alt="LinkedIn Follow"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-brightgreen?logo=google-chrome" alt="Visit or5.org"/></a>
</p>

</div>

A compact **RV32IM** core written in SystemVerilog. Built around a 3-stage pipeline with branch prediction and non-blocking out-of-order writeback for divides, 3-SIPP-ES integrates hardware memory capability bounds checking and machine-mode privilege controls.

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
- **In-Core Capability Engine:** Hardware capability unit enforcing base and bound addresses (`cap_base`, `cap_len`, `cap_valid`); illegal references trap immediately before accessing memory
- **Privilege & Traps:** Full machine-mode CSRs (`mstatus`, `misa`, `mie`, `mtvec`, `mscratch`, `mepc`, `mcause`, `mtval`, `mip`, `mcycle`, `minstret`), `ECALL`, `EBREAK`, and `MRET`
- **Clean Synthesizable RTL:** Pure SystemVerilog with no proprietary IP, tested on Digilent Arty A7-100T and verified across Verilator and Vivado

---

## Resource Utilization

> Measured on the RTL **before** the synchronous-memory rework (falling-edge block RAM,
> pipeline and predictor as of 26 December 2026). The current RTL has not been measured on the board yet.

Synthesized and implemented using **AMD Vivado 2023.2** targeting the **Arty A7-100T** (`xc7a100tcsg324-1`) evaluation board.

| Configuration | LUTs | BRAM | DSP |
| :--- | :---: | :---: | :---: |
| **Default** (`RV32IM_Zicsr` + Capability, M-mode) | 5,102 | 0 | 12 |

---

## Benchmark Metrics

> Measured on the RTL **before** the synchronous-memory rework (falling-edge block RAM,
> pipeline and predictor as of 26 December 2026). The current RTL has not been measured on the board yet.

Measured on a Digilent Arty A7-100T. CoreMark was also run at 40 MHz: 152.3 CoreMark with +0.053 ns setup slack.

| Benchmark | Per MHz | At 32 MHz |
| :--- | :--- | :--- |
| **CoreMark 1.0** (1408 iterations) | **3.808 CoreMark/MHz** | 121.9 CoreMark |
| **Dhrystone 2.1** (500,000 runs, no inlining) | **1.688 DMIPS/MHz** | 54.0 DMIPS |

Toolchain: GCC 14.2.0.

Code and data run from on-chip block RAM. To reproduce, see [fpga/arty_bench/](fpga/arty_bench/).

Detailed results: **[tests.md](tests.md)**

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
