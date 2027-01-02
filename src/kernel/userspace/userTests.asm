; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Self tests for user address spaces, copy helpers, teardown, ring 3 system
; calls and timer preemption of a long ring 3 loop.

%include "userspace.inc"
%include "scheduler.inc"
%include "privacy.inc"

global runUserTests

extern userPrepare
extern userRunDemo
extern userRoot
extern userBase
extern userDemoElf
extern userDemoEntry
extern userDemoStack
extern userTranslate
extern userSpaceCreate
extern userLoadElf
extern userSpaceDestroy
extern userCopyFromUser
extern userCopyToUser
extern userTestStatus
extern pagingLevel
extern pmmUsedPages
extern procCreate
extern procExit
extern procWait
extern procGetCaps
extern procSetCaps
extern procDropCaps
extern procCopyFds
extern procGetPgid
extern procSetPgid
extern procCopyPgid
extern procGet
extern procRemove
extern procInit
extern ofdAlloc
extern ofdPtr
extern privacyCheck
extern pipeInit
extern pipeCreate
extern pipeWrite
extern pipeRead
extern pipeClose
extern pipeCloseOwner
extern threadCreate
extern threadSleep
extern testPass
extern testFail

section .rodata
tSpace: db "user address space", 0
tRing: db "user ring 3 syscalls", 0
tCopy: db "user memory copy", 0
tDestroy: db "user address space destroy", 0
tProc: db "user process table", 0
tCaps: db "user capabilities", 0
tInherit: db "process file inheritance", 0
tGroups: db "process groups", 0
tPipe: db "user pipes per process", 0
tPreempt: db "user ring 3 preemption", 0
pipeData: db "abc"
rSpace: db "user space create or map failed", 0
rRing: db "user demo exit status not zero", 0
rCopy: db "copy helper failed or accepted bad memory", 0
rDestroy: db "user pages or tables were not released", 0
rProc: db "process create, exit or wait failed", 0
rCaps: db "process capability mask, privacy check or drop failed", 0
rInherit: db "fork did not copy the open file table or shared offsets", 0
rGroups: db "process group default, join, reject, copy or bad pid failed", 0
rPipe: db "pipe owner check, close on exit or owner close failed", 0
rPreempt: db "ring 3 loop was not preempted by a ready rt thread", 0
thrNamePreempt: db "preempt", 0
copyPattern: dq 0x1122334455667788

section .bss
alignb 8
copyScratch: resq 1
pipeScratch: resb 8
userPreemptSeen: resd 1
alignb 8
savedRoot: resq 1

section .text

; Runs while the demo is in its ring 3 loop. Records whether the demo had
; not exited yet when this thread was scheduled.
userPreemptHelper:
    mov edi, 20
    call threadSleep
    cmp dword [rel userTestStatus], -1
    jne .missed
    mov dword [rel userPreemptSeen], 1
.missed:
    ret

runUserTests:
    push rbx
    push r12
    push r13
    push r14
    push r15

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
    lea rdi, [rel tCopy]
    lea rsi, [rel rSpace]
    call testFail
    lea rdi, [rel tDestroy]
    lea rsi, [rel rSpace]
    call testFail
    lea rdi, [rel tProc]
    lea rsi, [rel rSpace]
    call testFail
    lea rdi, [rel tCaps]
    lea rsi, [rel rSpace]
    call testFail
    lea rdi, [rel tPipe]
    lea rsi, [rel rSpace]
    call testFail
    lea rdi, [rel tPreempt]
    lea rsi, [rel rSpace]
    call testFail
    jmp .done

.ringTest:
    call userRunDemo
    test eax, eax
    jnz .ringFail
    lea rdi, [rel tRing]
    call testPass
    jmp .copyTest
.ringFail:
    lea rdi, [rel tRing]
    lea rsi, [rel rRing]
    call testFail

.copyTest:
    mov rdi, [rel userDemoStack]
    sub rdi, 16
    lea rsi, [rel copyPattern]
    mov edx, 8
    mov rcx, [rel userRoot]
    call userCopyToUser
    test eax, eax
    jnz .copyFail
    lea rdi, [rel copyScratch]
    mov rsi, [rel userDemoStack]
    sub rsi, 16
    mov edx, 8
    mov rcx, [rel userRoot]
    call userCopyFromUser
    test eax, eax
    jnz .copyFail
    mov rax, [rel copyScratch]
    cmp rax, [rel copyPattern]
    jne .copyFail
    lea rdi, [rel copyScratch]
    mov rsi, USER_BASE + 0x1F000
    mov edx, 8
    mov rcx, [rel userRoot]
    call userCopyFromUser
    cmp eax, -1
    jne .copyFail
    lea rdi, [rel copyScratch]
    mov rsi, 0x100000
    mov edx, 8
    mov rcx, [rel userRoot]
    call userCopyFromUser
    cmp eax, -1
    jne .copyFail
    lea rdi, [rel tCopy]
    call testPass
    jmp .destroyTest
.copyFail:
    lea rdi, [rel tCopy]
    lea rsi, [rel rCopy]
    call testFail

.destroyTest:
    mov rax, [rel userRoot]
    mov [rel savedRoot], rax
    mov r15, [rel pmmUsedPages]
    call userSpaceCreate
    test rax, rax
    jz .destroyFail
    mov r12, rax
    mov rdi, r12
    movzx esi, byte [rel pagingLevel]
    lea rdx, [rel userDemoElf]
    call userLoadElf
    test rax, rax
    jz .destroyFail
    mov rdi, [rel pmmUsedPages]
    cmp rdi, r15
    jbe .destroyFail
    mov rdi, r12
    movzx esi, byte [rel pagingLevel]
    call userSpaceDestroy
    mov rax, [rel savedRoot]
    mov [rel userRoot], rax
    mov rax, [rel pmmUsedPages]
    cmp rax, r15
    jne .destroyFail
    lea rdi, [rel tDestroy]
    call testPass
    jmp .procTest
.destroyFail:
    lea rdi, [rel tDestroy]
    lea rsi, [rel rDestroy]
    call testFail

.procTest:
    mov rdi, [rel userRoot]
    movzx esi, byte [rel pagingLevel]
    mov edx, 99
    xor ecx, ecx
    call procCreate
    test eax, eax
    js .procFail
    mov r12d, eax
    mov edi, r12d
    mov esi, 42
    call procExit
    mov edi, r12d
    mov esi, 99
    call procWait
    cmp eax, 42 << 8
    jne .procFail
    mov edi, 0x12345
    mov esi, 99
    call procWait
    cmp eax, -1
    jne .procFail
    lea rdi, [rel tProc]
    call testPass
    jmp .capsTest
.procFail:
    lea rdi, [rel tProc]
    lea rsi, [rel rProc]
    call testFail

.capsTest:
    mov rdi, [rel userRoot]
    movzx esi, byte [rel pagingLevel]
    mov edx, 99
    xor ecx, ecx
    call procCreate
    test eax, eax
    js .capsFail
    mov r12d, eax
    mov edi, r12d
    call procGetCaps
    test rax, rax
    jnz .capsFail
    mov edi, r12d
    mov esi, PRIV_CAP_HWID | PRIV_CAP_PCI
    call procSetCaps
    test eax, eax
    jnz .capsFail
    mov edi, r12d
    call procGetCaps
    cmp rax, PRIV_CAP_HWID | PRIV_CAP_PCI
    jne .capsFail
    mov edi, PRIV_CLASS_HWID
    mov esi, 12345
    mov edx, eax
    call privacyCheck
    cmp eax, 1
    jne .capsFail
    mov edi, r12d
    mov esi, PRIV_CAP_PCI
    call procDropCaps
    cmp rax, PRIV_CAP_PCI
    jne .capsFail
    mov edi, r12d
    mov esi, 0xFF
    call procDropCaps
    cmp rax, PRIV_CAP_PCI
    jne .capsFail
    mov edi, r12d
    xor esi, esi
    call procDropCaps
    test rax, rax
    jnz .capsFail
    mov edi, 0x12345
    mov esi, 0x3F
    call procSetCaps
    cmp eax, -1
    jne .capsFail
    mov edi, r12d
    mov esi, 7
    call procExit
    mov edi, r12d
    mov esi, 99
    call procWait
    cmp eax, 7 << 8
    jne .capsFail
    lea rdi, [rel tCaps]
    call testPass
    jmp .inheritTest
.capsFail:
    lea rdi, [rel tCaps]
    lea rsi, [rel rCaps]
    call testFail

.inheritTest:
    call procInit
    mov rdi, [rel userRoot]
    movzx esi, byte [rel pagingLevel]
    mov edx, 99
    xor ecx, ecx
    call procCreate
    test eax, eax
    js .inheritFail
    mov r12d, eax
    mov rdi, [rel userRoot]
    movzx esi, byte [rel pagingLevel]
    mov edx, r12d
    xor ecx, ecx
    call procCreate
    test eax, eax
    js .inheritFail
    mov r13d, eax
    call ofdAlloc
    test eax, eax
    js .inheritFail
    mov r14d, eax
    call ofdAlloc
    test eax, eax
    js .inheritFail
    mov r15d, eax
    mov edi, r12d
    call procGet
    test rax, rax
    jz .inheritFail
    mov rbx, rax
    mov dword [rbx + PROC_FDS + 3 * PROC_FD_SIZE], 3
    mov [rbx + PROC_FDS + 3 * PROC_FD_SIZE + 4], r14d
    mov dword [rbx + PROC_FDS + 5 * PROC_FD_SIZE], 2
    mov [rbx + PROC_FDS + 5 * PROC_FD_SIZE + 4], r15d
    mov edi, r12d
    mov esi, r13d
    call procCopyFds
    test eax, eax
    jnz .inheritFail
    mov edi, r13d
    call procGet
    test rax, rax
    jz .inheritFail
    mov rcx, rax
    cmp dword [rcx + PROC_FDS + 3 * PROC_FD_SIZE], 3
    jne .inheritFail
    cmp dword [rcx + PROC_FDS + 3 * PROC_FD_SIZE + 4], r14d
    jne .inheritFail
    cmp dword [rcx + PROC_FDS + 5 * PROC_FD_SIZE], 2
    jne .inheritFail
    cmp dword [rcx + PROC_FDS + 5 * PROC_FD_SIZE + 4], r15d
    jne .inheritFail
    ; Inherited descriptors share one open file description and its offset.
    mov edi, r14d
    call ofdPtr
    test rax, rax
    jz .inheritFail
    cmp dword [rax + OFD_REFS], 2
    jne .inheritFail
    mov dword [rax + OFD_OFFSET], 99
    mov edi, r13d
    call procGet
    test rax, rax
    jz .inheritFail
    mov rbx, rax
    mov edi, [rbx + PROC_FDS + 3 * PROC_FD_SIZE + 4]
    call ofdPtr
    test rax, rax
    jz .inheritFail
    cmp dword [rax + OFD_OFFSET], 99
    jne .inheritFail
    mov edi, 0x12345
    mov esi, r13d
    call procCopyFds
    cmp eax, -1
    jne .inheritFail
    mov edi, r12d
    mov esi, 0x12345
    call procCopyFds
    cmp eax, -1
    jne .inheritFail
    mov edi, r12d
    call procRemove
    mov edi, r13d
    call procRemove
    lea rdi, [rel tInherit]
    call testPass
    jmp .groupsTest
.inheritFail:
    lea rdi, [rel tInherit]
    lea rsi, [rel rInherit]
    call testFail

.groupsTest:
    call procInit
    mov rdi, [rel userRoot]
    movzx esi, byte [rel pagingLevel]
    mov edx, 99
    xor ecx, ecx
    call procCreate
    test eax, eax
    js .groupsFail
    mov r12d, eax
    mov rdi, [rel userRoot]
    movzx esi, byte [rel pagingLevel]
    mov edx, 99
    xor ecx, ecx
    call procCreate
    test eax, eax
    js .groupsFail
    mov r13d, eax
    mov edi, r12d
    call procGetPgid
    cmp eax, r12d
    jne .groupsFail
    mov edi, r13d
    call procGetPgid
    cmp eax, r13d
    jne .groupsFail
    mov edi, r13d
    mov esi, r12d
    call procSetPgid
    test eax, eax
    jnz .groupsFail
    mov edi, r13d
    call procGetPgid
    cmp eax, r12d
    jne .groupsFail
    mov edi, r12d
    call procGetPgid
    cmp eax, r12d
    jne .groupsFail
    mov edi, r13d
    mov esi, 0x7777
    call procSetPgid
    cmp eax, -1
    jne .groupsFail
    mov edi, r13d
    call procGetPgid
    cmp eax, r12d
    jne .groupsFail
    mov edi, r13d
    xor esi, esi
    call procSetPgid
    test eax, eax
    jnz .groupsFail
    mov edi, r13d
    call procGetPgid
    cmp eax, r13d
    jne .groupsFail
    mov edi, 0x12345
    call procGetPgid
    cmp eax, -1
    jne .groupsFail
    mov edi, 0x12345
    xor esi, esi
    call procSetPgid
    cmp eax, -1
    jne .groupsFail
    mov rdi, [rel userRoot]
    movzx esi, byte [rel pagingLevel]
    mov edx, 99
    xor ecx, ecx
    call procCreate
    test eax, eax
    js .groupsFail
    mov r14d, eax
    mov edi, r12d
    mov esi, r14d
    call procCopyPgid
    test eax, eax
    jnz .groupsFail
    mov edi, r14d
    call procGetPgid
    cmp eax, r12d
    jne .groupsFail
    mov edi, 0x12345
    mov esi, r14d
    call procCopyPgid
    cmp eax, -1
    jne .groupsFail
    mov edi, r12d
    mov esi, 0x12345
    call procCopyPgid
    cmp eax, -1
    jne .groupsFail
    mov edi, r12d
    call procRemove
    mov edi, r13d
    call procRemove
    mov edi, r14d
    call procRemove
    lea rdi, [rel tGroups]
    call testPass
    jmp .pipeTest
.groupsFail:
    lea rdi, [rel tGroups]
    lea rsi, [rel rGroups]
    call testFail

.pipeTest:
    call pipeInit
    mov rdi, [rel userRoot]
    movzx esi, byte [rel pagingLevel]
    mov edx, 99
    xor ecx, ecx
    call procCreate
    test eax, eax
    js .pipeFail
    mov r12d, eax
    mov rdi, [rel userRoot]
    movzx esi, byte [rel pagingLevel]
    mov edx, 99
    xor ecx, ecx
    call procCreate
    test eax, eax
    js .pipeFail
    mov r13d, eax
    mov edi, r12d
    call pipeCreate
    test rax, rax
    js .pipeFail
    mov r14, rax
    mov rdi, r14
    lea rsi, [rel pipeData]
    mov edx, 3
    mov ecx, r13d
    call pipeWrite
    cmp rax, -1
    jne .pipeFail
    mov rdi, r14
    lea rsi, [rel pipeScratch]
    mov edx, 3
    mov ecx, r13d
    call pipeRead
    cmp rax, -1
    jne .pipeFail
    mov rdi, r14
    mov esi, r13d
    call pipeClose
    cmp rax, -1
    jne .pipeFail
    mov rdi, r14
    lea rsi, [rel pipeData]
    mov edx, 3
    mov ecx, r12d
    call pipeWrite
    cmp rax, 3
    jne .pipeFail
    mov rdi, r14
    lea rsi, [rel pipeScratch]
    mov edx, 3
    mov ecx, r12d
    call pipeRead
    cmp rax, 3
    jne .pipeFail
    mov edi, r13d
    call pipeCreate
    test rax, rax
    js .pipeFail
    mov r15, rax
    mov edi, r13d
    mov esi, 5
    call procExit
    mov rdi, r15
    lea rsi, [rel pipeData]
    mov edx, 3
    mov ecx, r13d
    call pipeWrite
    cmp rax, -1
    jne .pipeFail
    mov edi, r13d
    mov esi, 99
    call procWait
    cmp eax, 5 << 8
    jne .pipeFail
    mov edi, r12d
    call pipeCloseOwner
    mov rdi, r14
    lea rsi, [rel pipeData]
    mov edx, 3
    mov ecx, r12d
    call pipeWrite
    cmp rax, -1
    jne .pipeFail
    mov edi, r12d
    mov esi, 6
    call procExit
    mov edi, r12d
    mov esi, 99
    call procWait
    cmp eax, 6 << 8
    jne .pipeFail
    lea rdi, [rel tPipe]
    call testPass
    jmp .preemptTest
.pipeFail:
    lea rdi, [rel tPipe]
    lea rsi, [rel rPipe]
    call testFail

.preemptTest:
    mov dword [rel userPreemptSeen], 0
    lea rdi, [rel thrNamePreempt]
    lea rsi, [rel userPreemptHelper]
    xor edx, edx
    mov ecx, THREAD_POLICY_FIFO
    xor r8d, r8d
    xor r9d, r9d
    call threadCreate
    test eax, eax
    js .preemptFail
    call userRunDemo
    test eax, eax
    jnz .preemptFail
    cmp dword [rel userPreemptSeen], 1
    jne .preemptFail
    lea rdi, [rel tPreempt]
    call testPass
    jmp .done
.preemptFail:
    lea rdi, [rel tPreempt]
    lea rsi, [rel rPreempt]
    call testFail

.done:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
