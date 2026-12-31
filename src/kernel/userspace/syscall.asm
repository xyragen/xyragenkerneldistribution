; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; System call dispatcher for int 0x80. The interrupt frame holds the user
; registers; the return value goes back in the saved RAX slot. User buffer
; pointers are checked against the user region before the kernel reads or
; writes them.

%include "interrupts.inc"
%include "userspace.inc"
%include "privacy.inc"
%include "scheduler.inc"

global syscallDispatch

extern consolePutChar
extern threadYield
extern threadSleep
extern threadExit
extern privacyCheck
extern currentThread
extern userBase
extern userTestStatus
extern pipeCreate
extern pipeWrite
extern pipeRead
extern timerTicks

section .text

; userCheckBuffer(rdi = buffer, rsi = length, rdx = max length)
; Returns eax = 1 when the range is inside the user region and within the
; maximum length, 0 otherwise. Clobbers only r8, r9 and eax.
userCheckBuffer:
    cmp rsi, rdx
    ja .bad
    mov r8, [rel userBase]
    cmp rdi, r8
    jb .bad
    lea r9, [rdi + rsi]
    lea r8, [r8 + USER_REGION_SIZE]
    cmp r9, r8
    ja .bad
    mov eax, 1
    ret
.bad:
    xor eax, eax
    ret

; syscallDispatch(rdi = pointer to saved register frame)
syscallDispatch:
    push rbx
    push r12
    push r13
    push r14
    mov r12, rdi
    mov rax, [r12 + REGS_RAX]
    cmp rax, SYS_WRITE
    je .write
    cmp rax, SYS_EXIT
    je .exit
    cmp rax, SYS_GETPID
    je .getpid
    cmp rax, SYS_YIELD
    je .yield
    cmp rax, SYS_SLEEP
    je .sleep
    cmp rax, SYS_HWID
    je .hwid
    cmp rax, SYS_PIPE
    je .pipe
    cmp rax, SYS_PIPE_WRITE
    je .pipeWrite
    cmp rax, SYS_PIPE_READ
    je .pipeRead
    cmp rax, SYS_GETTICKS
    je .ticks
    mov rax, -1
    jmp .ret

.write:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov rdi, rbx
    mov rsi, r13
    mov edx, USER_WRITE_MAX
    call userCheckBuffer
    test eax, eax
    jz .writeBad
    mov rcx, r13
.writeLoop:
    test rcx, rcx
    jz .writeDone
    push rcx
    movzx edi, byte [rbx]
    call consolePutChar
    pop rcx
    inc rbx
    dec rcx
    jmp .writeLoop
.writeDone:
    mov rax, r13
    jmp .ret
.writeBad:
    mov rax, -1
    jmp .ret

.exit:
    mov eax, [r12 + REGS_RDI]
    mov [rel userTestStatus], eax
    xor edi, edi
    call threadExit
.halt:
    cli
    hlt
    jmp .halt

.getpid:
    mov rax, [rel currentThread]
    mov eax, [rax + THREAD_TID]
    jmp .ret

.yield:
    call threadYield
    xor eax, eax
    jmp .ret

.sleep:
    mov rdi, [r12 + REGS_RDI]
    call threadSleep
    xor eax, eax
    jmp .ret

.hwid:
    mov rax, [rel currentThread]
    mov esi, [rax + THREAD_TID]
    mov edi, PRIV_CLASS_HWID
    xor edx, edx
    call privacyCheck
    test eax, eax
    jz .denied
    mov rax, 0x123456789ABCDEF0
    jmp .ret
.denied:
    mov rax, -1
    jmp .ret

.pipe:
    call pipeCreate
    jmp .ret

.pipeWrite:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov r14, [r12 + REGS_RDX]
    mov rdi, r13
    mov rsi, r14
    mov edx, USER_PIPE_MAX
    call userCheckBuffer
    test eax, eax
    jz .pipeBad
    mov edi, ebx
    mov rsi, r13
    mov rdx, r14
    call pipeWrite
    jmp .ret

.pipeRead:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov r14, [r12 + REGS_RDX]
    mov rdi, r13
    mov rsi, r14
    mov edx, USER_PIPE_MAX
    call userCheckBuffer
    test eax, eax
    jz .pipeBad
    mov edi, ebx
    mov rsi, r13
    mov rdx, r14
    call pipeRead
    jmp .ret

.pipeBad:
    mov rax, -1
    jmp .ret

.ticks:
    mov rax, [rel timerTicks]
    jmp .ret

.ret:
    mov [r12 + REGS_RAX], rax
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
