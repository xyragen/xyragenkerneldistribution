; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Interrupt subsystem self tests: IDTR state, software interrupt gate, timer ticks.

global runInterruptTests

extern testPass
extern testFail
extern idt
extern timerTicks
extern rdtscRead

%define TSC_TIMEOUT 5000000000

section .bss
alignb 16
idtrCopy: resb 16

section .rodata
nameIdt: db "idt loaded", 0
nameGate: db "interrupt gate", 0
nameTimer: db "timer ticks", 0
reasonIdt: db "idtr limit or base mismatch", 0
reasonTimer: db "timer ticks did not advance", 0

section .text
runInterruptTests:
    push rbx
    push r12

    ; Verify IDTR points at our table.
    sidt [rel idtrCopy]
    cmp word [rel idtrCopy], 256 * 16 - 1
    jne .idtFail
    lea rax, [rel idt]
    cmp [rel idtrCopy + 2], rax
    jne .idtFail
    lea rdi, [rel nameIdt]
    call testPass
    jmp .gateTest
.idtFail:
    lea rdi, [rel nameIdt]
    lea rsi, [rel reasonIdt]
    call testFail

.gateTest:
    ; An unused vector must go through the gate, dispatch and return.
    int 0x80
    lea rdi, [rel nameGate]
    call testPass

    ; The PIT must advance timerTicks through IRQ0.
    call rdtscRead
    mov rbx, rax
    mov r12, [rel timerTicks]
.waitTick:
    mov rax, [rel timerTicks]
    cmp rax, r12
    ja .tickOk
    call rdtscRead
    sub rax, rbx
    mov rcx, TSC_TIMEOUT
    cmp rax, rcx
    jb .waitTick
    lea rdi, [rel nameTimer]
    lea rsi, [rel reasonTimer]
    call testFail
    jmp .done
.tickOk:
    lea rdi, [rel nameTimer]
    call testPass
.done:
    pop r12
    pop rbx
    ret
