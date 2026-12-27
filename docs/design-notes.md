<p align="center"><a href="https://or5.org"><img src="assets/or5-logo.png" alt="OR5 Labs" width="120"></a></p>

# 3-SIPP-ES

**Family integration showcase core**. Part of the OR5 Labs OR5 core family.

[![CI](https://github.com/OR5-LABS/three_sipp_es/actions/workflows/ci.yml/badge.svg)](https://github.com/OR5-LABS/three_sipp_es/actions/workflows/ci.yml)

> **Status: research prototype.** It builds and passes its own self-checking simulations (see [Test status](#test-status)). `riscv-tests` and random co-simulation results for the current RTL, and `riscv-arch-test` v2.7.4 results for the previous RTL, are in [tests.md](../tests.md). There is no formal verification and no silicon; it is not production-ready.

## Purpose

The family's integration showcase: one compact datapath that combines capabilities from several OR5 cores. For a product, pick the specialised core that matches the workload; 3-SIPP-ES demonstrates how they combine.

| | |
|---|---|
| ISA | RV32IM + Zicsr + custom extensions |
| Specialty | Converging several family capabilities into one datapath. |
| License | MIT |

## Microarchitecture

- 3-stage in-order pipeline: F, X (decode, register read and execute), W; divides write back out of order.
- A result register (B) follows W and drives the register-file write, so an instruction retires one cycle after W. ALU results have no use delay (bypassed from W and B); loads and multiplies have one cycle; `BDOT` and `BMAC` finish in that register and have two cycles of use delay, except into the `rd` operand of a following `BMAC`.
- Branch predictor: 128-entry two-way BTB, 256-entry gshare, 8-entry return stack. A misprediction costs two cycles.
- Divider: two quotient bits per cycle after aligning the dividend, so small quotients finish early.
- CSR instructions and `BSETBND` take three cycles in X; `BCHKB` has one cycle of use delay. `mie` and `mip` are read-only zero (no interrupt inputs). Counters and trap CSRs are updated one cycle after the instruction leaves X; no instruction can observe the difference.
- The capability check compares `rs1 + imm` with both bounds in parallel with the address adder. A violation suppresses the access at once; the instruction is cancelled and the redirect to `TRAP_VECTOR` made one cycle later, so a capability fault costs one cycle more than another trap.
- Original control, hazard and capability logic; reuses only the family's stateless math leaf cells.

## Build and test

Requirements: Verilator 5, Python 3, and a RISC-V GCC. Scripts look for `riscv-none-elf-gcc` on `PATH`, or in the directory given by `RISCV_TC`. On Ubuntu, `gcc-riscv64-unknown-elf` works once aliased to the `riscv-none-elf-` prefix (see `.github/workflows/ci.yml`).

```bash
./run_tests.sh             # run every test and compare with tests/expected.txt
./run_tests.sh --baseline  # re-record the baseline after an intended change
```

`run_tests.sh` compares each script's exit code and PASS/FAIL verdict counts with the recorded baseline, because most testbenches end with `$finish` and exit 0 even on failure. Some tests include deliberate negative controls, so a baseline can contain expected FAIL lines.

## Test status

Expected results, checked by `run_tests.sh` (FAIL lines are deliberate negative controls):

| Script | Exit | PASS lines | FAIL lines |
|---|---|---|---|
| `build.sh` | 0 | 1 | 0 |
| `build_edge.sh` | 0 | 1 | 0 |
| `run_directed.sh` | 0 | 8 | 0 |

## Known limitations

- Positioned as a showcase, not as a production-optimised design.
- riscv-arch-test v2.7.4 results are in `tests.md`. No riscv-formal proofs, coverage data or ASIC results are published yet.

## Vendored dependencies

- Stateless datapath leaf cells from the OR5-era Three-SIPP-ESR (ALU, multiply/divide, register file, immediate generator and related packages) are vendored in `shared/three_sipp_esr/rtl/`. They are an older snapshot and are **not** kept in sync with [OR5-LABS/three_sipp_esr](https://github.com/OR5-LABS/three_sipp_esr).
- Common test programs, linker script and `bin2hex.py` from the OR5 tree are vendored in `shared/sw/`.

## The OR5 family

See [or5.org](https://or5.org) and the other OR5-LABS repositories. Each core has a distinct role; pick the one whose purpose matches your workload.

## License

MIT. See [LICENSE](LICENSE).
