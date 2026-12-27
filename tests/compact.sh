#!/usr/bin/env bash
# tests/compact.sh [work dir]: run_tests.sh on the compact core. Works in a copy of the
# repository in which COMPACT defaults to 1; the work dir must allow executing files.
set -euo pipefail
R=$(cd "$(dirname "$0")/.." && pwd); W=${1:-$(mktemp -d)}/compact; mkdir -p "$W"
(cd "$R" && tar cf - --exclude=.git --exclude=build --exclude=sim --exclude=verif .) | tar xf - -C "$W"
sed -i "s/COMPACT     = 1'b0/COMPACT     = 1'b1/" "$W/rtl/three_sipp_es_core.sv"
grep -q "COMPACT     = 1'b1" "$W/rtl/three_sipp_es_core.sv" || { echo "COMPACT not found"; exit 1; }
cd "$W" && bash run_tests.sh
