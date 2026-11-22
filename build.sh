#!/usr/bin/env bash
# ============================================================================
# Brahmastra flagship SoC build & smoke driver (Verilator).
#   ./build.sh [clean]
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
  rm -rf sim programs/build build *.vcd
  echo "Cleaned"; exit 0
fi

G=shared/gandiva/rtl
R=rtl
CELLS=(
  "$G/gandiva_pkg.sv"
  "$G/gandiva_alu.sv"
  "$G/gandiva_muldiv.sv"
  "$G/gandiva_immgen.sv"
)
CORE=( "$R/brahmastra_core.sv" "$R/brahmastra_soc.sv" )

mkdir -p sim programs/build

# Assemble the smoke program (.text.init at IMEM 0 via the shared link.ld)
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/brahmastra_smoke.S -o programs/build/brahmastra_smoke.elf
"$OBJCOPY" -O binary -j .text programs/build/brahmastra_smoke.elf programs/build/brahmastra_smoke.bin
python3 shared/sw/bin2hex.py programs/build/brahmastra_smoke.bin programs/build/brahmastra_smoke.hex

echo "Building Brahmastra flagship SoC (Verilator)..."
$VERILATOR -I"$G" -I"$R" --Mdir sim -o tb_brahmastra \
  "${CELLS[@]}" "${CORE[@]}" tb/tb_brahmastra.sv

echo "Running Brahmastra flagship smoke..."
check_run smoke '^\[TB\] PASS$' sim/tb_brahmastra +IMEM="$(pwd)/programs/build/brahmastra_smoke.hex"
