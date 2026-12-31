; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Kernel entry. Offset 0 is the 32-bit Legacy BIOS entry. Offset 8 holds the
; absolute address of the 64-bit entry (longEntry) for the UEFI loader.
; Both paths enter longEntry with RBX = bootInfo pointer and RSP = 0x90000.

%include "bootInfo.inc"
%include "config.inc"

default abs

bits 32

global _start
global longEntry

extern kernelMain
extern gdtPointer
extern kernelStackTop
extern __data_end
extern __kernel_end

section .text.entry

_start:
    jmp short biosEntry
    times 6 nop
kernelLongEntry:
    dq longEntry

; Offset 16: Legacy BIOS entry in flat 32-bit protected mode, paging off.
biosEntry:
    cli
    mov esp, 0x90000

    ; Long mode support check.
    mov eax, 0x80000000
    cpuid
    cmp eax, 0x80000001
    jb .noLongMode
    mov eax, 0x80000001
    cpuid
    test edx, 1 << 29
    jz .noLongMode
    mov esi, edx
    xor ebp, ebp
%if CONFIG_CPU_LA57
    mov eax, 7
    xor ecx, ecx
    cpuid
    test ecx, 1 << 16
    jz .la57CheckDone
    mov ebp, 1
.la57CheckDone:
%endif
    mov ebx, BOOTINFO_ADDR
    test ebp, ebp
    jnz .build5Level

    ; Zero the early page tables at 0x2000 (PML4, PDPT, four PDs).
    mov edi, 0x2000
    xor eax, eax
    mov ecx, (6 * 4096) / 4
    rep stosd

    ; PML4[0] -> PDPT at 0x3000.
    mov dword [0x2000], 0x3003
    mov dword [0x2004], 0

    ; PDPT[0..3] -> PDs at 0x4000, 0x5000, 0x6000, 0x7000.
    mov edi, 0x3000
    mov eax, 0x4003
    mov ecx, 4
.ptLoop:
    mov [edi], eax
    mov dword [edi + 4], 0
    add edi, 8
    add eax, 0x1000
    dec ecx
    jnz .ptLoop

    ; 2048 entries of 2 MiB identity pages covering the first 4 GiB.
    mov edi, 0x4000
    mov eax, 0x83
    mov ecx, 2048
.pdLoop:
    mov [edi], eax
    mov dword [edi + 4], 0
    add edi, 8
    add eax, 0x200000
    dec ecx
    jnz .pdLoop
    jmp .tablesDone

.build5Level:
    ; PML5 at 0x2000, PML4 at 0x3000, PDPT at 0x4000, PDs at 0x5000..0x8000.
    mov edi, 0x2000
    xor eax, eax
    mov ecx, (7 * 4096) / 4
    rep stosd
    mov dword [0x2000], 0x3003
    mov dword [0x2004], 0
    mov dword [0x3000], 0x4003
    mov dword [0x3004], 0
    mov edi, 0x4000
    mov eax, 0x5003
    mov ecx, 4
.ptLoop5:
    mov [edi], eax
    mov dword [edi + 4], 0
    add edi, 8
    add eax, 0x1000
    dec ecx
    jnz .ptLoop5
    mov edi, 0x5000
    mov eax, 0x83
    mov ecx, 2048
.pdLoop5:
    mov [edi], eax
    mov dword [edi + 4], 0
    add edi, 8
    add eax, 0x200000
    dec ecx
    jnz .pdLoop5
    mov eax, cr4
    or eax, 1 << 12
    mov cr4, eax

.tablesDone:
    ; Enable PAE and paging.
    mov eax, cr4
    or eax, 1 << 5
    mov cr4, eax
    mov eax, 0x2000
    mov cr3, eax

    mov ecx, 0xC0000080
    rdmsr
    or eax, 1 << 8
    test esi, 1 << 20
    jz .noNx
    or eax, 1 << 11
.noNx:
    wrmsr

    mov eax, cr0
    or eax, (1 << 31) | (1 << 16) | 1
    mov cr0, eax

    lgdt [bootstrapGdtDesc]
    jmp 0x08:longEntry

.noLongMode:
    mov esi, .noLmMsg
    mov edi, 0xB8000
.nlmLoop:
    lodsb
    test al, al
    jz .halt
    mov ah, 0x4F
    stosw
    jmp .nlmLoop
.halt:
    cli
    hlt
    jmp .halt
.noLmMsg: db "XKD requires an x86_64 CPU with long mode", 0

align 8
bootstrapGdt:
    dq 0
    dq 0x00AF9A000000FFFF   ; 0x08 64-bit code
    dq 0x00CF92000000FFFF   ; 0x10 64-bit data
bootstrapGdtEnd:
bootstrapGdtDesc:
    dw bootstrapGdtEnd - bootstrapGdt - 1
    dd bootstrapGdt

bits 64

longEntry:
    cli
    ; UEFI boots with firmware page tables. Install early identity tables.
    cmp byte [rbx + BOOTINFO_OFF_LOADERNAME], 'u'
    jne .skipEarlyPaging
    call setupEarlyPaging64
.skipEarlyPaging:

    ; Clear BSS while still on the temporary stack at 0x90000.
    lea rdi, [rel __data_end]
    lea rcx, [rel __kernel_end]
    sub rcx, rdi
    xor eax, eax
    rep stosb

    ; Load the kernel GDT and reload CS.
    lgdt [rel gdtPointer]
    push qword 0x08
    lea rax, [rel .reloadCs]
    push rax
    retfq
.reloadCs:
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov ss, ax
    xor eax, eax
    mov fs, ax
    mov gs, ax

    lea rsp, [rel kernelStackTop]
    xor ebp, ebp
    mov rdi, rbx
    call kernelMain
.halt:
    cli
    hlt
    jmp .halt

; Builds the same early identity map as biosEntry from 64-bit mode.
setupEarlyPaging64:
    mov rax, cr4
    test rax, 1 << 12
    jnz .fiveLevel

    mov edi, 0x2000
    xor eax, eax
    mov ecx, (6 * 4096) / 4
    rep stosd

    mov dword [0x2000], 0x3003
    mov dword [0x2004], 0

    mov edi, 0x3000
    mov eax, 0x4003
    mov ecx, 4
.ptLoop:
    mov [rdi], rax
    add rdi, 8
    add eax, 0x1000
    dec ecx
    jnz .ptLoop

    mov edi, 0x4000
    mov eax, 0x83
    mov ecx, 2048
.pdLoop:
    mov [rdi], rax
    add rdi, 8
    add rax, 0x200000
    dec ecx
    jnz .pdLoop

    mov rax, cr4
    or rax, 1 << 5
    mov cr4, rax
    mov eax, 0x2000
    mov cr3, rax
    ret

.fiveLevel:
    mov edi, 0x2000
    xor eax, eax
    mov ecx, (7 * 4096) / 4
    rep stosd

    mov dword [0x2000], 0x3003
    mov dword [0x2004], 0
    mov dword [0x3000], 0x4003
    mov dword [0x3004], 0

    mov edi, 0x4000
    mov eax, 0x5003
    mov ecx, 4
.ptLoop5:
    mov [rdi], rax
    add rdi, 8
    add eax, 0x1000
    dec ecx
    jnz .ptLoop5

    mov edi, 0x5000
    mov eax, 0x83
    mov ecx, 2048
.pdLoop5:
    mov [rdi], rax
    add rdi, 8
    add rax, 0x200000
    dec ecx
    jnz .pdLoop5

    mov eax, 0x2000
    mov cr3, rax
    ret
