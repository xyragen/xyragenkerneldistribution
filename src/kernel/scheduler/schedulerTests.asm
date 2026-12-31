; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Scheduler self tests: real time priority order, earliest deadline first,
; normal fairness, sleep and wakeup, and priority inheritance mutexes.

%include "scheduler.inc"

global runSchedulerTests

extern testPass
extern testFail
extern threadCreate
extern threadExit
extern threadYield
extern threadSleep
extern timerTicks
extern currentThread
extern mutexInit
extern mutexLock
extern mutexUnlock

%define WAIT_LIMIT 500000

section .rodata
nameRtOrder: db "sched rt priority order", 0
nameDeadline: db "sched deadline order", 0
nameFair: db "sched normal fairness", 0
nameSleep: db "sched sleep and wake", 0
nameMutex: db "sched mutex inheritance", 0
reasonRtOrder: db "unexpected rt execution order or timeout", 0
reasonDeadline: db "deadline threads not ordered by deadline", 0
reasonFair: db "normal threads did not share the cpu", 0
reasonSleep: db "sleep did not last the requested ticks", 0
reasonMutex: db "mutex test failed", 0
thrName1: db "rt1", 0
thrName2: db "rt2", 0
thrName3: db "rt3", 0
thrNameFairA: db "fairA", 0
thrNameFairB: db "fairB", 0
thrNameSleep: db "sleeper", 0
thrNameLow: db "mutexLow", 0
thrNameHigh: db "mutexHigh", 0

section .bss
alignb 8
testOrder: resd 8
testOrderCount: resd 1
testDoneCount: resd 1
fairCountA: resq 1
fairCountB: resq 1
fairStop: resd 1
fairDone: resd 1
sleepStartTick: resq 1
sleepEndTick: resq 1
sleepDone: resd 1
alignb 8
mutexTest: resb MUTEX_STRUCT_SIZE
mutexOrder: resd 4
mutexOrderCount: resd 1
mutexCount: resd 1
mutexInherited: resd 1
mutexDone: resd 1

section .text

; Records the order in which workers first run and reports done.
orderWorker:
    push rbx
    mov ebx, edi
    mov eax, [rel testOrderCount]
    cmp eax, 8
    jae .skip
    lea rcx, [rel testOrder]
    mov [rcx + rax * 4], ebx
    inc dword [rel testOrderCount]
.skip:
    inc dword [rel testDoneCount]
    call threadExit

; Spins incrementing the counter at rdi until fairStop is set.
fairWorker:
    push rbx
    mov rbx, rdi
.loop:
    pause
    inc qword [rbx]
    cmp dword [rel fairStop], 0
    je .loop
    inc dword [rel fairDone]
    call threadExit

sleepWorker:
    mov rax, [rel timerTicks]
    mov [rel sleepStartTick], rax
    mov edi, 10
    call threadSleep
    mov rax, [rel timerTicks]
    mov [rel sleepEndTick], rax
    inc dword [rel sleepDone]
    call threadExit

mutexLowWorker:
    push rbx
    lea rdi, [rel mutexTest]
    call mutexLock
    mov eax, [rel mutexOrderCount]
    lea rcx, [rel mutexOrder]
    mov dword [rcx + rax * 4], 1
    inc dword [rel mutexOrderCount]
    mov edi, 15
    call threadSleep
    ; The high waiter must have boosted our priority to 1.
    mov rax, [rel currentThread]
    mov eax, [rax + THREAD_PRIORITY]
    mov [rel mutexInherited], eax
    inc dword [rel mutexCount]
    lea rdi, [rel mutexTest]
    call mutexUnlock
    inc dword [rel mutexDone]
    call threadExit

mutexHighWorker:
    push rbx
    lea rdi, [rel mutexTest]
    call mutexLock
    mov eax, [rel mutexOrderCount]
    lea rcx, [rel mutexOrder]
    mov dword [rcx + rax * 4], 2
    inc dword [rel mutexOrderCount]
    inc dword [rel mutexCount]
    lea rdi, [rel mutexTest]
    call mutexUnlock
    inc dword [rel mutexDone]
    call threadExit

runSchedulerTests:
    push rbx
    push r12
    push r13
    push r14
    push r15

    ; ---- Real time priority order: prio 1 first, then prio 2 in FIFO order ----
    mov dword [rel testOrderCount], 0
    mov dword [rel testDoneCount], 0
    cli
    lea rdi, [rel thrName1]
    lea rsi, [rel orderWorker]
    mov edx, 1
    mov ecx, THREAD_POLICY_FIFO
    mov r8d, 2
    xor r9d, r9d
    call threadCreate
    lea rdi, [rel thrName2]
    lea rsi, [rel orderWorker]
    mov edx, 2
    mov ecx, THREAD_POLICY_FIFO
    mov r8d, 1
    xor r9d, r9d
    call threadCreate
    lea rdi, [rel thrName3]
    lea rsi, [rel orderWorker]
    mov edx, 3
    mov ecx, THREAD_POLICY_FIFO
    mov r8d, 2
    xor r9d, r9d
    call threadCreate
    sti
    mov r12d, WAIT_LIMIT
.waitRt:
    cmp dword [rel testDoneCount], 3
    jae .rtDone
    call threadYield
    dec r12d
    jnz .waitRt
.rtDone:
    cmp dword [rel testDoneCount], 3
    jne .rtFail
    cmp dword [rel testOrderCount], 3
    jne .rtFail
    cmp dword [rel testOrder], 2
    jne .rtFail
    cmp dword [rel testOrder + 4], 1
    jne .rtFail
    cmp dword [rel testOrder + 8], 3
    jne .rtFail
    lea rdi, [rel nameRtOrder]
    call testPass
    jmp .deadlineTest
.rtFail:
    lea rdi, [rel nameRtOrder]
    lea rsi, [rel reasonRtOrder]
    call testFail

    ; ---- Deadline order: earlier deadline first ----
.deadlineTest:
    mov dword [rel testOrderCount], 0
    mov dword [rel testDoneCount], 0
    mov r13, [rel timerTicks]
    cli
    lea rdi, [rel thrName1]
    lea rsi, [rel orderWorker]
    mov edx, 1
    mov ecx, THREAD_POLICY_DEADLINE
    xor r8d, r8d
    lea r9, [r13 + 200]
    call threadCreate
    lea rdi, [rel thrName2]
    lea rsi, [rel orderWorker]
    mov edx, 2
    mov ecx, THREAD_POLICY_DEADLINE
    xor r8d, r8d
    lea r9, [r13 + 100]
    call threadCreate
    sti
    mov r12d, WAIT_LIMIT
.waitDl:
    cmp dword [rel testDoneCount], 2
    jae .dlDone
    call threadYield
    dec r12d
    jnz .waitDl
.dlDone:
    cmp dword [rel testDoneCount], 2
    jne .dlFail
    cmp dword [rel testOrder], 2
    jne .dlFail
    cmp dword [rel testOrder + 4], 1
    jne .dlFail
    lea rdi, [rel nameDeadline]
    call testPass
    jmp .fairTest
.dlFail:
    lea rdi, [rel nameDeadline]
    lea rsi, [rel reasonDeadline]
    call testFail

    ; ---- Normal threads share the CPU by virtual runtime ----
.fairTest:
    mov qword [rel fairCountA], 0
    mov qword [rel fairCountB], 0
    mov dword [rel fairStop], 0
    mov dword [rel fairDone], 0
    cli
    lea rdi, [rel thrNameFairA]
    lea rsi, [rel fairWorker]
    lea rdx, [rel fairCountA]
    mov ecx, THREAD_POLICY_NORMAL
    mov r8d, NORMAL_PRIORITY_DEFAULT
    xor r9d, r9d
    call threadCreate
    lea rdi, [rel thrNameFairB]
    lea rsi, [rel fairWorker]
    lea rdx, [rel fairCountB]
    mov ecx, THREAD_POLICY_NORMAL
    mov r8d, NORMAL_PRIORITY_DEFAULT
    xor r9d, r9d
    call threadCreate
    sti
    mov edi, 60
    call threadSleep
    mov dword [rel fairStop], 1
    mov r12d, WAIT_LIMIT
.waitFair:
    cmp dword [rel fairDone], 2
    jae .fairDone
    call threadYield
    dec r12d
    jnz .waitFair
.fairDone:
    cmp dword [rel fairDone], 2
    jne .fairFail
    mov r13, [rel fairCountA]
    mov r14, [rel fairCountB]
    test r13, r13
    jz .fairFail
    test r14, r14
    jz .fairFail
    mov r15, r13
    cmp r15, r14
    jae .haveMax
    mov r15, r14
.haveMax:
    mov rax, r13
    cmp rax, r14
    jbe .haveMin
    mov rax, r14
.haveMin:
    shl rax, 2                  ; smaller counter x 4 must reach the larger one
    cmp rax, r15
    jb .fairFail
    lea rdi, [rel nameFair]
    call testPass
    jmp .sleepTest
.fairFail:
    lea rdi, [rel nameFair]
    lea rsi, [rel reasonFair]
    call testFail

    ; ---- Sleep for 10 ticks ----
.sleepTest:
    mov qword [rel sleepStartTick], 0
    mov qword [rel sleepEndTick], 0
    mov dword [rel sleepDone], 0
    lea rdi, [rel thrNameSleep]
    lea rsi, [rel sleepWorker]
    xor edx, edx
    mov ecx, THREAD_POLICY_NORMAL
    mov r8d, NORMAL_PRIORITY_DEFAULT
    xor r9d, r9d
    call threadCreate
    mov r12d, WAIT_LIMIT
.waitSleep:
    cmp dword [rel sleepDone], 1
    jae .sleepDone
    call threadYield
    dec r12d
    jnz .waitSleep
.sleepDone:
    cmp dword [rel sleepDone], 1
    jne .sleepFail
    mov rax, [rel sleepEndTick]
    sub rax, [rel sleepStartTick]
    cmp rax, 10
    jb .sleepFail
    lea rdi, [rel nameSleep]
    call testPass
    jmp .mutexTest
.sleepFail:
    lea rdi, [rel nameSleep]
    lea rsi, [rel reasonSleep]
    call testFail

    ; ---- Mutex with priority inheritance ----
.mutexTest:
    lea rdi, [rel mutexTest]
    call mutexInit
    mov dword [rel mutexOrderCount], 0
    mov dword [rel mutexCount], 0
    mov dword [rel mutexInherited], 0
    mov dword [rel mutexDone], 0
    cli
    lea rdi, [rel thrNameLow]
    lea rsi, [rel mutexLowWorker]
    xor edx, edx
    mov ecx, THREAD_POLICY_FIFO
    mov r8d, 5
    xor r9d, r9d
    call threadCreate
    sti
    ; Let the low thread acquire the mutex and go to sleep holding it.
    call threadYield
    cli
    lea rdi, [rel thrNameHigh]
    lea rsi, [rel mutexHighWorker]
    xor edx, edx
    mov ecx, THREAD_POLICY_FIFO
    mov r8d, 1
    xor r9d, r9d
    call threadCreate
    sti
    mov r12d, WAIT_LIMIT
.waitMutex:
    cmp dword [rel mutexDone], 2
    jae .mutexDone
    call threadYield
    dec r12d
    jnz .waitMutex
.mutexDone:
    cmp dword [rel mutexDone], 2
    jne .mutexFail
    cmp dword [rel mutexCount], 2
    jne .mutexFail
    cmp dword [rel mutexOrderCount], 2
    jne .mutexFail
    cmp dword [rel mutexOrder], 1
    jne .mutexFail
    cmp dword [rel mutexOrder + 4], 2
    jne .mutexFail
    cmp dword [rel mutexInherited], 1
    jne .mutexFail
    lea rdi, [rel nameMutex]
    call testPass
    jmp .done
.mutexFail:
    lea rdi, [rel nameMutex]
    lea rsi, [rel reasonMutex]
    call testFail
.done:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
