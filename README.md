<div align="center">

# 3-SIPP-ES

**A 3-stage RV32IM core with a hardware bounds check on every load and store, and saturating, dot-product and multiply-accumulate instructions**

<p align="center">
  <img src="https://img.shields.io/badge/ISA-RV32IM-orange" alt="ISA"/>
  <img src="https://img.shields.io/badge/Pipeline-3--stage%20in--order-purple" alt="Pipeline"/>
  <img src="https://img.shields.io/badge/CoreMark%2FMHz-3.74-0969da" alt="CoreMark/MHz"/>
  <img src="https://img.shields.io/badge/DMIPS%2FMHz-1.72-0969da" alt="DMIPS/MHz"/>
  <img src="https://img.shields.io/badge/Artix--7-105%20MHz-0969da" alt="Artix-7 clock"/>
  <a href="https://github.com/OR5-LABS/3-SIPP-ES/actions/workflows/ci.yml"><img src="https://github.com/OR5-LABS/3-SIPP-ES/actions/workflows/ci.yml/badge.svg" alt="CI"/></a>
  <img src="https://img.shields.io/badge/License-MIT-green" alt="License"/>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5" alt="LinkedIn"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-brightgreen" alt="or5.org"/></a>
</p>

</div>

![Block diagram of 3-SIPP-ES: three pipeline stages and result register, bounds check, custom arithmetic and divider](diagram.svg)

## Overview

3-SIPP-ES compares every load and store with a base and a length held in the core. An access outside the bounds jumps to its own trap vector before it reaches memory. Divides run beside the pipeline while independent instructions go on.

|  |  |
| :--- | :--- |
| **ISA** | `RV32IM_Zicsr_Zifencei`, counters `cycle` and `instret`, custom instructions |
| **Pipeline** | 3 stages in order (`F` → `X` → `W`), 128-entry two-way BTB, 256-entry gshare, 8-entry return stack |
| **Bounds check** | One base/length pair for loads and stores, set by machine-mode software with `BSETBND`; faults go to `TRAP_VECTOR` |
| **Privilege modes** | Machine (M) |
| **Memory interface** | Separate instruction and data ports for synchronous memory: address in one cycle, data in the next |
| **Target FPGA** | Digilent Arty A7-100T |

## Features

- **Check before the access:** a load or store outside the bounds changes neither memory nor registers
- **Separate fault path:** a bounds fault leaves the machine-mode trap CSRs as they are and reports its address on a port
- **Out-of-order divide completion:** independent instructions retire while a divide runs
- **Multiply-accumulate every cycle:** consecutive `BMAC` instructions on one accumulator run back to back
- **Branch prediction:** a correctly predicted branch, jump or return costs one cycle, a wrong prediction three
- **Two configurations:** default, and compact with fewer LUTs and a clock of 110 MHz
- **Plain SystemVerilog** without proprietary IP

## Performance

Measured on the Digilent Arty A7-100T, code and data in on-chip block RAM, GCC 14.2.0, unmodified EEMBC CoreMark sources.

| Benchmark | Default, per MHz | at 105 MHz | Compact, per MHz | at 110 MHz |
| :--- | :---: | :---: | :---: | :---: |
| CoreMark, `rv32im` | **3.735** | 392.2 | **3.735** | 410.9 |
| Dhrystone 2.1 | **1.719** | 180.5 DMIPS | **1.704** | 187.4 DMIPS |

Benchmark design and commands: [fpga/arty_bench/](fpga/arty_bench/README.md).

## FPGA Implementation

The core in the benchmark SoC, placed and routed with AMD Vivado 2023.2 for the Artix-7 `xc7a100tcsg324-1`.

|  | Default | Compact |
| :--- | :---: | :---: |
| Clock (timing met) | 105 MHz | 110 MHz |
| LUTs | 3,707 | 2,891 |
| Registers | 1,547 | 1,291 |
| DSP blocks | 4 | 8 |
| Block RAM | 0 | 0 |

The compact configuration (`COMPACT=1`) has the same instructions: [docs/compact.md](docs/compact.md).

## Verification

| Method | Result |
| :--- | :--- |
| RISC-V architecture tests (Sail reference) | **105 / 105** in both configurations |
| Random programs against an instruction-set model | 25,000,000 instructions, 0 differences |
| Bounded formal checks (`riscv-formal`) | **53 / 53** in both configurations |
| Upstream `riscv-tests` | 64 / 67 |
| CoreMark and Dhrystone on the board | validated in both configurations |

Full report: [tests.md](tests.md).

## Getting Started

### Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| Verilator | 5.020 or later | RTL simulation |
| RISC-V GCC | 13.2 or later, `riscv-none-elf-*` or `riscv64-unknown-elf-*` | Test programs and firmware |
| Python | 3.10 or later | Memory images |
| Vivado | 2023.2 | FPGA builds |

`RISCV_TC=/path/to/toolchain/bin` selects a toolchain that is not on `PATH`.

### Build and test

```bash
./build.sh            # smoke test: ALU, multiply, custom instructions, bounds check
./build_edge.sh       # edge cases of the bounds check, custom instructions, divide
./run_directed.sh     # directed tests
./run_tests.sh        # all of the above, compared with tests/expected.txt
tests/compact.sh      # all of the above on the compact configuration
```

## Custom Instructions

Opcode custom-0 (`0x0B`), R-type format.

| funct3 | funct7 | Instruction | Operation |
| :--- | :--- | :--- | :--- |
| 0 | 0 | `BDOT` | rd = sum of four signed int8 products of rs1 and rs2 |
| 0 | 1 | `BSAT` | rd = rs1 + rs2, signed, saturated to 32 bits |
| 1 | 0 | `BSETBND` | base = rs1, length = rs2; rd = old base |
| 1 | 1 | `BCHKB` | rd = 1 if base ≤ rs1 < base + length, else 0 |
| 2 | any | `BRED` | rd = sum of the int8 lanes of rs1 selected by rs2[3:0] |
| 3 | any | `BMAC` | rd = rd + rs1 × rs2, low 32 bits |

Fault behaviour and timing: [docs/design-notes.md](docs/design-notes.md).

## Repository Layout

```
3-SIPP-ES/
├── rtl/
│   ├── three_sipp_fetch.sv     fetch, branch prediction
│   ├── three_sipp_div.sv       iterative divider
│   ├── three_sipp_alu.sv       RV32I ALU
│   ├── three_sipp_es_core.sv   pipeline, custom instructions, CSRs
│   └── three_sipp_es_soc.sv    minimal SoC wrapper (IMEM, DRAM, tohost)
├── shared/
│   ├── three_sipp_esr/rtl/     package, register file, CSR file, compressed-instruction
│   │                           expander, immediate generator
│   └── sw/                     linker script, bin2hex.py
├── tb/                         testbenches (tb_three_sipp_es)
├── programs/                   smoke and edge-case test programs (assembly)
├── tests/                      verdict checking helpers & expected.txt baseline
├── sw/directed/                directed test programs
├── verif/                      architecture tests, random tests
├── fpga/arty_bench/            benchmark design for the Arty A7-100T
└── docs/                       design notes, compact configuration
```

## Documentation

- [tests.md](tests.md): all tests and results
- [docs/design-notes.md](docs/design-notes.md): microarchitecture and instruction timing
- [docs/compact.md](docs/compact.md): compact configuration and its parameters
- [verif/README.md](verif/README.md): set-up of the reference tests
- [fpga/arty_bench/README.md](fpga/arty_bench/README.md): benchmark design for the Arty A7-100T

## License

Released under the [MIT License](LICENSE).
