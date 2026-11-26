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

A fast, lightweight **RV32IM** 3-stage in-order processor core written in SystemVerilog. Built around a high-IPC 3-stage pipeline with non-blocking out-of-order writeback for multi-cycle arithmetic, 3-SIPP-ES integrates hardware memory capability bounds checking and machine-mode privilege controls.

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV32IM_Zicsr` + Capability Bounding Extension |
| **Microarchitecture** | 3-stage in-order (`Fetch` → `Decode-Execute` → `Writeback`) with non-blocking WB tail |
| **Memory Protection** | In-core capability bounding registers (`BSETBND` / `BCHKB`) with dedicated trap vector |
| **Privilege Modes** | Machine (M) |
| **Bus Interfaces** | Native Harvard IMEM/DRAM memory ports |
| **Debug** | RISC-V Debug Module with DMI abstract commands |
| **Target FPGA** | Digilent Arty A7-100T |

---

## Features

- **3-Stage Pipelined Execution:** Single-issue in-order `IF → DE → WB` with a non-blocking out-of-order writeback tail for multi-cycle arithmetic
- **Full Standard Extension Coverage:** Complete support for `I` (base integer), `M` (hardware multiply/divide), and `Zicsr` (CSR access)
- **In-Core Capability Engine:** Hardware capability unit enforcing base and bound addresses (`cap_base`, `cap_len`, `cap_valid`); illegal references trap immediately before accessing memory
- **Privilege & Traps:** Full machine-mode CSRs (`mstatus`, `misa`, `mie`, `mtvec`, `mscratch`, `mepc`, `mcause`, `mtval`, `mip`, `mcycle`, `minstret`), `ECALL`, `EBREAK`, and `MRET`
- **Clean Synthesizable RTL:** Pure SystemVerilog with no proprietary IP, tested on Digilent Arty A7-100T and verified across Verilator and Vivado

---

## Resource Utilization

Synthesized and implemented using **AMD Vivado 2023.2** targeting the **Arty A7-100T** (`xc7a100tcsg324-1`) evaluation board.

| Configuration | LUTs | BRAM | DSP |
| :--- | :---: | :---: | :---: |
| **Default** (`RV32IM_Zicsr` + Capability, M-mode) | 5,102 | 0 | 12 |

---

## Benchmark Metrics

Measured on FPGA **Arty A7-100T**.

| Benchmark | FPGA (Arty A7-100T @ 50 MHz) |
| :--- | :--- |
| **CoreMark 1.0** (10 iterations) | **2.68 CoreMark/MHz** (372,523 cycles/iter, CRC Validated) |
| **Dhrystone 2.1** (1,000 runs) | **1.509 DMIPS/MHz** (132,613 Dhrystones/sec, 75.48 DMIPS) |

Detailed results, compiler flags, and methodology: **[benchmarks.md](benchmarks.md)**

---

## Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| **Verilator** | 5.018 or later | Cycle-accurate RTL simulation |
| **Icarus Verilog** | 12.0 or later | Core simulation (`iverilog` / `vvp`) |
| **Python** | 3.10 or later | Test-program builders and co-simulation |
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
make test         # full regression battery checked against tests/expected.txt
make clean        # remove simulation and build artifacts
make help         # list all targets
```

### All shell actions

```bash
./build.sh            # smoke test: ALU, mul/div, CSRs, capability access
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
├── benchmarks.md               detailed performance benchmarks (CoreMark, Dhrystone)
├── rtl/
│   ├── three_sipp_es_core.sv   3-stage pipeline, capability logic, CSRs
│   └── three_sipp_es_soc.sv    minimal SoC wrapper (IMEM, DRAM, tohost)
├── shared/
│   └── three_sipp_esr/rtl/     shared leaf cells (ALU, MulDiv, ImmGen, Pkg)
├── tb/                         testbenches (tb_three_sipp_es, tb_three_sipp_es_isa)
├── programs/                   assembly smoke test builders
├── tests/                      verdict checking helpers & expected.txt regression golden
└── docs/                       design notes & architectural specifications
```

---

## License

Released under the [MIT License](LICENSE) — free for commercial, research, and academic use.
