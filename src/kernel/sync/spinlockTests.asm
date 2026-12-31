; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Self tests for spinlocks and interrupt flag save and restore.

global runSpinlockTests

extern spinlockInit
extern spinlockAcquire
extern spinlockRelease
extern irqSave
extern irqRestore
extern testPass
extern testFail

section .bss
alignb 8
testLock: resd 1

section .rodata
tLock: db "spinlock acquire release", 0
tIrq: db "irq save restore", 0
rLock: db "lock state mismatch", 0
rIrq: db "interrupt flag mismatch", 0

section .text

runSpinlockTests:
    push rbx
    lea rdi, [rel testLock]
    call spinlockInit
    cmp dword [rel testLock], 0
    jne .lockFail
    lea rdi, [rel testLock]
    call spinlockAcquire
    cmp dword [rel testLock], 1
    jne .lockFail
    lea rdi, [rel testLock]
    call spinlockRelease
    cmp dword [rel testLock], 0
    jne .lockFail
    lea rdi, [rel tLock]
    call testPass
    jmp .irqTest
.lockFail:
    lea rdi, [rel tLock]
    lea rsi, [rel rLock]
    call testFail

.irqTest:
    sti
    call irqSave
    mov rbx, rax
    test rbx, 1 << 9
    jz .irqFail
    pushfq
    pop rax
    test rax, 1 << 9
    jnz .irqFail
    mov rdi, rbx
    call irqRestore
    pushfq
    pop rax
    test rax, 1 << 9
    jz .irqFail
    lea rdi, [rel tIrq]
    call testPass
    jmp .done
.irqFail:
    sti
    lea rdi, [rel tIrq]
    lea rsi, [rel rIrq]
    call testFail
.done:
    pop rbx
    ret
