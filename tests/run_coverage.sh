#!/usr/bin/env bash
# ==============================================================================
# tests/run_coverage.sh — Aggregated RTL Line Coverage for 3-SIPP-ES (Verilator)
# ==============================================================================
set -euo pipefail
cd "$(dirname "$0")/.."

COVDIR="sim/cov"
mkdir -p "$COVDIR/dats"
rm -f "$COVDIR"/dats/*.dat

VFLAGS="--binary --timing --coverage-line -Wno-fatal -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNUSEDSIGNAL -Wno-PINMISSING -Wno-TIMESCALEMOD -Ishared/three_sipp_esr/rtl -Irtl"
SRC="shared/three_sipp_esr/rtl/three_sipp_esr_pkg.sv rtl/three_sipp_es_core.sv rtl/three_sipp_es_soc.sv"

build_cov() {
  local name="$1"; shift
  verilator $VFLAGS --Mdir "$COVDIR/${name}_obj" -o "../tb_${name}" "$@" > /dev/null
}

echo "[COV-BUILD] Building coverage simulators..."
build_cov soc  $SRC tb/tb_three_sipp_es.sv --top-module tb_three_sipp_es
build_cov isa  $SRC tb/tb_three_sipp_es_isa.sv --top-module tb_three_sipp_es_isa
build_cov alu  shared/three_sipp_esr/rtl/three_sipp_esr_pkg.sv shared/three_sipp_esr/rtl/three_sipp_esr_alu.sv tb/tb_three_sipp_esr_alu.sv --top-module tb_three_sipp_esr_alu

# 1. Compile test programs
TCP=$(command -v riscv-none-elf-gcc || command -v riscv32-unknown-elf-gcc || command -v riscv64-unknown-elf-gcc)
TCP_DIR=$(dirname "$TCP")
PREFIX=$(basename "$TCP" | sed 's/-gcc$//')
GCC="$TCP_DIR/$PREFIX-gcc"
OBJCOPY="$TCP_DIR/$PREFIX-objcopy"

mkdir -p programs/build
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/three_sipp_es_smoke.S -o programs/build/three_sipp_es_smoke.elf
"$OBJCOPY" -O binary -j .text programs/build/three_sipp_es_smoke.elf programs/build/three_sipp_es_smoke.bin
python3 shared/sw/bin2hex.py programs/build/three_sipp_es_smoke.bin programs/build/three_sipp_es_smoke.hex > /dev/null

"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/three_sipp_es_edge.S -o programs/build/three_sipp_es_edge.elf
"$OBJCOPY" -O binary -j .text programs/build/three_sipp_es_edge.elf programs/build/three_sipp_es_edge.bin
python3 shared/sw/bin2hex.py programs/build/three_sipp_es_edge.bin programs/build/three_sipp_es_edge.hex > /dev/null

"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/three_sipp_es_cov.S -o programs/build/three_sipp_es_cov.elf
"$OBJCOPY" -O binary -j .text programs/build/three_sipp_es_cov.elf programs/build/three_sipp_es_cov.bin
python3 shared/sw/bin2hex.py programs/build/three_sipp_es_cov.bin programs/build/three_sipp_es_cov.hex > /dev/null

# 2. Run SoC tests
echo "[COV-RUN] Executing SoC tests..."
./"$COVDIR"/tb_soc +IMEM=programs/build/three_sipp_es_smoke.hex +MAXCYC=100000 +verilator+coverage+file+"$COVDIR"/dats/smoke.dat > /dev/null
./"$COVDIR"/tb_soc +IMEM=programs/build/three_sipp_es_edge.hex  +MAXCYC=100000 +verilator+coverage+file+"$COVDIR"/dats/edge.dat > /dev/null
./"$COVDIR"/tb_soc +IMEM=programs/build/three_sipp_es_cov.hex   +MAXCYC=100000 +verilator+coverage+file+"$COVDIR"/dats/cov.dat > /dev/null

# 3. Run ISA tests
echo "[COV-RUN] Executing ISA compliance tests..."
for h in build/isa/*.hex; do
  [ -f "$h" ] || continue
  stem=$(basename "$h" .hex)
  ./"$COVDIR"/tb_isa +IMEM="$h" +MAXCYC=100000 +verilator+coverage+file+"$COVDIR"/dats/isa_${stem}.dat > /dev/null || true
done

# 4. Run ALU unit tests
echo "[COV-RUN] Executing ALU unit tests..."
./"$COVDIR"/tb_alu +verilator+coverage+file+"$COVDIR"/dats/alu.dat > /dev/null

# 5. Run Arch tests (if available)
if ls arch-test/build/*/*/*.imem.hex &>/dev/null; then
  echo "[COV-RUN] Executing RISC-V arch-test suite..."
  build_cov arch $SRC tb/tb_three_sipp_es_arch.sv --top-module tb_three_sipp_es_arch
  i=0
  for imem in arch-test/build/*/*/*.imem.hex; do
    dram="${imem%.imem.hex}.dram.hex"
    i=$((i+1))
    ./"$COVDIR"/tb_arch +IMEM="$imem" +DRAM="$dram" +SIG=/dev/null +MAXCYC=100000 +verilator+coverage+file+"$COVDIR"/dats/arch_${i}.dat > /dev/null || true
  done
fi

rm -rf "$COVDIR/ann_all"
verilator_coverage --annotate-all --annotate "$COVDIR/ann_all" --annotate-min 1 "$COVDIR"/dats/*.dat > /dev/null

python3 - << 'PY'
import os, re
ann_dir = "sim/cov/ann_all"
tot_i = 0; tot_c = 0
for fn in sorted(os.listdir(ann_dir)):
    if not fn.endswith(".sv") or fn.startswith("tb_"): continue
    inst = 0; cov = 0
    for l in open(os.path.join(ann_dir, fn)):
        m = re.match(r'^([%~ ])(\d+)\s', l)
        if m:
            inst += 1
            if int(m.group(2)) > 0: cov += 1
    if inst > 0:
        tot_i += inst; tot_c += cov
        print(f"{fn:28s}: {cov:4d}/{inst:4d} ({100*cov/inst:6.2f}%)")
print("-" * 45)
print(f"{'TOTAL RTL':28s}: {tot_c:4d}/{tot_i:4d} ({100*tot_c/tot_i:6.2f}%)")
PY
