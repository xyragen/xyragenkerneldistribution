; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Ring 3 demo program. Position independent flat binary loaded at the user
; base address. Uses int 0x80 with rax = syscall number, rdi/rsi/rdx = args.

%include "userspace.inc"

bits 64
org 0

start:
    lea rdi, [rel msgHello]
    mov esi, msgHelloEnd - msgHello
    mov eax, SYS_WRITE
    int 0x80

    ; getpid must return a nonzero id.
    mov eax, SYS_GETPID
    int 0x80
    test rax, rax
    jz .failPid

    ; Raw hardware id must be denied for a plain user subject.
    mov eax, SYS_HWID
    int 0x80
    cmp rax, -1
    jne .failHwid

    ; Yield and sleep through the scheduler.
    mov eax, SYS_YIELD
    int 0x80
    mov edi, 2
    mov eax, SYS_SLEEP
    int 0x80

    lea rdi, [rel msgOk]
    mov esi, msgOkEnd - msgOk
    mov eax, SYS_WRITE
    int 0x80

    xor edi, edi
    mov eax, SYS_EXIT
    int 0x80
.hang:
    jmp .hang

.failPid:
    mov edi, 1
    mov eax, SYS_EXIT
    int 0x80
    jmp .hang
.failHwid:
    mov edi, 2
    mov eax, SYS_EXIT
    int 0x80
    jmp .hang

msgHello: db "user: hello from ring 3", 10
msgHelloEnd:
msgOk: db "user: ring 3 checks ok", 10
msgOkEnd:
