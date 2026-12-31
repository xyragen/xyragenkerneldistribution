; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Paging self tests: identity map, 4 KiB mapping, large page split, unmapping.

global runPagingTests

extern testPass
extern testFail
extern pagingTranslate
extern pagingMapPage
extern pagingUnmapPage
extern pagingLevel
extern pmmAllocPage
extern pmmFreePage

%define TEST_VA         0x300000000
%define SPLIT_VA        0x20000000
%define MISSING_VA      0x7F0000000000
%define TEST_PATTERN    0x1122334455667788

section .rodata
nameIdentity: db "paging identity map", 0
nameMap4k: db "paging map 4k", 0
nameSplit: db "paging split large page", 0
nameMissing: db "paging unmap missing", 0
nameLevel: db "paging level", 0
reasonIdentity: db "kernel address does not translate to itself", 0
reasonMap4k: db "4k mapping failed or data mismatch", 0
reasonSplit: db "large page split failed", 0
reasonMissing: db "missing page reported mapped", 0
reasonLevel: db "unexpected paging level", 0

section .text
runPagingTests:
    push rbx

    ; Identity translation of the kernel image.
    mov edi, 0x100000
    call pagingTranslate
    cmp rax, 0x100000
    jne .identityFail
    lea rdi, [rel nameIdentity]
    call testPass
    jmp .mapTest
.identityFail:
    lea rdi, [rel nameIdentity]
    lea rsi, [rel reasonIdentity]
    call testFail

.mapTest:
    call pmmAllocPage
    test rax, rax
    jz .mapFail
    mov rbx, rax
    mov rdi, TEST_VA
    mov rsi, rbx
    mov edx, 0x3
    call pagingMapPage
    test eax, eax
    jnz .mapFail
    mov rdi, TEST_VA
    call pagingTranslate
    cmp rax, rbx
    jne .mapFail
    mov rax, TEST_PATTERN
    mov rdi, TEST_VA
    mov [rdi], rax
    cmp [rbx], rax
    jne .mapFail
    mov rdi, TEST_VA
    call pagingUnmapPage
    test eax, eax
    jnz .mapFail
    mov rdi, TEST_VA
    call pagingTranslate
    test rax, rax
    jnz .mapFail
    mov rdi, rbx
    call pmmFreePage
    test eax, eax
    jnz .mapFail
    lea rdi, [rel nameMap4k]
    call testPass
    jmp .splitTest
.mapFail:
    lea rdi, [rel nameMap4k]
    lea rsi, [rel reasonMap4k]
    call testFail

.splitTest:
    call pmmAllocPage
    test rax, rax
    jz .splitFail
    mov rbx, rax
    mov rdi, SPLIT_VA
    mov rsi, rbx
    mov edx, 0x3
    call pagingMapPage
    test eax, eax
    jnz .splitFail
    mov rdi, SPLIT_VA
    call pagingTranslate
    cmp rax, rbx
    jne .splitFail
    mov rax, TEST_PATTERN
    mov rdi, SPLIT_VA
    mov [rdi], rax
    cmp [rbx], rax
    jne .splitFail
    ; Restore the identity page and free the test page.
    mov rdi, SPLIT_VA
    mov rsi, SPLIT_VA
    mov edx, 0x3
    call pagingMapPage
    test eax, eax
    jnz .splitFail
    mov rdi, SPLIT_VA
    call pagingTranslate
    cmp rax, SPLIT_VA
    jne .splitFail
    mov rdi, rbx
    call pmmFreePage
    test eax, eax
    jnz .splitFail
    lea rdi, [rel nameSplit]
    call testPass
    jmp .missingTest
.splitFail:
    lea rdi, [rel nameSplit]
    lea rsi, [rel reasonSplit]
    call testFail

.missingTest:
    mov rdi, MISSING_VA
    call pagingUnmapPage
    cmp eax, -1
    jne .missingFail
    mov rdi, MISSING_VA
    call pagingTranslate
    test rax, rax
    jnz .missingFail
    lea rdi, [rel nameMissing]
    call testPass
    jmp .levelTest
.missingFail:
    lea rdi, [rel nameMissing]
    lea rsi, [rel reasonMissing]
    call testFail

.levelTest:
    movzx eax, byte [rel pagingLevel]
    cmp eax, 4
    je .levelOk
    cmp eax, 5
    jne .levelFail
.levelOk:
    lea rdi, [rel nameLevel]
    call testPass
    jmp .done
.levelFail:
    lea rdi, [rel nameLevel]
    lea rsi, [rel reasonLevel]
    call testFail
.done:
    pop rbx
    ret
