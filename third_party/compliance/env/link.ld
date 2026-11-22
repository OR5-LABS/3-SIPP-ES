/* 3-SIPP-ES adaptation of the riscv-tests env/p link script.
   Everything (text, rodata, data, bss) is linked contiguously at 0x8000_0000,
   the 3-SIPP-ES SoC's DRAM base, so the test bodies can store to their own
   .data. tb/tb_three_sipp_es_isa.sv loads the same image into IMEM and DRAM:
   instruction fetch is served by IMEM (whose word index uses only the low
   address bits, so 0x8000_0000 + k fetches image word k) and data accesses
   land in the writable DRAM at the same offsets.
   The image must stay under DRAM_WORDS*4 = 32 KB. */
OUTPUT_ARCH( "riscv" )
ENTRY(_start)

SECTIONS
{
  . = 0x80000000;
  .text.init : { *(.text.init) }
  .text      : { *(.text) *(.text.*) }
  .rodata    : { *(.rodata) *(.rodata.*) *(.srodata*) }
  . = ALIGN(16);
  .data      : { *(.data) *(.data.*) *(.sdata*) *(.sdata.*) }
  .bss       : { *(.bss) *(.bss.*) *(.sbss*) *(COMMON) }
  . = ALIGN(16);
  _end = .;
}
