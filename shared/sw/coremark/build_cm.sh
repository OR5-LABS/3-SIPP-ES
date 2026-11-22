#!/usr/bin/env bash
# Build the official EEMBC CoreMark for OR5 bare-metal and run it on a core.
#   ./build_cm.sh [core]        (default: three_sipp_esr)
# Reports the cycle count for ITERATIONS iterations via tohost; CoreMark/MHz is
# then ITERATIONS*1e6/cycles.
set -euo pipefail
cd "$(dirname "$0")"
CORE="${1:-three_sipp_esr}"
TC="${RISCV_TC:-../../../toolchains/riscv/xpack-riscv-none-elf-gcc-15.2.0-1/bin}"
GCC="$TC/riscv-none-elf-gcc"
OBJCOPY="$TC/riscv-none-elf-objcopy"
VVP="${VVP:-vvp}"

ITER="${ITER:-1}"

mkdir -p build
echo "Compiling CoreMark (ITERATIONS=$ITER) with RISC-V GCC (rv32im)..."
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -O2 -nostdlib -ffreestanding \
  -Wl,--no-relax -I. -Ibarebones \
  -DITERATIONS=$ITER -DPERFORMANCE_RUN=1 \
  -DHAS_FLOAT=0 -DHAS_TIME_H=0 -DUSE_CLOCK=0 -DHAS_STDIO=0 -DHAS_PRINTF=0 \
  -DMAIN_HAS_NOARGC=1 -DMEM_METHOD=MEM_STACK -DCLOCKS_PER_SEC=1 \
  -DFLAGS_STR='"-O2 -march=rv32im"' -DCOMPILER_FLAGS='"-O2 -march=rv32im"' \
  -T coremark.ld cm_start.S \
  core_list_join.c core_main.c core_matrix.c core_state.c core_util.c \
  barebones/core_portme.c \
  -o build/cm.elf
"$OBJCOPY" -O binary -j .text -j .data build/cm.elf build/cm.bin
python ../bin2hex.py build/cm.bin build/cm.hex
ls -l build/cm.bin
"$TC/riscv-none-elf-size" build/cm.elf

SIM="../../or5-cores/$CORE/sim/tb_$CORE"
echo "Running CoreMark on $CORE (may take a few minutes)..."
"$VVP" "$SIM" +IMEM="$(pwd)/build/cm.hex"
