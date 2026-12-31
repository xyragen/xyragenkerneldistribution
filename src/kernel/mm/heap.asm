; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Kernel heap. Implicit free list with boundary tags, 16 byte aligned blocks,
; splitting on allocation and coalescing on free. The heap is virtually
; contiguous at HEAP_VA_BASE and grows in 2 MiB chunks mapped from the
; physical allocator.

global heapInit
global heapGrow
global kmalloc
global kfree
global heapStart
global heapEnd

extern pmmAllocPages
extern pmmFreePages
extern pagingMapPage
extern pagingUnmapPage
extern pagingNxFlag

%define HEAP_VA_BASE    0x4000000000
%define HEAP_GROW_MIN   0x200000
%define BLOCK_HEADER    16
%define BLOCK_MIN       32

section .bss
alignb 16
heapStart: resq 1
heapEnd: resq 1
heapReady: resb 1
alignb 8
heapGrowths: resq 1

section .text

heapInit:
    push rbx
    mov rax, HEAP_VA_BASE
    mov [rel heapStart], rax
    mov [rel heapEnd], rax
    mov byte [rel heapReady], 1
    mov rdi, HEAP_GROW_MIN
    call heapGrow
    pop rbx
    ret

; heapGrow(rdi = minimum bytes needed) -> eax = 0 ok, -1 out of memory or map failure
heapGrow:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov rax, r12
    cmp rax, HEAP_GROW_MIN
    jae .minOk
    mov rax, HEAP_GROW_MIN
.minOk:
    add rax, 0x1FFFFF
    shr rax, 21
    shl rax, 21
    mov r13, rax                ; chunk size

    mov rdi, r13
    shr rdi, 12
    call pmmAllocPages
    test rax, rax
    jz .fail
    mov r14, rax                ; physical base

    ; Map the chunk right after the current heap end.
    mov rbx, [rel heapEnd]
    xor r15d, r15d
.mapLoop:
    cmp r15, r13
    jae .mapped
    mov rdi, rbx
    add rdi, r15
    mov rsi, r14
    add rsi, r15
    mov rdx, 0x3
    or rdx, [rel pagingNxFlag]
    call pagingMapPage
    test eax, eax
    jnz .mapFail
    add r15, 0x1000
    jmp .mapLoop
.mapFail:
    ; Undo the partial mapping and release the physical range.
    xor r15d, r15d
.unmapLoop:
    cmp r15, r13
    jae .unmapped
    mov rdi, rbx
    add rdi, r15
    call pagingUnmapPage
    add r15, 0x1000
    jmp .unmapLoop
.unmapped:
    mov rdi, r14
    mov rsi, r13
    shr rsi, 12
    call pmmFreePages
    jmp .fail
.mapped:
    ; Describe the new chunk as one free block.
    mov rdi, rbx
    mov rax, r13
    xor ecx, ecx
    cmp rbx, [rel heapStart]
    je .firstChunk
    mov rcx, [rbx - 8]          ; previous block's size from its footer
.firstChunk:
    mov [rdi], rax              ; free, bit 0 clear
    mov [rdi + 8], rcx
    mov [rdi + rax - 8], rax
    mov [rel heapEnd], rdi
    add [rel heapEnd], rax
    inc qword [rel heapGrowths]

    ; Coalesce with the previous block when it is free.
    test rcx, rcx
    jz .done
    mov rdx, rdi
    sub rdx, rcx
    mov rsi, [rdx]
    test rsi, 1
    jnz .done
    and rsi, -16
    add rsi, rax
    mov [rdx], rsi
    mov [rdx + rsi - 8], rsi
.done:
    xor eax, eax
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

; kmalloc(rdi = size) -> rax = pointer or 0 on failure
kmalloc:
    push rbx
    push r12
    push r13
    push r14
    push r15
    test rdi, rdi
    jz .fail
    mov rax, rdi
    add rax, BLOCK_HEADER + 8
    jc .fail
    add rax, 15
    and rax, -16
    mov r12, rax                ; rounded total needed
.tryAgain:
    mov rbx, [rel heapStart]
.scan:
    cmp rbx, [rel heapEnd]
    jae .grow
    mov r13, [rbx]
    mov r14, r13
    and r14, -16                ; block size
    test r13, 1
    jnz .next
    cmp r14, r12
    jb .next
    mov rax, r14
    sub rax, r12
    cmp rax, BLOCK_MIN
    jb .useWhole
    ; Split: used block followed by a new free block.
    lea r15, [rbx + r12]
    mov rcx, r12
    or rcx, 1
    mov [rbx], rcx
    mov [rbx + r12 - 8], r12
    mov [r15], rax
    mov [r15 + 8], r12
    mov [r15 + rax - 8], rax
    lea rdi, [r15 + rax]
    cmp rdi, [rel heapEnd]
    jae .splitDone
    mov [rdi + 8], rax
.splitDone:
    lea rax, [rbx + BLOCK_HEADER]
    jmp .out
.useWhole:
    or r13, 1
    mov [rbx], r13
    lea rax, [rbx + BLOCK_HEADER]
    jmp .out
.next:
    add rbx, r14
    jmp .scan
.grow:
    mov rdi, r12
    call heapGrow
    test eax, eax
    jz .tryAgain
.fail:
    xor eax, eax
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; kfree(rdi = pointer) -> eax = 0 ok (NULL is a no-op), -1 invalid or double free
kfree:
    push rbx
    push r12
    push r13
    test rdi, rdi
    jz .ok
    lea rbx, [rdi - BLOCK_HEADER]
    cmp rbx, [rel heapStart]
    jb .invalid
    cmp rbx, [rel heapEnd]
    jae .invalid
    mov rax, rbx
    sub rax, [rel heapStart]
    test rax, 15
    jnz .invalid
    mov r12, [rbx]
    test r12, 1
    jz .invalid                 ; already free
    and r12, -16
    test r12, r12
    jz .invalid
    mov [rbx], r12              ; mark free

    ; Merge with the next block if it is free.
    lea r13, [rbx + r12]
    cmp r13, [rel heapEnd]
    jae .noNext
    mov rax, [r13]
    test rax, 1
    jnz .noNext
    and rax, -16
    add r12, rax
    mov [rbx], r12
    mov [rbx + r12 - 8], r12
    lea r13, [rbx + r12]
    cmp r13, [rel heapEnd]
    jae .noNext
    mov [r13 + 8], r12
.noNext:
    ; Merge with the previous block if it is free.
    mov rcx, [rbx + 8]
    test rcx, rcx
    jz .ok
    mov r13, rbx
    sub r13, rcx
    cmp r13, [rel heapStart]
    jb .ok
    mov rax, [r13]
    test rax, 1
    jnz .ok
    and rax, -16
    add rax, r12
    mov [r13], rax
    mov [r13 + rax - 8], rax
    lea rcx, [r13 + rax]
    cmp rcx, [rel heapEnd]
    jae .ok
    mov [rcx + 8], rax
.ok:
    xor eax, eax
    jmp .out
.invalid:
    mov eax, -1
.out:
    pop r13
    pop r12
    pop rbx
    ret
