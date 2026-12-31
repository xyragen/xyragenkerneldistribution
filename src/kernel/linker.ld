/* Copyright (C) 2026 Xyragen
   SPDX-License-Identifier: GPL-3.0-or-later */

OUTPUT_FORMAT(elf64-x86-64)
ENTRY(_start)

SECTIONS
{
    . = 0x100000;
    __kernel_start = .;
    .text : {
        *(.text.entry)
        *(.text*)
    }
    .rodata ALIGN(16) : { *(.rodata*) }
    .data ALIGN(16) : { *(.data*) }
    .bss ALIGN(16) : {
        __bss_start = .;
        *(.bss*)
        *(COMMON)
        __bss_end = .;
    }
    __kernel_end = .;
    /DISCARD/ : { *(.eh_frame*) *(.note*) *(.comment*) }
}
