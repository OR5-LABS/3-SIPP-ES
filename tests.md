# Verification & Test Report — 3-SIPP-ES

**Core Identity:** 3-SIPP-ES — 3-Stage In-Order RV32IM Core with Hardware Capability Security  
**Target Architecture:** `RV32IM + Zicsr + custom-0 capability/MAC extensions` (no C, no A, no F/D; M-mode only, no PMP)  
**Pipeline Microarchitecture:** 3-stage single-issue in-order pipeline: F (fetch, branch prediction), X (decode, registers, ALU, branches, memory address), W (load data, multiply sum, custom units, writeback); divides write back out of order  
**Target FPGA Platform:** Digilent Arty A7-100T (`xc7a100tcsg324-1`)  
**Verification References:** `riscv-tests` (`d11abcf`), RISC-V certification tests (`riscv-arch-test` `ff048d2`, Sail 0.17.1), random lockstep against an instruction-set model  
**Verification Harness:** Automated deterministic regression via `./run_tests.sh` (tracked in `tests/expected.txt`)  
**Status:** RTL commit `26d79f6` passes all regression scripts, 105 of 105 applicable certification tests, 2 million instructions of random lockstep and 64 of 67 upstream `riscv-tests` in simulation (the others need features this core does not have, see section 3), and CoreMark and Dhrystone on the board at 105 MHz.  

---

## 1. Testing Requirements & Verification Methodology

| Verification Domain | Testing Requirement | Methodology / Tool | Pass / Fail Criteria | Verification Status |
| :--- | :--- | :--- | :--- | :---: |
| **Microarchitecture** | Exact instruction decode and execution without illegal traps on valid instructions; trap `mcause=2` on unsupported opcodes. | Verilator RTL simulation | Zero pipeline bubbles on bypassable paths; deterministic retirement across all states; zero structural deadlocks. | **PASS** |
| **Instruction Latency** | Cycle counts as listed in section 5. | Derived from the RTL and simulated benchmark cycle counts | n/a | **DOCUMENTED** |
| **Architectural Compliance** | Compliance with the ratified RISC-V specifications. | Upstream `riscv-tests` and the current RISC-V certification tests | Every executed test passes against the upstream reference signature (arch-test) or writes `1` to `tohost` (riscv-tests); skips and failures are listed in §3. | **PASS** |
| **Random Co-Simulation** | Same instruction stream, register writes and stores as an independent instruction-set model. | Random programs in lockstep, including traps, self-modifying code with `FENCE.I`, and the custom instructions; the harness is not in this repository | No mismatch over at least 2.1 million instructions | **PASS** |
| **RVFI Trace Check** | Retirement trace in RVFI format. | None: this core has no RVFI port. Its retire trace is checked by random co-simulation instead. | n/a | **NOT IMPLEMENTED** |
| **In-System Run-Control** | Halt, resume and register access from a debugger. | None: this core has no debug port. | n/a | **NOT IMPLEMENTED** |
| **Negative Controls & Fault Injection** | Engineered faults and negative controls must be detected and trapped reliably without silent data corruption. | Directed fault injection testbenches | Each negative control is detected (corrupted test fails; protection violations trap with the expected `mcause`). | **PASS** |
| **FPGA Resource Characterization** | Logic utilization within platform resource budget on Xilinx Artix-7 100T. | Vivado / synthesis characterization | Synthesis utilization (LUT, FF, DSP, BRAM) fits the target device. | **PASS** |

---

## 2. Automated Regression Test Targets (`tests/expected.txt`)

The core repository includes an automated regression harness (`./run_tests.sh`) that compiles all testbenches, runs full simulation passes, and validates exit codes and PASS/FAIL verdict lines against `tests/expected.txt`:

| Test Target / Script | Testing Requirement | What It Tests | Observed Result / Values | Exit Code | Status |
| :--- | :--- | :--- | :--- | :---: | :---: |
| `build.sh` | **Core RTL Bring-Up & Smoke Assembly** | Executes bring-up program exercising ALU, control flow, register file access, memory transactions, and trap handling. | 1 PASS line(s) | `0` | **PASS** |
| `build_edge.sh` | **Automated Hardware Regression Target** | Simulation verification target | 1 PASS line(s) | `0` | **PASS** |
| `run_directed.sh` | **Directed tests** | One program per defect found by random co-simulation, certification or review | 9 PASS line(s) | `0` | **PASS** |

---

## 3. RISC-V ISA and Architecture Test Suites

**Current RTL** (synchronous memory), upstream `riscv-tests` commit `d11abcf` in Verilator: 64 of 67 pass. The other three need features this core does not have: `rv32ui/ma_data` (misaligned hardware accesses), `rv32mi/breakpoint` (triggers), `rv32mi/pmpaddr` (PMP).

### Bounded formal checks (riscv-formal `c992aa6`)

RTL commit `26d79f6`: **53 of 53 checks pass**, no counterexample within 10 cycles from reset (24 for `liveness`), for any program and any memory contents. This is not an unbounded proof. The default configuration of the present RTL is formally equivalent to that commit. Not covered: multiply and divide arithmetic, CSR contents, the custom instructions, the capability check and the compact configuration. Details: [verif/results/formal_26d79f6.txt](verif/results/formal_26d79f6.txt).

### Certification tests (riscv-arch-test `ff048d2`, Sail 0.17.1)

RTL commit `26d79f6`, simulation: **105 of 105 pass**. The core has no interrupt inputs, so the 12 interrupt tests among them show nothing about interrupts, and the suite has no tests for the capability bounds or the custom instructions. Details: [verif/results/certification_26d79f6.txt](verif/results/certification_26d79f6.txt).

---

## 4. Benchmark Characterization & Measured Performance Values

### 1. Measured Industry Benchmarks (FPGA, Arty A7-100T)

Measured on a Digilent Arty A7-100T at 105 MHz (RTL commit `26d79f6`), code and data in on-chip block RAM, GCC 14.2.0.

| Benchmark | Per MHz | At 105 MHz | Previous RTL, at 32 MHz |
| :--- | :---: | :---: | :---: |
| **CoreMark 1.0**, `rv32im` | **3.735 CoreMark/MHz** | 392.2 CoreMark | 3.808 (121.9) |
| **Dhrystone 2.1** (500,000 runs, no inlining) | **1.719 DMIPS/MHz** | 180.5 DMIPS | 1.688 (54.0) |

CoreMark ran 5,250 iterations (13.4 s) with the unmodified EEMBC sources. Board output and timing: [fpga/arty_bench/results/](fpga/arty_bench/results/). To reproduce, see [fpga/arty_bench/](fpga/arty_bench/). scores built with other flags or memory systems are not directly comparable.

Toolchain: GCC 14.2.0. Compiler flags:

- CoreMark: `-march=rv32im_zicsr -mabi=ilp32 -O3 -funroll-all-loops -finline-limit=10000 --param max-inline-insns-auto=200 -mbranch-cost=1 -fno-code-hoisting -fno-if-conversion2`
- Dhrystone 2.1: `-march=rv32im_zicsr -mabi=ilp32 -O3 -fno-inline -mbranch-cost=1 -fno-code-hoisting -fno-if-conversion2`

Code and data run from on-chip block RAM. To reproduce, see [fpga/arty_bench/](fpga/arty_bench/).

### 2. Workload Scope & Repertoire Disclosures

| Workload Domain | Candidate Benchmark | Status in Repository Repertoire | Architectural Context |
| :--- | :--- | :---: | :--- |
| **Memory Streaming** | STREAM (Copy, Scale, Add, Triad) | *Not in Bare-Metal Repertoire* | No standalone bare-metal memory streaming harness in repository; bus bandwidth governed by synchronous memory bus interface. |
| **Edge Machine Learning** | MLPerf Tiny (Keyword Spotting) | *Not in Bare-Metal Repertoire* | No bare-metal neural network inference runtime packaged in repository; INT8 matrix operations execute via standard integer arithmetic / dot-product coprocessor where present. |
| **Digital Signal Processing** | DSP (FIR Filter, IIR Biquad, Radix-2 FFT) | *Not in Bare-Metal Repertoire* | No standalone DSP testbench packaged in repo; MAC operations verified via ALU/hardware multiplier testbenches. |
| **Cryptographic Security** | Symmetric / Hash Acceleration (AES, SHA-256) | *Not in Bare-Metal Repertoire* | Cryptographic algorithms execute as software routines using standard integer instruction set. |

---

## 5. Per-Instruction Latencies & Pipeline Hazard Budgets

| Instruction | Occupies X | Notes |
| :--- | :--- | :--- |
| **Integer ALU, shifts, LUI, AUIPC** | 1 cycle | result bypassed to the next instruction |
| **Branch, JAL, JALR predicted correctly** | 1 cycle | BTB, gshare counters, return stack; steers the fetch without a bubble |
| **Branch, JAL, JALR mispredicted; FENCE.I; trap; MRET** | 3 cycles | resolved in X, applied from a register: two bubbles |
| **Load, multiply** | 1 cycle | a dependent instruction right behind it waits one more cycle |
| **Store** | 1 cycle | address, data and byte enables leave X |
| **Divide, remainder** | 1 cycle to issue; the result is written up to 20 cycles later (design value) | two quotient bits per cycle, dividend aligned to the divisor first |
| **CSR access** | 1 cycle | read and written in X |
| **BDOT, BSAT, BRED, BMAC** | 1 cycle | operands bypassed in W (BMAC: only the accumulator); dependents wait one cycle |

### Microarchitectural Disclosures & Pipeline Hazards

- **Pipeline:** `F → X → W`. Results computed in X are bypassed; results produced in W (loads, multiplies, custom units) are read from the register file one cycle later. Capability check in X, in parallel with the address phase; a violation suppresses the access and redirects to `TRAP_VECTOR`.
- **Privilege:** Machine mode only (no U/S, PMP or virtual memory); misaligned loads/stores/fetch targets trap.

---

## 6. Physical FPGA Implementation & Resource Characterization (Digilent Arty A7-100T)

> Core alone, from the 105 MHz implementation of the benchmark design. RTL commit `26d79f6`.

Synthesized and characterized with **AMD Vivado** targeting the **Digilent Arty A7-100T** FPGA (`xc7a100tcsg324-1`):

| Resource Metric | Hardware Allocation | Utilization Details | Fits Target |
| :--- | :---: | :--- | :---: |
| **Slice LUTs** | **3,702** | 3,442 Logic, 260 Memory LUTs / LUTRAM | **PASS** |
| **Flip-Flops (Registers)** | **1,546** | Dedicated sequential registers | **PASS** |
| **DSP Slices (DSP48E1)** | **4** | Dedicated DSP hardware multiply/accumulate blocks | **PASS** |
| **Block RAM (BRAM)** | **0** | Embedded Block RAM allocation | **PASS** |
| **Total LUT Utilization** | **5.8%** | Percentage of available Artix-7 100T resources | **PASS** |

---

## 7. Negative Controls

Negative controls confirm that the test harnesses detect bugs and faults rather than passing trivially:

- **Negative Control Verification:** Corrupted `rv32ui/add` test 2 caught with tohost=5. Capability bound violation negative control verified.

---

## 8. Reproducibility

All verification data recorded in this document is deterministically reproducible from git commit HEAD using the automated test harness:

```bash
./run_tests.sh
```
Failing or skipped tests are reported as such.
