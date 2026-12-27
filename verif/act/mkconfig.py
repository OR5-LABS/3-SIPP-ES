#!/usr/bin/env python3
"""mkconfig.py <riscv-arch-test checkout> <out dir> <gcc prefix> <sail_riscv_sim>

Describes 3-SIPP-ES to the RISC-V Architectural Certification Tests. It starts from the
checkout's own Hazard3 description (same memory map and test devices as verif/tb/vtop.cpp)
and changes what differs, so this file is the list of our architectural choices.
"""
import json, os, re, sys, yaml
act, out, gcc, sail = sys.argv[1:5]
src = f"{act}/config/cores/hazard3/hazard3-rv32imacb-u-pmp"
name = "sipp-es3"
os.makedirs(out, exist_ok=True)

# ---- UDB description ---------------------------------------------------------------
d = yaml.safe_load(open(f"{src}/hazard3-rv32imacb-u-pmp.yaml"))
d["name"] = name
d["description"] = "3-SIPP-ES (machine mode only, no interrupt inputs)"
# RV32IM_Zicsr_Zifencei_Zicntr. The custom-0 instructions and the capability have no tests here.
keep = {"I", "M", "Zmmul", "Zicsr", "Zifencei", "Zicntr", "Sm"}
ext = [e for e in d["implemented_extensions"] if e["name"] in keep]
d["implemented_extensions"] = ext
p = d["params"]
p["NON_STANDARD_EXTENSION_IMPLEMENTED"] = True      # misa.X
for k in p:
    if k.startswith("REPORT_"): p[k] = True          # mtval is written for these traps
p.update({
    "MTVAL_WIDTH": 32,
    "REPORT_VA_IN_MTVAL_ON_BREAKPOINT": True,
    "TRAP_ON_UNIMPLEMENTED_CSR": True,
    "MISALIGNED_LDST": False, "MISALIGNED_LDST_EXCEPTION_PRIORITY": "high",
    "MARCHID_IMPLEMENTED": False, "MIMPID_IMPLEMENTED": False, "WFI_FINITE": True,
    "MCOUNTINHIBIT_IMPLEMENTED": True, "COUNTINHIBIT_EN": [False] * 32,   # reads as zero
    "MEI_INTR_IMPL": False, "MSI_INTR_IMPL": False, "MTI_INTR_IMPL": False,
    "NUM_PMP_ENTRIES": 0,
})
p["MCOUNTENABLE_EN"] = [False] * 32
p["MTVEC_MODES"] = [0]                               # direct trap vectors only: mtvec.MODE reads 0
for k in ("IMP_ID_VALUE", "ARCH_ID_VALUE", "MUTABLE_MISA_A", "MUTABLE_MISA_C", "MISALIGNED_AMO", "LRSC_MISALIGNED_BEHAVIOR",
          "LRSC_RESERVATION_STRATEGY", "LRSC_FAIL_ON_NON_EXACT_LRSC", "LRSC_FAIL_ON_VA_SYNONYM", "MTVEC_BASE_ALIGNMENT_VECTORED", "MUTABLE_MISA_B", "MUTABLE_MISA_U", "U_MODE_ENDIANNESS",
          "UXLEN", "TRAP_ON_ECALL_FROM_U", "NUM_USABLE_PMP_ENTRIES", "PMP_GRANULARITY", "PMP_NA4_SUPPORTED",
          "PMP_NAPOT_SUPPORTED", "PMP_TOR_SUPPORTED"):
    p.pop(k, None)
with open(f"{out}/{name}.yaml", "w") as f: yaml.safe_dump(d, f, sort_keys=False)

# ---- Sail reference model ----------------------------------------------------------
j = json.loads(re.sub(r"^\s*//.*$", "", open(f"{src}/sail.json").read(), flags=re.M))
b = j["base"]
b["misa"]["has_non_standard_extensions"] = True
b["mcountinhibit"]["writable_bits"]["value"] = "0x0000_0000"
b["mcounteren_writable_bits"]["value"] = "0x0"
for k in ("illegal_instruction", "software_breakpoint", "load_access_fault", "samo_access_fault", "fetch_access_fault",
          "load_address_misaligned", "samo_address_misaligned", "fetch_address_misaligned"):
    b["xtval_nonzero"][k] = True
b["mtvec"]["vectored"]["supported"] = False
m = j["memory"]
m["pmp"].update({"count": 0, "usable_count": 0})
j["platform"].update({"archid": 0, "impid": 0, "wfi_is_nop": True})
for k in j["platform"]["interrupts"]["machine"].values(): k["supported"] = False
e = j["extensions"]
for k in ("A", "Zaamo", "Zalrsc", "Zca", "B", "U", "Zcb", "Zba", "Zbb", "Zbs", "Zbc", "Zbkb", "Zbkc", "Zbkx", "Zicond", "Zihintntl", "Zihintpause"):
    e[k]["supported"] = False
json.dump(j, open(f"{out}/sail.json", "w"), indent=1)

# ---- macros, linker script, framework file ---------------------------------------
s = open(f"{src}/rvmodel_macros.h").read()
s = re.sub(r"#define RVMODEL_BOOT .*?\n\n", "", s, flags=re.S)                     # nothing to boot
s = re.sub(r"#define RVMODEL_ACCESS_FAULT_ADDRESS_\w+ .*\n", "", s)                 # no bus errors
open(f"{out}/rvmodel_macros.h", "w").write(s)
open(f"{out}/link.ld", "w").write(open(f"{src}/link.ld").read())
open(f"{out}/test_config.yaml", "w").write(f"""name: {name}
compiler_exe: {gcc}gcc
objdump_exe: {gcc}objdump
ref_model_exe: {sail}
udb_config: {name}.yaml
linker_script: link.ld
dut_include_dir: .
""")
print(out, name)
