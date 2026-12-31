; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Saved register frame layout built by the common interrupt stub.
; Memory order from the stack pointer: r15, r14, r13, r12, r11, r10, r9, r8,
; rbp, rdi, rsi, rdx, rcx, rbx, rax, vector, error, rip, cs, rflags, rsp, ss.

%ifndef INTERRUPTS_INC
%define INTERRUPTS_INC

%define REGS_R15     0
%define REGS_R14     8
%define REGS_R13     16
%define REGS_R12     24
%define REGS_R11     32
%define REGS_R10     40
%define REGS_R9      48
%define REGS_R8      56
%define REGS_RBP     64
%define REGS_RDI     72
%define REGS_RSI     80
%define REGS_RDX     88
%define REGS_RCX     96
%define REGS_RBX     104
%define REGS_RAX     112
%define REGS_VECTOR  120
%define REGS_ERROR   128
%define REGS_RIP     136
%define REGS_CS      144
%define REGS_RFLAGS  152
%define REGS_RSP     160
%define REGS_SS      168

%endif
