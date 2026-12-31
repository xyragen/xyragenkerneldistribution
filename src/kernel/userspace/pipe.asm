; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Kernel pipes. Eight fixed pipes, each with a 512 byte ring buffer.
; pipeWrite and pipeRead take kernel pointers; system calls validate and
; copy user memory before they call these functions.

%include "userspace.inc"

global pipeInit
global pipeCreate
global pipeWrite
global pipeRead
global pipeReadBlocking
global pipeClose

extern threadSleep

%define PIPE_COUNT       8
%define PIPE_DATA_SIZE   512
%define PIPE_STRIDE      528
%define PIPE_HEAD        0
%define PIPE_TAIL        4
%define PIPE_USED        8
%define PIPE_ACTIVE      12
%define PIPE_DATA        16

section .bss
alignb 16
pipes: resb PIPE_COUNT * PIPE_STRIDE

section .text

; pipeInit(): clears all pipe slots.
pipeInit:
    push rdi
    push rcx
    push rax
    lea rdi, [rel pipes]
    xor eax, eax
    mov ecx, (PIPE_COUNT * PIPE_STRIDE) / 8
    rep stosq
    pop rax
    pop rcx
    pop rdi
    ret

; pipeCreate() -> rax = pipe id 1..8, or -1 when all pipes are in use.
pipeCreate:
    lea r8, [rel pipes]
    xor ecx, ecx
.scan:
    cmp ecx, PIPE_COUNT
    jae .fail
    cmp dword [r8 + PIPE_ACTIVE], 0
    je .found
    add r8, PIPE_STRIDE
    inc ecx
    jmp .scan
.found:
    mov dword [r8 + PIPE_ACTIVE], 1
    mov dword [r8 + PIPE_HEAD], 0
    mov dword [r8 + PIPE_TAIL], 0
    mov dword [r8 + PIPE_USED], 0
    lea eax, [ecx + 1]
    ret
.fail:
    mov rax, -1
    ret

; pipeClose(edi = id) -> eax = 0 ok, -1 bad id.
pipeClose:
    dec edi
    cmp edi, PIPE_COUNT
    jae .bad
    mov eax, edi
    imul rax, rax, PIPE_STRIDE
    lea rcx, [rel pipes]
    add rcx, rax
    mov dword [rcx + PIPE_ACTIVE], 0
    mov dword [rcx + PIPE_HEAD], 0
    mov dword [rcx + PIPE_TAIL], 0
    mov dword [rcx + PIPE_USED], 0
    xor eax, eax
    ret
.bad:
    mov eax, -1
    ret

; pipeReadBlocking(rdi = id, rsi = destination, rdx = length) -> rax = bytes.
; Sleeps one tick while an open pipe is empty. Returns 0 after close.
pipeReadBlocking:
    push rbx
    push r12
    push r13
    push r14
    mov r12d, edi
    mov r13, rsi
    mov r14, rdx
.retry:
    mov eax, r12d
    dec eax
    cmp eax, PIPE_COUNT
    jae .bad
    imul rax, rax, PIPE_STRIDE
    lea rbx, [rel pipes]
    add rbx, rax
    cmp dword [rbx + PIPE_ACTIVE], 0
    je .closed
    cmp dword [rbx + PIPE_USED], 0
    jne .ready
    mov edi, 1
    call threadSleep
    jmp .retry
.ready:
    mov edi, r12d
    mov rsi, r13
    mov rdx, r14
    call pipeRead
    jmp .out
.closed:
    xor eax, eax
    jmp .out
.bad:
    mov rax, -1
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; pipeWrite(rdi = id, rsi = source, rdx = length) -> rax = bytes written or -1.
pipeWrite:
    push rbx
    push r12
    push r13
    push r14
    dec edi
    cmp edi, PIPE_COUNT
    jae .fail
    mov eax, edi
    imul rax, rax, PIPE_STRIDE
    lea rbx, [rel pipes]
    add rbx, rax
    cmp dword [rbx + PIPE_ACTIVE], 0
    je .fail
    mov eax, [rbx + PIPE_USED]
    mov ecx, PIPE_DATA_SIZE
    sub ecx, eax
    mov r11, rdx
    cmp r11, rcx
    jbe .lenOk
    mov r11d, ecx
.lenOk:
    xor r12d, r12d
    test r11, r11
    jz .done
    mov r13, rsi
    mov r14d, [rbx + PIPE_TAIL]
.copy:
    mov al, [r13]
    mov [rbx + r14 + PIPE_DATA], al
    inc r13
    inc r14d
    cmp r14d, PIPE_DATA_SIZE
    jb .noWrap
    xor r14d, r14d
.noWrap:
    inc r12
    cmp r12, r11
    jb .copy
    mov [rbx + PIPE_TAIL], r14d
    add [rbx + PIPE_USED], r11d
.done:
    mov rax, r11
    jmp .out
.fail:
    mov rax, -1
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; pipeRead(rdi = id, rsi = destination, rdx = length) -> rax = bytes read or -1.
pipeRead:
    push rbx
    push r12
    push r13
    push r14
    dec edi
    cmp edi, PIPE_COUNT
    jae .fail
    mov eax, edi
    imul rax, rax, PIPE_STRIDE
    lea rbx, [rel pipes]
    add rbx, rax
    cmp dword [rbx + PIPE_ACTIVE], 0
    je .fail
    mov eax, [rbx + PIPE_USED]
    mov r11, rdx
    cmp r11, rax
    jbe .lenOk
    mov r11d, eax
.lenOk:
    xor r12d, r12d
    test r11, r11
    jz .done
    mov r13, rsi
    mov r14d, [rbx + PIPE_HEAD]
.copy:
    mov al, [rbx + r14 + PIPE_DATA]
    mov [r13], al
    inc r13
    inc r14d
    cmp r14d, PIPE_DATA_SIZE
    jb .noWrap
    xor r14d, r14d
.noWrap:
    inc r12
    cmp r12, r11
    jb .copy
    mov [rbx + PIPE_HEAD], r14d
    sub [rbx + PIPE_USED], r11d
.done:
    mov rax, r11
    jmp .out
.fail:
    mov rax, -1
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
