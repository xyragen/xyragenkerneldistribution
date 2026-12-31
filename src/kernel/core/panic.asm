; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Panic and unhandled exception reporting.

%include "interrupts.inc"

global kernelPanic
global exceptionHandler

extern kprint
extern kprintHex
extern kprintDec
extern consolePutChar

section .rodata
msgPanic: db "PANIC: ", 0
msgAt: db " at ", 0
msgHalted: db "system halted", 10, 0
msgNewline: db 10, 0
msgException: db "EXCEPTION ", 0
msgVector: db " vector=", 0
msgError: db " error=", 0
msgRip: db "rip=", 0
msgCs: db " cs=", 0
msgRflags: db " rflags=", 0
msgRax: db "rax=", 0
msgRbx: db " rbx=", 0
msgRcx: db " rcx=", 0
msgRdx: db " rdx=", 0
msgRsi: db "rsi=", 0
msgRdi: db " rdi=", 0
msgRbp: db " rbp=", 0
msgRsp: db " rsp=", 0
msgCr2: db "cr2=", 0
msgSpace: db " ", 0

exc0: db "#DE divide error", 0
exc1: db "#DB debug", 0
exc2: db "NMI", 0
exc3: db "#BP breakpoint", 0
exc4: db "#OF overflow", 0
exc5: db "#BR bound range", 0
exc6: db "#UD invalid opcode", 0
exc7: db "#NM device not available", 0
exc8: db "#DF double fault", 0
exc9: db "coprocessor overrun", 0
exc10: db "#TS invalid TSS", 0
exc11: db "#NP segment not present", 0
exc12: db "#SS stack segment", 0
exc13: db "#GP general protection", 0
exc14: db "#PF page fault", 0
exc15: db "reserved", 0
exc16: db "#MF x87 floating point", 0
exc17: db "#AC alignment check", 0
exc18: db "#MC machine check", 0
exc19: db "#XM SIMD floating point", 0
exc20: db "#VE virtualization", 0
exc21: db "#CP control protection", 0
excUnknown: db "unknown exception", 0

excNameTable:
    dq exc0, exc1, exc2, exc3, exc4, exc5, exc6, exc7
    dq exc8, exc9, exc10, exc11, exc12, exc13, exc14, exc15
    dq exc16, exc17, exc18, exc19, exc20, exc21

section .text

; kernelPanic(rdi = message, rsi = source file, rdx = line)
kernelPanic:
    cli
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    lea rdi, [rel msgNewline]
    call kprint
    lea rdi, [rel msgPanic]
    call kprint
    mov rdi, rbx
    call kprint
    lea rdi, [rel msgAt]
    call kprint
    mov rdi, r12
    call kprint
    mov edi, ':'
    call consolePutChar
    mov rdi, r13
    call kprintDec
    mov edi, 10
    call consolePutChar
    lea rdi, [rel msgHalted]
    call kprint
.halt:
    cli
    hlt
    jmp .halt

; exceptionHandler(rdi = saved register frame). Prints state and halts.
exceptionHandler:
    cli
    push rbx
    mov rbx, rdi

    lea rdi, [rel msgNewline]
    call kprint
    lea rdi, [rel msgException]
    call kprint
    mov eax, [rbx + REGS_VECTOR]
    cmp eax, 22
    jb .nameOk
    lea rdi, [rel excUnknown]
    jmp .printName
.nameOk:
    lea rcx, [rel excNameTable]
    mov rdi, [rcx + rax * 8]
.printName:
    call kprint
    lea rdi, [rel msgVector]
    call kprint
    mov edi, [rbx + REGS_VECTOR]
    call kprintDec
    lea rdi, [rel msgError]
    call kprint
    mov edi, [rbx + REGS_ERROR]
    call kprintHex
    mov edi, 10
    call consolePutChar

    lea rdi, [rel msgRip]
    call kprint
    mov rdi, [rbx + REGS_RIP]
    call kprintHex
    lea rdi, [rel msgCs]
    call kprint
    mov rdi, [rbx + REGS_CS]
    call kprintHex
    lea rdi, [rel msgRflags]
    call kprint
    mov rdi, [rbx + REGS_RFLAGS]
    call kprintHex
    mov edi, 10
    call consolePutChar

    lea rdi, [rel msgRax]
    call kprint
    mov rdi, [rbx + REGS_RAX]
    call kprintHex
    lea rdi, [rel msgRbx]
    call kprint
    mov rdi, [rbx + REGS_RBX]
    call kprintHex
    lea rdi, [rel msgRcx]
    call kprint
    mov rdi, [rbx + REGS_RCX]
    call kprintHex
    lea rdi, [rel msgRdx]
    call kprint
    mov rdi, [rbx + REGS_RDX]
    call kprintHex
    mov edi, 10
    call consolePutChar

    lea rdi, [rel msgRsi]
    call kprint
    mov rdi, [rbx + REGS_RSI]
    call kprintHex
    lea rdi, [rel msgRdi]
    call kprint
    mov rdi, [rbx + REGS_RDI]
    call kprintHex
    lea rdi, [rel msgRbp]
    call kprint
    mov rdi, [rbx + REGS_RBP]
    call kprintHex
    lea rdi, [rel msgRsp]
    call kprint
    mov rdi, [rbx + REGS_RSP]
    call kprintHex
    mov edi, 10
    call consolePutChar

    cmp dword [rbx + REGS_VECTOR], 14
    jne .noCr2
    lea rdi, [rel msgCr2]
    call kprint
    mov rax, cr2
    mov rdi, rax
    call kprintHex
    mov edi, 10
    call consolePutChar
.noCr2:
    lea rdi, [rel msgHalted]
    call kprint
.halt:
    cli
    hlt
    jmp .halt
