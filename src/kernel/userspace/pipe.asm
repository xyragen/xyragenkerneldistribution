; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Kernel pipes. Eight fixed pipes, each with a 512 byte ring buffer and an
; owner process id. System calls pass the calling process id, so a process
; can only use its own pipes. A process exit closes its pipes. pipeWrite
; and pipeRead take kernel pointers; system calls validate and copy user
; memory before they call these functions.

%include "userspace.inc"

global pipeInit
global pipeCreate
global pipeWrite
global pipeRead
global pipeReadBlocking
global pipeClose
global pipeCloseOwner

extern threadSleep

%define PIPE_COUNT       8
%define PIPE_DATA_SIZE   512
%define PIPE_HEAD        0
%define PIPE_TAIL        4
%define PIPE_USED        8
%define PIPE_ACTIVE      12
%define PIPE_OWNER       16
%define PIPE_DATA        24
%define PIPE_STRIDE      536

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

; pipeCreate(edi = owner pid) -> rax = pipe id 1..8, or -1 when all pipes
; are in use.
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
    mov [r8 + PIPE_OWNER], edi
    lea eax, [ecx + 1]
    ret
.fail:
    mov rax, -1
    ret

; pipeClose(edi = id, esi = owner pid) -> rax = 0 ok, -1 bad id or owner.
pipeClose:
    dec edi
    cmp edi, PIPE_COUNT
    jae .bad
    mov eax, edi
    imul rax, rax, PIPE_STRIDE
    lea rcx, [rel pipes]
    add rcx, rax
    cmp dword [rcx + PIPE_ACTIVE], 0
    je .bad
    cmp [rcx + PIPE_OWNER], esi
    jne .bad
    mov dword [rcx + PIPE_ACTIVE], 0
    mov dword [rcx + PIPE_HEAD], 0
    mov dword [rcx + PIPE_TAIL], 0
    mov dword [rcx + PIPE_USED], 0
    mov dword [rcx + PIPE_OWNER], 0
    xor eax, eax
    ret
.bad:
    mov rax, -1
    ret

; pipeCloseOwner(edi = owner pid): closes every pipe owned by the process.
pipeCloseOwner:
    lea r8, [rel pipes]
    xor ecx, ecx
.loop:
    cmp ecx, PIPE_COUNT
    jae .done
    cmp dword [r8 + PIPE_ACTIVE], 0
    je .next
    cmp [r8 + PIPE_OWNER], edi
    jne .next
    mov dword [r8 + PIPE_ACTIVE], 0
    mov dword [r8 + PIPE_HEAD], 0
    mov dword [r8 + PIPE_TAIL], 0
    mov dword [r8 + PIPE_USED], 0
    mov dword [r8 + PIPE_OWNER], 0
.next:
    add r8, PIPE_STRIDE
    inc ecx
    jmp .loop
.done:
    xor eax, eax
    ret

; pipeReadBlocking(rdi = id, rsi = destination, rdx = length, ecx = owner)
; -> rax = bytes. Sleeps one tick while the caller pipe is empty. Returns 0
; after the pipe is closed and -1 for a bad id or another owner.
pipeReadBlocking:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r13, rsi
    mov r14, rdx
    mov r15d, ecx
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
    cmp [rbx + PIPE_OWNER], r15d
    jne .bad
    cmp dword [rbx + PIPE_USED], 0
    jne .ready
    mov edi, 1
    call threadSleep
    jmp .retry
.ready:
    mov edi, r12d
    mov rsi, r13
    mov rdx, r14
    mov ecx, r15d
    call pipeRead
    jmp .out
.closed:
    xor eax, eax
    jmp .out
.bad:
    mov rax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; pipeWrite(rdi = id, rsi = source, rdx = length, ecx = owner)
; -> rax = bytes written or -1 for a bad id or another owner.
pipeWrite:
    push rbx
    push r12
    push r13
    push r14
    mov r10d, ecx
    dec edi
    cmp edi, PIPE_COUNT
    jae .fail
    mov eax, edi
    imul rax, rax, PIPE_STRIDE
    lea rbx, [rel pipes]
    add rbx, rax
    cmp dword [rbx + PIPE_ACTIVE], 0
    je .fail
    cmp [rbx + PIPE_OWNER], r10d
    jne .fail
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

; pipeRead(rdi = id, rsi = destination, rdx = length, ecx = owner)
; -> rax = bytes read or -1 for a bad id or another owner.
pipeRead:
    push rbx
    push r12
    push r13
    push r14
    mov r10d, ecx
    dec edi
    cmp edi, PIPE_COUNT
    jae .fail
    mov eax, edi
    imul rax, rax, PIPE_STRIDE
    lea rbx, [rel pipes]
    add rbx, rax
    cmp dword [rbx + PIPE_ACTIVE], 0
    je .fail
    cmp [rbx + PIPE_OWNER], r10d
    jne .fail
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
