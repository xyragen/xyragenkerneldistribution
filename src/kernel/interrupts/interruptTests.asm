; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Interrupt subsystem self tests: IDTR state, software interrupt gate, timer ticks.

global runInterruptTests

extern testPass
extern testFail
extern idt
extern timerTicks
extern timerHz
extern apicTimerActive
extern apicTimerHz
extern cpuHasApic
extern rdtscRead

%define TSC_TIMEOUT 5000000000

section .bss
alignb 16
idtrCopy: resb 16

section .rodata
nameIdt: db "idt loaded", 0
nameGate: db "interrupt gate", 0
nameTimer: db "timer ticks", 0
nameApic: db "apic timer", 0
reasonIdt: db "idtr limit or base mismatch", 0
reasonTimer: db "timer ticks did not advance", 0
reasonApic: db "local APIC timer not active or ticks did not advance", 0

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

    ; When the CPU reports a local APIC, the APIC timer must be active at
    ; the configured rate and must keep advancing timerTicks.
    cmp byte [rel cpuHasApic], 0
    je .apicPass
    cmp byte [rel apicTimerActive], 0
    je .apicFail
    mov eax, [rel apicTimerHz]
    cmp eax, [rel timerHz]
    jne .apicFail
    call rdtscRead
    mov rbx, rax
    mov r12, [rel timerTicks]
.waitApicTick:
    mov rax, [rel timerTicks]
    cmp rax, r12
    ja .apicPass
    call rdtscRead
    sub rax, rbx
    mov rcx, TSC_TIMEOUT
    cmp rax, rcx
    jb .waitApicTick
.apicFail:
    lea rdi, [rel nameApic]
    lea rsi, [rel reasonApic]
    call testFail
    jmp .done
.apicPass:
    lea rdi, [rel nameApic]
    call testPass
.done:
    pop r12
    pop rbx
    ret
