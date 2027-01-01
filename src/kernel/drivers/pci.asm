; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; PCI configuration space access through ports 0xCF8 and 0xCFC, plus a bus
; scan and a privacy gated identifier read for user subjects.

%include "pci.inc"
%include "privacy.inc"

global pciConfigRead32
global pciConfigWrite32
global pciReadIds
global pciScanBus
global pciRegistryInit
global pciRegistryAdd
global pciRegistryScan
global pciBindDrivers
global pciFindClass
global pciDevices
global pciDeviceCount

extern privacyCheck

section .bss
alignb 16
pciDevices: resb PCI_REG_MAX * PCI_DEV_STRIDE
pciDeviceCount: resd 1

section .rodata
align 4
pciBindRules:
    dd PCI_CLASS_AHCI, 0x00FFFFFF, PCI_DRV_AHCI, 0
    dd PCI_CLASS_NVME, 0x00FFFFFF, PCI_DRV_NVME, 0
    dd 0, 0, 0, 0

section .text

; pciConfigRead32(edi = bus, esi = slot, edx = function, ecx = offset)
; Returns eax = configuration dword, or 0xFFFFFFFF for invalid arguments.
pciConfigRead32:
    cmp edi, 256
    jae .bad
    cmp esi, 32
    jae .bad
    cmp edx, 8
    jae .bad
    test ecx, 3
    jnz .bad
    cmp ecx, 0x100
    jae .bad
    mov eax, edi
    shl eax, 16
    mov r8d, esi
    shl r8d, 11
    or eax, r8d
    mov r8d, edx
    shl r8d, 8
    or eax, r8d
    mov r8d, ecx
    or eax, r8d
    or eax, 0x80000000
    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    in eax, dx
    ret
.bad:
    mov eax, 0xFFFFFFFF
    ret

; pciConfigWrite32(edi = bus, esi = slot, edx = function, ecx = offset,
; r8d = value) -> eax = 0 ok, -1 for invalid arguments.
pciConfigWrite32:
    cmp edi, 256
    jae .bad
    cmp esi, 32
    jae .bad
    cmp edx, 8
    jae .bad
    test ecx, 3
    jnz .bad
    cmp ecx, 0x100
    jae .bad
    mov eax, edi
    shl eax, 16
    mov r9d, esi
    shl r9d, 11
    or eax, r9d
    mov r9d, edx
    shl r9d, 8
    or eax, r9d
    mov r9d, ecx
    or eax, r9d
    or eax, 0x80000000
    mov dx, 0xCF8
    out dx, eax
    mov eax, r8d
    mov dx, 0xCFC
    out dx, eax
    xor eax, eax
    ret
.bad:
    mov eax, -1
    ret

; pciReadIds(edi = bus, esi = slot, edx = function, ecx = subject, r8d = caps)
; Returns the vendor and device dword, or 0xFFFFFFFF when the privacy policy
; denies the PCI class for the subject. The decision is audited by the engine.
pciReadIds:
    push rbx
    push r12
    push r13
    mov ebx, edi
    mov r12d, esi
    mov r13d, edx
    mov edi, PRIV_CLASS_PCI
    mov esi, ecx
    mov edx, r8d
    call privacyCheck
    test eax, eax
    jz .denied
    mov edi, ebx
    mov esi, r12d
    mov edx, r13d
    xor ecx, ecx
    call pciConfigRead32
    jmp .out
.denied:
    mov eax, 0xFFFFFFFF
.out:
    pop r13
    pop r12
    pop rbx
    ret

; pciScanBus(edi = bus) -> eax = number of present functions on the bus.
pciScanBus:
    push rbx
    push r12
    push r13
    push r14
    mov ebx, edi
    xor r12d, r12d
    xor r13d, r13d
.slotLoop:
    cmp r13d, 32
    jae .done
    mov edi, ebx
    mov esi, r13d
    xor edx, edx
    xor ecx, ecx
    call pciConfigRead32
    cmp eax, 0xFFFFFFFF
    je .nextSlot
    inc r12d
    mov edi, ebx
    mov esi, r13d
    xor edx, edx
    mov ecx, 0x0C
    call pciConfigRead32
    test eax, PCI_HEADER_MULTIFUNC
    jz .nextSlot
    mov r14d, 1
.funcLoop:
    cmp r14d, 8
    jae .nextSlot
    mov edi, ebx
    mov esi, r13d
    mov edx, r14d
    xor ecx, ecx
    call pciConfigRead32
    cmp eax, 0xFFFFFFFF
    je .nextFunc
    inc r12d
.nextFunc:
    inc r14d
    jmp .funcLoop
.nextSlot:
    inc r13d
    jmp .slotLoop
.done:
    mov eax, r12d
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; pciRegistryInit(): clears the device registry.
pciRegistryInit:
    push rdi
    push rcx
    push rax
    lea rdi, [rel pciDevices]
    xor eax, eax
    mov ecx, (PCI_REG_MAX * PCI_DEV_STRIDE) / 8
    cld
    rep stosq
    mov dword [rel pciDeviceCount], 0
    pop rax
    pop rcx
    pop rdi
    ret

; pciRegistryAdd(edi = bus, esi = slot, edx = function) -> eax = device index
; or -1 when the function is absent, the arguments are bad or the registry
; is full. Stores the identifiers, class code, BAR0 and IRQ line.
pciRegistryAdd:
    push rbx
    push r12
    push r13
    push r14
    mov ebx, edi
    mov r12d, esi
    mov r13d, edx
    cmp ebx, 256
    jae .bad
    cmp r12d, 32
    jae .bad
    cmp r13d, 8
    jae .bad
    mov eax, [rel pciDeviceCount]
    cmp eax, PCI_REG_MAX
    jae .bad
    mov edi, ebx
    mov esi, r12d
    mov edx, r13d
    xor ecx, ecx
    call pciConfigRead32
    cmp eax, 0xFFFFFFFF
    je .bad
    cmp ax, PCI_VENDOR_NONE
    je .bad
    mov eax, [rel pciDeviceCount]
    shl eax, 5
    lea r14, [rel pciDevices]
    add r14, rax
    mov edi, ebx
    mov esi, r12d
    mov edx, r13d
    xor ecx, ecx
    call pciConfigRead32
    mov [r14 + PCI_DEV_IDS], eax
    mov [r14 + PCI_DEV_BUS], ebx
    mov [r14 + PCI_DEV_SLOT], r12d
    mov [r14 + PCI_DEV_FUNC], r13d
    mov edi, ebx
    mov esi, r12d
    mov edx, r13d
    mov ecx, 0x08
    call pciConfigRead32
    shr eax, 8
    and eax, 0xFFFFFF
    mov [r14 + PCI_DEV_CLASS], eax
    mov edi, ebx
    mov esi, r12d
    mov edx, r13d
    mov ecx, 0x10
    call pciConfigRead32
    mov [r14 + PCI_DEV_BAR0], eax
    mov edi, ebx
    mov esi, r12d
    mov edx, r13d
    mov ecx, 0x3C
    call pciConfigRead32
    and eax, 0xFF
    mov [r14 + PCI_DEV_IRQ], eax
    mov dword [r14 + PCI_DEV_DRIVER], PCI_DRV_NONE
    mov eax, [rel pciDeviceCount]
    lea ecx, [eax + 1]
    mov [rel pciDeviceCount], ecx
    jmp .out
.bad:
    mov eax, -1
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; pciRegistryScan(): scans every bus, slot and function and registers each
; present function. Returns eax = number of devices in the registry.
pciRegistryScan:
    push rbx
    push r12
    push r13
    push r14
    push r15
    xor r12d, r12d
.busLoop:
    cmp r12d, 256
    jae .done
    xor r13d, r13d
.slotLoop:
    cmp r13d, 32
    jae .nextBus
    mov edi, r12d
    mov esi, r13d
    xor edx, edx
    xor ecx, ecx
    call pciConfigRead32
    cmp eax, 0xFFFFFFFF
    je .nextSlot
    mov edi, r12d
    mov esi, r13d
    xor edx, edx
    call pciRegistryAdd
    mov edi, r12d
    mov esi, r13d
    xor edx, edx
    mov ecx, 0x0C
    call pciConfigRead32
    test eax, PCI_HEADER_MULTIFUNC
    jz .nextSlot
    mov r14d, 1
.funcLoop:
    cmp r14d, 8
    jae .nextSlot
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    xor ecx, ecx
    call pciConfigRead32
    cmp eax, 0xFFFFFFFF
    je .nextFunc
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    call pciRegistryAdd
.nextFunc:
    inc r14d
    jmp .funcLoop
.nextSlot:
    inc r13d
    jmp .slotLoop
.nextBus:
    inc r12d
    jmp .busLoop
.done:
    mov eax, [rel pciDeviceCount]
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; pciBindDrivers(edi = subject, esi = capability mask): binds unbound
; devices that match a rule in pciBindRules when the privacy policy allows
; the PCI class for the subject. Returns eax = number of devices bound by
; this call; a denied subject binds nothing.
pciBindDrivers:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov edx, esi
    mov esi, edi
    mov edi, PRIV_CLASS_PCI
    call privacyCheck
    test eax, eax
    jz .denied
    xor r12d, r12d
    xor r13d, r13d
.devLoop:
    cmp r12d, [rel pciDeviceCount]
    jae .done
    mov eax, r12d
    shl eax, 5
    lea rbx, [rel pciDevices]
    add rbx, rax
    cmp dword [rbx + PCI_DEV_DRIVER], PCI_DRV_NONE
    jne .nextDev
    lea r14, [rel pciBindRules]
.ruleLoop:
    mov eax, [r14 + 4]
    test eax, eax
    jz .nextDev
    mov ecx, [rbx + PCI_DEV_CLASS]
    and ecx, eax
    cmp ecx, [r14]
    jne .nextRule
    mov eax, [r14 + 8]
    mov [rbx + PCI_DEV_DRIVER], eax
    inc r13d
    jmp .nextDev
.nextRule:
    add r14, 16
    jmp .ruleLoop
.nextDev:
    inc r12d
    jmp .devLoop
.done:
    mov eax, r13d
    jmp .out
.denied:
    xor eax, eax
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; pciFindClass(edi = class code, esi = mask) -> eax = first device index that
; matches, or -1.
pciFindClass:
    push rbx
    push r12
    push r13
    mov ebx, edi
    mov r12d, esi
    and ebx, r12d
    xor r13d, r13d
.loop:
    cmp r13d, [rel pciDeviceCount]
    jae .miss
    mov eax, r13d
    shl eax, 5
    lea rdx, [rel pciDevices]
    add rdx, rax
    mov eax, [rdx + PCI_DEV_CLASS]
    and eax, r12d
    cmp eax, ebx
    je .found
    inc r13d
    jmp .loop
.found:
    mov eax, r13d
    jmp .out
.miss:
    mov eax, -1
.out:
    pop r13
    pop r12
    pop rbx
    ret
