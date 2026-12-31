; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; CPU detection self tests.

global runCpuTests

extern testPass
extern testFail
extern cpuVendor
extern cpuMaxLeaf
extern cpuFeaturesEdx
extern rdtscRead

section .rodata
nameVendor: db "cpu vendor", 0
nameFeatures: db "cpu features", 0
nameTsc: db "rdtsc", 0
reasonVendor: db "empty vendor string", 0
reasonFeatures: db "no basic feature leaf", 0
reasonTsc: db "time stamp counter did not advance", 0

section .text
runCpuTests:
    push rbx

    lea rax, [rel cpuVendor]
    cmp byte [rax], 0
    je .vendorFail
    lea rcx, [rel cpuVendor]
    cmp byte [rcx + 11], 0
    je .vendorFail
    lea rdi, [rel nameVendor]
    call testPass
    jmp .vendorDone
.vendorFail:
    lea rdi, [rel nameVendor]
    lea rsi, [rel reasonVendor]
    call testFail
.vendorDone:

    cmp dword [rel cpuMaxLeaf], 1
    jb .featFail
    cmp dword [rel cpuFeaturesEdx], 0
    je .featFail
    lea rdi, [rel nameFeatures]
    call testPass
    jmp .featDone
.featFail:
    lea rdi, [rel nameFeatures]
    lea rsi, [rel reasonFeatures]
    call testFail
.featDone:

    call rdtscRead
    mov rbx, rax
    call rdtscRead
    cmp rax, rbx
    jbe .tscFail
    lea rdi, [rel nameTsc]
    call testPass
    jmp .done
.tscFail:
    lea rdi, [rel nameTsc]
    lea rsi, [rel reasonTsc]
    call testFail
.done:
    pop rbx
    ret
