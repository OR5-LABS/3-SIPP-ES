#!/usr/bin/env bash
# Build & run the Brahmastra flagship smoke under Icarus Verilog.
set -euo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/gandiva/rtl
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="$TC/riscv-none-elf-gcc"; OBJCOPY="$TC/riscv-none-elf-objcopy"
mkdir -p sim programs/build

# compile the smoke (.text.init at IMEM 0 via the shared link.ld)
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/brahmastra_smoke.S -o programs/build/brahmastra_smoke.elf
"$OBJCOPY" -O binary -j .text programs/build/brahmastra_smoke.elf programs/build/brahmastra_smoke.bin
python shared/sw/bin2hex.py programs/build/brahmastra_smoke.bin programs/build/brahmastra_smoke.hex

echo "Building Brahmastra flagship SoC..."
"$IVL" -g2012 -I "$G" -I rtl -o sim/tb_brahmastra \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_muldiv.sv" \
  "$G/gandiva_immgen.sv" \
  rtl/brahmastra_core.sv rtl/brahmastra_soc.sv tb/tb_brahmastra.sv 2>&1 \
  | grep -viE "sorry|warning" || true

echo "Running Brahmastra flagship smoke..."
"$VVP" sim/tb_brahmastra +IMEM="$(pwd)/programs/build/brahmastra_smoke.hex"
