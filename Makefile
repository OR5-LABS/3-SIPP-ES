# ============================================================================
# 3-SIPP-ES Top-Level Makefile (matching 3-SIPP-ES structure)
# ============================================================================

SHELL := /usr/bin/env bash
PYTHON ?= python3

.PHONY: formal cocotb rand-cosim coverage all sim edge isa arch test bench clean help

all: sim

sim:
	./build.sh

edge:
	./build_edge.sh

isa:
	./run_isa.sh

arch:
	$(MAKE) -C arch-test test

test:
	./run_tests.sh

bench:
	cd coremark && ./run_coremark.sh
	cd dhrystone && ./run_dhrystone.sh

clean:
	./build.sh clean
	rm -rf build sim/isa coremark/src/*.elf coremark/src/*.bin coremark/src/*.hex coremark/src/*.log \
	       dhrystone/src/*.elf dhrystone/src/*.bin dhrystone/src/*.hex dhrystone/src/*.log

help:
	@echo "3-SIPP-ES Build System"
	@echo "Targets:"
	@echo "  make sim        - Run baseline smoke test in Verilator"
	@echo "  make edge       - Run capability boundary edge tests in Verilator"
	@echo "  make isa        - Run official RISC-V ISA test suites (rv32ui, rv32um, rv32mi)"
	@echo "  make arch       - Run the official RISC-V Architecture Test suite (riscv-arch-test 2.7.4)"
	@echo "  make test       - Run regression test runner against tests/expected.txt"
	@echo "  make bench      - Run CoreMark and Dhrystone 2.1 benchmarks"
	@echo "  make clean      - Remove build and simulation artifacts"

formal:
	chmod +x formal/run_formal.sh && ./formal/run_formal.sh

cocotb:
	mkdir -p sim
	$(MAKE) -C dv/cocotb VLT_VERSION=5.049

rand-cosim:
	python3 dv/riscv_dv/gen_and_cosim.py --seeds 5

coverage:
	./tests/run_coverage.sh
