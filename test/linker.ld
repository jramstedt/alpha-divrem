/* linker.ld - KSEG mapping with ECOFF/ELF _gp and small-data support */
OUTPUT_FORMAT("elf64-alpha")
OUTPUT_ARCH(alpha)
ENTRY(_start)

PROVIDE(KSEG_BASE = 0x0); /* QEMU KSEG 0xfffffc0000000000 */

SECTIONS
{
    . = KSEG_BASE + (KSEG_BASE != 0 ? 0x00200000 : 0x20000000);

    .text : AT(ADDR(.text) - KSEG_BASE) {
        *(.text.entry)
        *(.text*)
    }

    .rodata ALIGN(8) : AT(ADDR(.rodata) - KSEG_BASE) {
        *(.rodata*)
    }

    /*
     * ECOFF / Alpha Global Pointer (_gp) Region
     * Centered with +0x7ff0 offset so signed 16-bit displacements (-32768..+32767)
     * cover .got, .lit8, .lit4, .sdata, and .sbss.
     */
    . = ALIGN(16);
    _gp = . + 0x7ff0;

    .got ALIGN(8) : AT(ADDR(.got) - KSEG_BASE) {
        *(.got*)
    }

    .lit8 ALIGN(8) : AT(ADDR(.lit8) - KSEG_BASE) {
        *(.lit8*)
    }

    .lit4 ALIGN(8) : AT(ADDR(.lit4) - KSEG_BASE) {
        *(.lit4*)
    }

    .sdata ALIGN(8) : AT(ADDR(.sdata) - KSEG_BASE) {
        *(.sdata*)
    }

    .data ALIGN(8) : AT(ADDR(.data) - KSEG_BASE) {
        *(.data*)
    }

    /* Uninitialized data (.sbss + .bss) cleared by crt0.S */
    .bss ALIGN(8) : AT(ADDR(.bss) - KSEG_BASE) {
        _bss_start = .;
        *(.sbss*)
        *(.scommon*)
        *(.bss*)
        *(COMMON)
        . = ALIGN(8);
        _bss_end = .;
    }

    /* 16 KB stack aligned to 16 bytes */
    . = ALIGN(16);
    . += 0x4000;
    _stack_top = .;

    /DISCARD/ : {
        *(.comment*)
        *(.note*)
        *(.eh_frame*)
    }
}
