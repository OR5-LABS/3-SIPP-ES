#!/usr/bin/env bash
# Build & run the Brahmastra flagship EDGE-CASE smoke under Icarus Verilog.
set -euo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/gandiva/rtl
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="$TC/riscv-none-elf-gcc"; OBJCOPY="$TC/riscv-none-elf-objcopy"
mkdir -p sim programs/build

"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/brahmastra_edge.S -o programs/build/brahmastra_edge.elf
"$OBJCOPY" -O binary -j .text programs/build/brahmastra_edge.elf programs/build/brahmastra_edge.bin
python shared/sw/bin2hex.py programs/build/brahmastra_edge.bin programs/build/brahmastra_edge.hex

echo "Building Brahmastra flagship SoC (edge)..."
"$IVL" -g2012 -I "$G" -I rtl -o sim/tb_brahmastra_edge \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_muldiv.sv" \
  "$G/gandiva_immgen.sv" \
  rtl/brahmastra_core.sv rtl/brahmastra_soc.sv tb/tb_brahmastra.sv 2>&1 \
  | grep -viE "sorry|warning" || true

echo "Running Brahmastra flagship EDGE smoke..."
"$VVP" sim/tb_brahmastra_edge +IMEM="$(pwd)/programs/build/brahmastra_edge.hex"
