; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; User process table. Each entry keeps the pid, parent pid, state, exit
; status and the user page root. Forked children own their root; wait
; collects the exit status and frees the root.

%include "userspace.inc"

global procInit
global procGet
global procCreate
global procExit
global procWait
global procRemove
global procGetCaps
global procSetCaps
global procDropCaps
global procCopyFds
global procGetPgid
global procSetPgid
global procCopyPgid

extern userSpaceDestroy
extern userTestStatus
extern threadSleep
extern pipeCloseOwner

section .bss
alignb 16
processes: resb MAX_PROCESSES * PROC_SIZE
alignb 4
nextProcPid: resd 1

section .text

; procInit(): clears the process table and resets the pid counter.
procInit:
    push rdi
    push rcx
    push rax
    lea rdi, [rel processes]
    xor eax, eax
    mov ecx, (MAX_PROCESSES * PROC_SIZE) / 8
    rep stosq
    mov dword [rel nextProcPid], 1
    pop rax
    pop rcx
    pop rdi
    ret

; procGet(rdi = pid) -> rax = process pointer or 0.
procGet:
    lea rax, [rel processes]
    mov ecx, MAX_PROCESSES
.loop:
    cmp dword [rax + PROC_STATE], PROC_STATE_FREE
    je .next
    cmp [rax + PROC_PID], edi
    je .found
.next:
    add rax, PROC_SIZE
    dec ecx
    jnz .loop
    xor eax, eax
    ret
.found:
    ret

; procCreate(rdi = root, esi = level, edx = parent pid, ecx = owns root)
; -> eax = pid or -1.
procCreate:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    mov r14d, edx
    mov r15d, ecx
    lea rbx, [rel processes]
    xor ecx, ecx
.find:
    cmp ecx, MAX_PROCESSES
    jae .fail
    cmp dword [rbx + PROC_STATE], PROC_STATE_FREE
    je .found
    add rbx, PROC_SIZE
    inc ecx
    jmp .find
.found:
    ; Clear the open file table of the reused slot.
    mov rdi, rbx
    add rdi, PROC_FDS
    xor eax, eax
    mov ecx, (PROC_FD_COUNT * PROC_FD_SIZE) / 8
    rep stosq
    mov eax, [rel nextProcPid]
    lea edx, [eax + 1]
    mov [rel nextProcPid], edx
    mov [rbx + PROC_PID], eax
    mov dword [rbx + PROC_STATE], PROC_STATE_ALIVE
    mov [rbx + PROC_PARENT], r14d
    mov dword [rbx + PROC_EXIT], 0
    mov [rbx + PROC_ROOT], r12
    mov [rbx + PROC_LEVEL], r13d
    mov [rbx + PROC_OWNSROOT], r15d
    mov qword [rbx + PROC_CAPS], 0
    mov rcx, USER_HEAP_BASE
    mov [rbx + PROC_BREAK], rcx
    mov [rbx + PROC_PGID], eax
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

; procRemove(rdi = pid): frees the table slot without touching the root.
procRemove:
    call procGet
    test rax, rax
    jz .done
    mov dword [rax + PROC_STATE], PROC_STATE_FREE
.done:
    ret

; procExit(rdi = pid, esi = status): marks the process a zombie. A process
; with parent 0 reports its status through userTestStatus and frees its slot.
procExit:
    push rbx
    push r12
    mov r12d, edi
    call procGet
    test rax, rax
    jz .out
    mov rbx, rax
    mov [rbx + PROC_EXIT], esi
    mov dword [rbx + PROC_STATE], PROC_STATE_ZOMBIE
    mov edi, r12d
    call pipeCloseOwner
    cmp dword [rbx + PROC_PARENT], 0
    jne .out
    mov [rel userTestStatus], esi
    mov dword [rbx + PROC_STATE], PROC_STATE_FREE
.out:
    pop r12
    pop rbx
    ret

; procWait(rdi = pid, esi = parent pid) -> eax = exit status or -1.
; Sleeps one tick while the child is alive. Frees the child root and slot.
procWait:
    push rbx
    push r12
    push r13
    mov r12d, edi
    mov r13d, esi
.retry:
    mov edi, r12d
    call procGet
    test rax, rax
    jz .fail
    cmp [rax + PROC_PARENT], r13d
    jne .fail
    cmp dword [rax + PROC_STATE], PROC_STATE_ZOMBIE
    jne .wait
    mov rbx, rax
    mov r12d, [rbx + PROC_EXIT]
    cmp dword [rbx + PROC_OWNSROOT], 0
    je .freeSlot
    mov rdi, [rbx + PROC_ROOT]
    mov esi, [rbx + PROC_LEVEL]
    call userSpaceDestroy
.freeSlot:
    mov dword [rbx + PROC_STATE], PROC_STATE_FREE
    mov eax, r12d
    jmp .out
.wait:
    mov edi, 1
    call threadSleep
    jmp .retry
.fail:
    mov eax, -1
.out:
    pop r13
    pop r12
    pop rbx
    ret

; procCopyFds(rdi = parent pid, rsi = child pid) -> eax = 0 ok, -1 bad
; pid. Copies the open file table of the parent into the child.
procCopyFds:
    push rbx
    push r12
    push r13
    mov r12d, edi
    mov r13d, esi
    call procGet
    test rax, rax
    jz .bad
    mov rbx, rax
    mov edi, r13d
    call procGet
    test rax, rax
    jz .bad
    lea rsi, [rbx + PROC_FDS]
    lea rdi, [rax + PROC_FDS]
    mov ecx, PROC_FD_COUNT
    cld
    rep movsq
    xor eax, eax
    jmp .out
.bad:
    mov eax, -1
.out:
    pop r13
    pop r12
    pop rbx
    ret

; procGetPgid(rdi = pid) -> eax = process group id, or -1 bad pid.
procGetPgid:
    call procGet
    test rax, rax
    jz .bad
    mov eax, [rax + PROC_PGID]
    ret
.bad:
    mov eax, -1
    ret

; procSetPgid(rdi = pid, esi = group id) -> eax = 0 ok, -1 bad pid or
; unknown group. A zero group id selects the process own pid. A group id
; other than the process own pid must already be used by a live process.
procSetPgid:
    push rbx
    push r12
    mov r12d, esi
    call procGet
    test rax, rax
    jz .bad
    mov rbx, rax
    test r12d, r12d
    jnz .haveGroup
    mov r12d, [rbx + PROC_PID]
.haveGroup:
    cmp r12d, [rbx + PROC_PID]
    je .apply
    lea rax, [rel processes]
    mov ecx, MAX_PROCESSES
.scan:
    cmp dword [rax + PROC_STATE], PROC_STATE_FREE
    je .next
    cmp [rax + PROC_PGID], r12d
    je .apply
.next:
    add rax, PROC_SIZE
    dec ecx
    jnz .scan
    jmp .bad
.apply:
    mov [rbx + PROC_PGID], r12d
    xor eax, eax
    jmp .out
.bad:
    mov eax, -1
.out:
    pop r12
    pop rbx
    ret

; procCopyPgid(rdi = parent pid, rsi = child pid) -> eax = 0 ok, -1 bad
; pid. Copies the process group id of the parent into the child.
procCopyPgid:
    push rbx
    push r12
    push r13
    mov r12d, edi
    mov r13d, esi
    call procGet
    test rax, rax
    jz .bad
    mov rbx, rax
    mov edi, r13d
    call procGet
    test rax, rax
    jz .bad
    mov ecx, [rbx + PROC_PGID]
    mov [rax + PROC_PGID], ecx
    xor eax, eax
    jmp .out
.bad:
    mov eax, -1
.out:
    pop r13
    pop r12
    pop rbx
    ret

; procGetCaps(rdi = pid) -> rax = capability mask, or 0 for a bad pid.
procGetCaps:
    call procGet
    test rax, rax
    jz .none
    mov rax, [rax + PROC_CAPS]
    ret
.none:
    xor eax, eax
    ret

; procSetCaps(rdi = pid, rsi = mask) -> eax = 0 ok, -1 bad pid.
procSetCaps:
    call procGet
    test rax, rax
    jz .bad
    mov [rax + PROC_CAPS], rsi
    xor eax, eax
    ret
.bad:
    mov eax, -1
    ret

; procDropCaps(rdi = pid, rsi = keep mask) -> rax = new mask or -1.
; Removes every capability bit that is not in the keep mask.
procDropCaps:
    call procGet
    test rax, rax
    jz .bad
    mov rcx, [rax + PROC_CAPS]
    and rcx, rsi
    mov [rax + PROC_CAPS], rcx
    mov rax, rcx
    ret
.bad:
    mov rax, -1
    ret
