; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Ring 3 exception handling. A not present page fault from a user access
; inside the process heap break range or in the stack growth range below
; the initial stack page allocates a zeroed page, maps it read and write
; with NX and returns so the faulting instruction retries. All other
; exceptions kill the process with a signal number and end the thread
; through the scheduler; the kernel keeps running.

%define SIGILL   4
%define SIGTRAP  5
%define SIGFPE   8
%define SIGSEGV  11

%include "interrupts.inc"
%include "scheduler.inc"
%include "userspace.inc"

global userFault

extern currentThread
extern procSignal
extern procDeliverSignal
extern threadExit
extern userTestStatus
extern procGet
extern pmmAllocPage
extern pmmFreePage
extern userMapPage
extern pagingLevel
extern pagingNxFlag
extern readCr2

section .text

; userFault(rdi = saved register frame) -> returns after a handled fault.
userFault:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov eax, [r12 + REGS_VECTOR]
    cmp eax, 14
    jne .kill
    mov ecx, [r12 + REGS_ERROR]
    test ecx, 1
    jnz .kill
    test ecx, 4
    jz .kill
    call readCr2
    mov r13, rax
    mov rax, [rel currentThread]
    test rax, rax
    jz .kill
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .kill
    call procGet
    test rax, rax
    jz .kill
    mov r14, rax
    mov rcx, USER_HEAP_BASE
    cmp r13, rcx
    jb .kill
    cmp r13, [r14 + PROC_BREAK]
    jb .map
    mov rcx, USER_STACK_GROW_MIN
    cmp r13, rcx
    jb .kill
    mov rcx, USER_STACK_BASE
    cmp r13, rcx
    jae .kill
.map:
    mov r15, r13
    and r15, -0x1000
    call pmmAllocPage
    test rax, rax
    jz .kill
    mov rbx, rax
    mov rdi, [r14 + PROC_ROOT]
    movzx esi, byte [rel pagingLevel]
    mov rdx, r15
    mov rcx, rbx
    mov r8d, 2
    or r8, [rel pagingNxFlag]
    call userMapPage
    test eax, eax
    jnz .freePage
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.freePage:
    mov rdi, rbx
    call pmmFreePage
.kill:
    mov eax, [r12 + REGS_VECTOR]
    mov ecx, SIGSEGV
    cmp eax, 0
    jne .sigTrap
    mov ecx, SIGFPE
    jmp .sigReady
.sigTrap:
    cmp eax, 1
    jne .sigIll
    mov ecx, SIGTRAP
    jmp .sigReady
.sigIll:
    cmp eax, 6
    jne .sigReady
    mov ecx, SIGILL
.sigReady:
    mov r15d, ecx
    mov rax, [rel currentThread]
    test rax, rax
    jz .exit
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .noProc
    call procGet
    test rax, rax
    jz .noProc
    mov rbx, rax
    cmp r15d, 9
    je .defaultKill
    mov edx, r15d
    dec edx
    mov rax, [rbx + PROC_SIGHAND + rdx * 8]
    cmp rax, 1
    jbe .defaultKill
    bt dword [rbx + PROC_SIGMASK], edx
    jc .defaultKill
    mov r8, [rbx + PROC_SIGREST + rdx * 8]
    mov rdi, rbx
    mov rsi, r12
    mov rcx, rax
    mov edx, r15d
    call procDeliverSignal
    test eax, eax
    jnz .defaultKill
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.defaultKill:
    mov edi, [rbx + PROC_PID]
    mov esi, r15d
    call procSignal
    jmp .exit
.noProc:
    mov [rel userTestStatus], r15d
.exit:
    xor edi, edi
    call threadExit
