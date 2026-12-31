# 3-SIPP-ES

**RV32IM core with a hardware bounds check on loads and stores**. Part of the OR5 core family.

[![CI](https://github.com/OR5-LABS/3-SIPP-ES/actions/workflows/ci.yml/badge.svg)](https://github.com/OR5-LABS/3-SIPP-ES/actions/workflows/ci.yml)

> **Status:** runs CoreMark and Dhrystone on an Arty A7-100T and passes 105 of 105 applicable RISC-V architecture tests; results are in [tests.md](../tests.md).

## Purpose

A small core whose loads and stores are checked against a base and a length held in the core (called the capability in the RTL), with a few saturating, dot-product and multiply-accumulate instructions.

| | |
|---|---|
| ISA | RV32IM + Zicsr + custom extensions |
| Specialty | Bounds check on every load and store. |
| License | MIT |

## Microarchitecture

- 3-stage in-order pipeline: F, X (decode, register read and execute), W; divides write back out of order.
- A result register (B) follows W and drives the register-file write, so an instruction retires one cycle after W. ALU results have no use delay (bypassed from W and B); loads and multiplies have one cycle; `BDOT` and `BMAC` finish in that register and have two cycles of use delay, except into the `rd` operand of a following `BMAC`.
- Branch predictor: 128-entry two-way BTB, 256-entry gshare, 8-entry return stack. A misprediction costs two cycles.
- Divider: two quotient bits per cycle after aligning the dividend, so small quotients finish early.
- `ECALL`, `EBREAK`, `MRET` and `WFI` need zero `rd` and `rs1` fields; other codes trap as illegal instructions.
- CSR instructions and `BSETBND` take three cycles in X; `BCHKB` has one cycle of use delay. `mie` and `mip` are read-only zero. Counters and trap CSRs are updated one cycle after the instruction leaves X; no instruction can observe the difference.
- The capability check compares `rs1 + imm` with both bounds in parallel with the address adder. A violation suppresses the access at once; the instruction is cancelled and the redirect to `TRAP_VECTOR` made one cycle later, so a capability fault costs one cycle more than another trap. `mepc`, `mcause` and `mtval` keep their values; the address of the access appears on the port `cap_fault_addr_o`.
- The bounds apply to loads and stores. Reset sets them to addresses `0x00000000` to `0xFFFFFFFE`; machine-mode software changes them with `BSETBND`.
- Misaligned loads, stores and jump targets trap.
- `COMPACT=1` builds a smaller version with the same instructions; see `compact.md`.

## Instruction timing

Default configuration. X is the execute stage.

| Instruction | Occupies X | Notes |
| :--- | :--- | :--- |
| **Integer ALU, shifts, LUI, AUIPC** | 1 cycle | result bypassed to the next instruction |
| **Branch, JAL, JALR predicted correctly** | 1 cycle | BTB, gshare counters, return stack; steers the fetch without a bubble |
| **Branch, JAL, JALR mispredicted; FENCE.I; trap; MRET** | 3 cycles | resolved in X, applied from a register: two bubbles |
| **Load, multiply** | 1 cycle | a dependent instruction right behind it waits one more cycle |
| **Store** | 1 cycle | address, data and byte enables leave X |
| **Divide, remainder** | 1 cycle to issue; the result is written up to 22 cycles later (design value) | two quotient bits per cycle, dividend aligned to the divisor first |
| **CSR access, BSETBND** | 3 cycles | waits for older instructions, reads, writes |
| **BDOT, BMAC** | 1 cycle | dependents wait two cycles; none for the `rd` operand of a following BMAC |
| **BSAT, BRED, BCHKB** | 1 cycle | dependents wait one cycle |

## Build and test

Requirements: Verilator 5, Python 3, and a RISC-V GCC. Scripts look for `riscv-none-elf-gcc` on `PATH`, or in the directory given by `RISCV_TC`. `riscv64-unknown-elf-gcc` (Ubuntu package `gcc-riscv64-unknown-elf`) is found under its own name too; the board firmware scripts need `riscv-none-elf-gcc`.

```bash
./run_tests.sh             # run every test and compare with tests/expected.txt
./run_tests.sh --baseline  # re-record the baseline after an intended change
```

`run_tests.sh` compares each script's exit code and PASS/FAIL verdict counts with the recorded baseline, because most testbenches end with `$finish` and exit 0 even on failure. Some tests include deliberate negative controls, so a baseline can contain expected FAIL lines.

## Vendored dependencies

- `shared/three_sipp_esr/rtl/` holds the units that this core shares with 3-SIPP-ESR: package, register file, CSR file, compressed-instruction expander and immediate generator.
- `shared/sw/` holds the linker script and `bin2hex.py`.

## The OR5 family

See [or5.org](https://or5.org) and the other OR5-LABS repositories. Each core has a distinct role; pick the one whose purpose matches your workload.

## License

MIT. See [LICENSE](../LICENSE).
