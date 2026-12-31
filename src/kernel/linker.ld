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
    .rodata ALIGN(0x1000) : {
        __rodata_start = .;
        *(.rodata*)
    }
    .data ALIGN(0x1000) : {
        __data_start = .;
        *(.data*)
    }
    __data_end = .;
    .bss ALIGN(0x1000) : {
        __bss_start = .;
        *(.bss*)
        *(COMMON)
        __bss_end = .;
    }
    __kernel_end = .;
    /DISCARD/ : { *(.eh_frame*) *(.note*) *(.comment*) }
}
