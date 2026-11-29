"""
cocotb verification & functional coverage suite for 3-SIPP-ES (three_sipp_es_soc).
Tests reset release, instruction retirement, MMIO access, and functional covergroups.
"""
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

try:
    from cocotb_coverage.coverage import CoverPoint
    HAS_COV = True
except ImportError:
    HAS_COV = False

if HAS_COV:
    @CoverPoint("top.retire.opcode", xf=lambda insn: insn & 0x7F,
                bins=[0x13, 0x33, 0x03, 0x23, 0x63, 0x6F, 0x67, 0x0B])
    def sample_retire(insn):
        pass
else:
    def sample_retire(insn):
        pass

@cocotb.test()
async def test_three_sipp_es_bringup(dut):
    """Test bring-up, reset sequence, and instruction retirement"""
    clock = Clock(dut.clk, 10, units="ns")
    cocotb.start_soon(clock.start())

    # Pre-load a small self-checking loop into IMEM:
    # 0: addi x1, x0, 10       (0x00a00093)
    # 4: addi x2, x0, 20       (0x01400113)
    # 8: add  x3, x1, x2       (0x002081b3)
    # c: lui  x4, 0x20000      (0x20000237)
    # 10: sw  x1, 0(x4)        (0x00122023) -> tohost write
    # 14: j   14               (0x0000006f)
    prog = [0x00a00093, 0x01400113, 0x002081b3, 0x20000237, 0x00122023, 0x0000006f]
    for idx, word in enumerate(prog):
        dut.imem[idx].value = word

    dut.rst.value = 1
    for _ in range(5):
        await RisingEdge(dut.clk)
    dut.rst.value = 0

    tohost_seen = False
    for cyc in range(500):
        await RisingEdge(dut.clk)
        if int(dut.retire_valid.value) == 1:
            rins = int(dut.retire_instr.value)
            sample_retire(rins)
        if int(dut.tohost_we.value) == 1:
            val = int(dut.tohost.value)
            dut._log.info(f"Cycle {cyc}: tohost write observed = 0x{val:08x}")
            tohost_seen = True
            break

    assert tohost_seen, "Timeout waiting for tohost write"
    dut._log.info("3-SIPP-ES cocotb bring-up test PASSED!")
