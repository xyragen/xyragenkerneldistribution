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

extern privacyCheck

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
