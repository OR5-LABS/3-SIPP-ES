# Brahmastra

**Family integration showcase core**. Part of the OR5 Labs AstraV core family.

[![CI](https://github.com/OR5-LABS/brahmastra/actions/workflows/ci.yml/badge.svg)](https://github.com/OR5-LABS/brahmastra/actions/workflows/ci.yml)

> **Status: research prototype.** It builds, passes its own self-checking simulations, and passes the official RISC-V `riscv-tests` rv32ui/rv32um/rv32mi suites it can run (see [Test status](#test-status) and [ISA test results](#isa-test-results)). It has not been through RISCOF architectural compliance testing, formal verification or silicon, and is not yet production-ready.

## Purpose

The family's integration showcase: one compact datapath that combines capabilities from several AstraV cores. For a product, pick the specialized core that matches the workload; Brahmastra demonstrates how they combine.

| | |
|---|---|
| ISA | RV32IM + Zicsr (machine mode only) + custom extensions |
| Specialty | Converging several family capabilities into one datapath. |
| License | MIT |

## Microarchitecture

- 3-stage in-order pipeline: IF, DE (decode, register read and execute), WB, with an out-of-order writeback tail.
- Machine-mode privileged state only: the M-mode CSRs (`mstatus`, `misa`, `mie`, `mtvec`, `mscratch`, `mepc`, `mcause`, `mtval`, `mip`, `mcycle`/`minstret` and their read-only `cycle`/`instret` aliases, `mvendorid`/`marchid`/`mimpid`/`mhartid`), traps to `mtvec` for `ECALL`, `EBREAK`, illegal instructions and misaligned data or fetch addresses, and `MRET`. No U/S mode, no PMP, no virtual memory, no interrupt sources.
- An in-core capability register (`BSETBND`/`BCHKB`) bounds every data access and raises a capability fault on its own dedicated trap vector, separate from the architectural traps above.
- Original control, hazard and capability logic; reuses only the family's stateless math leaf cells.

## Build and test

Requirements: Icarus Verilog 12, Python 3, and a RISC-V GCC. Scripts look for `riscv-none-elf-gcc` on `PATH`, or in the directory given by `RISCV_TC`. On Ubuntu, `gcc-riscv64-unknown-elf` works once aliased to the `riscv-none-elf-` prefix (see `.github/workflows/ci.yml`).

```bash
./run_tests.sh             # run every test and compare with tests/expected.txt
./run_tests.sh --baseline  # re-record the baseline after an intended change
./run_isa.sh               # official riscv-tests rv32ui / rv32um / rv32mi
```

`run_tests.sh` compares each script's exit code and PASS/FAIL verdict counts with the recorded baseline, because most testbenches end with `$finish` and exit 0 even on failure. Each test script also checks the testbench's own verdict itself (`tests/verdict.sh`), so a script exits non-zero when its testbench reports FAIL, TIMEOUT or no PASS verdict, or when the Verilog compile fails.

## Test status

Recorded in an Ubuntu 24.04 container (Icarus Verilog 12, GCC 13.2 for RISC-V) on 20 September 2026 with `./run_tests.sh`.

| Script | Exit | PASS lines | FAIL lines | Result |
|---|---|---|---|---|
| `build.sh` | 0 | 1 | 0 | Pass (baseline) |
| `build_edge.sh` | 0 | 1 | 0 | Pass (baseline) |
| `run_isa.sh` | 0 | 62 | 0 | Pass (baseline) |

## ISA test results

`./run_isa.sh` builds the official [riscv-tests](https://github.com/riscv-software-src/riscv-tests) sources vendored in `third_party/compliance/riscv-tests/` against the riscv-tests "p" environment adapted to this SoC (`third_party/compliance/env/`) and runs them on `tb/tb_brahmastra_isa.sv` driving the unmodified `brahmastra_core` + `brahmastra_soc`. A test passes when it writes 1 to the memory-mapped `tohost` register.

Run on 20 September 2026 in the container above: **62 passed, 0 failed, 4 skipped of 66.**

| Suite | Passed | Failed | Skipped |
|---|---|---|---|
| `rv32ui` | 40 | 0 | 2 |
| `rv32um` | 8 | 0 | 0 |
| `rv32mi` | 14 | 0 | 2 |

The script also runs a negative control: `rv32ui/add` with test 2's expected sum corrupted must be reported by the core as test 2 failing (`tohost` = 5). That proves the harness really executes the test bodies rather than jumping straight to the pass path.

Skipped tests, with the reason each cannot run here (they are reported as SKIP by the script, never dropped):

| Test | Reason |
|---|---|
| `rv32ui/fence_i` | Does not assemble for this core's ISA string (`rv32im_zicsr`): `fence.i` needs Zifencei, and the test also patches its own code, which `brahmastra_soc`'s IMEM cannot do — it has no data-side write port. |
| `rv32ui/ma_data` | Needs misaligned load/store in hardware or a trap-and-emulate handler. Brahmastra raises load/store-address-misaligned exceptions instead, which `rv32mi/ma_addr` and the `rv32mi` `*-misaligned` tests check. |
| `rv32mi/breakpoint` | Needs the Sdtrig debug triggers (`tselect`/`tdata1`/`tdata2`); Brahmastra implements no debug trigger module. |
| `rv32mi/pmpaddr` | Needs the PMP CSRs (`pmpcfg0`/`pmpaddr0`…); Brahmastra has no PMP. Its memory protection is the in-core capability register, covered by `build.sh` and `build_edge.sh`. |

## Known limitations

- Positioned as a showcase, not as a production-optimized design.
- Machine mode only: no U/S mode, no PMP, no virtual memory, and no interrupt controller or timer (`mip` reads 0, `time` is not implemented). The riscv-tests that require those are skipped, as listed above.
- No misaligned load/store support in hardware; a misaligned data access traps.
- Zifencei is not implemented and the SoC's IMEM has no data-side write port, so self-modifying code is not supported.
- The `mhpmcounter*`/`mcountinhibit` performance-monitor CSRs are not implemented (reading or writing them traps as an illegal instruction).
- No riscv-arch-test (RISCOF) results, riscv-formal proofs, coverage data, FPGA timing closure or ASIC results are published yet.

## Vendored dependencies

- Stateless datapath leaf cells from the AstraV-era Gandiva (ALU, multiply/divide, register file, immediate generator and related packages) are vendored in `shared/gandiva/rtl/`. They are an older snapshot and are **not** kept in sync with [OR5-LABS/gandiva](https://github.com/OR5-LABS/gandiva).
- Common test programs, linker script and `bin2hex.py` from the AstraV tree are vendored in `shared/sw/`.
- The official riscv-tests sources for the suites run here are vendored in `third_party/compliance/riscv-tests/` under their BSD license (`third_party/compliance/riscv-tests/LICENSE`). The "p" environment in `third_party/compliance/env/` follows riscv-test-env's `p/riscv_test.h`, adapted to this SoC; the adaptations are documented in the file header.

## Design notes

The original author notes are in [`docs/design-notes.md`](docs/design-notes.md). They have not been re-verified; where they disagree with this README, this README and the tests are authoritative.

## The AstraV family

See [or5.org](https://or5.org) and the other OR5-LABS repositories. Each core has a distinct role; pick the one whose purpose matches your workload.

## License

MIT. See [LICENSE](LICENSE).
