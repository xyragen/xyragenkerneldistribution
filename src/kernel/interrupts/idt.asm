; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Interrupt descriptor table, exception and IRQ stubs, and dispatch.

%include "interrupts.inc"
%include "config.inc"

global idtInit
global interruptsInit
global idtPointer
global idt
global irqRegister
global interruptDispatch

extern exceptionHandler
extern picSendEoi
extern picRemap
extern picUnmask
extern timerHandler
extern syscallDispatch
%if CONFIG_USERSPACE
extern userFault
%endif

section .bss
alignb 16
idt: resb 256 * 16
alignb 8
irqHandlers: resq 16

section .data
align 8
idtPointer:
    dw 256 * 16 - 1
    dq idt

section .text

; interruptsInit(): remap the PIC, load the IDT, register and unmask IRQ0 (PIT).
interruptsInit:
    push rbx
    call picRemap
    call idtInit
    xor edi, edi
    lea rsi, [rel timerHandler]
    call irqRegister
    xor edi, edi
    call picUnmask
    pop rbx
    ret

; idtInit(): fills all 256 gates with the stubs and loads IDTR.
idtInit:
    push rbx
    lea rdi, [rel idt]
    lea rsi, [rel isrStubTable]
    xor ecx, ecx
.fill:
    mov rax, [rsi + rcx * 8]
    mov rdx, rax
    and rdx, 0xFFFF
    mov r8, 0x08
    shl r8, 16
    or rdx, r8
    xor r8d, r8d
    cmp ecx, 8
    jne .noIst
    mov r8d, 1
.noIst:
    shl r8, 32
    or rdx, r8
    mov r8, 0x8E
    cmp ecx, 0x80
    jne .dplOk
    mov r8, 0xEE
.dplOk:
    shl r8, 40
    or rdx, r8
    mov r8, rax
    shr r8, 16
    and r8, 0xFFFF
    shl r8, 48
    or rdx, r8
    mov r9, rcx
    shl r9, 4
    add r9, rdi
    mov [r9], rdx
    shr rax, 32
    mov [r9 + 8], rax
    inc ecx
    cmp ecx, 256
    jb .fill
    lidt [rel idtPointer]
    pop rbx
    ret

; irqRegister(rdi = irq 0..15, rsi = handler) -> eax 0 ok, -1 bad irq
irqRegister:
    cmp rdi, 16
    jae .bad
    lea rax, [rel irqHandlers]
    mov [rax + rdi * 8], rsi
    xor eax, eax
    ret
.bad:
    mov eax, -1
    ret

; interruptDispatch(rdi = registers frame) -> returns to the stub.
interruptDispatch:
    push rbx
    mov rbx, rdi
    mov eax, [rbx + REGS_VECTOR]
    cmp eax, 0x80
    je .syscall
    cmp eax, 32
    jb .exception
    cmp eax, 48
    jb .irq
    xor eax, eax
    pop rbx
    ret
.syscall:
    mov rdi, rbx
    call syscallDispatch
    xor eax, eax
    pop rbx
    ret
.exception:
%if CONFIG_USERSPACE
    mov rax, [rbx + REGS_CS]
    test al, 3
    jz .kernelException
    mov rdi, rbx
    call userFault
    xor eax, eax
    pop rbx
    ret
%endif
.kernelException:
    mov rdi, rbx
    call exceptionHandler
    cli
.halt:
    hlt
    jmp .halt
.irq:
    sub eax, 32
    mov ecx, eax
    mov edi, ecx
    push rcx
    call picSendEoi
    pop rcx
    lea rdx, [rel irqHandlers]
    mov rax, [rdx + rcx * 8]
    test rax, rax
    jz .done
    mov edi, ecx
    call rax
.done:
    xor eax, eax
    pop rbx
    ret

%macro ISR_NOERROR 1
isrStub%1:
    push qword 0
    push qword %1
    jmp commonStub
%endmacro

%macro ISR_ERROR 1
isrStub%1:
    push qword %1
    jmp commonStub
%endmacro

%assign vec 0
%rep 256
    %if vec == 8 || vec == 10 || vec == 11 || vec == 12 || vec == 13 || vec == 14 || vec == 17 || vec == 21 || vec == 29 || vec == 30
        ISR_ERROR vec
    %else
        ISR_NOERROR vec
    %endif
    %assign vec vec + 1
%endrep

isrStubTable:
%assign vec 0
%rep 256
    dq isrStub%+vec
    %assign vec vec + 1
%endrep

commonStub:
    push rax
    push rbx
    push rcx
    push rdx
    push rsi
    push rdi
    push rbp
    push r8
    push r9
    push r10
    push r11
    push r12
    push r13
    push r14
    push r15
    mov rdi, rsp
    call interruptDispatch
    pop r15
    pop r14
    pop r13
    pop r12
    pop r11
    pop r10
    pop r9
    pop r8
    pop rbp
    pop rdi
    pop rsi
    pop rdx
    pop rcx
    pop rbx
    pop rax
    add rsp, 16
    iretq
