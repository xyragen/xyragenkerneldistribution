; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Self tests for PCI configuration space access and the privacy gate.

%include "pci.inc"
%include "privacy.inc"

global runPciTests

extern pciConfigRead32
extern pciReadIds
extern pciScanBus
extern privacyInit
extern privacyAuditTotal
extern testPass
extern testFail

section .rodata
tRead: db "pci config read", 0
tGate: db "pci privacy gate", 0
rRead: db "pci scan or config read failed", 0
rGate: db "pci privacy decision mismatch", 0

section .text

runPciTests:
    push rbx
    push r12
    xor edi, edi
    call pciScanBus
    cmp eax, 2
    jb .readFail
    xor edi, edi
    xor esi, esi
    xor edx, edx
    xor ecx, ecx
    call pciConfigRead32
    cmp eax, 0xFFFFFFFF
    je .readFail
    mov ebx, eax
    cmp ax, 0xFFFF
    je .readFail
    lea rdi, [rel tRead]
    call testPass
    jmp .gateTest
.readFail:
    lea rdi, [rel tRead]
    lea rsi, [rel rRead]
    call testFail

.gateTest:
    call privacyInit
    xor edi, edi
    xor esi, esi
    xor edx, edx
    mov ecx, 5
    xor r8d, r8d
    call pciReadIds
    cmp eax, 0xFFFFFFFF
    jne .gateFail
    xor edi, edi
    xor esi, esi
    xor edx, edx
    mov ecx, 5
    mov r8d, PRIV_CAP_PCI
    call pciReadIds
    cmp eax, ebx
    jne .gateFail
    xor edi, edi
    xor esi, esi
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call pciReadIds
    cmp eax, ebx
    jne .gateFail
    cmp dword [rel privacyAuditTotal], 3
    jne .gateFail
    lea rdi, [rel tGate]
    call testPass
    jmp .done
.gateFail:
    lea rdi, [rel tGate]
    lea rsi, [rel rGate]
    call testFail
.done:
    pop r12
    pop rbx
    ret
