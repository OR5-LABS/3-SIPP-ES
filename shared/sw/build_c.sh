#!/usr/bin/env bash
# Compile a C program with real RISC-V GCC and run it on an AstraV core.
#   ./build_c.sh <core> [source.c]
# e.g. ./build_c.sh gandiva selftest.c
# Requires the core's sim image to be built first (astrav-cores/<core>/build.sh).
set -euo pipefail
cd "$(dirname "$0")"
CORE="${1:-gandiva}"
SRC="${2:-selftest.c}"
TC="${RISCV_TC:-../../toolchains/riscv/xpack-riscv-none-elf-gcc-15.2.0-1/bin}"
GCC="$TC/riscv-none-elf-gcc"
OBJCOPY="$TC/riscv-none-elf-objcopy"
VVP="${VVP:-vvp}"

mkdir -p build
echo "Compiling $SRC with RISC-V GCC (rv32im)..."
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -O2 -nostdlib -ffreestanding \
       -T link.ld start.S "$SRC" -o build/prog.elf
"$OBJCOPY" -O binary -j .text build/prog.elf build/prog.bin
python bin2hex.py build/prog.bin build/prog.hex

SIM="../astrav-cores/$CORE/sim/tb_$CORE"
if [[ ! -f "$SIM" && ! -f "$SIM.exe" && ! -f "$SIM" ]]; then
  echo "Building $CORE sim first..."
  ( cd "../astrav-cores/$CORE" && ./build.sh >/dev/null 2>&1 ) || true
fi
echo "Running on $CORE..."
"$VVP" "../astrav-cores/$CORE/sim/tb_$CORE" +IMEM="$(pwd)/build/prog.hex"
