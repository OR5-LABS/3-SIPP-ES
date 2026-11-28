#!/usr/bin/env bash
# Compile a C program with a RISC-V GCC toolchain and run it on this core's
# simulation image.
#
#   ./build_c.sh [source.c]            (default: selftest.c)
#
# Environment:
#   RISCV_TC   directory containing riscv-none-elf-gcc (default: use PATH)
#   VVP        vvp executable                           (default: vvp)
#   SIM        simulation image to run  (default: <core>/sim/tb_<core_name>)
#
# The core's simulation image is built first (via <core>/build.sh) if missing.
set -euo pipefail
cd "$(dirname "$0")"
SW_DIR="$(pwd)"
ROOT="$(cd ../.. && pwd)"
CORE_DIR="$(basename "$ROOT")"
# Directory name -> RTL name, e.g. 3-SIPP-ES -> three_sipp_es, MIST-Q -> mist_q
CORE="$(echo "$CORE_DIR" | tr 'A-Z-' 'a-z_' | sed -e 's/^3_/three_/' -e 's/^5_/five_/')"
SRC="${1:-selftest.c}"
TC="${RISCV_TC:-}"
GCC="${TC:+$TC/}riscv-none-elf-gcc"
OBJCOPY="${TC:+$TC/}riscv-none-elf-objcopy"
VVP="${VVP:-vvp}"
SIM="${SIM:-$ROOT/sim/tb_$CORE}"

mkdir -p build
echo "Compiling $SRC with RISC-V GCC (rv32im)..."
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -O2 -nostdlib -ffreestanding \
       -T link.ld start.S "$SRC" -o build/prog.elf
"$OBJCOPY" -O binary -j .text build/prog.elf build/prog.bin
python3 bin2hex.py build/prog.bin build/prog.hex

if [[ ! -f "$SIM" ]]; then
  echo "Building $CORE sim first..."
  ( cd "$ROOT" && ./build.sh >/dev/null 2>&1 ) || true
fi
echo "Running on $CORE..."
"$VVP" "$SIM" +IMEM="$SW_DIR/build/prog.hex"
