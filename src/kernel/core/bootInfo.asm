; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Copies and validates the boot information block and the E820 map left by the
; bootloader, before anything can overwrite low memory.

%include "bootInfo.inc"

global bootInfoInit
global bootInfoCopy
global e820Entries
global e820Count

section .bss
alignb 16
bootInfoCopy: resb BOOTINFO_SIZE
e820Count: resd 1
alignb 16
e820Entries: resb E820_MAX_ENTRIES * E820_ENTRY_SIZE

section .text

; bootInfoInit(rdi = physical bootInfo pointer)
; Returns eax = 0 on success, -1 when the magic is wrong or the map is empty.
bootInfoInit:
    push rbx
    mov rbx, rdi

    mov rax, [rbx + BOOTINFO_OFF_MAGIC]
    mov rcx, BOOTINFO_MAGIC
    cmp rax, rcx
    jne .bad

    lea rdi, [rel bootInfoCopy]
    mov rsi, rbx
    mov ecx, BOOTINFO_SIZE
    rep movsb

    mov eax, [rel bootInfoCopy + BOOTINFO_OFF_MEMMAPCOUNT]
    test eax, eax
    jz .bad
    cmp eax, E820_MAX_ENTRIES
    jbe .countOk
    mov eax, E820_MAX_ENTRIES
    mov [rel bootInfoCopy + BOOTINFO_OFF_MEMMAPCOUNT], eax
.countOk:
    mov [rel e820Count], eax

    mov rsi, [rel bootInfoCopy + BOOTINFO_OFF_MEMMAPADDR]
    lea rdi, [rel e820Entries]
    mov ecx, eax
    imul rcx, rcx, E820_ENTRY_SIZE
    rep movsb

    xor eax, eax
    pop rbx
    ret
.bad:
    mov eax, -1
    pop rbx
    ret
