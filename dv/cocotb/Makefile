# dv/cocotb/Makefile — cocotb + Verilator verification for 3-SIPP-ES
TOPLEVEL_LANG = verilog
SIM ?= verilator
TOPLEVEL = three_sipp_es_soc
MODULE = test_three_sipp_es_cocotb
override VLT_VERSION := 5.049

ROOT := $(abspath ../..)
R := $(ROOT)/rtl
S := $(ROOT)/shared/three_sipp_esr/rtl

VERILOG_SOURCES = \
	$(S)/three_sipp_esr_pkg.sv \
	$(R)/three_sipp_es_core.sv \
	$(R)/three_sipp_es_soc.sv

EXTRA_ARGS += -I$(S) -I$(R) \
	--timing --coverage-line \
	-Wno-fatal -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNUSEDSIGNAL -Wno-PINMISSING -Wno-CASEINCOMPLETE -Wno-TIMESCALEMOD

PLUSARGS += +verilator+coverage+file+$(ROOT)/sim/cov_cocotb.dat

include $(shell cocotb-config --makefiles)/Makefile.sim
