#!/usr/bin/env bash
# run_isa.sh -- build & run the OFFICIAL riscv-tests suites for the ISA
# 3-SIPP-ES implements (RV32IM + Zicsr): rv32ui, rv32um and rv32mi.
#
# The tests are built against the riscv-tests "p" environment adapted to the
# 3-SIPP-ES SoC (third_party/compliance/env: image linked at the DRAM base
# 0x8000_0000, result written to the memory-mapped tohost register at
# 0x2000_0000) and run on tb/tb_three_sipp_es_isa.sv driving the unmodified
# three_sipp_es_core + three_sipp_es_soc under Verilator. PASS = a tohost write of 1.
#
# Tests that cannot run on this core are listed in SKIP below with the reason
# and reported as SKIP -- never dropped silently.
#
# Usage: ./run_isa.sh [suite ...]      (default: rv32ui rv32um rv32mi)
# Exits non-zero if any test fails to build, does not PASS, or if the negative
# control does not behave as designed.
set -uo pipefail
cd "$(dirname "$0")"
. tests/verdict.sh

# Standard toolchain paths
if [[ -d "/opt/riscv/bin" && ":$PATH:" != *":/opt/riscv/bin:"* ]]; then
  export PATH="/opt/riscv/bin:$PATH"
fi

find_gcc() {
  local pfx
  for pfx in "${RISCV_TC:+$RISCV_TC/}riscv-none-elf" "${RISCV_TC:+$RISCV_TC/}riscv32-unknown-elf" "${RISCV_TC:+$RISCV_TC/}riscv64-unknown-elf" riscv-none-elf riscv32-unknown-elf riscv64-unknown-elf riscv64-elf; do
    if command -v "$pfx-gcc" > /dev/null 2>&1; then echo "$pfx"; return 0; fi
  done
  return 1
}
TCP=$(find_gcc) || { echo "ERROR: no RISC-V GCC found (set RISCV_TC)"; exit 1; }
GCC="${GCC:-$TCP-gcc}"
OBJCOPY="${OBJCOPY:-$TCP-objcopy}"
VERILATOR="${VERILATOR:-verilator --binary --timing -Wno-fatal -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN -j 4}"

G=shared/three_sipp_esr/rtl
R=rtl
CELLS=(
  "$G/three_sipp_esr_pkg.sv"
  "$G/three_sipp_esr_alu.sv"
  "$G/three_sipp_esr_muldiv.sv"
  "$G/three_sipp_esr_immgen.sv"
)
CORE=( "$R/three_sipp_es_core.sv" "$R/three_sipp_es_soc.sv" )

CMP=third_party/compliance; ENV=$CMP/env
MARCH=rv32im_zicsr
SUITES="${*:-rv32ui rv32um rv32mi}"
OUT=build/isa
mkdir -p $OUT sim

# suite/test -> the reason it cannot run here (reported as SKIP, never dropped).
declare -A SKIP=(
  [rv32ui/fence_i]="does not assemble for this core's ISA string (rv32im_zicsr): fence.i needs Zifencei, and the test also patches its own code, which three_sipp_es_soc's IMEM cannot do -- it has no data-side write port"
  [rv32ui/ma_data]="needs misaligned load/store in hardware or a trap-and-emulate handler; 3-SIPP-ES raises load/store-address-misaligned exceptions instead, as rv32mi/ma_addr and the rv32mi *-misaligned tests check"
  [rv32mi/breakpoint]="needs the Sdtrig debug triggers (tselect/tdata1/tdata2); 3-SIPP-ES implements no debug trigger module"
  [rv32mi/pmpaddr]="needs the PMP CSRs (pmpcfg0/pmpaddr0..); 3-SIPP-ES has no PMP -- its memory protection is the in-core capability register, covered by build.sh and build_edge.sh"
)

echo "== Compiling tb_three_sipp_es_isa (Verilator) =="
$VERILATOR -I"$G" -I"$R" --Mdir sim -o tb_three_sipp_es_isa \
  "${CELLS[@]}" "${CORE[@]}" tb/tb_three_sipp_es_isa.sv > $OUT/build.log 2>&1 || {
    tail -20 $OUT/build.log
    echo "ISA sim build failed"
    exit 1
  }

# build_isa <source.S> <output stem> -> 0 on success, compile log at <stem>.cc.log
build_isa() {
  $GCC -march=$MARCH -mabi=ilp32 -static -nostdlib -nostartfiles -fvisibility=hidden \
    -Wl,--no-relax -I $ENV -I $CMP/riscv-tests/isa/macros/scalar \
    -T $ENV/link.ld "$1" -o "$2.elf" 2> "$2.cc.log" || return 1
  $OBJCOPY -O binary "$2.elf" "$2.bin" && \
  python3 shared/sw/bin2hex.py "$2.bin" "$2.hex" > /dev/null
}

pass=0; fail=0; skip=0; failed=""
for d in $SUITES; do
  for src in $CMP/riscv-tests/isa/$d/*.S; do
    [ -f "$src" ] || continue
    t=$(basename "$src" .S)
    if [ -n "${SKIP[$d/$t]+x}" ]; then
      printf "  %-22s SKIP (%s)\n" "$d/$t" "${SKIP[$d/$t]}"; skip=$((skip+1)); continue
    fi
    if ! build_isa "$src" "$OUT/$d-$t"; then
      printf "  %-22s FAIL [build error, see %s]\n" "$d/$t" "$OUT/$d-$t.cc.log"
      fail=$((fail+1)); failed="$failed $d/$t"; continue
    fi
    sim/tb_three_sipp_es_isa +IMEM=$OUT/$d-$t.hex > $OUT/$d-$t.sim.log 2>&1; vrc=$?
    if [ $vrc -eq 0 ] && grep -q "\[TB\] PASS" $OUT/$d-$t.sim.log; then
      printf "  %-22s PASS\n" "$d/$t"; pass=$((pass+1))
    else
      why=$(grep -oE "FAIL \(.*\)|TIMEOUT after [0-9]+ cycles" $OUT/$d-$t.sim.log | head -1)
      printf "  %-22s FAIL [%s; sim exit %s; log %s]\n" "$d/$t" "${why:-no verdict}" \
        "$vrc" "$OUT/$d-$t.sim.log"
      fail=$((fail+1)); failed="$failed $d/$t"
    fi
  done
done
echo "==== ISA: $pass passed, $fail failed, $skip skipped of $((pass+fail+skip)) (p env) ===="

# Negative control: rv32ui/add with test 2's expected sum corrupted (0 -> 1)
# must be reported by the core as test 2 failing (tohost = (2<<1)|1 = 5). This
# proves the harness really executes the test bodies -- a broken environment
# that jumped straight to RVTEST_PASS would be caught here.
neg_ok=0
sed 's/TEST_RR_OP( 2,  add, 0x00000000, 0x00000000, 0x00000000 )/TEST_RR_OP( 2,  add, 0x00000001, 0x00000000, 0x00000000 )/' \
  $CMP/riscv-tests/isa/rv64ui/add.S > $OUT/neg_add_body.S
if ! cmp -s $OUT/neg_add_body.S $CMP/riscv-tests/isa/rv64ui/add.S; then
  printf '#include "riscv_test.h"\n#undef RVTEST_RV64U\n#define RVTEST_RV64U RVTEST_RV32U\n#include "neg_add_body.S"\n' \
    > $OUT/neg_add.S
  if build_isa $OUT/neg_add.S $OUT/neg_add; then
    sim/tb_three_sipp_es_isa +IMEM=$OUT/neg_add.hex > $OUT/neg_add.sim.log 2>&1
    grep -q "tohost = 0x00000005 " $OUT/neg_add.sim.log && neg_ok=1
  fi
fi
if [ $neg_ok = 1 ]; then
  echo "negative control (corrupted rv32ui/add test 2): correctly reported tohost=5"
else
  echo "negative control UNEXPECTED: corrupted rv32ui/add was not reported as test 2 failing"
  failed="$failed negative-control"
fi

if [ -n "$failed" ]; then echo "FAILED:$failed"; exit 1; fi
[ "$pass" -gt 0 ] || { echo "no tests ran"; exit 1; }
exit 0
