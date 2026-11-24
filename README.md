<div align="center">

# 3-SIPP-ES

<p align="center">
  <img src="https://img.shields.io/badge/ISA-RV32IM-green" alt="ISA"/>
  <img src="https://img.shields.io/badge/Extensions-Zicsr%20%2B%20Capability-purple" alt="Extensions"/>
  <img src="https://img.shields.io/badge/Architecture-3--Stage%20Pipelined-blue" alt="Architecture"/>
  <img src="https://img.shields.io/badge/License-MIT-green" alt="License"/>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5" alt="LinkedIn Follow"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-brightgreen?logo=google-chrome" alt="Visit or5.org"/></a>
</p>

</div>

A fast, lightweight **RV32IM** 3-stage in-order processor core in synthesizable SystemVerilog. Built around a high-IPC 3-stage pipeline with non-blocking out-of-order writeback for multi-cycle arithmetic, 3-SIPP-ES integrates hardware memory capability bounds checking and machine-mode privilege controls to deliver high throughput and architectural safety for embedded systems.

<!-- Architectural diagram on hold per project roadmap -->

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV32IM_Zicsr` + Capability Bounding Extension |
| **Pipeline** | 3-stage in-order (`Fetch` → `Decode-Execute` → `Writeback`) with non-blocking WB tail |
| **Memory Protection** | In-core capability bounding registers (`BSETBND` / `BCHKB`) with dedicated trap vector |
| **Privilege Modes** | Machine mode (`M`) |
| **Bus Interfaces** | Dedicated Harvard memory bus (synchronous 64 KB IMEM + 64 KB DRAM) |
| **Debug** | RISC-V Debug Module with DMI abstract commands (GPR read/write) |
| **Arch Compliance** | Official RISC-V International `riscv-tests` (62/66 PASS) |
| **Simulation Engine** | Cycle-accurate Verilator 5.0+ |
| **Target FPGA** | AMD Xilinx Artix-7 100T (Digilent Arty A7) |

---

## Features

- **3-Stage Pipeline:** Single-issue in-order `IF → DE → WB` with a non-blocking out-of-order writeback tail for multi-cycle arithmetic (division).
- **RV32IM + Zicsr Support:** Full implementation of base integer (`I`), hardware multiply/divide (`M`), and machine-mode CSRs (`Zicsr`).
- **In-Core Capability Engine:** Hardware capability unit enforcing base and bound addresses (`cap_base`, `cap_len`, `cap_valid`); illegal references trap immediately before accessing architectural memory.
- **Privilege & Traps:** Full machine-mode CSRs (`mstatus`, `misa`, `mie`, `mtvec`, `mscratch`, `mepc`, `mcause`, `mtval`, `mip`, `mcycle`, `minstret`, and `cycle`/`instret` aliases), `ECALL`, `EBREAK`, illegal instruction traps, and `MRET`.
- **Hardened Leaf Cells:** Integrates hardened stateless math cells (`alu`, `muldiv`, `immgen`, `pkg`).
- **Verilator-Native Test Environment:** High-performance compilation and regression via Verilator 5.0+, strict self-checking testbenches, and negative controls.
- **Clean Synthesizable RTL:** Pure SystemVerilog design with no proprietary IP blocks or vendor-locked primitives.

---

## Resource Utilization

Synthesized and implemented with **AMD Vivado** targeting the **Digilent Arty A7-100T** FPGA (`xc7a100tcsg324-1`).

| Component / Target | Slice LUTs | Logic LUTs | Memory LUTs | Registers (FF) | DSP48E1 | Block RAM | LUT Utilization |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **3-SIPP-ES Core (OOC)** | **5,102** | 5,102 | 0 | **1,976** | **12** | **0** | **8.0%** |

- **Target Device**: Digilent Arty A7-100T (`xc7a100tcsg324-1`)
- **Slice LUTs**: 5,102 (5,102 Logic, 0 Memory / LUTRAM) — 8.0% utilization (out of 63,400)
- **Flip-Flops (Registers)**: 1,976
- **DSP Slices (DSP48E1)**: 12
- **Block RAM**: 0 BRAM

---

## Benchmark Metrics

Measured in cycle-accurate Verilator simulation and bare-metal execution on physical FPGA silicon targeting the **Digilent Arty A7-100T** (`xc7a100tcsg324-1`).

| Benchmark | Simulation (Verilator) | FPGA (Arty A7-100T @ 50 MHz) |
| :--- | :--- | :--- |
| **CoreMark 1.0** (10 iterations) | **2.68 CoreMark/MHz** (372,523 cycles/iter, CRC Validated) | **2.68 CoreMark/MHz** (134.0 CoreMark) |
| **Dhrystone 2.1** (1,000 runs) | **1.509 DMIPS/MHz** (399 cycles/run, 132,613 Dhrystones/sec @ 50 MHz) | **1.509 DMIPS/MHz** (75.48 DMIPS) |

```bash
# Run CoreMark simulation
cd coremark && ./run_coremark_10.sh

# Run Dhrystone simulation
cd dhrystone && ./run_dhrystone.sh

# Build & run benchmarks on physical Arty A7-100T FPGA
cd coremark && ./run_coremark_arty.sh
cd dhrystone && ./run_dhrystone_arty.sh
```

Detailed results, compiler flags, and methodology: **[benchmarks.md](benchmarks.md)**

---

## Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| **Verilator** | 5.018 or later | Cycle-accurate RTL simulation for benchmarks & verification |
| **Icarus Verilog** | 12.0 or later | Core simulation (`iverilog` / `vvp`) |
| **Python** | 3.10 or later | Test-program builders, co-simulation, report generation |
| **RISC-V GCC** | 13.0 or later (`riscv-none-elf-*` or `riscv64-unknown-elf-*`) | Compiling firmware, test suites, and benchmarks |
| **Vivado** | 2023.2 *(optional)* | FPGA synthesis and implementation for Arty A7 |

Set `RISCV_TC=/path/to/toolchain/bin` to point at a non-`PATH` toolchain.

---

## Build & Test

A single top-level **Makefile** covers standard workflows. For running individual workflows use `build.sh` or the test runners.

### Makefile targets

```bash
make              # compile RTL + run self-checking smoke test in Verilator
make edge         # run capability boundary edge tests
make isa          # run official RISC-V ISA test suites (rv32ui, rv32um, rv32mi)
make test         # run complete regression suite against tests/expected.txt
make bench        # run CoreMark and Dhrystone 2.1 benchmarks
make clean        # remove simulation and build artifacts
make help         # list all targets
```

### All `build.sh` actions

```bash
./build.sh            # smoke test: ALU, mul/div, CSRs, capability access
./build_edge.sh       # capability boundary edge cases and trap firing
./run_isa.sh          # official RISC-V ISA compliance test runner
./run_tests.sh        # regression runner against tests/expected.txt
./build.sh clean      # remove simulation build artifacts
```

### What each test covers

| Test | Target | What it covers |
| :--- | :--- | :--- |
| `build.sh` | Core smoke | Instruction execution, arithmetic, CSR access, tohost write |
| `build_edge.sh` | Capability edge | Bounds violation traps on dedicated vector |
| `run_isa.sh` | ISA Compliance | Official RISC-V `riscv-tests` suites + negative control defect detection |
| `run_tests.sh` | CI Regression | Full regression battery checked against `tests/expected.txt` |

Full pass/fail results and per-test details are in **[tests.md](tests.md)**.

---

## RISC-V Architectural Compliance

Verified against official **RISC-V International** `riscv-tests` suites (`rv32ui`, `rv32um`, `rv32mi`):

### Official Berkeley ISA Tests (`riscv-tests`)

```bash
make isa             # or: ./run_isa.sh
```

| Suite | Tests | Result |
| :--- | :---: | :---: |
| **rv32ui** (Base Integer) | 42 | **40/42 PASS** (2 skipped) |
| **rv32um** (Multiply/Divide) | 8 | **8/8 PASS** |
| **rv32mi** (Machine Mode / CSR) | 16 | **14/16 PASS** (2 skipped) |
| **Total** | **66** | **62/66 PASS (0 FAIL, 4 SKIPPED)** |

Negative control: corrupted `rv32ui/add` test is reliably flagged with `tohost = 0x00000005`.

---

## In-Core Capability Bounding Architecture

3-SIPP-ES enforces spatial memory protection using architectural capability bound registers:

| Mechanism | Register / Signal | Description |
| :--- | :--- | :--- |
| **Base Register** | `cap_base` | Lower memory boundary address for checked memory operations |
| **Bound / Limit** | `cap_len` | Size / limit of the active capability window |
| **Valid Flag** | `cap_valid` | Latched validity flag activating hardware enforcement |
| **`BSETBND`** | `rs1, rs2` | Sets `cap_base = rs1` and `cap_len = rs2`, asserting `cap_valid` |
| **`BCHKB`** | `rs1, rs2` | Verifies memory access range `[rs1 .. rs1+rs2]` falls inside `[cap_base .. cap_base+cap_len]` |
| **Fault Reaction** | Dedicated Trap Vector | Bounds violations immediately trap prior to issuing memory request beats |

---

## Repository Layout

```
3-SIPP-ES/
├── Makefile                    top-level build entry point (sim, test, bench, isa)
├── README.md                   core overview, specifications, and documentation
├── build.sh                    Verilator smoke build & test driver
├── build_edge.sh               capability edge test runner
├── run_isa.sh                  official riscv-tests ISA suite runner
├── run_tests.sh                regression runner (checks against tests/expected.txt)
├── benchmarks.md               CoreMark & Dhrystone methodology and results
├── tests.md                    full pass/fail results and architectural breakdown
├── rtl/
│   ├── three_sipp_es_core.sv   3-stage pipeline, capability logic, CSRs
│   └── three_sipp_es_soc.sv    minimal SoC top (IMEM, DRAM, tohost)
├── shared/
│   └── three_sipp_esr/rtl/     hardened stateless leaf cells (ALU, MulDiv, ImmGen, Pkg)
├── tb/                         testbenches (tb_three_sipp_es, tb_three_sipp_es_isa)
├── coremark/                   CoreMark bare-metal port + run scripts
├── dhrystone/                  Dhrystone 2.1 bare-metal port + run scripts
├── programs/                   test assembly sources & hex generators
├── tests/                      verdict checking helpers & expected.txt regression golden
└── docs/                       design notes & architectural specifications
```

---

## License

Released under the [MIT License](LICENSE) — free for commercial, research, and academic use.
