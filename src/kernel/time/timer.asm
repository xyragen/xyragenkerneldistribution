; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; PIT channel 0 periodic timer. IRQ0 handler advances the tick counter and
; drives the scheduler.

global timerInit
global timerHandler
global timerTicks
global timerHz

extern schedulerTick

section .bss
alignb 8
timerTicks: resq 1
timerHz: resd 1

section .text

; timerInit(rdi = frequency in Hz, clamped to 18..10000)
timerInit:
    test rdi, rdi
    jz .default
    cmp rdi, 18
    jae .lowOk
    mov edi, 18
.lowOk:
    cmp rdi, 10000
    jbe .highOk
    mov edi, 10000
.highOk:
    jmp .prog
.default:
    mov edi, 1000
.prog:
    mov [rel timerHz], edi
    mov eax, 1193182
    xor edx, edx
    div edi
    test eax, eax
    jnz .divOk
    mov eax, 1
.divOk:
    cmp eax, 65536
    jb .divFits
    mov eax, 65535
.divFits:
    mov ecx, eax
    mov al, 0x36                ; channel 0, lobyte/hibyte, mode 3, binary
    out 0x43, al
    mov eax, ecx
    out 0x40, al
    mov al, ah
    out 0x40, al
    mov qword [rel timerTicks], 0
    ret

; timerHandler(): called from the IRQ dispatcher with interrupts disabled.
timerHandler:
    inc qword [rel timerTicks]
    jmp schedulerTick
