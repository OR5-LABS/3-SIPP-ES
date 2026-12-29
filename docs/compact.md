# Compact configuration

`three_sipp_es_core #(.COMPACT(1))` is a smaller version of the core with the same instructions,
custom instructions and interfaces. The default, `COMPACT=0`, is the full-speed core.
Part of the saving moves logic into DSP blocks: compact uses 8 of them, the default 4.

Synthesis and quick builds at commit `bf5b694`:

| | Default | Compact |
|---|---|---|
| Core LUTs, synthesis | 3,691 | **2,811** (-24%) |
| Core LUTs, quick place and route | - | **2,807** |
| Core flip-flops, synthesis | 1,545 | 1,271 |
| DSP blocks | 4 | 8 |
| Fmax, quick place and route, Arty A7-100T (-1) | 102.7 MHz | 110.4 MHz |
| Dhrystone, simulation | 1.719 DMIPS/MHz | 1.704 DMIPS/MHz |
| CoreMark, simulation | 3.734 CoreMark/MHz | 3.734 CoreMark/MHz |


## On the board

Arty A7-100T (-1), full-effort build of commit `acaa860`, timing met at 110 MHz (WNS +0.405 ns). Logs: [fpga/arty_bench/results/compact/](../fpga/arty_bench/results/compact/).

| | Default, 105 MHz | Compact, 110 MHz |
| :--- | :---: | :---: |
| Core LUTs / registers / DSP | 3,707 / 1,547 / 4 | **2,891** / 1,291 / 8 |
| CoreMark/MHz, `rv32im` | 3.735 | 3.735 (410.9 CoreMark) |
| DMIPS/MHz | 1.719 | 1.704 (187.4 DMIPS) |

It uses 4 more DSP blocks and a simpler divider. 

## What changes

`COMPACT=1` sets these parameters; each can also be set alone.

| Parameter | Default | Compact | Effect |
|---|---|---|---|
| `DOT_DSP` | 0 | 1 | The four int8 products of `BDOT` in DSP blocks. |
| `CHK_SHARE` | 0 | 1 | `BCHKB` uses the bounds check of the loads and stores. |
| `BTB_VRAM` | 0 | 1 | Valid and replacement bits of the BTB in LUTRAM instead of flip-flops. Reset does not clear them; they are empty after configuration. |
| `BTB_TAG` | 0 (all bits) | 10 | Partial tags. Code 128 KB apart can hit the wrong entry. |
| `BTB_TGT` | 0 (all bits) | 16 | Target bits stored; the rest come from the PC. A jump to another 128 KB block is mispredicted. |
| `DIV_ALIGN`, `DIV_STEP2` | 1, 1 | 0, 0 | Smaller divider: one quotient bit per cycle, only leading zeros of the dividend skipped. |

The predictor options only affect speed: every prediction is checked in execute, also on
instructions that are not jumps, so a false hit costs two cycles and nothing else. The benchmark
programs fit in 64 KB, so they do not show the cost of partial tags in larger programs.
An ASIC version of `BTB_VRAM=1` would need the memory initialised; the FPGA does this itself.

## Measured points

Synthesis only (Vivado 2023.2, `arty_top` at 100 MHz, LUTs of the core), scores from simulation
(Dhrystone 20,000 runs, CoreMark 10 iterations). "-" means not simulated.

| Setting | LUTs | Divider | DSP | DMIPS/MHz | CoreMark/MHz |
|---|---|---|---|---|---|
| Default | 3,691 | 434 | 4 | 1.719 | 3.734 |
| `BTB_VRAM=1` | 3,423 | 434 | 4 | - | - |
| `BTB_VRAM=1, BTB_TAG=10, BTB_TGT=16` | 3,334 | 434 | 4 | - | - |
| `DIV_ALIGN=0` | 3,584 | 361 | 4 | 1.714 | 3.734 |
| `DIV_STEP2=0` | 3,606 | 349 | 4 | 1.714 | 3.734 |
| `DIV_ALIGN=0, DIV_STEP2=0` | 3,498 | 275 | 4 | - | - |
| `CHK_SHARE=1` | 3,643 | 434 | 4 | - | - |
| `DOT_DSP=1` | 3,388 | 434 | 8 | - | - |
| **`COMPACT=1`** | **2,811** | 275 | 8 | 1.704 | 3.734 |
| `COMPACT=1, DIV_ALIGN=1` | 2,901 | 349 | 8 | 1.714 | 3.734 |
| `COMPACT=1, DIV_STEP2=1` | 2,897 | 361 | 8 | 1.714 | 3.734 |
| `COMPACT=1, DOT_DSP=0` | 3,102 | 275 | 4 | - | - |
| `COMPACT=1, BTB_BITS=6` (half the BTB) | - | - | - | 1.704 | 3.725 |

An earlier form of `DOT_DSP`, which also let the adders behind the products move into DSP blocks,
gave 2,737 LUTs in synthesis (9 DSP blocks) and 2,768 LUTs at 101.1 MHz in quick place and route.
It was dropped because its slowest path ran through those blocks.

## Checks

Default (`COMPACT=0`), at commit `bf5b694`: the synthesised netlist has the same registers, memories, DSP blocks and
outputs as commit `f42b572`, each fed by the same logic (6,117 cells, 1,782 end points compared,
0 different). 400,000 random instructions in lockstep and all repository tests pass.

Compact (`COMPACT=1`), in simulation, at commit `acaa860`:

- 12,000,000 random instructions in lockstep with an instruction-set model
- at commit `bf5b694` also 1 million with 2-bit tags and 6-bit targets, which makes false BTB hits frequent
- riscv-tests 64 of 67, the same three failures as the default (`ma_data`, `breakpoint` and
  `pmpaddr` need features this core does not have)
- certification tests (`verif/`) 105 of 105; all repository tests, with a new one for `BCHKB` at
  the edges of the capability

## Use

```bash
tests/compact.sh                                       # repository tests on the compact core
fpga/arty_bench/bench.sh -c -f 100                     # build and run on the Arty
VARGS=-GCOMPACT=1 fpga/arty_bench/sim.sh firmware.mem  # benchmark in simulation
```
