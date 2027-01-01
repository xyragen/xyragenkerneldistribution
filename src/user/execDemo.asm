; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Small ring 3 program used to test exec. It runs from a fresh address space
; with a fresh stack. The default exec gives argc 1 with argv[0] equal to
; the path and exits with status 33. execve with arguments checks argv[1]
; and the first environment string and exits with status 54.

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

    mov r12, [rsp]            ; argc
    lea r13, [rsp + 8]        ; argv
    test r12, r12
    jz .bad
    cmp r12, 1
    jne .withArgs
    ; Default exec: argv[0] holds the image path.
    mov rsi, [r13]
    test rsi, rsi
    jz .bad
    cmp byte [rsi], 'e'
    jne .bad
    jmp .ok
.withArgs:
    cmp r12, 2
    jne .bad
    ; argv[1] must be the string hello.
    mov rsi, [r13 + 8]
    test rsi, rsi
    jz .bad
    cmp byte [rsi], 'h'
    jne .argsBad
    cmp byte [rsi + 1], 'e'
    jne .argsBad
    cmp byte [rsi + 2], 'l'
    jne .argsBad
    cmp byte [rsi + 3], 'l'
    jne .argsBad
    cmp byte [rsi + 4], 'o'
    jne .argsBad
    cmp byte [rsi + 5], 0
    jne .argsBad
    ; envp starts after the argv pointers and their NULL terminator.
    mov r14, r12
    inc r14
    shl r14, 3
    add r14, r13              ; argv array end
    mov rcx, [r14]            ; envp[0]
    test rcx, rcx
    jz .argsBad
    cmp byte [rcx], 'X'
    jne .argsBad
    cmp byte [rcx + 1], 'K'
    jne .argsBad
    cmp byte [rcx + 2], 'D'
    jne .argsBad
    cmp byte [rcx + 3], '='
    jne .argsBad
    cmp byte [rcx + 4], '1'
    jne .argsBad
    cmp byte [rcx + 5], 0
    jne .argsBad
    mov edi, 54
    mov eax, SYS_EXIT
    int 0x80
.argsBad:
    mov edi, 55
    mov eax, SYS_EXIT
    int 0x80
.ok:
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
