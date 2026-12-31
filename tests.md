# Test report: 3-SIPP-ES

## 1. Summary

- **Tested RTL:** commit `acaa860`; the RTL of the published version is identical in every line of code
- **Configurations:** default, and compact (`COMPACT=1`)
- **Tools:** Verilator 5.036, GCC 14.2.0, Sail RISC-V model 0.17.1, Yosys 0.72+120, Vivado 2023.2

| Test | What it checks | Amount | Result | Section |
| :--- | :--- | :--- | :--- | :--- |
| Repository regression | basic functions, by self-checking programs | 3 scripts × 2 configurations | all pass | [2](#2-repository-regression) |
| Architecture tests | ISA behaviour against the Sail model | 105 programs × 2 | 105 / 105 | [4](#4-risc-v-architecture-tests) |
| Random programs against an instruction-set model | every register, store and trap result | 25,000,000 instructions | 0 differences | [5](#5-random-programs-against-an-instruction-set-model) |
| Upstream `riscv-tests` | single instructions and machine mode | 67 programs × 2 | 64 / 67 | [6](#6-upstream-riscv-tests) |
| `riscv-formal` | instruction results, PC, registers, progress | 53 checks × 2, and 4 at depth 13 | all pass | [7](#7-formal-checks) |
| Proofs of compact units | equality with a reference | 2 units | proven | [7](#7-formal-checks) |
| Divider unit against C arithmetic | quotients and remainders of the compact divider | 4,000,676 divides | 0 wrong | [8](#8-special-tests) |
| All instruction codes | decoding | 2³⁰ + 49,152 codes | 0 errors | [9](#9-check-of-all-instruction-codes) |
| CoreMark and Dhrystone | the core on the FPGA | 4 runs | all validated | [11](#11-board) |
| Place and route | timing of the full design | 2 builds | timing met | [12](#12-fpga-implementation) |

## 2. Repository regression

`./run_tests.sh` runs every script and compares its exit code and its number of PASS and FAIL lines with [tests/expected.txt](tests/expected.txt). `tests/compact.sh` does the same with `COMPACT=1`.

| Script | What it checks | PASS lines | FAIL lines of negative controls | Default | Compact |
| :--- | :--- | :---: | :---: | :---: | :---: |
| `build.sh` | Smoke program: ALU, multiply, `BDOT`, `BSAT`, `BRED`, `BMAC`, bounds check with a refused store, registers of the SoC | 1 | 0 | pass | pass |
| `build_edge.sh` | Saturation limits, largest dot product, lane masks, loads at and beyond the bound, a refused load keeps its register, a read that waits for a divide | 1 | 0 | pass | pass |
| `run_directed.sh` | 10 directed programs | 10 | 0 | pass | pass |

## 3. Directed tests

Programs in [sw/directed/](sw/directed/), started by `run_directed.sh`. Each program checks itself and stores its verdict.

| Program | What it covers | Result |
| :--- | :--- | :--- |
| `bchkb_edges` | `BCHKB` at both edges of the bounds, with ranges at address 0 and up to 2³² | pass |
| `cap_bounds` | Loads and stores at both edges of the bounds, with positive and negative offsets and addresses that wrap at 2³² | pass |
| `csr_unknown` | Undefined CSRs trap on reads and writes; required CSRs read 0 | pass |
| `csr_warl` | `mstatus` keeps its implemented bits, `MPP` reads machine mode, `mie` reads 0 | pass |
| `mcycle_write` | `mcycle` and `mcycleh` can be written | pass |
| `minstret_long` | `minstret` counts every instruction, also next to a multiply or divide | pass |
| `minstret_write` | The next instruction reads the value written to `minstret` | pass |
| `undef_base` | Undefined load, store and `JALR` codes trap | pass |
| `undef_custom` | Undefined custom-0 codes trap | pass |
| `undef_system` | `ECALL`, `EBREAK`, `MRET`, `WFI` with a register field that is not zero trap | pass |

## 4. RISC-V architecture tests

Suite: `riscv-arch-test`, commit `ff048d2`. Reference: Sail RISC-V model 0.17.1. Compiler: GCC 15.2.0. Simulator: Verilator 5.036. The tests are chosen from the description of the core in [verif/act/mkconfig.py](verif/act/mkconfig.py) and check themselves.

| Group | Subject | Default | Compact |
| :--- | :--- | :--- | :--- |
| `priv/Exceptions` | exceptions and their CSRs | 4 / 4 | 4 / 4 |
| `priv/Interrupts` | interrupt CSRs | 12 / 12 | 12 / 12 |
| `priv/Sm` | machine-mode CSRs | 29 / 29 | 29 / 29 |
| `rv32i/I` | base instructions | 39 / 39 | 39 / 39 |
| `rv32i/M` | multiply and divide | 8 / 8 | 8 / 8 |
| `rv32i/Zicntr` | counters | 2 / 2 | 2 / 2 |
| `rv32i/Zicsr` | CSR instructions | 6 / 6 | 6 / 6 |
| `rv32i/Zifencei` | `FENCE.I` | 1 / 1 | 1 / 1 |
| `rv32i/Zmmul` | multiply | 4 / 4 | 4 / 4 |
| **Total** |  | **105 / 105** | **105 / 105** |

## 5. Random programs against an instruction-set model

Each program runs on the RTL and on an independently written instruction-set model at the same time. The bench compares the address and the destination register of every instruction and every stored word, and handles divides that complete out of order.

The generator makes straight code, forward branches, loops, calls and returns, indirect jumps, self-modified code with `FENCE.I`, divides next to dependent and independent instructions, traps, CSR accesses, misaligned accesses, undefined codes, all custom instructions, and blocks that narrow the bounds, probe their edges and restore them.

| Run | Configuration | Seeds | Instructions | Traps | Clock cycles | Differences |
| :--- | :--- | :--- | ---: | ---: | ---: | ---: |
| Random programs | default | 700000–700399, 700500–700899 | 12,000,000 | 289,787 | 17,938,601 | 0 |
| Random programs | compact | 800000–800399, 800500–800899 | 12,000,000 | 289,467 | 19,689,146 | 0 |
| 2-bit tags in the target buffer | compact | 900000–900099 | 1,000,000 | 24,622 | 2,370,788 | 0 |
| **Total** |  |  | **25,000,000** |  |  | **0** |

The 2-bit tags make false predictor hits frequent.

## 6. Upstream riscv-tests

`riscv-tests`, commit `d11abcf`, GCC 14.2.0. Both configurations give the same result.

| Group | Subject | Result |
| :--- | :--- | :--- |
| `rv32ui` | base instructions, `FENCE.I`, misaligned accesses | 42 / 43 |
| `rv32um` | multiply and divide | 8 / 8 |
| `rv32mi` | machine mode | 14 / 16 |
| **Total** |  | **64 / 67** |

`rv32ui/ma_data` expects misaligned accesses to complete; they trap on this core. `rv32mi/breakpoint` tests trigger CSRs and `rv32mi/pmpaddr` tests physical memory protection, optional units outside this configuration.

## 7. Formal checks

`riscv-formal`, commit `c992aa6`, Yosys 0.72+120, solver boolector. The checks are bounded: no counterexample exists within the stated depth from reset, for any program and any memory contents. Multiply and divide use the alternative operations of `riscv-formal`. An instruction check applies to instructions that pass the bounds check; bounds faults of earlier instructions are included. The trace is built from internal signals, with divides reported as they retire.

| Group | Checks | Property | Depth, cycles | Default | Compact |
| :--- | :--- | :--- | :--- | :--- | :--- |
| Consistency | 7 | `causal`: a register is read after it was written; `cover`: the harness reaches retirements; `ill`: an illegal code traps; `pc_bwd`: the PC agrees with the previous instruction; `pc_fwd`: the PC agrees with the next instruction; `reg`: a register reads the last written value; `unique`: no instruction retires twice | 10 | pass | pass |
| RV32I instructions | 37 | `add`, `addi`, `and`, `andi`, `auipc`, `beq`, `bge`, `bgeu`, `blt`, `bltu`, `bne`, `jal`, `jalr`, `lb`, `lbu`, `lh`, `lhu`, `lui`, `lw`, `or`, `ori`, `sb`, `sh`, `sll`, `slli`, `slt`, `slti`, `sltiu`, `sltu`, `sra`, `srai`, `srl`, `srli`, `sub`, `sw`, `xor`, `xori` | 10 | pass | pass |
| RV32M instructions | 8 | `div`, `divu`, `mul`, `mulh`, `mulhsu`, `mulhu`, `rem`, `remu` | 10; compact divides also 13 | pass | pass |
| `liveness` | 1 | every instruction retires | 24 | pass | pass |

Total: 53 of 53 in each configuration, and 4 of 4 divide checks at depth 13 in the compact one.

Units of the compact configuration, proven for any number of cycles by k-induction:

| Unit | Property | Result |
| :--- | :--- | :--- |
| Shared bounds check | `BCHKB` and the check of every load and store equal the reference | proven |
| Dot products in DSP blocks | the products of `BDOT` equal the reference | proven |

## 8. Special tests

**Divider.** 4,000,676 divides of the compact divider unit compared with C arithmetic in simulation: 0 wrong.

**Default configuration and the compact option.** The synthesised netlist of the default configuration at `bf5b694`, which added `COMPACT`, was compared with the netlist before it (`f42b572`): 1,782 end points, 0 different.

## 9. Check of all instruction codes

Every 32-bit code (2³⁰) and every 16-bit code (49,152) goes through the decode logic of the core. The result is compared with a table made from `riscv-opcodes`, which was itself compared with Spike.

| Codes | Result |
| :--- | :--- |
| Undefined codes that execute | 0 |
| Defined codes that trap | 0 |
| 16-bit codes | all trap |

## 10. Test bench quality

Planted bugs, one at a time in a copy of the RTL, and negative controls. A test counts only if it reports them.

| Planted bug or control | Found by |
| :--- | :--- |
| `ECALL`, `EBREAK`, `MRET`, `WFI` with register fields execute | random programs (seed 1, instruction 402); `undef_system` |
| A misaligned store reports the cause of a load (RTL `26d79f6`) | architecture tests (104 of 105) |
| A misaligned jump target is accepted (RTL `26d79f6`) | architecture tests (104 of 105) |
| Upper bound dropped from the check, compact | formal proof of the unit |
| Wrong operand of a dot product, compact | formal proof of the unit |

## 11. Board

Digilent Arty A7-100T, both configurations. The program is part of the bitstream; the board prints its own report on the UART. The cycle counter of the SoC gives the time.

| Configuration | Benchmark | Clock | Run | Cycles | Time | Per MHz | Score | Check |
| :--- | :--- | :---: | ---: | ---: | ---: | :---: | ---: | :--- |
| Default | CoreMark, `rv32im` | 105 MHz | 5,250 iterations | 1,405,494,200 | 13.4 s | 3.735 | 392.2 CoreMark | CRCs right |
| Default | Dhrystone 2.1 | 105 MHz | 1,000,000 runs | 331,000,087 | 3.2 s | 1.719 | 180.5 DMIPS | final values right |
| Compact | CoreMark, `rv32im` | 110 MHz | 5,500 iterations | 1,472,423,714 | 13.4 s | 3.735 | 410.9 CoreMark | CRCs right |
| Compact | Dhrystone 2.1 | 110 MHz | 1,000,000 runs | 334,000,087 | 3.0 s | 1.704 | 187.4 DMIPS | final values right |

CoreMark prints "Correct operation validated" after comparing the CRCs of its list, matrix and state parts (`0xe714`, `0x1fd7`, `0x8e3a`). Dhrystone compares its final variables. The CoreMark sources are the unmodified EEMBC files, checked by MD5.

Compiler: GCC 14.2.0, `-mabi=ilp32`.

- CoreMark: `-O3 -funroll-all-loops -finline-limit=10000 --param max-inline-insns-auto=200 -mbranch-cost=1 -fno-code-hoisting -fno-if-conversion2`
- Dhrystone: `-O3 -fno-inline -mbranch-cost=1 -fno-code-hoisting -fno-if-conversion2`, `rv32im`

The same programs in simulation, 40 iterations and 20,000 runs: 3.734 CoreMark/MHz and 1.719 DMIPS/MHz (default), 3.734 and 1.704 (compact).

## 12. FPGA implementation

AMD Vivado 2023.2, `xc7a100tcsg324-1`, full build of the benchmark design at RTL commit `acaa860`. All timing constraints are met.

| Configuration | Part | LUTs | of these logic | of these memory | Registers | DSP blocks | Block RAM (36 Kb) | Clock | Slack, setup / hold |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| Default | core | 3,707 | 3,447 | 260 | 1,547 | 4 | 0 | 105 MHz | +0.403 / +0.044 ns |
| Default | core and benchmark SoC | 3,762 | 3,502 | 260 | 1,682 | 4 | 24 |  |  |
| Compact | core | 2,891 | 2,710 | 181 | 1,291 | 8 | 0 | 110 MHz | +0.405 / +0.028 ns |
| Compact | core and benchmark SoC | 2,947 | 2,766 | 181 | 1,426 | 8 | 24 |  |  |

## 13. Tool versions

| Round | Verilator | GCC | Scope | Result |
| :--- | :--- | :--- | :--- | :--- |
| Main | 5.036 | 14.2.0 (architecture tests: 15.2.0) | all other tests of this report | as listed |
| Versions of the GitHub workflow | 5.020 | 13.2 | repository regression, default configuration, commit `41bd99e` | 3 / 3 scripts |

## 14. Errors found and fixed

| Error | Found or shown by | Fixed in |
| :--- | :--- | :--- |
| A refused load wrote its destination register | `build_edge.sh` | `3ba84d9` |
| The instruction that writes `minstret` counted itself | `riscv-tests` (`rv32mi/instret_overflow`) | `3ba84d9` |
| Count of `minstret` next to multiplies and divides; undefined load, store, `JALR` and custom codes | random programs; directed tests added | `4eb2428` |
| `ECALL`, `EBREAK`, `MRET`, `WFI` with register fields executed | random programs, `undef_system` | `acaa860` |

## 15. Reproducing the results

```bash
./run_tests.sh                                  # repository regression
tests/compact.sh                                # the same on the compact configuration
fpga/arty_bench/bench.sh -f 105                 # CoreMark: build, program, run (Vivado, board)
fpga/arty_bench/bench.sh -f 110 -c              # the same for the compact configuration
fpga/arty_bench/bench.sh -b dhrystone -f 105    # Dhrystone
```

Architecture tests: [verif/README.md](verif/README.md). `riscv-tests` and `riscv-formal` come from their own repositories at the commits named above; the `riscv-formal` harness is in the 5-SIPP-ESR repository, `verif/formal`.
