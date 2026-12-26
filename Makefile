# ============================================================================
# 3-SIPP-ES Top-Level Makefile (matching 3-SIPP-ES structure)
# ============================================================================

SHELL := /usr/bin/env bash
PYTHON ?= python3

.PHONY: all sim edge test clean help directed

all: sim

sim:
	./build.sh

edge:
	./build_edge.sh

test:
	./run_tests.sh

clean:
	./build.sh clean
	rm -rf build

help:
	@echo "3-SIPP-ES Build System"
	@echo "Targets:"
	@echo "  make sim        - Run baseline smoke test in Verilator"
	@echo "  make edge       - Run capability boundary edge tests in Verilator"
	@echo "  make test       - Run regression test runner against tests/expected.txt"
	@echo "  make clean      - Remove build and simulation artifacts"

directed:
	bash run_directed.sh
