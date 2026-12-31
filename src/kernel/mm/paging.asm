; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Page table management for four and five level paging.
; pagingInit builds an identity map of all managed physical memory with 2 MiB
; pages and switches to the new tables. The level (4 or 5) follows CR4.LA57.

global pagingInit
global pagingTranslate
global pagingMapPage
global pagingUnmapPage
global pagingMap2m
global pagingGetEntry
global pagingRoot
global pagingLevel
global pagingNxFlag

extern pmmAllocPage
extern memHighestUsable
extern __kernel_start
extern __rodata_start
extern __data_start
extern __kernel_end
extern cpuExtEdx

%define PTE_PRESENT     0x1
%define PTE_WRITE       0x2
%define PTE_USER        0x4
%define PTE_PS          0x80
%define PTE_NX          0x8000000000000000
%define PTE_ADDR_MASK   0x000FFFFFFFFFF000
%define PTE_LARGE_MASK  0x000FFFFFFFE00000

section .bss
alignb 8
pagingRoot: resq 1
pagingLevel: resb 1
pagingReady: resb 1
pagingNxFlag: resq 1

section .text

pagingInit:
    push rbx
    push r12
    push r13

    ; NX is usable only when the CPU reports it and boot enabled EFER.NXE.
    xor eax, eax
    test dword [rel cpuExtEdx], 1 << 20
    jz .nxDone
    mov rax, PTE_NX
.nxDone:
    mov [rel pagingNxFlag], rax

    mov rax, cr4
    test eax, 1 << 12
    jz .four
    mov byte [rel pagingLevel], 5
    jmp .levelSet
.four:
    mov byte [rel pagingLevel], 4
.levelSet:

    call pmmAllocPage
    test rax, rax
    jz .fail
    mov [rel pagingRoot], rax

    ; Identity map [0, end) where end covers memory, kernel end and is capped at 4 GiB.
    mov r12, [rel memHighestUsable]
    lea rax, [rel __kernel_end]
    cmp r12, rax
    jae .endOk
    mov r12, rax
.endOk:
    add r12, 0x1FFFFF
    shr r12, 21
    shl r12, 21
    mov rax, 0x100000000
    cmp r12, rax
    jbe .capOk
    mov r12, rax
.capOk:
    xor r13d, r13d              ; current virtual = physical address
.mapLoop:
    cmp r13, r12
    jae .mapDone
    mov rdi, r13
    mov rsi, r13
    mov rdx, PTE_PRESENT | PTE_WRITE
    call pagingMap2m
    test eax, eax
    jnz .fail
    add r13, 0x200000
    jmp .mapLoop
.mapDone:
    mov rax, [rel pagingRoot]
    mov cr3, rax
    call pagingProtectKernel
    test eax, eax
    jnz .fail
    mov byte [rel pagingReady], 1
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop r13
    pop r12
    pop rbx
    ret

; pagingProtectKernel(): makes kernel text read only and executable, rodata
; read only with NX, and data plus bss writable with NX. Returns eax 0 ok.
pagingProtectKernel:
    push rbx
    push r12
    mov r12, [rel pagingNxFlag]
    lea rdi, [rel __kernel_start]
    lea rsi, [rel __rodata_start]
    xor edx, edx
    call pagingProtectRange
    test eax, eax
    jnz .fail
    lea rdi, [rel __rodata_start]
    lea rsi, [rel __data_start]
    mov rdx, r12
    call pagingProtectRange
    test eax, eax
    jnz .fail
    lea rdi, [rel __data_start]
    lea rsi, [rel __kernel_end]
    add rsi, 0xFFF
    and rsi, -0x1000
    mov rdx, r12
    or rdx, 2
    call pagingProtectRange
    test eax, eax
    jnz .fail
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop r12
    pop rbx
    ret

; pagingProtectRange(rdi = start va, rsi = end va, rdx = flags) -> eax 0 ok.
pagingProtectRange:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov rbx, rsi
    mov r13, rdx
.loop:
    cmp r12, rbx
    jae .ok
    mov rdi, r12
    mov rsi, r12
    mov rdx, r13
    call pagingMapPage
    test eax, eax
    jnz .fail
    add r12, 0x1000
    jmp .loop
.ok:
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop r13
    pop r12
    pop rbx
    ret

; pagingGetTable(rdi = virt, esi = target level, rdx = out table ptr) -> eax 0 ok, -1 fail
; Levels: 4/5 root, 3 PDPT, 2 PD, 1 PT. Splits 2 MiB pages when walking into a PT.
pagingGetTable:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15

    mov r12, rdi
    mov r13d, esi
    mov r14, rdx
    mov rbx, [rel pagingRoot]
    movzx ebp, byte [rel pagingLevel]

.walk:
    cmp ebp, r13d
    je .done
    lea ecx, [rbp - 1]
    imul ecx, ecx, 9
    add ecx, 12
    mov rdx, r12
    shr rdx, cl
    and edx, 511
    lea r15, [rbx + rdx * 8]
    mov rax, [r15]
    test al, 1
    jz .newTable
    cmp ebp, 2
    jne .follow
    test rax, PTE_PS
    jz .follow
    ; Split a 2 MiB page so a 4 KiB child table can be reached.
    mov rdi, rax
    mov rsi, r15
    call pagingSplitLarge
    test rax, rax
    jz .fail
    mov rax, [r15]
.follow:
    mov rcx, PTE_ADDR_MASK
    mov rbx, rax
    and rbx, rcx
    dec ebp
    jmp .walk
.newTable:
    call pmmAllocPage
    test rax, rax
    jz .fail
    mov rdx, rax
    or rdx, PTE_PRESENT | PTE_WRITE | PTE_USER
    mov [r15], rdx
    mov rbx, rax
    dec ebp
    jmp .walk
.done:
    mov [r14], rbx
    xor eax, eax
    jmp .out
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

; pagingSplitLarge(rdi = large page entry, rsi = slot address) -> rax = new PT phys or 0
pagingSplitLarge:
    push rbx
    push r12
    push r13
    push r14
    mov rbx, rdi                ; old entry
    mov r12, rsi                ; slot
    call pmmAllocPage
    test rax, rax
    jz .fail
    mov r14, rax                ; new PT

    ; PTE flags copied from the large entry: NX and low permission bits, PS cleared.
    mov rcx, PTE_NX
    mov r8, rbx
    and r8, rcx
    mov r9, rbx
    and r9, 0xFFF
    btr r9, 7
    or r9, PTE_PRESENT | PTE_WRITE
    or r9, r8
    mov r10, rbx
    mov rcx, PTE_LARGE_MASK
    and r10, rcx                ; 2 MiB base
    mov rdi, r14
    mov ecx, 512
.fill:
    mov rax, r10
    or rax, r9
    mov [rdi], rax
    add rdi, 8
    add r10, 0x1000
    dec ecx
    jnz .fill

    ; Point the old slot at the new PT.
    mov rax, r14
    or rax, PTE_PRESENT | PTE_WRITE
    test rbx, PTE_USER
    jz .noUser
    or rax, PTE_USER
.noUser:
    mov [r12], rax
    mov rax, r14
    jmp .out
.fail:
    xor eax, eax
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; pagingMap2m(rdi = virt, rsi = phys, rdx = flags) -> eax 0 ok, -1 fail
pagingMap2m:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
    mov rbx, rdx
    sub rsp, 8
    mov rdi, r12
    mov esi, 2
    mov rdx, rsp
    call pagingGetTable
    test eax, eax
    jnz .fail
    mov rdi, [rsp]
    mov rax, r12
    shr rax, 21
    and eax, 511
    mov rcx, [rdi + rax * 8]
    test cl, 1
    jz .store
    test rcx, PTE_PS
    jz .fail                    ; already a 4 KiB table
.store:
    mov rcx, PTE_LARGE_MASK
    and r13, rcx
    bts rbx, 7                  ; PS
    or r13, rbx
    or r13, PTE_PRESENT
    mov [rdi + rax * 8], r13
    invlpg [r12]
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    add rsp, 8
    pop r13
    pop r12
    pop rbx
    ret

; pagingMapPage(rdi = virt, rsi = phys, rdx = flags) -> eax 0 ok, -1 fail
pagingMapPage:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13, rsi
    mov rbx, rdx
    sub rsp, 8
    mov rdi, r12
    mov esi, 1
    mov rdx, rsp
    call pagingGetTable
    test eax, eax
    jnz .fail
    mov rdi, [rsp]
    mov rax, r12
    shr rax, 12
    and eax, 511
    mov rcx, PTE_ADDR_MASK
    and r13, rcx
    btr rbx, 7                  ; no PS in a 4 KiB entry
    or r13, rbx
    or r13, PTE_PRESENT
    mov [rdi + rax * 8], r13
    invlpg [r12]
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    add rsp, 8
    pop r13
    pop r12
    pop rbx
    ret

; pagingUnmapPage(rdi = virt) -> eax 0 ok, -1 not mapped or out of memory
pagingUnmapPage:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov rbx, [rel pagingRoot]
    movzx r13d, byte [rel pagingLevel]
.walk:
    lea ecx, [r13 - 1]
    imul ecx, ecx, 9
    add ecx, 12
    mov rax, r12
    shr rax, cl
    and eax, 511
    lea r14, [rbx + rax * 8]
    mov r15, [r14]
    test r15b, 1
    jz .notMapped
    cmp r13d, 1
    je .atPT
    cmp r13d, 2
    jne .descend
    test r15, PTE_PS
    jz .descend
    mov rdi, r15
    mov rsi, r14
    call pagingSplitLarge
    test rax, rax
    jz .fail
    mov r15, [r14]
.descend:
    mov rcx, PTE_ADDR_MASK
    mov rbx, r15
    and rbx, rcx
    dec r13d
    jmp .walk
.atPT:
    mov rax, r12
    shr rax, 12
    and eax, 511
    mov qword [rbx + rax * 8], 0
    invlpg [r12]
    xor eax, eax
    jmp .out
.notMapped:
    mov eax, -1
    jmp .out
.fail:
    mov eax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; pagingGetEntry(rdi = virt) -> rax = leaf entry or 0 when not present.
pagingGetEntry:
    mov r8, [rel pagingRoot]
    movzx r9d, byte [rel pagingLevel]
.loop:
    lea ecx, [r9 - 1]
    imul ecx, ecx, 9
    add ecx, 12
    mov rax, rdi
    shr rax, cl
    and eax, 511
    mov r10, [r8 + rax * 8]
    test r10b, 1
    jz .none
    cmp r9d, 1
    je .leaf
    cmp r9d, 2
    jne .down
    test r10, 0x80
    jnz .leaf
.down:
    mov r11, 0x000FFFFFFFFFF000
    mov r8, r10
    and r8, r11
    dec r9d
    jmp .loop
.leaf:
    mov rax, r10
    ret
.none:
    xor eax, eax
    ret

; pagingTranslate(rdi = virt) -> rax = physical address or 0 when not present
pagingTranslate:
    push rbx
    mov r8, [rel pagingRoot]
    movzx r9d, byte [rel pagingLevel]
.loop:
    lea ecx, [r9 - 1]
    imul ecx, ecx, 9
    add ecx, 12
    mov rax, rdi
    shr rax, cl
    and eax, 511
    mov rbx, [r8 + rax * 8]
    test bl, 1
    jz .notMapped
    cmp r9d, 2
    jne .checkLeaf
    test rbx, PTE_PS
    jz .checkLeaf
    mov rcx, PTE_LARGE_MASK
    mov rax, rbx
    and rax, rcx
    mov rcx, rdi
    and ecx, 0x1FFFFF
    add rax, rcx
    pop rbx
    ret
.checkLeaf:
    cmp r9d, 1
    jne .next
    mov rcx, PTE_ADDR_MASK
    mov rax, rbx
    and rax, rcx
    mov rcx, rdi
    and ecx, 0xFFF
    add rax, rcx
    pop rbx
    ret
.next:
    mov rcx, PTE_ADDR_MASK
    mov r8, rbx
    and r8, rcx
    dec r9d
    jmp .loop
.notMapped:
    xor eax, eax
    pop rbx
    ret
