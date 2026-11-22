# Test Results

Full pass/fail results for all verification suites. Recorded against **Verilator 5.020** and **RISC-V GCC 13.2**. The regression output is also captured in `tests/expected.txt` and checked by `./run_tests.sh`.

---

## Simulation & RTL Tests

| Test | What it checks | Result |
| :--- | :--- | :---: |
| `build.sh` | Smoke program: basic arithmetic, multiplier, divider, capability registers (`BSETBND`/`BCHKB`), CSR reads/writes | **PASS** |
| `build_edge.sh` | Capability edge cases: out-of-bound load/store capability faults trapped to dedicated trap vector | **PASS** |
| `run_isa.sh` | Official riscv-tests ISA suites for RV32IM+Zicsr, plus negative-control defect detection | **62/66 PASS (4 skipped)** |

---

## RISC-V Architectural Compliance (ISA Suites)

Run with `make isa` or `./run_isa.sh`. Uses the official upstream `riscv-tests` sources adapted to the 3-SIPP-ES memory map (`tohost` at `0x2000_0000`).

| Suite | Scope | Tests | Result |
| :--- | :--- | :---: | :---: |
| **rv32ui** | Base integer instruction suite | 42 | **40/42 PASS** (2 skipped) |
| **rv32um** | Hardware multiplication & division suite | 8 | **8/8 PASS** |
| **rv32mi** | Machine-mode privileged and CSR suite | 16 | **14/16 PASS** (2 skipped) |
| **Total** | | **66** | **62 PASS, 4 SKIPPED (0 FAIL)** |

### Skipped Tests & Architectural Reasons

| Test | Architectural Reason |
| :--- | :--- |
| `rv32ui/fence_i` | Self-modifying code requires writable instruction memory and `Zifencei`; 3-SIPP-ES has separate IMEM/DRAM ports |
| `rv32ui/ma_data` | Misaligned data loads/stores raise architectural exceptions in 3-SIPP-ES rather than trap-and-emulate |
| `rv32mi/breakpoint` | Requires `Sdtrig` debug triggers (`tselect`/`tdata1`/`tdata2`); 3-SIPP-ES implements no debug triggers |
| `rv32mi/pmpaddr` | Requires PMP CSRs; 3-SIPP-ES uses in-core capability bounds registers instead of PMP |

### Negative Control Verification

`run_isa.sh` executes a negative control using a corrupted `rv32ui/add` test:
- Injected defect: test 2 expected sum corrupted (`0 + 0 = 1`).
- Verification: core correctly halts and reports `tohost = 0x00000005` (`(2 << 1) | 1`), proving the harness validates actual test execution.

---

## Benchmark Results

Measured in Verilator simulation at a 100 MHz equivalent clock.

### CoreMark

| Metric | Value |
| :--- | :--- |
| Iterations run | 10 |
| Cycles per iteration | 372,523 |
| Iterations/sec (at 100 MHz) | 268 |
| **CoreMark/MHz** | **2.68** |

### Dhrystone 2.1

| Metric | Value |
| :--- | :--- |
| Iterations run | 1,000 |
| Cycles per iteration | 399 |
| Dhrystones/sec (at 50 MHz) | 132,613 |
| DMIPS (at 50 MHz) | 75.48 |
| **DMIPS/MHz** | **1.509** |
