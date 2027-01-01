; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; CPU identification with CPUID, feature flags, MSR and control register helpers.

global cpuDetect
global cpuVendor
global cpuBrand
global cpuMaxLeaf
global cpuMaxExtLeaf
global cpuFeaturesEcx
global cpuFeaturesEdx
global cpuStructEbx
global cpuStructEcx
global cpuStructEdx
global cpuExtEcx
global cpuExtEdx
global cpuHasApic
global cpuHasMsr
global cpuHasTsc
global cpuHasPcid
global cpuHasX2Apic
global cpuHasTscDeadline
global cpuHasInvariantTsc
global cpuHasLa57
global cpuHas1GbPages
global cpuHasSmep
global cpuHasSmap
global cpuHasNx
global cpuHasUmip
global msrRead
global msrWrite
global rdtscRead
global readCr2
global readCr3
global writeCr3
global readCr4
global cpuEnableHardening

section .bss
alignb 4
cpuVendor: resb 13
cpuBrand: resb 49
cpuMaxLeaf: resd 1
cpuMaxExtLeaf: resd 1
cpuFeaturesEcx: resd 1
cpuFeaturesEdx: resd 1
cpuStructEbx: resd 1
cpuStructEcx: resd 1
cpuStructEdx: resd 1
cpuExtEcx: resd 1
cpuExtEdx: resd 1
cpuHasApic: resb 1
cpuHasMsr: resb 1
cpuHasTsc: resb 1
cpuHasPcid: resb 1
cpuHasX2Apic: resb 1
cpuHasTscDeadline: resb 1
cpuHasInvariantTsc: resb 1
cpuHasLa57: resb 1
cpuHas1GbPages: resb 1
cpuHasSmep: resb 1
cpuHasSmap: resb 1
cpuHasNx: resb 1
cpuHasUmip: resb 1

section .text

cpuDetect:
    push rbx

    xor eax, eax
    cpuid
    mov [rel cpuMaxLeaf], eax
    mov [rel cpuVendor], ebx
    mov [rel cpuVendor + 4], edx
    mov [rel cpuVendor + 8], ecx

    mov eax, 1
    cpuid
    mov [rel cpuFeaturesEdx], edx
    mov [rel cpuFeaturesEcx], ecx

    mov eax, 7
    cmp eax, [rel cpuMaxLeaf]
    ja .noLeaf7
    xor ecx, ecx
    cpuid
    mov [rel cpuStructEbx], ebx
    mov [rel cpuStructEcx], ecx
    mov [rel cpuStructEdx], edx
.noLeaf7:

    mov eax, 0x80000000
    cpuid
    mov [rel cpuMaxExtLeaf], eax
    cmp eax, 0x80000001
    jb .noExt
    mov eax, 0x80000001
    cpuid
    mov [rel cpuExtEdx], edx
    mov [rel cpuExtEcx], ecx
.noExt:

    cmp dword [rel cpuMaxExtLeaf], 0x80000004
    jb .noBrand
    mov eax, 0x80000002
    cpuid
    mov [rel cpuBrand], eax
    mov [rel cpuBrand + 4], ebx
    mov [rel cpuBrand + 8], ecx
    mov [rel cpuBrand + 12], edx
    mov eax, 0x80000003
    cpuid
    mov [rel cpuBrand + 16], eax
    mov [rel cpuBrand + 20], ebx
    mov [rel cpuBrand + 24], ecx
    mov [rel cpuBrand + 28], edx
    mov eax, 0x80000004
    cpuid
    mov [rel cpuBrand + 32], eax
    mov [rel cpuBrand + 36], ebx
    mov [rel cpuBrand + 40], ecx
    mov [rel cpuBrand + 44], edx
.noBrand:

    cmp dword [rel cpuMaxExtLeaf], 0x80000007
    jb .noAdv
    mov eax, 0x80000007
    xor ecx, ecx
    cpuid
    test edx, 1 << 8
    setnz al
    mov [rel cpuHasInvariantTsc], al
.noAdv:

    mov eax, [rel cpuFeaturesEdx]
    test eax, 1 << 4
    setnz cl
    mov [rel cpuHasTsc], cl
    test eax, 1 << 5
    setnz cl
    mov [rel cpuHasMsr], cl
    test eax, 1 << 9
    setnz cl
    mov [rel cpuHasApic], cl

    mov eax, [rel cpuFeaturesEcx]
    test eax, 1 << 17
    setnz cl
    mov [rel cpuHasPcid], cl
    test eax, 1 << 21
    setnz cl
    mov [rel cpuHasX2Apic], cl
    test eax, 1 << 24
    setnz cl
    mov [rel cpuHasTscDeadline], cl

    mov eax, [rel cpuStructEbx]
    test eax, 1 << 7
    setnz cl
    mov [rel cpuHasSmep], cl
    test eax, 1 << 20
    setnz cl
    mov [rel cpuHasSmap], cl

    mov eax, [rel cpuStructEcx]
    test eax, 1 << 2
    setnz cl
    mov [rel cpuHasUmip], cl
    test eax, 1 << 16
    setnz cl
    mov [rel cpuHasLa57], cl

    mov eax, [rel cpuExtEdx]
    test eax, 1 << 20
    setnz cl
    mov [rel cpuHasNx], cl
    test eax, 1 << 26
    setnz cl
    mov [rel cpuHas1GbPages], cl

    pop rbx
    ret

; msrRead(rdi = msr) -> rax = 64-bit value
msrRead:
    mov ecx, edi
    rdmsr
    shl rdx, 32
    or rax, rdx
    ret

; msrWrite(rdi = msr, rsi = value)
msrWrite:
    mov ecx, edi
    mov rax, rsi
    mov rdx, rsi
    shr rdx, 32
    wrmsr
    ret

; rdtscRead() -> rax = time stamp counter
rdtscRead:
    rdtsc
    shl rdx, 32
    or rax, rdx
    ret

readCr2:
    mov rax, cr2
    ret

readCr3:
    mov rax, cr3
    ret

; writeCr3(rdi = new CR3)
writeCr3:
    mov cr3, rdi
    ret

readCr4:
    mov rax, cr4
    ret

; cpuEnableHardening(): sets CR4.SMEP and CR4.SMAP when CPUID reports them.
cpuEnableHardening:
    mov rax, cr4
    cmp byte [rel cpuHasSmep], 0
    je .noSmep
    or rax, 1 << 20
.noSmep:
    cmp byte [rel cpuHasSmap], 0
    je .noSmap
    or rax, 1 << 21
.noSmap:
    mov cr4, rax
    ret
