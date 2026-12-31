; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; E820 memory map self tests, run after e820Sanitize.

global runE820Tests

extern testPass
extern testFail
extern e820Entries
extern e820Count
extern memUsableBytes

%define E820_SIZE 24
%define E820_MAX 120

section .rodata
nameSorted: db "e820 sorted", 0
nameUsable: db "e820 usable memory", 0
nameValid: db "e820 entry validity", 0
reasonSorted: db "entries not sorted by base", 0
reasonUsable: db "usable byte count is zero", 0
reasonValid: db "count out of range or zero length entry", 0

section .text
runE820Tests:
    push rbx
    push r12
    push r13

    ; Entry validity.
    mov r12d, [rel e820Count]
    test r12d, r12d
    jz .validFail
    cmp r12d, E820_MAX
    ja .validFail
    lea rbx, [rel e820Entries]
    xor ecx, ecx
.validLoop:
    cmp ecx, r12d
    jae .validOk
    mov rax, rcx
    imul rax, rax, E820_SIZE
    cmp qword [rbx + rax + 8], 0
    je .validFail
    inc ecx
    jmp .validLoop
.validOk:
    lea rdi, [rel nameValid]
    call testPass
    jmp .sorted
.validFail:
    lea rdi, [rel nameValid]
    lea rsi, [rel reasonValid]
    call testFail

.sorted:
    lea rbx, [rel e820Entries]
    mov r13, [rbx]
    mov ecx, 1
.sortLoop:
    cmp ecx, r12d
    jae .sortedOk
    mov rax, rcx
    imul rax, rax, E820_SIZE
    mov rdx, [rbx + rax]
    cmp rdx, r13
    jb .sortedFail
    mov r13, rdx
    inc ecx
    jmp .sortLoop
.sortedOk:
    lea rdi, [rel nameSorted]
    call testPass
    jmp .usable
.sortedFail:
    lea rdi, [rel nameSorted]
    lea rsi, [rel reasonSorted]
    call testFail

.usable:
    mov rax, [rel memUsableBytes]
    test rax, rax
    jz .usableFail
    lea rdi, [rel nameUsable]
    call testPass
    jmp .done
.usableFail:
    lea rdi, [rel nameUsable]
    lea rsi, [rel reasonUsable]
    call testFail
.done:
    pop r13
    pop r12
    pop rbx
    ret
