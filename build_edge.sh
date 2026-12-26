#!/usr/bin/env bash
# ============================================================================
# 3-SIPP-ES flagship SoC edge-case smoke driver (Verilator).
#   ./build_edge.sh
#
# Compiles with Verilator 5.020 and runs edge smoke test with check_run.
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

G=shared/three_sipp_esr/rtl
R=rtl
CELLS=(
  "$G/three_sipp_esr_pkg.sv"
  "$G/three_sipp_esr_regfile.sv"
  "$G/three_sipp_esr_rvc.sv"
  "$G/three_sipp_esr_immgen.sv"
)
CORE=( "$R/three_sipp_fetch.sv" "$R/three_sipp_div.sv" "$R/three_sipp_alu.sv" "$R/three_sipp_es_core.sv" "$R/three_sipp_es_soc.sv" )

mkdir -p sim programs/build

"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/three_sipp_es_edge.S -o programs/build/three_sipp_es_edge.elf
"$OBJCOPY" -O binary -j .text programs/build/three_sipp_es_edge.elf programs/build/three_sipp_es_edge.bin
python3 shared/sw/bin2hex.py programs/build/three_sipp_es_edge.bin programs/build/three_sipp_es_edge.hex

echo "Building 3-SIPP-ES flagship SoC (edge)..."
$VERILATOR -I"$G" -I"$R" --Mdir sim -o tb_three_sipp_es \
  "${CELLS[@]}" "${CORE[@]}" tb/tb_three_sipp_es.sv

echo "Running 3-SIPP-ES flagship EDGE smoke..."
check_run edge '^\[TB\] PASS$' sim/tb_three_sipp_es +IMEM="$(pwd)/programs/build/three_sipp_es_edge.hex"
