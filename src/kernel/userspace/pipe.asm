; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Kernel pipes. Eight fixed pipes, each with a 512 byte ring buffer. Legacy
; pipe calls carry an owner process id and reject another owner. POSIX pipe
; descriptors use reference counts on the read and write ends, so forked
; children can share a pipe and the end is closed when the last descriptor
; is closed. pipeWrite and pipeRead take kernel pointers; system calls
; validate and copy user memory before they call these functions.

%include "userspace.inc"
%include "errno.inc"

global pipeInit
global pipeCreate
global pipeAlloc
global pipeWrite
global pipeRead
global pipeReadBlocking
global pipeFdWrite
global pipeFdRead
global pipeClose
global pipeCloseOwner
global pipeRef
global pipeRelease

extern threadSleep
extern procHasPending

%define PIPE_COUNT       8
%define PIPE_DATA_SIZE   512
%define PIPE_HEAD        0
%define PIPE_TAIL        4
%define PIPE_USED        8
%define PIPE_ACTIVE      12
%define PIPE_OWNER       16
%define PIPE_READERS     20
%define PIPE_WRITERS     24
%define PIPE_DATA        32
%define PIPE_STRIDE      544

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

; pipeReset(rdi = pipe slot): clears the counters of a pipe slot.
pipeReset:
    mov dword [rdi + PIPE_HEAD], 0
    mov dword [rdi + PIPE_TAIL], 0
    mov dword [rdi + PIPE_USED], 0
    mov dword [rdi + PIPE_ACTIVE], 0
    mov dword [rdi + PIPE_OWNER], 0
    mov dword [rdi + PIPE_READERS], 0
    mov dword [rdi + PIPE_WRITERS], 0
    ret

; pipeSlot(edi = id) -> rax = slot pointer or 0. Accepts ids 1..8.
pipeSlot:
    lea eax, [edi - 1]
    cmp eax, PIPE_COUNT
    jae .bad
    imul rax, rax, PIPE_STRIDE
    lea rcx, [rel pipes]
    add rax, rcx
    cmp dword [rax + PIPE_ACTIVE], 0
    je .bad
    ret
.bad:
    xor eax, eax
    ret

; pipeCreate(edi = owner pid) -> rax = pipe id 1..8, or -1 when all pipes
; are in use. A legacy pipe is owned by one process.
pipeCreate:
    mov r9d, edi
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
    mov rdi, r8
    call pipeReset
    mov dword [r8 + PIPE_ACTIVE], 1
    mov [r8 + PIPE_OWNER], r9d
    mov dword [r8 + PIPE_READERS], 1
    mov dword [r8 + PIPE_WRITERS], 1
    lea eax, [ecx + 1]
    ret
.fail:
    mov rax, -1
    ret

; pipeAlloc() -> rax = pipe id 1..8 with one reader and one writer, or -1.
pipeAlloc:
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
    mov rdi, r8
    call pipeReset
    mov dword [r8 + PIPE_ACTIVE], 1
    mov dword [r8 + PIPE_READERS], 1
    mov dword [r8 + PIPE_WRITERS], 1
    lea eax, [ecx + 1]
    ret
.fail:
    mov rax, -1
    ret

; pipeRef(edi = id, esi = write flag) -> eax = 0 ok, -1 bad id. Adds one
; descriptor reference to the selected end.
pipeRef:
    push rbx
    push r12
    mov r12d, esi
    call pipeSlot
    test rax, rax
    jz .bad
    test r12d, r12d
    jz .reader
    inc dword [rax + PIPE_WRITERS]
    xor eax, eax
    jmp .out
.reader:
    inc dword [rax + PIPE_READERS]
    xor eax, eax
    jmp .out
.bad:
    mov rax, -1
.out:
    pop r12
    pop rbx
    ret

; pipeRelease(edi = id, esi = write flag) -> eax = 0. Drops one descriptor
; reference, and frees the pipe when both end counts reach zero.
pipeRelease:
    push rbx
    push r12
    mov r12d, esi
    call pipeSlot
    test rax, rax
    jz .done
    test r12d, r12d
    jz .reader
    cmp dword [rax + PIPE_WRITERS], 0
    je .check
    dec dword [rax + PIPE_WRITERS]
    jmp .check
.reader:
    cmp dword [rax + PIPE_READERS], 0
    je .check
    dec dword [rax + PIPE_READERS]
.check:
    mov ecx, [rax + PIPE_READERS]
    or ecx, [rax + PIPE_WRITERS]
    jnz .done
    mov rdi, rax
    call pipeReset
.done:
    xor eax, eax
    pop r12
    pop rbx
    ret

; pipeClose(edi = id, esi = owner pid) -> rax = 0 ok, -1 bad id or owner.
pipeClose:
    push rbx
    call pipeSlot
    test rax, rax
    jz .bad
    cmp [rax + PIPE_OWNER], esi
    jne .bad
    mov rdi, rax
    call pipeReset
    xor eax, eax
    pop rbx
    ret
.bad:
    mov rax, -1
    pop rbx
    ret

; pipeCloseOwner(edi = owner pid): closes every legacy pipe owned by the
; process.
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
    mov rdi, r8
    call pipeReset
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
    mov edi, r12d
    call pipeSlot
    test rax, rax
    jz .closed
    mov rbx, rax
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
    mov edi, edi
    call pipeSlot
    test rax, rax
    jz .fail
    mov rbx, rax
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
    mov edi, edi
    call pipeSlot
    test rax, rax
    jz .fail
    mov rbx, rax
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

; pipeFdWrite(rdi = id, rsi = source, rdx = length) -> rax = bytes written,
; -EPIPE when no reader remains and -EBADF for a bad pipe id. Sleeps one tick
; while the buffer is full and a reader is still present.
pipeFdWrite:
    push rbx
    push r12
    push r13
    push r14
    mov r14d, edi
    mov r12, rsi
    mov r13, rdx
.retry:
    mov edi, r14d
    call pipeSlot
    test rax, rax
    jz .bad
    mov rbx, rax
    cmp dword [rbx + PIPE_READERS], 0
    je .epipe
    test r13, r13
    jz .zero
    mov eax, [rbx + PIPE_USED]
    cmp eax, PIPE_DATA_SIZE
    jae .full
    mov ecx, PIPE_DATA_SIZE
    sub ecx, eax
    mov r11, r13
    cmp r11, rcx
    jbe .lenOk
    mov r11d, ecx
.lenOk:
    xor r8d, r8d
    mov r9, r12
    mov r10d, [rbx + PIPE_TAIL]
.copy:
    mov al, [r9]
    mov [rbx + r10 + PIPE_DATA], al
    inc r9
    inc r10d
    cmp r10d, PIPE_DATA_SIZE
    jb .noWrap
    xor r10d, r10d
.noWrap:
    inc r8
    cmp r8, r11
    jb .copy
    mov [rbx + PIPE_TAIL], r10d
    add [rbx + PIPE_USED], r11d
    mov rax, r11
    jmp .out
.full:
    call procHasPending
    test eax, eax
    jnz .intr
    mov edi, 1
    call threadSleep
    jmp .retry
.intr:
    mov rax, -EINTR
    jmp .out
.zero:
    xor eax, eax
    jmp .out
.epipe:
    mov rax, -EPIPE
    jmp .out
.bad:
    mov rax, -EBADF
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; pipeFdRead(rdi = id, rsi = destination, rdx = length) -> rax = bytes read,
; 0 at end of file after every writer closed, or -EBADF for a bad pipe id.
; Blocks one tick at a time while the pipe is empty and a writer remains.
pipeFdRead:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov ebp, edi
    mov r12, rsi
    mov r13, rdx
.retry:
    mov edi, ebp
    call pipeSlot
    test rax, rax
    jz .bad
    mov rbx, rax
    test r13, r13
    jz .zero
    mov eax, [rbx + PIPE_USED]
    test eax, eax
    jz .empty
    mov r11, r13
    cmp r11, rax
    jbe .lenOk
    mov r11d, eax
.lenOk:
    xor r14d, r14d
    mov r15, r12
    mov r10d, [rbx + PIPE_HEAD]
.copy:
    mov al, [rbx + r10 + PIPE_DATA]
    mov [r15], al
    inc r15
    inc r10d
    cmp r10d, PIPE_DATA_SIZE
    jb .noWrap
    xor r10d, r10d
.noWrap:
    inc r14
    cmp r14, r11
    jb .copy
    mov [rbx + PIPE_HEAD], r10d
    sub [rbx + PIPE_USED], r11d
    mov rax, r11
    jmp .out
.empty:
    cmp dword [rbx + PIPE_WRITERS], 0
    je .zero
    call procHasPending
    test eax, eax
    jnz .intr
    mov edi, 1
    call threadSleep
    jmp .retry
.intr:
    mov rax, -EINTR
    jmp .out
.zero:
    xor eax, eax
    jmp .out
.bad:
    mov rax, -EBADF
.out:
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
