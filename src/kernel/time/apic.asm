; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Local APIC timer driver in xAPIC MMIO mode. The timer is calibrated for
; 10 ms against PIT channel 2, then runs in periodic mode on vector 32
; (IRQ0). When no usable local APIC exists the caller keeps the PIT.

global apicTimerInit
global apicEoi
global apicTimerActive
global apicTimerHz

extern pagingMapPage
extern pagingNxFlag
extern cpuHasApic
extern msrRead
extern msrWrite
extern picMask

%define APIC_MSR_BASE       0x1B
%define LAPIC_EOI           0xB0
%define LAPIC_SVR           0xF0
%define LAPIC_LVT_TIMER     0x320
%define LAPIC_LVT_LINT0     0x350
%define LAPIC_LVT_LINT1     0x360
%define LAPIC_TIMER_INIT    0x380
%define LAPIC_TIMER_CURRENT 0x390
%define LAPIC_TIMER_DIV     0x3E0
%define APIC_LVT_MASK       0x10000
%define APIC_PTE_FLAGS      0x1 | 0x2 | 0x10

section .bss
alignb 8
apicBase: resq 1
apicTimerActive: resb 1
alignb 4
apicTimerHz: resd 1

section .text

; apicTimerInit(edi = frequency in Hz) -> eax = 0 ok, -1 not available.
apicTimerInit:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    cmp byte [rel cpuHasApic], 0
    je .fail
    mov r15d, edi
    mov edi, APIC_MSR_BASE
    call msrRead
    mov rbx, rax
    test rbx, 1 << 10           ; x2APIC mode enabled: stay on the PIT
    jnz .fail
    test rbx, 1 << 11           ; global APIC enable
    jnz .enabled
    mov rdi, APIC_MSR_BASE
    mov rsi, rbx
    or rsi, 1 << 11
    call msrWrite
.enabled:
    mov rax, rbx
    mov rcx, 0x000FFFFFFFFFF000
    and rax, rcx
    test rax, rax
    jz .fail
    mov [rel apicBase], rax
    mov rdi, rax
    mov rsi, rax
    mov rdx, APIC_PTE_FLAGS
    or rdx, [rel pagingNxFlag]
    call pagingMapPage
    test eax, eax
    jnz .fail
    mov rbp, [rel apicBase]

    ; Mask all local sources first, then enable the APIC with spurious 0xFF.
    mov dword [rbp + LAPIC_LVT_TIMER], APIC_LVT_MASK
    mov dword [rbp + LAPIC_LVT_LINT0], APIC_LVT_MASK
    mov dword [rbp + LAPIC_LVT_LINT1], APIC_LVT_MASK
    mov dword [rbp + LAPIC_SVR], 0x1FF
    mov dword [rbp + LAPIC_EOI], 0

    ; Start PIT channel 2 in one-shot mode for about 10 ms (11932 ticks).
    in al, 0x61
    and al, 0xFC
    out 0x61, al
    mov al, 0xB0
    out 0x43, al
    mov eax, 11932
    out 0x42, al
    mov al, ah
    out 0x42, al
    in al, 0x61
    or al, 0x01
    and al, 0xFD
    out 0x61, al

    ; Run the LAPIC timer with divide by 16 and full initial count.
    mov dword [rbp + LAPIC_TIMER_DIV], 0x3
    mov dword [rbp + LAPIC_TIMER_INIT], 0xFFFFFFFF
    mov ecx, 0x2000000
.waitPit:
    in al, 0x61
    test al, 0x20
    jnz .pitDone
    dec ecx
    jnz .waitPit
    jmp .stopFail
.pitDone:
    mov eax, [rbp + LAPIC_TIMER_CURRENT]
    mov r12d, 0xFFFFFFFF
    sub r12d, eax               ; elapsed LAPIC counts in 10 ms
    test r12d, r12d
    jz .stopFail
    mov dword [rbp + LAPIC_TIMER_INIT], 0
    mov rax, r12
    imul rax, rax, 100
    xor edx, edx
    mov ecx, r15d
    div rcx
    test rax, rax
    jz .stopFail
    mov rcx, 0xFFFFFFFF
    cmp rax, rcx
    jbe .countOk
    mov rax, rcx
.countOk:
    mov r13d, eax
    ; Periodic mode, vector 32 (IRQ0), unmasked.
    mov dword [rbp + LAPIC_LVT_TIMER], 0x00020020
    mov [rbp + LAPIC_TIMER_INIT], r13d
    mov [rel apicTimerHz], r15d
    mov byte [rel apicTimerActive], 1
    xor edi, edi
    call picMask
    xor eax, eax
    jmp .out
.stopFail:
    mov dword [rbp + LAPIC_TIMER_INIT], 0
.fail:
    mov eax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; apicEoi(): sends an end of interrupt when the local APIC timer is active.
; Preserves no registers other than the stack pointer.
apicEoi:
    cmp byte [rel apicTimerActive], 0
    je .done
    mov rax, [rel apicBase]
    mov dword [rax + LAPIC_EOI], 0
.done:
    ret
