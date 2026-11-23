#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

ITERATIONS="${1:-1000}"

echo "Building CoreMark firmware for Artix-7 100T (${ITERATIONS} iterations)..."
./src/build_coremark.sh "${ITERATIONS}" 

BUILD_DIR="build_arty_a7"
mkdir -p "${BUILD_DIR}"
if [ -f src/coremark.hex ]; then
    cp src/coremark.hex "${BUILD_DIR}/firmware.mem"
elif [ -f ../bench/build/coremark.hex ]; then
    cp ../bench/build/coremark.hex "${BUILD_DIR}/firmware.mem"
fi

echo "================================================================="
echo " Artix-7 100T CoreMark Configuration (3-SIPP-ES)"
echo " Target Device: xc7a100tcsg324-1"
echo " Iterations   : ${ITERATIONS}"
echo " Firmware     : ${BUILD_DIR}/firmware.mem"
echo "================================================================="
