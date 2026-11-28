#!/usr/bin/env bash
# ============================================================================
# 3-SIPP-ES flagship SoC build & smoke driver (Verilator).
#   ./build.sh [sim|arch|arch-sim|clean]
#
# Compiles with Verilator 5.020 and runs smoke test with check_run.
# ============================================================================
set -euo pipefail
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
GCC="$TCP-gcc"
OBJCOPY="$TCP-objcopy"

VERILATOR="${VERILATOR:-verilator --binary --timing -Wno-fatal -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-MULTIDRIVEN -j 4}"
ACTION="${1:-sim}"

if [[ "$ACTION" == "clean" ]]; then
  rm -rf sim programs/build build arch-test/build *.vcd
  echo "Cleaned"; exit 0
fi

G=shared/three_sipp_esr/rtl
R=rtl
CELLS=(
  "$G/three_sipp_esr_pkg.sv"
  "$G/three_sipp_esr_alu.sv"
  "$G/three_sipp_esr_muldiv.sv"
  "$G/three_sipp_esr_immgen.sv"
)
CORE=( "$R/three_sipp_es_core.sv" "$R/three_sipp_es_soc.sv" )

if [[ "$ACTION" == "arch-sim" || "$ACTION" == "arch" ]]; then
  mkdir -p sim
  echo "Building 3-SIPP-ES architectural-test simulator (Verilator)..."
  $VERILATOR -I"$G" -I"$R" --top tb_three_sipp_es_arch --Mdir sim/v_tb_three_sipp_es_arch -o ../tb_three_sipp_es_arch \
    "${CELLS[@]}" "$R/three_sipp_es_core.sv" tb/tb_three_sipp_es_arch.sv
  if [[ "$ACTION" == "arch" ]]; then
    echo "Running RISC-V Architectural Compliance Test suite..."
    exec python3 arch-test/run_arch_test.py
  fi
  exit 0
fi

mkdir -p sim programs/build

# Assemble the smoke program (.text.init at IMEM 0 via the shared link.ld)
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/three_sipp_es_smoke.S -o programs/build/three_sipp_es_smoke.elf
"$OBJCOPY" -O binary -j .text programs/build/three_sipp_es_smoke.elf programs/build/three_sipp_es_smoke.bin
python3 shared/sw/bin2hex.py programs/build/three_sipp_es_smoke.bin programs/build/three_sipp_es_smoke.hex

echo "Building 3-SIPP-ES flagship SoC (Verilator)..."
$VERILATOR -I"$G" -I"$R" --Mdir sim -o tb_three_sipp_es \
  "${CELLS[@]}" "${CORE[@]}" tb/tb_three_sipp_es.sv

echo "Running 3-SIPP-ES flagship smoke..."
check_run smoke '^\[TB\] PASS$' sim/tb_three_sipp_es +IMEM="$(pwd)/programs/build/three_sipp_es_smoke.hex"
