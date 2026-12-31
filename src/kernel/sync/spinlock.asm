; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Spinlocks and interrupt flag helpers for single and multi CPU use.

global spinlockInit
global spinlockAcquire
global spinlockRelease
global irqSave
global irqRestore

section .text

; spinlockInit(rdi = lock address). Sets the lock to unlocked.
spinlockInit:
    mov dword [rdi], 0
    ret

; spinlockAcquire(rdi = lock address). Spins until the lock is taken.
spinlockAcquire:
.spin:
    pause
    cmp dword [rdi], 0
    jne .spin
    mov eax, 1
    xchg [rdi], eax
    test eax, eax
    jnz .spin
    ret

; spinlockRelease(rdi = lock address). Releases the lock.
spinlockRelease:
    mov dword [rdi], 0
    ret

; irqSave() -> rax = RFLAGS before interrupts were disabled.
irqSave:
    pushfq
    pop rax
    cli
    ret

; irqRestore(rdi = saved RFLAGS). Restores the interrupt flag state.
irqRestore:
    push rdi
    popfq
    ret
