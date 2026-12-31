; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Physical page allocator self tests.

global runPmmTests

extern testPass
extern testFail
extern pmmAllocPage
extern pmmFreePage
extern pmmAllocPages
extern pmmFreePages
extern pmmIsUsed
extern pmmTotalPages
extern pmmUsedPages
extern __kernel_start

section .rodata
nameStats: db "pmm stats", 0
nameAlloc: db "pmm alloc and free", 0
nameDouble: db "pmm double free", 0
nameContig: db "pmm contiguous alloc", 0
nameReserved: db "pmm reservations", 0
reasonStats: db "invalid page counts", 0
reasonAlloc: db "alloc failed, not aligned, not zeroed or not reusable", 0
reasonDouble: db "double free was not rejected", 0
reasonContig: db "contiguous alloc failed or not sequential", 0
reasonReserved: db "kernel or low memory marked free", 0

section .text
runPmmTests:
    push rbx
    push r12

    ; Stats.
    mov rax, [rel pmmTotalPages]
    test rax, rax
    jz .statsFail
    mov rcx, [rel pmmUsedPages]
    test rcx, rcx
    jz .statsFail
    cmp rcx, rax
    jae .statsFail
    lea rdi, [rel nameStats]
    call testPass
    jmp .allocTest
.statsFail:
    lea rdi, [rel nameStats]
    lea rsi, [rel reasonStats]
    call testFail

.allocTest:
    call pmmAllocPage
    test rax, rax
    jz .allocFail
    mov rbx, rax
    test rbx, 0xFFF
    jnz .allocFail
    cmp byte [rbx], 0
    jne .allocFail
    mov byte [rbx], 0xAA
    mov rdi, rbx
    call pmmIsUsed
    cmp eax, 1
    jne .allocFail
    mov rdi, rbx
    call pmmFreePage
    test eax, eax
    jnz .allocFail
    mov rdi, rbx
    call pmmIsUsed
    test eax, eax
    jnz .allocFail
    call pmmAllocPage
    cmp rax, rbx
    jne .allocFail
    mov rdi, rax
    call pmmFreePage
    lea rdi, [rel nameAlloc]
    call testPass
    jmp .doubleTest
.allocFail:
    lea rdi, [rel nameAlloc]
    lea rsi, [rel reasonAlloc]
    call testFail

.doubleTest:
    call pmmAllocPage
    test rax, rax
    jz .doubleFail
    mov rbx, rax
    mov rdi, rbx
    call pmmFreePage
    test eax, eax
    jnz .doubleFail
    mov rdi, rbx
    call pmmFreePage
    cmp eax, -1
    jne .doubleFail
    lea rdi, [rel nameDouble]
    call testPass
    jmp .contigTest
.doubleFail:
    lea rdi, [rel nameDouble]
    lea rsi, [rel reasonDouble]
    call testFail

.contigTest:
    mov edi, 4
    call pmmAllocPages
    test rax, rax
    jz .contigFail
    mov rbx, rax
    test rbx, 0xFFF
    jnz .contigFail
    mov r12d, 4
.checkLoop:
    mov rdi, rbx
    call pmmIsUsed
    cmp eax, 1
    jne .contigFail
    add rbx, 0x1000
    dec r12d
    jnz .checkLoop
    sub rbx, 0x4000
    mov rdi, rbx
    mov esi, 4
    call pmmFreePages
    test eax, eax
    jnz .contigFail
    lea rdi, [rel nameContig]
    call testPass
    jmp .reservedTest
.contigFail:
    lea rdi, [rel nameContig]
    lea rsi, [rel reasonContig]
    call testFail

.reservedTest:
    lea rdi, [rel __kernel_start]
    call pmmIsUsed
    cmp eax, 1
    jne .resFail
    mov edi, 0x1000
    call pmmIsUsed
    cmp eax, 1
    jne .resFail
    mov edi, 0x100000
    call pmmIsUsed
    cmp eax, 1
    jne .resFail
    lea rdi, [rel nameReserved]
    call testPass
    jmp .done
.resFail:
    lea rdi, [rel nameReserved]
    lea rsi, [rel reasonReserved]
    call testFail
.done:
    pop r12
    pop rbx
    ret
