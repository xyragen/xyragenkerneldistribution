; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Ring 3 demo program, linked as an ELF64 executable at USER_BASE.
; Exercises system calls: write, getpid, getticks, hwid denial, pipe
; create, pipe write, pipe read, yield, sleep and exit.

%include "userspace.inc"

bits 64
default rel
global start

section .text

start:
    lea rdi, [rel msgHello]
    mov esi, msgHelloEnd - msgHello
    mov eax, SYS_WRITE
    int 0x80

    mov eax, SYS_GETPID
    int 0x80
    test rax, rax
    jz .failPid

    mov eax, SYS_GETTICKS
    int 0x80
    test rax, rax
    jz .failTicks

    mov eax, SYS_HWID
    int 0x80
    cmp rax, -1
    jne .failHwid

    mov eax, SYS_PIPE
    int 0x80
    test rax, rax
    js .failPipe
    mov r15, rax

    mov rdi, r15
    lea rsi, [rel msgPipe]
    mov edx, msgPipeEnd - msgPipe
    mov eax, SYS_PIPE_WRITE
    int 0x80
    cmp rax, msgPipeEnd - msgPipe
    jne .failPipe

    lea rdi, [rel pipeBuf]
    mov ecx, 32
    xor eax, eax
    rep stosb

    mov rdi, r15
    lea rsi, [rel pipeBuf]
    mov edx, 32
    mov eax, SYS_PIPE_READ
    int 0x80
    cmp rax, msgPipeEnd - msgPipe
    jne .failPipe

    lea rsi, [rel msgPipe]
    lea rdi, [rel pipeBuf]
    mov ecx, msgPipeEnd - msgPipe
.cmpLoop:
    mov al, [rsi]
    cmp al, [rdi]
    jne .failPipe
    inc rsi
    inc rdi
    dec ecx
    jnz .cmpLoop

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
    jmp .exit
.failTicks:
    mov edi, 2
    jmp .exit
.failHwid:
    mov edi, 3
    jmp .exit
.failPipe:
    mov edi, 4
.exit:
    mov eax, SYS_EXIT
    int 0x80
    jmp .hang

section .rodata
msgHello: db "user: hello from ring 3", 10
msgHelloEnd:
msgPipe: db "pid through pipe"
msgPipeEnd:
msgOk: db "user: ring 3 checks ok", 10
msgOkEnd:

section .bss
alignb 8
pipeBuf: resb 32
