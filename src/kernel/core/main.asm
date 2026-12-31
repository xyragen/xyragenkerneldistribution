; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Kernel entry point after the architecture setup.

%include "bootInfo.inc"

global kernelMain
global kernelStackTop

extern consoleInit
extern consolePutChar
extern kprint
extern kprintHex
extern kprintDec
extern bootInfoInit
extern bootInfoCopy
extern e820Entries
extern e820Count
extern testPass
extern testFail
extern testFinish

section .bss
alignb 16
kernelStack: resb 32768
kernelStackTop:

section .rodata
banner: db "XKD kernel booting", 10, 0
msgLoader: db "boot loader: ", 0
msgMemmap: db "e820 entries: ", 0
msgKernelBase: db "kernel base: ", 0
msgKernelSize: db "kernel bytes: ", 0
msgBadBootInfo: db "invalid boot info", 10, 0
testBootInfo: db "bootInfo", 0
testE820: db "e820 map", 0
reasonMagic: db "bad magic or empty map", 0
reasonNoUsable: db "no usable memory", 0

section .text

kernelMain:
    push rbx
    mov rbx, rdi
    call consoleInit

    lea rdi, [rel banner]
    call kprint

    mov rdi, rbx
    call bootInfoInit
    test eax, eax
    jnz .badBootInfo

    lea rdi, [rel msgLoader]
    call kprint
    lea rdi, [rel bootInfoCopy + BOOTINFO_OFF_LOADERNAME]
    call kprint
    mov edi, 10
    call consolePutChar

    lea rdi, [rel msgMemmap]
    call kprint
    mov edi, [rel e820Count]
    call kprintDec
    mov edi, 10
    call consolePutChar

    lea rdi, [rel msgKernelBase]
    call kprint
    mov rdi, [rel bootInfoCopy + BOOTINFO_OFF_KERNELBASE]
    call kprintHex
    mov edi, 10
    call consolePutChar

    lea rdi, [rel msgKernelSize]
    call kprint
    mov rdi, [rel bootInfoCopy + BOOTINFO_OFF_KERNELSIZE]
    call kprintDec
    mov edi, 10
    call consolePutChar

    lea rdi, [rel testBootInfo]
    call testPass

    ; Count usable E820 entries.
    lea rsi, [rel e820Entries]
    mov ecx, [rel e820Count]
    xor edx, edx
.scan:
    test ecx, ecx
    jz .scanDone
    cmp dword [rsi + 16], E820_TYPE_USABLE
    jne .next
    inc edx
.next:
    add rsi, E820_ENTRY_SIZE
    dec ecx
    jmp .scan
.scanDone:
    lea rdi, [rel testE820]
    test edx, edx
    jz .e820Fail
    call testPass
    jmp .testsDone
.e820Fail:
    lea rsi, [rel reasonNoUsable]
    call testFail
.testsDone:
    call testFinish

.badBootInfo:
    lea rdi, [rel msgBadBootInfo]
    call kprint
    lea rdi, [rel testBootInfo]
    lea rsi, [rel reasonMagic]
    call testFail
    call testFinish
