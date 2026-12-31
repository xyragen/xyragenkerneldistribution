; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Adaptive scheduler.
;   Real time FIFO/RR threads at priorities 0..7 (0 highest) in per priority queues.
;   Deadline threads selected earliest deadline first.
;   Normal threads scheduled by weighted virtual runtime (CFS style).
;   Idle thread runs only when nothing else is ready.
; Preemption happens on the timer tick when the slice expires or when a thread
; that outranks the current one becomes ready, and on yield, sleep, block, exit.

%include "scheduler.inc"

global schedulerInit
global threadCreate
global threadExit
global threadYield
global threadSleep
global schedulerTick
global schedulerSchedule
global schedulerPreemptNeeded
global threadBoost
global threadSetSlice
global currentThread
global idleThread
global queueEnqueue
global queueRemove

extern kmalloc
extern kfree
extern timerTicks
extern switchContext
extern tssEntry
extern pagingRoot
extern kernelStack

section .bss
alignb 16
threads: resb MAX_THREADS * THREAD_STRUCT_SIZE
alignb 8
rtHead: resq 8
rtTail: resq 8
normalHead: resq 1
normalTail: resq 1
currentThread: resq 1
idleThread: resq 1
normalMinVruntime: resq 1
rtBitmap: resd 1
schedulerReady: resb 1
nextTid: resd 1
alignb 16
idleThreadStruct: resb THREAD_STRUCT_SIZE
alignb 16
idleStack: resb 8192
idleStackTop:

section .rodata
strMain: db "main", 0
strIdle: db "idle", 0

section .text

schedulerInit:
    push rbx
    push r12

    lea rdi, [rel threads]
    xor eax, eax
    mov ecx, (MAX_THREADS * THREAD_STRUCT_SIZE) / 8
    rep stosq
    lea rdi, [rel rtHead]
    xor eax, eax
    mov ecx, 16
    rep stosq
    mov qword [rel normalHead], 0
    mov qword [rel normalTail], 0
    mov qword [rel normalMinVruntime], 0
    mov dword [rel rtBitmap], 0
    mov dword [rel nextTid], 1

    ; Thread 0 is the current execution context (the kernel main thread).
    lea rbx, [rel threads]
    mov dword [rbx + THREAD_TID], 0
    mov dword [rbx + THREAD_STATE], THREAD_STATE_RUNNING
    mov dword [rbx + THREAD_POLICY], THREAD_POLICY_NORMAL
    mov dword [rbx + THREAD_PRIORITY], NORMAL_PRIORITY_DEFAULT
    mov dword [rbx + THREAD_BASEPRIORITY], NORMAL_PRIORITY_DEFAULT
    mov dword [rbx + THREAD_SLICE], SLICE_NORMAL
    mov qword [rbx + THREAD_AFFINITY], -1
    lea rax, [rel kernelStack]
    mov [rbx + THREAD_STACKBASE], rax
    mov qword [rbx + THREAD_STACKSIZE], 32768
    mov rax, [rel pagingRoot]
    mov [rbx + THREAD_CR3], rax
    lea rsi, [rel strMain]
    lea rdi, [rbx + THREAD_NAME]
    mov ecx, 5
    rep movsb
    mov [rel currentThread], rbx

    ; Idle thread with a dedicated static stack.
    lea rbx, [rel idleThreadStruct]
    xor eax, eax
    mov rdi, rbx
    mov ecx, THREAD_STRUCT_SIZE / 8
    rep stosq
    lea rax, [rel idleLoop]
    mov [rbx + THREAD_ENTRY], rax
    lea rsi, [rel strIdle]
    lea rdi, [rbx + THREAD_NAME]
    mov ecx, 5
    rep movsb
    mov dword [rbx + THREAD_TID], 0x7FFFFFFF
    mov dword [rbx + THREAD_STATE], THREAD_STATE_READY
    mov dword [rbx + THREAD_POLICY], THREAD_POLICY_IDLE
    mov dword [rbx + THREAD_PRIORITY], IDLE_PRIORITY
    mov dword [rbx + THREAD_BASEPRIORITY], IDLE_PRIORITY
    mov qword [rbx + THREAD_AFFINITY], -1
    lea rax, [rel idleStack]
    mov [rbx + THREAD_STACKBASE], rax
    mov qword [rbx + THREAD_STACKSIZE], 8192
    mov rax, [rel pagingRoot]
    mov [rbx + THREAD_CR3], rax
    lea rsi, [rel idleStackTop]
    and rsi, -16
    sub rsi, 56
    xor eax, eax
    mov rdi, rsi
    mov ecx, 6
    rep stosq
    lea rax, [rel threadTrampoline]
    mov [rsi + 48], rax
    mov [rbx + THREAD_RSP], rsi
    mov [rel idleThread], rbx

    mov byte [rel schedulerReady], 1
    pop r12
    pop rbx
    ret

; threadSetSlice(rdi = thread pointer)
threadSetSlice:
    mov eax, [rdi + THREAD_POLICY]
    cmp eax, THREAD_POLICY_FIFO
    je .fifo
    cmp eax, THREAD_POLICY_RR
    je .rr
    cmp eax, THREAD_POLICY_DEADLINE
    je .deadline
    cmp eax, THREAD_POLICY_IDLE
    je .idle
    mov dword [rdi + THREAD_SLICE], SLICE_NORMAL
    ret
.rr:
    mov dword [rdi + THREAD_SLICE], SLICE_RR
    ret
.fifo:
    mov dword [rdi + THREAD_SLICE], SLICE_FIFO
    ret
.deadline:
    mov dword [rdi + THREAD_SLICE], SLICE_DEADLINE
    ret
.idle:
    mov dword [rdi + THREAD_SLICE], 0x7FFFFFFF
    ret

; queueEnqueue(rdi = thread pointer). Deadline and idle threads are not queued.
queueEnqueue:
    mov eax, [rdi + THREAD_POLICY]
    cmp eax, THREAD_POLICY_DEADLINE
    je .done
    cmp eax, THREAD_POLICY_IDLE
    je .done
    cmp eax, THREAD_POLICY_NORMAL
    je .normal
    mov ecx, [rdi + THREAD_PRIORITY]
    and ecx, 7
    lea rdx, [rel rtTail]
    mov rax, [rdx + rcx * 8]
    mov qword [rdi + THREAD_NEXT], 0
    mov [rdi + THREAD_PREV], rax
    test rax, rax
    jz .rtEmpty
    mov [rax + THREAD_NEXT], rdi
    jmp .rtTail
.rtEmpty:
    lea r8, [rel rtHead]
    mov [r8 + rcx * 8], rdi
.rtTail:
    mov [rdx + rcx * 8], rdi
    bts dword [rel rtBitmap], ecx
.done:
    ret
.normal:
    lea rdx, [rel normalTail]
    mov rax, [rdx]
    mov qword [rdi + THREAD_NEXT], 0
    mov [rdi + THREAD_PREV], rax
    test rax, rax
    jz .normEmpty
    mov [rax + THREAD_NEXT], rdi
    jmp .normTail
.normEmpty:
    mov [rel normalHead], rdi
.normTail:
    mov [rdx], rdi
    ret

; queueRemove(rdi = queued thread pointer). Uses THREAD_PRIORITY for RT queues.
queueRemove:
    mov eax, [rdi + THREAD_POLICY]
    cmp eax, THREAD_POLICY_NORMAL
    je .normal
    cmp eax, THREAD_POLICY_FIFO
    je .rt
    cmp eax, THREAD_POLICY_RR
    je .rt
    ret
.rt:
    mov ecx, [rdi + THREAD_PRIORITY]
    and ecx, 7
    mov r8, [rdi + THREAD_PREV]
    mov r9, [rdi + THREAD_NEXT]
    test r8, r8
    jz .rtHead
    mov [r8 + THREAD_NEXT], r9
    jmp .rtNext
.rtHead:
    lea rdx, [rel rtHead]
    mov [rdx + rcx * 8], r9
.rtNext:
    test r9, r9
    jz .rtTail
    mov [r9 + THREAD_PREV], r8
    jmp .rtDone
.rtTail:
    lea rdx, [rel rtTail]
    mov [rdx + rcx * 8], r8
    test r8, r8
    jnz .rtDone
    btr dword [rel rtBitmap], ecx
.rtDone:
    mov qword [rdi + THREAD_NEXT], 0
    mov qword [rdi + THREAD_PREV], 0
    ret
.normal:
    mov r8, [rdi + THREAD_PREV]
    mov r9, [rdi + THREAD_NEXT]
    test r8, r8
    jz .nHead
    mov [r8 + THREAD_NEXT], r9
    jmp .nNext
.nHead:
    mov [rel normalHead], r9
.nNext:
    test r9, r9
    jz .nTail
    mov [r9 + THREAD_PREV], r8
    jmp .nDone
.nTail:
    mov [rel normalTail], r8
.nDone:
    mov qword [rdi + THREAD_NEXT], 0
    mov qword [rdi + THREAD_PREV], 0
    ret

; schedulerPreemptNeeded() -> eax = 1 when a ready thread outranks current.
schedulerPreemptNeeded:
    push rbx
    mov rbx, [rel currentThread]
    test rbx, rbx
    jz .no
    mov r8d, [rbx + THREAD_POLICY]

    mov eax, [rel rtBitmap]
    test eax, eax
    jz .rtNone
    cmp r8d, THREAD_POLICY_FIFO
    je .rtCurrent
    cmp r8d, THREAD_POLICY_RR
    je .rtCurrent
    mov eax, 1
    pop rbx
    ret
.rtCurrent:
    bsf ecx, eax
    cmp ecx, [rbx + THREAD_PRIORITY]
    jb .yes
    jmp .no
.rtNone:
    cmp r8d, THREAD_POLICY_FIFO
    je .no
    cmp r8d, THREAD_POLICY_RR
    je .no
    lea r9, [rel threads]
    mov r10d, MAX_THREADS
    cmp r8d, THREAD_POLICY_DEADLINE
    je .dlCurrent

.dlAny:
    cmp dword [r9 + THREAD_STATE], THREAD_STATE_READY
    jne .dlAnyNext
    cmp dword [r9 + THREAD_POLICY], THREAD_POLICY_DEADLINE
    jne .dlAnyNext
    test qword [r9 + THREAD_AFFINITY], 1
    jz .dlAnyNext
    jmp .yes
.dlAnyNext:
    add r9, THREAD_STRUCT_SIZE
    dec r10d
    jnz .dlAny
    cmp r8d, THREAD_POLICY_IDLE
    jne .no
    cmp qword [rel normalHead], 0
    jne .yes
    jmp .no

.dlCurrent:
    mov rdx, -1
    mov rax, [rbx + THREAD_DEADLINE]
    test rax, rax
    jz .dlCurLoop
    mov rdx, rax
.dlCurLoop:
    cmp dword [r9 + THREAD_STATE], THREAD_STATE_READY
    jne .dlCurNext
    cmp dword [r9 + THREAD_POLICY], THREAD_POLICY_DEADLINE
    jne .dlCurNext
    test qword [r9 + THREAD_AFFINITY], 1
    jz .dlCurNext
    mov rax, [r9 + THREAD_DEADLINE]
    test rax, rax
    jnz .dlCurCmp
    mov rax, -1
.dlCurCmp:
    cmp rax, rdx
    jb .yes
.dlCurNext:
    add r9, THREAD_STRUCT_SIZE
    dec r10d
    jnz .dlCurLoop
    jmp .no
.yes:
    mov eax, 1
    pop rbx
    ret
.no:
    xor eax, eax
    pop rbx
    ret

; pickNext() -> rax = next thread to run (dequeues it). Never returns 0.
pickNext:
    push rbx
    push r12

    mov eax, [rel rtBitmap]
    test eax, eax
    jz .noRt
    bsf ecx, eax
    lea rdx, [rel rtHead]
    mov rbx, [rdx + rcx * 8]
    mov rax, [rbx + THREAD_NEXT]
    mov [rdx + rcx * 8], rax
    test rax, rax
    jz .rtLast
    mov qword [rax + THREAD_PREV], 0
    jmp .rtOut
.rtLast:
    btr dword [rel rtBitmap], ecx
    lea rdx, [rel rtTail]
    mov qword [rdx + rcx * 8], 0
.rtOut:
    mov qword [rbx + THREAD_NEXT], 0
    mov qword [rbx + THREAD_PREV], 0
    mov rax, rbx
    jmp .out

.noRt:
    lea rbx, [rel threads]
    mov r12d, MAX_THREADS
    xor r8d, r8d
    mov r9, -1
.dlLoop:
    cmp dword [rbx + THREAD_STATE], THREAD_STATE_READY
    jne .dlNext
    cmp dword [rbx + THREAD_POLICY], THREAD_POLICY_DEADLINE
    jne .dlNext
    test qword [rbx + THREAD_AFFINITY], 1
    jz .dlNext
    mov rax, [rbx + THREAD_DEADLINE]
    test rax, rax
    jnz .dlCmp
    mov rax, -1
.dlCmp:
    cmp rax, r9
    jae .dlNext
    mov r9, rax
    mov r8, rbx
.dlNext:
    add rbx, THREAD_STRUCT_SIZE
    dec r12d
    jnz .dlLoop
    test r8, r8
    jz .noDeadline
    mov rax, r8
    jmp .out

.noDeadline:
    mov rbx, [rel normalHead]
    test rbx, rbx
    jz .idle
    mov r8, rbx
    mov r9, [rbx + THREAD_VRUNTIME]
    mov rbx, [rbx + THREAD_NEXT]
.nlLoop:
    test rbx, rbx
    jz .nlDone
    mov rax, [rbx + THREAD_VRUNTIME]
    cmp rax, r9
    jae .nlNext
    mov r9, rax
    mov r8, rbx
.nlNext:
    mov rbx, [rbx + THREAD_NEXT]
    jmp .nlLoop
.nlDone:
    mov rdi, r8
    push r8
    push r9
    call queueRemove
    pop r9
    pop r8
    mov [rel normalMinVruntime], r9
    mov rax, r8
    jmp .out

.idle:
    mov rax, [rel idleThread]
.out:
    pop r12
    pop rbx
    ret

; schedulerReap(): frees stacks of dead threads other than the current one.
schedulerReap:
    push rbx
    push r12
    lea rbx, [rel threads]
    mov r12d, MAX_THREADS
.loop:
    cmp dword [rbx + THREAD_STATE], THREAD_STATE_DEAD
    jne .next
    cmp rbx, [rel currentThread]
    je .next
    mov rdi, [rbx + THREAD_STACKBASE]
    test rdi, rdi
    jz .clear
    call kfree
    mov qword [rbx + THREAD_STACKBASE], 0
.clear:
    mov dword [rbx + THREAD_STATE], THREAD_STATE_FREE
    mov qword [rbx + THREAD_RSP], 0
    mov dword [rbx + THREAD_PRIORITY], 0
    mov dword [rbx + THREAD_POLICY], 0
.next:
    add rbx, THREAD_STRUCT_SIZE
    dec r12d
    jnz .loop
    pop r12
    pop rbx
    ret

; schedulerSchedule(): picks and switches to the next thread. Interrupts must be disabled.
schedulerSchedule:
    push rbx
    push r12
    call schedulerReap
    mov rbx, [rel currentThread]
    test rbx, rbx
    jz .pick
    cmp dword [rbx + THREAD_STATE], THREAD_STATE_RUNNING
    jne .pick
    mov dword [rbx + THREAD_STATE], THREAD_STATE_READY
    mov rdi, rbx
    call threadSetSlice
    mov rdi, rbx
    call queueEnqueue
.pick:
    call pickNext
    mov r12, rax
    mov dword [r12 + THREAD_STATE], THREAD_STATE_RUNNING
    mov [rel currentThread], r12
    ; Program TSS.RSP0 with the next kernel stack top and load its CR3.
    mov rax, [r12 + THREAD_STACKBASE]
    add rax, [r12 + THREAD_STACKSIZE]
    lea rcx, [rel tssEntry]
    mov [rcx + 4], rax
    mov rax, [r12 + THREAD_CR3]
    test rax, rax
    jz .cr3Done
    mov rcx, cr3
    cmp rax, rcx
    je .cr3Done
    mov cr3, rax
.cr3Done:
    cmp r12, rbx
    je .done
    lea rdi, [rbx + THREAD_RSP]
    mov rsi, [r12 + THREAD_RSP]
    call switchContext
.done:
    pop r12
    pop rbx
    ret

; schedulerTick(): called from the timer IRQ with interrupts disabled.
schedulerTick:
    cmp byte [rel schedulerReady], 0
    je .out
    push rbx
    push r12

    mov r8, [rel timerTicks]
    lea rbx, [rel threads]
    mov r12d, MAX_THREADS
.wakeLoop:
    cmp dword [rbx + THREAD_STATE], THREAD_STATE_BLOCKED
    jne .wakeNext
    mov rax, [rbx + THREAD_WAKE]
    test rax, rax
    jz .wakeNext
    cmp rax, r8
    ja .wakeNext
    mov qword [rbx + THREAD_WAKE], 0
    mov dword [rbx + THREAD_STATE], THREAD_STATE_READY
    mov rdi, rbx
    call queueEnqueue
.wakeNext:
    add rbx, THREAD_STRUCT_SIZE
    dec r12d
    jnz .wakeLoop

    mov rbx, [rel currentThread]
    test rbx, rbx
    jz .done
    mov eax, [rbx + THREAD_POLICY]
    cmp eax, THREAD_POLICY_NORMAL
    jne .notNormal
    mov edx, 32
    sub edx, [rbx + THREAD_PRIORITY]
    movzx rdx, edx
    add [rbx + THREAD_VRUNTIME], rdx
.notNormal:
    cmp eax, THREAD_POLICY_IDLE
    je .checkPreempt
    cmp eax, THREAD_POLICY_FIFO
    je .checkPreempt
    dec dword [rbx + THREAD_SLICE]
    jle .resched
.checkPreempt:
    call schedulerPreemptNeeded
    test eax, eax
    jnz .resched
    jmp .done
.resched:
    call schedulerSchedule
.done:
    pop r12
    pop rbx
.out:
    ret

; threadBoost(rdi = thread pointer, esi = new higher priority (smaller number))
threadBoost:
    cmp esi, [rdi + THREAD_PRIORITY]
    jae .ret
    push rbx
    push r12
    mov rbx, rdi
    mov r12d, esi
    cmp dword [rbx + THREAD_STATE], THREAD_STATE_READY
    jne .setOnly
    mov eax, [rbx + THREAD_POLICY]
    cmp eax, THREAD_POLICY_FIFO
    je .requeue
    cmp eax, THREAD_POLICY_RR
    jne .setOnly
.requeue:
    mov rdi, rbx
    call queueRemove
    mov [rbx + THREAD_PRIORITY], r12d
    mov rdi, rbx
    call queueEnqueue
    jmp .done
.setOnly:
    mov [rbx + THREAD_PRIORITY], r12d
.done:
    pop r12
    pop rbx
.ret:
    ret

; threadCreate(rdi = name, rsi = entry, rdx = arg, rcx = policy, r8 = priority, r9 = deadline)
; Returns eax = tid or -1 on failure. Entry is called as entry(arg) in a new thread.
threadCreate:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    pushfq
    cli

    mov r12, rdi                ; name
    mov r13, rsi                ; entry
    mov r14, rdx                ; arg
    mov r15d, ecx               ; policy
    mov ebx, r8d                ; priority
    mov rbp, r9                 ; deadline

    cmp r15d, THREAD_POLICY_DEADLINE
    jbe .policyOk
    mov r15d, THREAD_POLICY_NORMAL
.policyOk:
    cmp r15d, THREAD_POLICY_FIFO
    je .rtPriority
    cmp r15d, THREAD_POLICY_RR
    je .rtPriority
    cmp r15d, THREAD_POLICY_NORMAL
    jne .priorityDone
    cmp ebx, NORMAL_PRIORITY_MIN
    jae .normalLoOk
    mov ebx, NORMAL_PRIORITY_MIN
.normalLoOk:
    cmp ebx, NORMAL_PRIORITY_MAX
    jbe .priorityDone
    mov ebx, NORMAL_PRIORITY_MAX
    jmp .priorityDone
.rtPriority:
    and ebx, 7
.priorityDone:

    call schedulerReap

    mov edi, THREAD_STACK_SIZE
    call kmalloc
    test rax, rax
    jz .fail
    push rax                    ; stack base

    lea r10, [rel threads]
    xor ecx, ecx
.findLoop:
    cmp ecx, MAX_THREADS
    jae .failPop
    cmp dword [r10 + THREAD_STATE], THREAD_STATE_FREE
    je .found
    add r10, THREAD_STRUCT_SIZE
    inc ecx
    jmp .findLoop
.found:
    pop rax                     ; stack base
    mov [r10 + THREAD_STACKBASE], rax
    mov qword [r10 + THREAD_STACKSIZE], THREAD_STACK_SIZE

    ; Initial stack frame for switchContext: six zero registers then trampoline.
    lea rsi, [rax + THREAD_STACK_SIZE]
    and rsi, -16
    sub rsi, 56
    xor ecx, ecx
    mov rdi, rsi
.initRegs:
    mov qword [rdi], 0
    add rdi, 8
    inc ecx
    cmp ecx, 6
    jb .initRegs
    lea rax, [rel threadTrampoline]
    mov [rsi + 48], rax
    mov [r10 + THREAD_RSP], rsi

    mov [r10 + THREAD_ENTRY], r13
    mov [r10 + THREAD_ARG], r14

    ; Copy the name, zero padded to 16 bytes.
    lea rdi, [r10 + THREAD_NAME]
    xor ecx, ecx
.nameLoop:
    cmp ecx, 15
    jae .nameDone
    mov al, [r12 + rcx]
    test al, al
    jz .nameDone
    mov [rdi + rcx], al
    inc ecx
    jmp .nameLoop
.nameDone:
    mov byte [rdi + rcx], 0
    inc ecx
.nameZero:
    cmp ecx, 16
    jae .nameZeroDone
    mov byte [rdi + rcx], 0
    inc ecx
    jmp .nameZero
.nameZeroDone:

    mov eax, [rel nextTid]
    mov [r10 + THREAD_TID], eax
    inc dword [rel nextTid]
    mov dword [r10 + THREAD_STATE], THREAD_STATE_READY
    mov [r10 + THREAD_POLICY], r15d
    mov [r10 + THREAD_PRIORITY], ebx
    mov [r10 + THREAD_BASEPRIORITY], ebx
    mov [r10 + THREAD_DEADLINE], rbp
    mov qword [r10 + THREAD_AFFINITY], -1
    mov dword [r10 + THREAD_CPU], 0
    mov rax, [rel normalMinVruntime]
    mov [r10 + THREAD_VRUNTIME], rax
    mov qword [r10 + THREAD_WAKE], 0
    mov qword [r10 + THREAD_NEXT], 0
    mov qword [r10 + THREAD_PREV], 0
    mov qword [r10 + THREAD_WAITMUTEX], 0
    mov qword [r10 + THREAD_WAITNEXT], 0
    mov qword [r10 + THREAD_PROC], 0
    mov rax, [rel pagingRoot]
    mov [r10 + THREAD_CR3], rax

    mov rdi, r10
    call threadSetSlice
    mov rdi, r10
    push r10
    call queueEnqueue
    pop r10
    mov eax, [r10 + THREAD_TID]
    popfq
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

.failPop:
    pop rdi                     ; stack base to release
    call kfree
.fail:
    mov eax, -1
    popfq
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

threadYield:
    pushfq
    cli
    call schedulerSchedule
    popfq
    ret

; threadSleep(rdi = ticks). Blocking for 0 ticks is a yield.
threadSleep:
    pushfq
    cli
    test rdi, rdi
    jz .schedule
    mov rax, [rel timerTicks]
    add rax, rdi
    mov rcx, [rel currentThread]
    mov [rcx + THREAD_WAKE], rax
    mov dword [rcx + THREAD_STATE], THREAD_STATE_BLOCKED
.schedule:
    call schedulerSchedule
    popfq
    ret

threadExit:
    cli
    mov rax, [rel currentThread]
    mov dword [rax + THREAD_STATE], THREAD_STATE_DEAD
    call schedulerSchedule
.halt:
    cli
    hlt
    jmp .halt

threadTrampoline:
    xor ebp, ebp
    mov rax, [rel currentThread]
    mov rdi, [rax + THREAD_ARG]
    mov rax, [rax + THREAD_ENTRY]
    sti
    call rax
    call threadExit

idleLoop:
    sti
.loop:
    hlt
    jmp .loop
