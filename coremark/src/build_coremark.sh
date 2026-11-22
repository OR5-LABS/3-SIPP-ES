#!/usr/bin/env bash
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

FLAGS="-O2 -march=rv32im_zicsr -mabi=ilp32 -nostartfiles -nostdlib -fno-builtin-memset -fno-builtin-memcpy -fno-pic -Wl,--no-relax"
INCLUDES="-I. -Ibarebones"

ITERATIONS="${1:-10}"
LDSCRIPT="${LDSCRIPT:-link.ld}"

echo "Compiling CoreMark for Brahmastra (${ITERATIONS} iterations)..."

"$GCC" $FLAGS $INCLUDES -T "$LDSCRIPT" \
    -DITERATIONS=$ITERATIONS -DFLAGS_STR="\"$FLAGS\"" \
    start.S \
    core_portme.c \
    core_list_join.c \
    core_main.c \
    core_matrix.c \
    core_state.c \
    core_util.c \
    barebones/ee_printf.c \
    -lgcc \
    -o coremark.elf

echo "Generating hex file..."
"$OBJCOPY" -O binary coremark.elf coremark.bin
python3 ../../shared/sw/bin2hex.py coremark.bin coremark.hex
echo "Done. coremark.hex is ready."
