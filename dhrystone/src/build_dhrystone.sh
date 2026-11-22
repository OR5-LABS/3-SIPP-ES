#!/usr/bin/env bash
# build_dhrystone.sh — compile Dhrystone 2.1 for Brahmastra simulation.
# Usage: ./build_dhrystone.sh [NUMBER_OF_RUNS]
set -euo pipefail
cd "$(dirname "$0")"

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

RUNS="${1:-10000}"
LDSCRIPT="${LDSCRIPT:-link.ld}"

FLAGS="-O2 -march=rv32im_zicsr -mabi=ilp32 -nostartfiles -nostdlib -fno-builtin-memset -fno-builtin-memcpy -fno-pic -Wl,--no-relax"
INCLUDES="-I."

echo "Compiling Dhrystone for Brahmastra (${RUNS} runs)..."

"$GCC" $FLAGS $INCLUDES -T "$LDSCRIPT" \
    -DNUMBER_OF_RUNS="${RUNS}" \
    -DCLK_FREQ_HZ=50000000 \
    start.S \
    dhry_1.c \
    dhry_2.c \
    dhry_port.c \
    -lgcc \
    -o dhrystone.elf

echo "Generating hex..."
"$OBJCOPY" -O binary dhrystone.elf dhrystone.bin
python3 ../../shared/sw/bin2hex.py dhrystone.bin dhrystone.hex
echo "Done. dhrystone.hex is ready."
