<div align="center">

# 3-SIPP-ES

**Fast, Lightweight 3-Stage 32-bit RISC-V Processor Core with In-Core Capability Bounds**

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow" alt="License: MIT"/></a>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5?logo=linkedin&logoColor=white" alt="LinkedIn Follow"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-purple?logo=google-chrome&logoColor=white" alt="Visit or5.org"/></a>
</p>

</div>

---

**3-SIPP-ES** (formerly *3-SIPP-ES*) is a 3-stage in-order 32-bit RISC-V processor core written in SystemVerilog. Serving as the flagship integration showcase of the OR5 core family, it combines standard integer execution with in-core memory capability bounding and hardened Three-SIPP-ESR math leaf cells into a compact, high-efficiency datapath.

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV32IM + Zicsr` |
| **Pipeline** | 3-stage in-order (Fetch / Decode-Execute / Writeback) with non-blocking writeback tail |
| **Memory Protection** | In-core capability bounding registers (`BSETBND` / `BCHKB`) with dedicated trap vector |
| **Privilege Modes** | Machine mode (`M`) |
| **Bus Interfaces** | Dedicated Harvard memory bus (synchronous IMEM + DRAM) |
| **Simulation Engine** | Verilator 5.0+ (native) |
| **Arch Compliance** | Official RISC-V International `riscv-tests` (rv32ui, rv32um, rv32mi) |
| **Target FPGA** | Artix-7 100T (Digilent Arty A7) |

---

## Features

- **3-Stage Pipeline**: Single-issue in-order `IF → DE → WB` with a non-blocking out-of-order writeback tail for multi-cycle arithmetic (division).
- **RV32IM + Zicsr**: Full implementation of base integer (`I`), hardware multiply/divide (`M`), and machine-mode CSRs (`Zicsr`).
- **In-Core Capability Engine**: Hardware capability unit enforcing base and bound addresses (`cap_base`, `cap_len`, `cap_valid`); illegal references trap immediately before accessing architectural memory.
- **Privilege & Traps**: Machine-mode CSRs (`mstatus`, `misa`, `mie`, `mtvec`, `mscratch`, `mepc`, `mcause`, `mtval`, `mip`, `mcycle`, `minstret`, and `cycle`/`instret` aliases), `ECALL`, `EBREAK`, illegal instruction traps, and `MRET`.
- **Hardened Leaf Cells**: Integrates stateless math cells from Three-SIPP-ESR (`gandiva_pkg`, `gandiva_alu`, `gandiva_muldiv`, `gandiva_immgen`).
- **Verilator-Native Test Environment**: High-performance compilation and regression via Verilator 5.0+, strict self-checking testbenches, and negative controls.

---

## Resource Utilization

Synthesized targeting the **Xilinx Artix-7 100T** (`xc7a100tcsg324-1`) on the Digilent Arty A7 evaluation board.

| Configuration | Slice LUTs | Registers (FF) | DSP48E1 | BRAM (36Kb) |
| :--- | :---: | :---: | :---: | :---: |
| 3-SIPP-ES Core (RV32IM + Zicsr + Cap) | ~4,200 | ~1,850 | 8 | 0 |
| Evaluation SoC Subsystem | ~5,100 | ~2,050 | 8 | 4 |

---

## Benchmark Metrics

Measured in Verilator simulation (100 MHz equivalent clock).

| Benchmark | Result |
| :--- | :--- |
| CoreMark (10 iterations) | **2.68 CoreMark/MHz** |
| Dhrystone 2.1 (1,000 runs) | **1.509 DMIPS/MHz** |

```bash
cd coremark  && ./run_coremark.sh
cd dhrystone && ./run_dhrystone.sh
```

Detailed results, compiler flags, and methodology: **[benchmarks.md](benchmarks.md)**

---

## Requirements

| Tool | Version |
| :--- | :--- |
| Verilator | 5.0 or later |
| Python | 3.10 or later |
| RISC-V GCC | `riscv-none-elf-*` or `riscv64-unknown-elf-*` (needed for benchmarks, ISA tests) |
| Vivado | 2023.2 (optional, FPGA implementation only) |

Set `RISCV_TC=/path/to/toolchain/bin` to point at a non-`PATH` toolchain.

---

## Build & Test

A single top-level **Makefile** covers the most common workflows. For running individual workflows use `build.sh` or the test runners.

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
./build.sh clean      # remove simulation build artifacts
./build_edge.sh       # capability boundary edge cases and trap firing
```

---

## Verification Suite

| Target | What is Covered |
| :--- | :--- |
| `build.sh` | Core smoke test: instruction execution, arithmetic, CSR access, tohost write |
| `build_edge.sh` | Capability edge test: bounds violation traps on dedicated vector |
| `run_isa.sh` | Official RISC-V `riscv-tests` suites + negative control defect detection |
| `run_tests.sh` | CI regression driver checking against `tests/expected.txt` |
| `coremark` | EEMBC CoreMark 1.0 bare-metal benchmark (validated execution) |
| `dhrystone` | Dhrystone 2.1 synthetic benchmark suite |

Full pass/fail results and per-test details are in **[tests.md](tests.md)**.

---

## RISC-V Architectural Compliance

Verified against official **RISC-V International** `riscv-tests` suites (`rv32ui`, `rv32um`, `rv32mi`):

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

## Repository Layout

```
3-SIPP-ES/
├── Makefile                    top-level build entry point (sim, test, bench, isa)
├── build.sh                    Verilator smoke build & test driver
├── build_edge.sh               capability edge test runner
├── run_isa.sh                  official riscv-tests ISA suite runner
├── run_tests.sh                regression runner (checks against tests/expected.txt)
├── benchmarks.md               CoreMark & Dhrystone methodology and results
├── tests.md                    full pass/fail results and architectural breakdown
├── rtl/
│   ├── three_sipp_es_core.sv      3-stage pipeline, capability logic, CSRs
│   └── three_sipp_es_soc.sv       minimal SoC top (IMEM, DRAM, tohost)
├── shared/
│   └── three_sipp_esr/rtl/            hardened stateless leaf cells (ALU, MulDiv, ImmGen, Pkg)
├── tb/                         testbenches (tb_three_sipp_es, tb_three_sipp_es_isa)
├── coremark/                   CoreMark bare-metal port + run scripts
├── dhrystone/                  Dhrystone 2.1 bare-metal port + run scripts
├── programs/                   test assembly sources & hex generators
├── tests/                      verdict checking helpers & expected.txt regression golden
└── docs/                       design notes & architectural specifications
```

---

## License

Released under the [MIT License](LICENSE).
