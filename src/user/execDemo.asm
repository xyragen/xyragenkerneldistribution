; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Small ring 3 program used to test exec. It runs from a fresh address space
; with a fresh stack and exits with status 33.

%include "userspace.inc"

bits 64
default rel
global start

section .text

start:
    lea rdi, [rel msgExec]
    mov esi, msgExecEnd - msgExec
    mov eax, SYS_WRITE
    int 0x80

    mov eax, SYS_GETPID
    int 0x80
    test rax, rax
    jz .bad

    mov edi, 33
    mov eax, SYS_EXIT
    int 0x80
.bad:
    mov edi, 34
    mov eax, SYS_EXIT
    int 0x80
.hang:
    jmp .hang

section .rodata
msgExec: db "user: exec ok", 10
msgExecEnd:
