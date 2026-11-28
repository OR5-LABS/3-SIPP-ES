# 3-SIPP-ES architecture tests

Runs the official RISC-V Architecture Test suite (riscv-arch-test 2.7.4, legacy
framework with in-repo reference signatures) on the RV32IM + Zicsr core.

    ./build.sh arch        # or: make arch

The suite is cloned on demand (`git clone --branch 2.7.4`) into the gitignored
`arch-test/riscv-arch-test`; a local checkout can be linked there instead. The
suite, its references and the signature compare are used unmodified. Only the
files in `target/` (model_test.h, link.ld, entry.S), the runner and
`tb/tb_three_sipp_es_arch.sv` are core-specific. The testbench instantiates
`three_sipp_es_core` with one unified 2 MB RAM at address 0 (reset PC 0) and a
tohost register at 0x2000_0000; on the tohost write it dumps the signature.

Suites run: I, M, privilege, Zifencei.

Not run:
- C: the core has no compressed-instruction support.
- F, D, K: not implemented.
- A, B/Zb*: riscv-arch-test 2.7.4 has no such suite (not covered by this suite version).

Excluded tests (reported as skipped by the runner):
- privilege: misalign-beq/bge/bgeu/blt/bltu/bne-01, misalign-jal-01,
  misalign2-jalr-01. The reference_output files encode the C-extension case
  (a 2-byte-aligned branch target does not trap). Without C the target traps
  with mcause 0 (instruction address misaligned); the recorded trap signature
  shows exactly that. Upstream ships no reference for the non-C case.

Misaligned loads and stores trap in this core, so the upstream trap-based
expectations (misalign-l*/s*) are used unchanged.
