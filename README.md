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
- **In-Core Capability Engine:** Hardware capability unit enforcing base and bound addresses (`cap_base`, `cap_len`); illegal references trap immediately before accessing memory
- **Privilege & Traps:** Full machine-mode CSRs (`mstatus`, `misa`, `mie`, `mtvec`, `mscratch`, `mepc`, `mcause`, `mtval`, `mip`, `mcycle`, `minstret`), `ECALL`, `EBREAK`, and `MRET`
- **Clean Synthesizable RTL:** Pure SystemVerilog with no proprietary IP, simulated with Verilator and run on the Digilent Arty A7-100T

---

## Resource Utilization

Implemented with **AMD Vivado 2023.2** on the **Arty A7-100T** (`xc7a100tcsg324-1`, slowest speed grade) at 105 MHz, timing met (WNS +0.024 ns, WHS +0.049 ns).

| Configuration | LUTs | Registers | BRAM | DSP |
| :--- | :---: | :---: | :---: | :---: |
| **Core** (`RV32IM_Zicsr` + capability, M-mode) | 3,702 | 1,546 | 0 | 4 |
| Whole benchmark design (core, 96 KB RAM, UART) | 3,758 | 1,681 | 24 | 4 |

**Compact configuration** (`COMPACT=1`, same instructions and interfaces), measured on the same board (RTL commit `bf5b694`, WNS +0.042 ns):

| | Default, 105 MHz | Compact, 110 MHz |
| :--- | :---: | :---: |
| Core LUTs / registers / DSP | 3,702 / 1,546 / 4 | **2,834** / 1,276 / 8 |
| CoreMark/MHz, `rv32im` | 3.735 | 3.735 (410.9 CoreMark) |
| DMIPS/MHz | 1.719 | 1.704 (187.4 DMIPS) |

It uses 4 more DSP blocks and a simpler divider. Logs: [fpga/arty_bench/results/compact/](fpga/arty_bench/results/compact/). Details: [docs/compact.md](docs/compact.md).

---

## Benchmark Metrics

Measured on a Digilent Arty A7-100T at 105 MHz (RTL commit `26d79f6`), code and data in on-chip block RAM, GCC 14.2.0.

| Benchmark | Per MHz | At 105 MHz | Previous RTL, at 32 MHz |
| :--- | :---: | :---: | :---: |
| **CoreMark 1.0**, `rv32im` | **3.735 CoreMark/MHz** | 392.2 CoreMark | 3.808 (121.9) |
| **Dhrystone 2.1** (500,000 runs, no inlining) | **1.719 DMIPS/MHz** | 180.5 DMIPS | 1.688 (54.0) |

CoreMark ran 5,250 iterations (13.4 s) with the unmodified EEMBC sources. Board output and timing: [fpga/arty_bench/results/](fpga/arty_bench/results/). To reproduce, see [fpga/arty_bench/](fpga/arty_bench/). Compiler flags are in tests.md; scores built with other flags or memory systems are not directly comparable.

Detailed results: **[tests.md](tests.md)**

---

## Verification

RTL commit `26d79f6`. All tests are simulations, except the formal checks and the board.

| Test | Result |
| :--- | :--- |
| RISC-V certification tests | **105 of 105** |
| Bounded formal checks (`riscv-formal`), default configuration | 53 of 53; no counterexample within 10 cycles from reset (24 for `liveness`) |
| Random programs in lockstep with an instruction-set model | 2,000,000 instructions, 0 mismatches |
| Upstream `riscv-tests` | 64 of 67 |
| Repository scripts (smoke, capability edge cases, directed) | 3 of 3 pass |
| Arty A7-100T | CoreMark and Dhrystone validated at 105 MHz |

Certification tests: `riscv-arch-test` `ff048d2` with expected results from the Sail model 0.17.1; only what the core declares is selected. The lockstep model is an independent instruction-set simulator written for this project. Failing `riscv-tests` need features the configuration does not have; each is listed in [tests.md](tests.md).

The compact configuration (`bf5b694`) passed the same simulation tests: certification 105 of 105, 2,000,000 lockstep instructions, `riscv-tests` 64 of 67, all scripts, and the board at 110 MHz. Not covered: the certification suite has no tests for the capability instructions, and its 12 interrupt tests show nothing here because the core has no interrupt inputs. The formal checks cover the default configuration only, not the compact one, and do not check divider arithmetic. Details and logs: [tests.md](tests.md), [verif/results/](verif/results/).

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
