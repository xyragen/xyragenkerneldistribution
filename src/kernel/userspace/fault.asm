; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Ring 3 exception handling. An exception raised by a user thread does not
; panic the kernel: the current process is marked dead with status
; 128 + vector and the thread exits through the scheduler.

%include "interrupts.inc"
%include "scheduler.inc"

global userFault

extern currentThread
extern procExit
extern threadExit
extern userTestStatus

section .text

; userFault(rdi = saved register frame) -> does not return.
userFault:
    mov eax, [rdi + REGS_VECTOR]
    add eax, 128
    mov ecx, eax
    mov rax, [rel currentThread]
    test rax, rax
    jz .exit
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .noProc
    mov esi, ecx
    call procExit
    jmp .exit
.noProc:
    mov [rel userTestStatus], ecx
.exit:
    xor edi, edi
    call threadExit
