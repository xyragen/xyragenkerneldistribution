; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Self tests for user address spaces and ring 3 system calls.

%include "userspace.inc"

global runUserTests

extern userPrepare
extern userRunDemo
extern userRoot
extern userDemoEntry
extern userDemoStack
extern userTranslate
extern pagingLevel
extern testPass
extern testFail

section .rodata
tSpace: db "user address space", 0
tRing: db "user ring 3 syscalls", 0
rSpace: db "user space create or map failed", 0
rRing: db "user demo exit status not zero", 0

section .text

runUserTests:
    push rbx
    call userPrepare
    test eax, eax
    jnz .spaceFail
    mov rdi, [rel userRoot]
    movzx esi, byte [rel pagingLevel]
    mov rdx, [rel userDemoEntry]
    call userTranslate
    test rax, rax
    jz .spaceFail
    mov rdi, [rel userRoot]
    movzx esi, byte [rel pagingLevel]
    mov rdx, [rel userDemoStack]
    dec rdx
    call userTranslate
    test rax, rax
    jz .spaceFail
    lea rdi, [rel tSpace]
    call testPass
    jmp .ringTest
.spaceFail:
    lea rdi, [rel tSpace]
    lea rsi, [rel rSpace]
    call testFail
    lea rdi, [rel tRing]
    lea rsi, [rel rSpace]
    call testFail
    pop rbx
    ret
.ringTest:
    call userRunDemo
    test eax, eax
    jnz .ringFail
    lea rdi, [rel tRing]
    call testPass
    jmp .done
.ringFail:
    lea rdi, [rel tRing]
    lea rsi, [rel rRing]
    call testFail
.done:
    pop rbx
    ret
