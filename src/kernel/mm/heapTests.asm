; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Kernel heap self tests: allocation, reuse, coalescing, double free detection
; and growth for large allocations.

global runHeapTests

extern testPass
extern testFail
extern kmalloc
extern kfree
extern heapStart
extern heapEnd

section .rodata
nameBasic: db "heap alloc and free", 0
nameReuse: db "heap split and reuse", 0
nameCoalesce: db "heap coalesce", 0
nameDouble: db "heap invalid free", 0
nameLarge: db "heap large growth", 0
reasonBasic: db "alloc failed, misaligned or data corrupted", 0
reasonReuse: db "freed block was not reused", 0
reasonCoalesce: db "adjacent free blocks were not merged", 0
reasonDouble: db "invalid free was not rejected", 0
reasonLarge: db "large allocation failed", 0

section .text
runHeapTests:
    push rbx
    push r12
    push r13
    push r14

    ; Basic alloc, write, free.
    mov rax, [rel heapStart]
    cmp rax, [rel heapEnd]
    jae .basicFail
    mov edi, 64
    call kmalloc
    test rax, rax
    jz .basicFail
    mov rbx, rax
    test rbx, 15
    jnz .basicFail
    mov rax, 0xDEADBEEFCAFEBABE
    mov [rbx], rax
    mov rax, 0x123456789ABCDEF0
    mov [rbx + 56], rax
    mov rax, 0xDEADBEEFCAFEBABE
    cmp [rbx], rax
    jne .basicFail
    mov rax, 0x123456789ABCDEF0
    cmp [rbx + 56], rax
    jne .basicFail
    mov rdi, rbx
    call kfree
    test eax, eax
    jnz .basicFail
    lea rdi, [rel nameBasic]
    call testPass
    jmp .reuseTest
.basicFail:
    lea rdi, [rel nameBasic]
    lea rsi, [rel reasonBasic]
    call testFail

.reuseTest:
    mov edi, 100
    call kmalloc
    mov rbx, rax
    mov edi, 100
    call kmalloc
    mov r12, rax
    mov edi, 100
    call kmalloc
    mov r13, rax
    test rbx, rbx
    jz .reuseFail
    test r12, r12
    jz .reuseFail
    test r13, r13
    jz .reuseFail
    mov rdi, r12
    call kfree
    test eax, eax
    jnz .reuseFail
    mov edi, 100
    call kmalloc
    mov r14, rax
    cmp r14, r12
    jne .reuseFail
    mov rdi, r14
    call kfree
    mov rdi, rbx
    call kfree
    mov rdi, r13
    call kfree
    lea rdi, [rel nameReuse]
    call testPass
    jmp .coalesceTest
.reuseFail:
    lea rdi, [rel nameReuse]
    lea rsi, [rel reasonReuse]
    call testFail

.coalesceTest:
    mov edi, 64
    call kmalloc
    mov rbx, rax
    mov edi, 64
    call kmalloc
    mov r12, rax
    mov edi, 64
    call kmalloc
    mov r13, rax
    test rbx, rbx
    jz .coalesceFail
    test r12, r12
    jz .coalesceFail
    test r13, r13
    jz .coalesceFail
    mov rdi, rbx
    call kfree
    mov rdi, r12
    call kfree
    ; 150 bytes only fits when the two 96 byte blocks merged into 192.
    mov edi, 150
    call kmalloc
    mov r14, rax
    cmp r14, rbx
    jne .coalesceFail
    mov rdi, r14
    call kfree
    mov rdi, r13
    call kfree
    lea rdi, [rel nameCoalesce]
    call testPass
    jmp .doubleTest
.coalesceFail:
    lea rdi, [rel nameCoalesce]
    lea rsi, [rel reasonCoalesce]
    call testFail

.doubleTest:
    mov edi, 32
    call kmalloc
    mov rbx, rax
    test rbx, rbx
    jz .doubleFail
    mov rdi, rbx
    call kfree
    test eax, eax
    jnz .doubleFail
    mov rdi, rbx
    call kfree
    cmp eax, -1
    jne .doubleFail
    lea rdi, [rbx + 8]
    call kfree
    cmp eax, -1
    jne .doubleFail
    mov edi, 0x1234
    call kfree
    cmp eax, -1
    jne .doubleFail
    lea rdi, [rel nameDouble]
    call testPass
    jmp .largeTest
.doubleFail:
    lea rdi, [rel nameDouble]
    lea rsi, [rel reasonDouble]
    call testFail

.largeTest:
    mov edi, 3 * 1024 * 1024
    call kmalloc
    test rax, rax
    jz .largeFail
    mov rbx, rax
    mov byte [rbx], 0x5A
    mov byte [rbx + 3 * 1024 * 1024 - 1], 0xA5
    cmp byte [rbx], 0x5A
    jne .largeFail
    cmp byte [rbx + 3 * 1024 * 1024 - 1], 0xA5
    jne .largeFail
    mov rdi, rbx
    call kfree
    test eax, eax
    jnz .largeFail
    lea rdi, [rel nameLarge]
    call testPass
    jmp .done
.largeFail:
    lea rdi, [rel nameLarge]
    lea rsi, [rel reasonLarge]
    call testFail
.done:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
