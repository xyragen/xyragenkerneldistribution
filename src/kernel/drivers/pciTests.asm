; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Self tests for PCI configuration space access and the privacy gate.

%include "pci.inc"
%include "privacy.inc"

global runPciTests

extern pciConfigRead32
extern pciReadIds
extern pciScanBus
extern pciRegistryInit
extern pciRegistryScan
extern pciBindDrivers
extern pciFindClass
extern pciDevices
extern pciDeviceCount
extern privacyInit
extern privacyAuditTotal
extern privacyAddRule
extern privacyRemoveRule
extern testPass
extern testFail

section .rodata
tRead: db "pci config read", 0
tGate: db "pci privacy gate", 0
rRead: db "pci scan or config read failed", 0
rGate: db "pci privacy decision mismatch", 0
tReg: db "pci device registry", 0
rReg: db "pci registry scan, class lookup or driver binding failed", 0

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
    jmp .regTest
.gateFail:
    lea rdi, [rel tGate]
    lea rsi, [rel rGate]
    call testFail

.regTest:
    call pciRegistryInit
    cmp dword [rel pciDeviceCount], 0
    jne .regFail
    call pciRegistryScan
    cmp dword [rel pciDeviceCount], 2
    jb .regFail
    mov edi, PCI_CLASS_AHCI
    mov esi, 0xFFFFFF
    call pciFindClass
    test eax, eax
    js .regFail
    mov r12d, eax
    shl eax, 5
    lea rbx, [rel pciDevices]
    add rbx, rax
    cmp dword [rbx + PCI_DEV_DRIVER], PCI_DRV_NONE
    jne .regFail
    mov edi, 0xFF0000
    mov esi, 0xFFFFFF
    call pciFindClass
    cmp eax, -1
    jne .regFail
    ; A non kernel subject without the PCI capability stays unbound.
    mov edi, 7
    xor esi, esi
    call pciBindDrivers
    test eax, eax
    jnz .regFail
    cmp dword [rbx + PCI_DEV_DRIVER], PCI_DRV_NONE
    jne .regFail
    ; An explicit deny rule blocks binding even for the kernel subject.
    mov edi, PRIV_CLASS_PCI
    xor esi, esi
    mov edx, PRIV_ACTION_DENY
    call privacyAddRule
    test eax, eax
    jnz .regFail
    xor edi, edi
    xor esi, esi
    call pciBindDrivers
    test eax, eax
    jnz .regFail
    cmp dword [rbx + PCI_DEV_DRIVER], PCI_DRV_NONE
    jne .regFail
    mov edi, PRIV_CLASS_PCI
    xor esi, esi
    call privacyRemoveRule
    test eax, eax
    jnz .regFail
    xor edi, edi
    xor esi, esi
    call pciBindDrivers
    test eax, eax
    jz .regFail
    cmp dword [rbx + PCI_DEV_DRIVER], PCI_DRV_AHCI
    jne .regFail
    xor edi, edi
    xor esi, esi
    call pciBindDrivers
    test eax, eax
    jnz .regFail
    lea rdi, [rel tReg]
    call testPass
    jmp .done
.regFail:
    lea rdi, [rel tReg]
    lea rsi, [rel rReg]
    call testFail
.done:
    pop r12
    pop rbx
    ret
