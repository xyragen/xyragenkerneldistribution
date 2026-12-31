; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Kernel mutex with priority inheritance and direct ownership handoff.
; Mutex layout: owner thread pointer, waiter list head and tail.

%include "scheduler.inc"

global mutexInit
global mutexLock
global mutexTryLock
global mutexUnlock

extern currentThread
extern schedulerSchedule
extern schedulerPreemptNeeded
extern threadBoost
extern threadSetSlice
extern queueEnqueue

section .text

; mutexInit(rdi = mutex pointer)
mutexInit:
    mov qword [rdi + MUTEX_OWNER], 0
    mov qword [rdi + MUTEX_WAITHEAD], 0
    mov qword [rdi + MUTEX_WAITTAIL], 0
    ret

; mutexTryLock(rdi = mutex) -> eax = 0 acquired, 1 busy
mutexTryLock:
    pushfq
    cli
    mov rax, [rel currentThread]
    cmp qword [rdi + MUTEX_OWNER], 0
    jne .busy
    mov [rdi + MUTEX_OWNER], rax
    xor eax, eax
    popfq
    ret
.busy:
    mov eax, 1
    popfq
    ret

; mutexLock(rdi = mutex). Blocks until ownership is handed to the caller.
mutexLock:
    push rbx
    push r12
    pushfq
    cli
    mov rbx, rdi
    mov rax, [rel currentThread]
    mov rcx, [rbx + MUTEX_OWNER]
    test rcx, rcx
    jnz .contended
    mov [rbx + MUTEX_OWNER], rax
    popfq
    pop r12
    pop rbx
    ret
.contended:
    ; Priority inheritance: boost the owner to the caller priority if needed.
    mov edx, [rax + THREAD_PRIORITY]
    cmp edx, [rcx + THREAD_PRIORITY]
    jae .noBoost
    mov rdi, rcx
    mov esi, edx
    push rax
    call threadBoost
    pop rax
.noBoost:
    ; Append the caller to the waiter list.
    mov qword [rax + THREAD_WAITMUTEX], rbx
    mov qword [rax + THREAD_WAITNEXT], 0
    mov rdx, [rbx + MUTEX_WAITTAIL]
    test rdx, rdx
    jz .waitEmpty
    mov [rdx + THREAD_WAITNEXT], rax
    jmp .waitTail
.waitEmpty:
    mov [rbx + MUTEX_WAITHEAD], rax
.waitTail:
    mov [rbx + MUTEX_WAITTAIL], rax
    mov dword [rax + THREAD_STATE], THREAD_STATE_BLOCKED
    mov qword [rax + THREAD_WAKE], 0
    call schedulerSchedule
    xor eax, eax
    popfq
    pop r12
    pop rbx
    ret

; mutexUnlock(rdi = mutex) -> eax = 0 ok, -1 caller does not own the mutex
mutexUnlock:
    push rbx
    push r12
    pushfq
    cli
    mov rbx, rdi
    mov r12, [rel currentThread]
    cmp [rbx + MUTEX_OWNER], r12
    jne .invalid

    mov rax, [rbx + MUTEX_WAITHEAD]
    test rax, rax
    jz .noWaiters

    ; Hand ownership directly to the first waiter.
    mov rcx, [rax + THREAD_WAITNEXT]
    mov [rbx + MUTEX_WAITHEAD], rcx
    test rcx, rcx
    jnz .headOk
    mov qword [rbx + MUTEX_WAITTAIL], 0
.headOk:
    mov qword [rax + THREAD_WAITNEXT], 0
    mov qword [rax + THREAD_WAITMUTEX], 0
    mov [rbx + MUTEX_OWNER], rax

    ; Previous owner returns to its base priority.
    mov ecx, [r12 + THREAD_BASEPRIORITY]
    mov [r12 + THREAD_PRIORITY], ecx

    ; Wake the new owner.
    mov ecx, [rax + THREAD_BASEPRIORITY]
    mov [rax + THREAD_PRIORITY], ecx
    mov dword [rax + THREAD_STATE], THREAD_STATE_READY
    push rax
    mov rdi, rax
    call threadSetSlice
    pop rdi
    call queueEnqueue

    call schedulerPreemptNeeded
    test eax, eax
    jz .ok
    call schedulerSchedule
    jmp .ok

.noWaiters:
    mov qword [rbx + MUTEX_OWNER], 0
    mov ecx, [r12 + THREAD_BASEPRIORITY]
    mov [r12 + THREAD_PRIORITY], ecx
.ok:
    xor eax, eax
    popfq
    pop r12
    pop rbx
    ret
.invalid:
    mov eax, -1
    popfq
    pop r12
    pop rbx
    ret
