// vtop.cpp - ELF loader, 16 MB synchronous RAM at 0x8000_0000 and test devices.
//   vtop <file.elf> [+trace=<file>] [+max=<cycles>] [+cov=<file>] [+tohost=<hex address>]
//   +tohost: a non-zero store to this address also ends the run (value 1 = pass)
// Devices (0xC000_0000): 000 W character   008 W exit code
//   010/014 W set/clear software interrupt   020/030 W set/clear external interrupt
//   100/104 mtime   108/10C mtimecmp
// The trace has one line per retired instruction: pc insn mode trap intr rd value, then
// store address/mask/data.
#include "Vvtop.h"
#include "verilated.h"
#if VM_COVERAGE
#include "verilated_cov.h"
#endif
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
static const uint32_t BASE = 0x80000000u, SIZE = 1u << 24;
static std::vector<uint8_t> ram(SIZE);
static uint64_t mtime_ = 0, mtimecmp = ~0ull;
static bool sirq = false, eirq = false, done = false;
static int code = 0;
static uint32_t tohost = 0;
static uint32_t rd32(uint32_t a) { uint32_t v; a &= ~3u; if (a - BASE >= SIZE) return 0; memcpy(&v, &ram[a - BASE], 4); return v; }
static uint32_t load(uint32_t a) {
  if ((a >> 28) != 0xC) return rd32(a);
  switch (a & 0xFFC) { case 0x100: return mtime_; case 0x104: return mtime_ >> 32; case 0x108: return mtimecmp; case 0x10C: return mtimecmp >> 32; }
  return 0;
}
static void store(uint32_t a, uint32_t d, uint32_t be) {
  if ((a >> 28) == 0xC) {
    uint32_t v = 0;                          // byte lanes that are written
    for (int i = 0; i < 4; i++) if (be >> i & 1) v |= (d >> (8 * i) & 255u) << (8 * i);
    switch (a & 0xFFC) {
      case 0x000: putchar(d >> (8 * __builtin_ctz(be | 16)) & 255); break;
      case 0x008: done = true; code = v; break;
      case 0x010: if (v & 1) sirq = true; break;   case 0x014: if (v & 1) sirq = false; break;
      case 0x020: if (v & 1) eirq = true; break;   case 0x030: if (v & 1) eirq = false; break;
      case 0x100: mtime_ = (mtime_ >> 32 << 32) | v; break;
      case 0x104: mtime_ = (mtime_ & 0xFFFFFFFFu) | (uint64_t)v << 32; break;
      case 0x108: mtimecmp = (mtimecmp >> 32 << 32) | v; break;
      case 0x10C: mtimecmp = (mtimecmp & 0xFFFFFFFFu) | (uint64_t)v << 32; break;
    }
  } else if (tohost && (a & ~3u) == tohost && d) { done = true; code = d != 1;
  } else if (a - BASE < SIZE) for (int i = 0; i < 4; i++) if (be >> i & 1) ram[(a & ~3u) - BASE + i] = d >> (8 * i);
}
static bool load_elf(const char *fn) {
  FILE *f = fopen(fn, "rb"); if (!f) return false;
  std::vector<uint8_t> b; uint8_t t[65536]; size_t n; while ((n = fread(t, 1, sizeof t, f)) > 0) b.insert(b.end(), t, t + n); fclose(f);
  auto w = [&](size_t o) { uint32_t v; memcpy(&v, &b[o], 4); return v; }; auto h = [&](size_t o) { uint16_t v; memcpy(&v, &b[o], 2); return v; };
  if (b.size() < 52 || memcmp(&b[0], "\177ELF\1", 5)) return false;
  for (int i = 0; i < h(44); i++) { size_t p = w(28) + i * h(42); if (w(p) != 1) continue; uint32_t off = w(p + 4), pa = w(p + 12), fs = w(p + 16);
    if (fs) { if (pa - BASE >= SIZE) { fprintf(stderr, "segment at %08x is outside RAM\n", pa); return false; } memcpy(&ram[pa - BASE], &b[off], fs); } }
  return true;
}
int main(int argc, char **argv) {
  const char *elf = nullptr, *tr = nullptr, *cov = nullptr; uint64_t max = 20000000;
  for (int i = 1; i < argc; i++) { std::string s = argv[i]; if (s.rfind("+trace=", 0) == 0) tr = argv[i] + 7; else if (s.rfind("+max=", 0) == 0) max = strtoull(argv[i] + 5, 0, 0); else if (s.rfind("+cov=", 0) == 0) cov = argv[i] + 5; else if (s.rfind("+tohost=", 0) == 0) tohost = strtoul(argv[i] + 8, 0, 16); else elf = argv[i]; }
  if (!elf || !load_elf(elf)) { fprintf(stderr, "cannot load %s\n", elf ? elf : "(no file)"); return 2; }
  FILE *tf = tr ? fopen(tr, "w") : nullptr;
  VerilatedContext ctx; Vvtop t{&ctx}; uint64_t n = 0, ins = 0;
  t.rst = 1; t.clk = 0; t.eval();
  for (; n < max && !done; n++) {
    // sample the address phase, then clock: this is a synchronous RAM
    bool en = t.imem_en, re = t.dmem_re, we = t.dmem_we && !t.rst; uint32_t ia = t.imem_addr, da = t.dmem_addr, wd = t.dmem_wdata, be = t.dmem_be;
    if (t.rvfi_valid && !t.rst) { ins++; if (tf) { fprintf(tf, "%08x %08x %d %d %d %d %08x", t.rvfi_pc_rdata, t.rvfi_insn, t.rvfi_mode, t.rvfi_trap, t.rvfi_intr, t.rvfi_rd_addr, t.rvfi_rd_wdata); if (t.rvfi_mem_wmask) fprintf(tf, " %08x %x %08x", t.rvfi_mem_addr, t.rvfi_mem_wmask, t.rvfi_mem_wdata); fputc('\n', tf); } }
    uint32_t dr = re ? load(da) : 0xDEADBEEFu;          // no valid data unless requested
    uint32_t ir = rd32(ia);
    t.clk = 1; t.eval();
    if (en) t.imem_rdata = ir;
    t.dmem_rdata = dr;
    if (we) store(da, wd, be);
    mtime_++;
    t.irq_timer = mtime_ >= mtimecmp; t.irq_soft = sirq; t.irq_ext = eirq;
    t.clk = 0; if (n == 4) t.rst = 0; t.eval();
  }
  if (tf) fclose(tf);
#if VM_COVERAGE
  if (cov) ctx.coveragep()->write(cov);
#endif
  printf("\n[VTOP] %s code=%d cycles=%llu instructions=%llu\n", done ? "exit" : "TIMEOUT", code, (unsigned long long)n, (unsigned long long)ins);
  return done ? (code != 0) : 3;
}
