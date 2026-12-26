# 3-SIPP-ES benchmarks on the Digilent Arty A7-100T

A minimal SoC (rising-edge block RAM, cycle counter, UART) around the core in this repository.

```bash
./bench.sh -f 60            # CoreMark: firmware, bitstream, program, capture the board's report
./bench.sh -b dhrystone     # Dhrystone 2.1

sw/build.sh coremark -n 10 -o build/cm.mem && ./sim.sh build/cm.mem    # same SoC in Verilator, no board
```

`bench.sh` needs Vivado and `riscv-none-elf-gcc` on `PATH` and the board on USB. It stops if timing is not met.
Clocks: 40 to 120 MHz in steps of 5. Results, including the board's own output, go to `results/`.

The CoreMark sources (`core_*.c`, `coremark.h`) are the unmodified EEMBC files; the build checks their MD5 sums.
Only `sw/coremark/port/` is ours. CoreMark is (c) EEMBC; see [LICENSE.md](sw/coremark/LICENSE.md).

No board results are published for the current RTL yet.
