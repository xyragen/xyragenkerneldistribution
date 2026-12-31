; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Global descriptor table and 64-bit TSS.
; Selectors: 0x08 kernel code, 0x10 kernel data, 0x1B user code, 0x23 user data,
; 0x28 TSS.

global gdtPointer
global gdtInit
global tssEntry

section .data
align 16
gdtStart:
    dq 0
    dq 0x00AF9A000000FFFF   ; 0x08 kernel code 64
    dq 0x00CF92000000FFFF   ; 0x10 kernel data
    dq 0x00AFFA000000FFFF   ; 0x18 user code 64 (selector 0x1B)
    dq 0x00CFF2000000FFFF   ; 0x20 user data (selector 0x23)
tssDescriptor:
    dq 0                    ; 0x28 TSS low, filled by gdtInit
    dq 0                    ; 0x30 TSS high
gdtEnd:
gdtPointer:
    dw gdtEnd - gdtStart - 1
    dq gdtStart

align 16
tssEntry:
    times 104 db 0

section .bss
alignb 16
faultStack: resb 16384
faultStackTop:

section .text

; gdtInit(rdi = kernel stack top for ring 0 transitions)
; Zeroes the TSS, installs the TSS descriptor at selector 0x28, loads GDTR and LTR.
gdtInit:
    push rbx
    push r12
    mov r12, rdi

    lea rdi, [rel tssEntry]
    xor eax, eax
    mov ecx, 104 / 8
    rep stosq

    lea rdi, [rel tssEntry]
    mov [rdi + 4], r12          ; rsp0
    mov word [rdi + 102], 104   ; i/o map base past the TSS limit
    lea rax, [rel faultStackTop]
    mov [rdi + 36], rax         ; ist1 for the double fault handler

    ; Build the 16-byte TSS descriptor.
    lea rax, [rel tssEntry]
    lea rdx, [rel tssDescriptor]
    mov rcx, rax
    and rax, 0xFFFFFF
    shl rax, 16
    or rax, 103                 ; limit 103
    mov r8, 0x89
    shl r8, 40
    or rax, r8
    mov r9, rcx
    shr r9, 24
    and r9, 0xFF
    shl r9, 56
    or rax, r9
    mov [rdx], rax
    shr rcx, 32
    mov [rdx + 8], rcx

    lgdt [rel gdtPointer]
    mov ax, 0x28
    ltr ax
    pop r12
    pop rbx
    ret
