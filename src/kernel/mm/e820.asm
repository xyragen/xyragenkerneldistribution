; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; E820 memory map normalization: filter empty entries, normalize types, sort by
; base address, merge adjacent entries of the same type and compute statistics.

%include "bootInfo.inc"

global e820Sanitize
global memUsableBytes
global memHighestAddr
global memHighestUsable

extern e820Entries
extern e820Count

%define E820_SIZE 24

section .bss
memUsableBytes: resq 1
memHighestAddr: resq 1
memHighestUsable: resq 1

section .text

e820Sanitize:
    push rbx
    push r12
    push r13
    push r14
    push r15

    lea r12, [rel e820Entries]
    mov r13d, [rel e820Count]
    test r13d, r13d
    jz .done

    ; Filter and compact.
    xor r14d, r14d              ; write index
    xor ecx, ecx                ; read index
.filterLoop:
    cmp ecx, r13d
    jae .filterDone
    mov eax, ecx
    imul rax, rax, E820_SIZE
    lea rbx, [r12 + rax]
    mov rdx, [rbx + 8]          ; length
    test rdx, rdx
    jz .filterNext
    mov rsi, [rbx]
    add rsi, rdx
    cmp rsi, [rbx]
    jbe .filterNext             ; overflow
    mov eax, [rbx + 16]
    cmp eax, 1
    jb .typeBad
    cmp eax, 5
    jbe .typeOk
.typeBad:
    mov dword [rbx + 16], 2
.typeOk:
    mov eax, r14d
    imul rax, rax, E820_SIZE
    lea rdi, [r12 + rax]
    cmp rdi, rbx
    je .noCopy
    mov rsi, [rbx]
    mov [rdi], rsi
    mov rsi, [rbx + 8]
    mov [rdi + 8], rsi
    mov rsi, [rbx + 16]
    mov [rdi + 16], rsi
.noCopy:
    inc r14d
.filterNext:
    inc ecx
    jmp .filterLoop
.filterDone:
    mov r13d, r14d
    test r13d, r13d
    jz .done

    ; Insertion sort by base address.
    mov r15d, 1
.sortOuter:
    cmp r15d, r13d
    jae .sortDone
    mov eax, r15d
    imul rax, rax, E820_SIZE
    lea rbx, [r12 + rax]
    mov r8, [rbx]
    mov r9, [rbx + 8]
    mov r10, [rbx + 16]
    mov r11, [rbx + 20]
    mov ecx, r15d
.sortInner:
    test ecx, ecx
    jz .sortInsert
    mov eax, ecx
    dec eax
    imul rax, rax, E820_SIZE
    lea rdi, [r12 + rax]
    cmp [rdi], r8
    jbe .sortInsert
    mov rax, [rdi]
    mov [rdi + E820_SIZE], rax
    mov rax, [rdi + 8]
    mov [rdi + E820_SIZE + 8], rax
    mov rax, [rdi + 16]
    mov [rdi + E820_SIZE + 16], rax
    dec ecx
    jmp .sortInner
.sortInsert:
    mov eax, ecx
    imul rax, rax, E820_SIZE
    lea rdi, [r12 + rax]
    mov [rdi], r8
    mov [rdi + 8], r9
    mov [rdi + 16], r10d
    mov [rdi + 20], r11d
    inc r15d
    jmp .sortOuter
.sortDone:

    ; Merge adjacent or overlapping entries with the same type.
    xor r15d, r15d              ; output count
    xor ecx, ecx                ; read index
.mergeLoop:
    cmp ecx, r13d
    jae .mergeDone
    mov eax, ecx
    imul rax, rax, E820_SIZE
    lea rbx, [r12 + rax]
    test r15d, r15d
    jz .mergeCopy
    mov eax, r15d
    dec eax
    imul rax, rax, E820_SIZE
    lea rdi, [r12 + rax]
    mov eax, [rdi + 16]
    cmp eax, [rbx + 16]
    jne .mergeCopy
    mov r8, [rdi]
    mov r9, [rdi + 8]
    add r9, r8                  ; previous end
    cmp r9, [rbx]
    jb .mergeCopy
    mov r10, [rbx]
    add r10, [rbx + 8]          ; current end
    cmp r10, r9
    jbe .mergeNext
    mov rax, r10
    sub rax, r8
    mov [rdi + 8], rax
    jmp .mergeNext
.mergeCopy:
    mov eax, r15d
    imul rax, rax, E820_SIZE
    lea rdi, [r12 + rax]
    mov r8, [rbx]
    mov [rdi], r8
    mov r8, [rbx + 8]
    mov [rdi + 8], r8
    mov r8, [rbx + 16]
    mov [rdi + 16], r8
    inc r15d
.mergeNext:
    inc ecx
    jmp .mergeLoop
.mergeDone:
    mov r13d, r15d
    mov [rel e820Count], r15d

    ; Statistics.
    xor r8d, r8d                ; usable bytes
    xor r9d, r9d                ; highest end
    xor r10d, r10d              ; highest usable end
    xor ecx, ecx
.statLoop:
    cmp ecx, r13d
    jae .statDone
    mov eax, ecx
    imul rax, rax, E820_SIZE
    lea rbx, [r12 + rax]
    mov rdx, [rbx]
    mov r11, [rbx + 8]
    add rdx, r11                ; entry end
    cmp rdx, r9
    jbe .notHighest
    mov r9, rdx
.notHighest:
    cmp dword [rbx + 16], E820_TYPE_USABLE
    jne .statNext
    add r8, r11
    cmp rdx, r10
    jbe .statNext
    mov r10, rdx
.statNext:
    inc ecx
    jmp .statLoop
.statDone:
    mov [rel memUsableBytes], r8
    mov [rel memHighestAddr], r9
    mov [rel memHighestUsable], r10

.done:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
