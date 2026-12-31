; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Context switch between kernel threads. Saves callee saved registers on the
; current stack, stores RSP through oldRsp, loads newRsp and returns into the
; other thread.

global switchContext

section .text

; switchContext(rdi = &oldRsp, rsi = newRsp)
switchContext:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov [rdi], rsp
    mov rsp, rsi
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
