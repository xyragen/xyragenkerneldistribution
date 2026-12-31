; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; CPU detection self tests.

global runCpuTests

extern testPass
extern testFail
extern cpuVendor
extern cpuMaxLeaf
extern cpuFeaturesEdx
extern cpuHasSmep
extern cpuHasSmap
extern rdtscRead
extern readCr4

section .rodata
nameVendor: db "cpu vendor", 0
nameFeatures: db "cpu features", 0
nameHarden: db "cpu smep smap", 0
nameTsc: db "rdtsc", 0
reasonVendor: db "empty vendor string", 0
reasonFeatures: db "no basic feature leaf", 0
reasonHarden: db "smep or smap reported but cr4 bit clear", 0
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

    call readCr4
    mov rbx, rax
    cmp byte [rel cpuHasSmep], 0
    je .noSmep
    test rbx, 1 << 20
    jz .hardenFail
.noSmep:
    cmp byte [rel cpuHasSmap], 0
    je .noSmap
    test rbx, 1 << 21
    jz .hardenFail
.noSmap:
    lea rdi, [rel nameHarden]
    call testPass
    jmp .hardenDone
.hardenFail:
    lea rdi, [rel nameHarden]
    lea rsi, [rel reasonHarden]
    call testFail
.hardenDone:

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
