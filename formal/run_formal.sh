#!/usr/bin/env bash
# formal/run_formal.sh — Run SymbiYosys BMC / Verilator formal elaboration check
set -euo pipefail
cd "$(dirname "$0")/.."

if command -v sby &>/dev/null; then
  echo "Running SymbiYosys bounded model check..."
  sby -f formal/three_sipp_es.sby
else
  echo "sby not on PATH; running Verilator --lint-only formal SVA elaboration check..."
  verilator --lint-only -Wall -DFORMAL -DRISCV_FORMAL \
    -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINMISSING -Wno-TIMESCALEMOD -Wno-UNDRIVEN \
    -Ishared/three_sipp_esr/rtl -Irtl \
    shared/three_sipp_esr/rtl/three_sipp_esr_pkg.sv \
    rtl/three_sipp_es_core.sv formal/three_sipp_es_formal.sv --top-module three_sipp_es_formal
  echo "FORMAL ELABORATION: PASS (install sby + z3 to execute full BMC depth=30)"
fi
