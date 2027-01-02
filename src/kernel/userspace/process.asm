; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; User process table. Each entry keeps the pid, parent pid, state, exit
; status and the user page root. Forked children own their root; wait
; collects the exit status and frees the root.

%include "interrupts.inc"
%include "userspace.inc"
%include "errno.inc"
%include "scheduler.inc"

global procInit
global procGet
global procCreate
global procExit
global procSignal
global procDeliverSignal
global procHasPending
global procWait
global procRemove
global procClosePipes
global procGetCaps
global procSetCaps
global procDropCaps
global procCopyFds
global procGetPgid
global procSetPgid
global procCopyPgid
global procCopySession
global procGetPpid
global procGetSid
global procSetSid
global ofdAlloc
global ofdRef
global ofdRelease
global ofdPtr

extern userSpaceDestroy
extern userTestStatus
extern threadSleep
extern currentThread
extern pipeCloseOwner
extern pipeRef
extern pipeRelease
extern userCopyToUser

section .bss
alignb 16
processes: resb MAX_PROCESSES * PROC_SIZE
alignb 16
ofdTable: resb MAX_OFDS * OFD_SIZE
alignb 4
nextProcPid: resd 1

section .text

; procInit(): clears the process table, open file descriptions and pid counter.
procInit:
    push rdi
    push rcx
    push rax
    lea rdi, [rel processes]
    xor eax, eax
    mov ecx, (MAX_PROCESSES * PROC_SIZE) / 8
    rep stosq
    lea rdi, [rel ofdTable]
    mov ecx, (MAX_OFDS * OFD_SIZE) / 8
    rep stosq
    mov dword [rel nextProcPid], 1
    pop rax
    pop rcx
    pop rdi
    ret

; ofdAlloc() -> eax = open file description index, or -1 when full. The new
; description starts at offset 0 with one reference.
ofdAlloc:
    lea rax, [rel ofdTable]
    xor ecx, ecx
.loop:
    cmp ecx, MAX_OFDS
    jae .full
    cmp dword [rax + OFD_REFS], 0
    je .found
    add rax, OFD_SIZE
    inc ecx
    jmp .loop
.found:
    mov dword [rax + OFD_OFFSET], 0
    mov dword [rax + OFD_REFS], 1
    mov eax, ecx
    ret
.full:
    mov eax, -1
    ret

; ofdPtr(edi = index) -> rax = description pointer, or 0 for a bad index.
ofdPtr:
    cmp edi, MAX_OFDS
    jae .bad
    lea rax, [rel ofdTable]
    mov ecx, edi
    lea rax, [rax + rcx * OFD_SIZE]
    ret
.bad:
    xor eax, eax
    ret

; ofdRef(edi = index): adds a reference to an open file description.
ofdRef:
    cmp edi, MAX_OFDS
    jae .done
    mov ecx, edi
    lea rax, [rel ofdTable]
    lea rax, [rax + rcx * OFD_SIZE]
    inc dword [rax + OFD_REFS]
.done:
    ret

; ofdRelease(edi = index): drops a reference and frees the slot at zero.
ofdRelease:
    cmp edi, MAX_OFDS
    jae .done
    mov ecx, edi
    lea rax, [rel ofdTable]
    lea rax, [rax + rcx * OFD_SIZE]
    mov edx, [rax + OFD_REFS]
    test edx, edx
    jz .done
    dec edx
    mov [rax + OFD_REFS], edx
    jnz .done
    mov dword [rax + OFD_OFFSET], 0
.done:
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
    ; Standard descriptors 0, 1 and 2 start as console ends with their own
    ; open file descriptions.
    call ofdAlloc
    test eax, eax
    js .fail
    mov [rbx + PROC_FDS + 4], eax
    mov dword [rbx + PROC_FDS], FD_SPECIAL | FD_CONSOLE | 0
    call ofdAlloc
    test eax, eax
    js .fdFail1
    mov [rbx + PROC_FDS + PROC_FD_SIZE + 4], eax
    mov dword [rbx + PROC_FDS + PROC_FD_SIZE], FD_SPECIAL | FD_CONSOLE | 1
    call ofdAlloc
    test eax, eax
    js .fdFail2
    mov [rbx + PROC_FDS + 2 * PROC_FD_SIZE + 4], eax
    mov dword [rbx + PROC_FDS + 2 * PROC_FD_SIZE], FD_SPECIAL | FD_CONSOLE | 1
    jmp .fdsReady
.fdFail2:
    mov dword [rbx + PROC_FDS + PROC_FD_SIZE], 0
    mov edi, [rbx + PROC_FDS + PROC_FD_SIZE + 4]
    call ofdRelease
    mov dword [rbx + PROC_FDS + PROC_FD_SIZE + 4], 0
.fdFail1:
    mov dword [rbx + PROC_FDS], 0
    mov edi, [rbx + PROC_FDS + 4]
    call ofdRelease
    mov dword [rbx + PROC_FDS + 4], 0
    jmp .fail
.fdsReady:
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
    mov dword [rbx + PROC_SID], eax
    mov dword [rbx + PROC_CWDLEN], 0
    mov qword [rbx + PROC_CWD], 0
    mov qword [rbx + PROC_CWD + 8], 0
    mov qword [rbx + PROC_CWD + 16], 0
    mov qword [rbx + PROC_CWD + 24], 0
    mov qword [rbx + PROC_CWD + 32], 0
    mov qword [rbx + PROC_CWD + 40], 0
    mov dword [rbx + PROC_UID], 0
    mov dword [rbx + PROC_GID], 0
    mov dword [rbx + PROC_UMASK], 0x12
    mov dword [rbx + PROC_PENDING], 0
    mov dword [rbx + PROC_FDFLAGS], 0
    mov byte [rbx + PROC_FDFLAGS], FD_FL_READ
    mov byte [rbx + PROC_FDFLAGS + 1], FD_FL_WRITE
    mov byte [rbx + PROC_FDFLAGS + 2], FD_FL_WRITE
    mov dword [rbx + PROC_SIGMASK], 0
    lea rdi, [rbx + PROC_SIGHAND]
    xor eax, eax
    mov ecx, (PROC_SIGREST + 32 * 8 - PROC_SIGHAND) / 8
    cld
    rep stosq
    mov eax, [rbx + PROC_PID]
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

; procRemove(rdi = pid): releases the descriptors and frees the table slot
; without touching the root.
procRemove:
    push r12
    mov r12d, edi
    call procClosePipes
    mov edi, r12d
    call procGet
    test rax, rax
    jz .done
    mov dword [rax + PROC_STATE], PROC_STATE_FREE
.done:
    pop r12
    ret

; procExit(rdi = pid, esi = status): marks the process a zombie with the
; exit status encoded in bits 8 to 15. A process with parent 0 reports its
; status through userTestStatus and frees its slot.
procExit:
    push rbx
    push r12
    mov r12d, edi
    call procGet
    test rax, rax
    jz .out
    mov rbx, rax
    and esi, 0xFF
    shl esi, 8
    mov [rbx + PROC_EXIT], esi
    mov dword [rbx + PROC_STATE], PROC_STATE_ZOMBIE
    mov edi, r12d
    call procClosePipes
    mov edi, r12d
    call pipeCloseOwner
    cmp dword [rbx + PROC_PARENT], 0
    jne .out
    mov esi, [rbx + PROC_EXIT]
    mov [rel userTestStatus], esi
    mov dword [rbx + PROC_STATE], PROC_STATE_FREE
.out:
    pop r12
    pop rbx
    ret

; procHasPending() -> eax = 1 when the current process has a pending signal
; that is not blocked, 0 otherwise. Blocking calls use this to return EINTR.
procHasPending:
    mov rax, [rel currentThread]
    test rax, rax
    jz .no
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .no
    call procGet
    test rax, rax
    jz .no
    mov ecx, [rax + PROC_PENDING]
    mov edx, [rax + PROC_SIGMASK]
    not edx
    and ecx, edx
    jz .no
    mov eax, 1
    ret
.no:
    xor eax, eax
    ret

; procSignal(rdi = pid, esi = signal): marks the process a zombie killed by
; a signal. The signal number sits in bits 0 to 6 of the wait status.
procSignal:
    push rbx
    push r12
    mov r12d, edi
    call procGet
    test rax, rax
    jz .out
    mov rbx, rax
    and esi, 0x7F
    mov [rbx + PROC_EXIT], esi
    mov dword [rbx + PROC_STATE], PROC_STATE_ZOMBIE
    mov edi, r12d
    call procClosePipes
    mov edi, r12d
    call pipeCloseOwner
    cmp dword [rbx + PROC_PARENT], 0
    jne .out
    mov esi, [rbx + PROC_EXIT]
    mov [rel userTestStatus], esi
    mov dword [rbx + PROC_STATE], PROC_STATE_FREE
.out:
    pop r12
    pop rbx
    ret

; procDeliverSignal(rdi = process pointer, rsi = saved register frame,
; edx = signal number, rcx = handler, r8 = restorer) -> eax = 0 ok, -1 on
; a user stack write fault. Saves the old mask in the frame error word,
; blocks the signal, writes the restorer address and the frame to the user
; stack and rewrites the saved frame to enter the handler with the signal
; number in RDI and the frame pointer in RSI.
procDeliverSignal:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13, rsi
    mov r14d, edx
    mov r15, rcx
    mov rbx, r8
    mov eax, [r12 + PROC_SIGMASK]
    mov [r13 + REGS_ERROR], eax
    mov ecx, r14d
    dec ecx
    mov eax, 1
    shl eax, cl
    or [r12 + PROC_SIGMASK], eax
    mov r8, [r13 + REGS_RSP]
    sub r8, 208
    and r8, -16
    lea r9, [r8 - 8]
    sub rsp, 32
    mov [rsp], rbx
    mov [rsp + 8], r8
    mov [rsp + 16], r9
    mov [rsp + 24], r15
    mov rdi, r9
    lea rsi, [rsp]
    mov edx, 8
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    call userCopyToUser
    test eax, eax
    jnz .fail
    mov rdi, [rsp + 8]
    mov rsi, r13
    mov edx, 176
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    call userCopyToUser
    test eax, eax
    jnz .fail
    mov rax, [rsp + 24]
    mov [r13 + REGS_RIP], rax
    mov rax, [rsp + 16]
    mov [r13 + REGS_RSP], rax
    mov eax, r14d
    mov [r13 + REGS_RDI], rax
    mov rax, [rsp + 8]
    mov [r13 + REGS_RSI], rax
    mov qword [r13 + REGS_RAX], 0
    add rsp, 32
    xor eax, eax
    jmp .out
.fail:
    add rsp, 32
    mov eax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; procClosePipes(rdi = pid): releases every descriptor held by the process,
; including pipe ends and open file descriptions, and clears the slots.
procClosePipes:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    call procGet
    test rax, rax
    jz .out
    mov rbx, rax
    xor r13d, r13d
.loop:
    cmp r13d, PROC_FD_COUNT
    jae .out
    mov eax, r13d
    imul eax, eax, PROC_FD_SIZE
    lea rcx, [rbx + rax + PROC_FDS]
    mov r14d, [rcx]
    mov r15d, [rcx + 4]
    test r14d, r14d
    jz .next
    mov dword [rcx], 0
    mov dword [rcx + 4], 0
    mov byte [rbx + PROC_FDFLAGS + r13], 0
    mov edi, r15d
    call ofdRelease
    mov eax, r14d
    mov edx, eax
    and edx, FD_SPECIAL | FD_PIPE
    cmp edx, FD_SPECIAL | FD_PIPE
    jne .next
    xor esi, esi
    test r14d, FD_PIPE_WRITE
    jz .release
    mov esi, 1
.release:
    mov edi, r14d
    and edi, FD_KIND_MASK
    call pipeRelease
.next:
    inc r13d
    jmp .loop
.out:
    pop r15
    pop r14
    pop r13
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
    call procHasPending
    test eax, eax
    jnz .intr
    mov edi, 1
    call threadSleep
    jmp .retry
.intr:
    mov eax, -EINTR
    jmp .out
.fail:
    mov eax, -1
.out:
    pop r13
    pop r12
    pop rbx
    ret

; procCopyFds(rdi = parent pid, rsi = child pid) -> eax = 0 ok, -1 bad
; pid. Copies the open file table of the parent into the child and shares
; each open file description and pipe end.
procCopyFds:
    push rbx
    push r12
    push r13
    push r14
    push r15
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
    ; Release the descriptors the child already holds before replacing them.
    mov edi, r13d
    call procClosePipes
    mov edi, r12d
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
    mov rdx, [rbx + PROC_FDFLAGS]
    mov [rax + PROC_FDFLAGS], rdx
    ; Each inherited descriptor shares its open file description and each
    ; inherited pipe end adds a reference to its pipe.
    xor r14d, r14d
.refLoop:
    cmp r14d, PROC_FD_COUNT
    jae .ok
    mov eax, r14d
    imul eax, eax, PROC_FD_SIZE
    mov r15d, [rbx + rax + PROC_FDS]
    test r15d, r15d
    jz .refNext
    mov edi, [rbx + rax + PROC_FDS + 4]
    call ofdRef
    mov eax, r15d
    mov edx, eax
    and edx, FD_SPECIAL | FD_PIPE
    cmp edx, FD_SPECIAL | FD_PIPE
    jne .refNext
    xor esi, esi
    test r15d, FD_PIPE_WRITE
    jz .refCall
    mov esi, 1
.refCall:
    mov edi, r15d
    and edi, FD_KIND_MASK
    call pipeRef
.refNext:
    inc r14d
    jmp .refLoop
.ok:
    xor eax, eax
    jmp .out
.bad:
    mov eax, -1
.out:
    pop r15
    pop r14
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

; procCopySession(rdi = parent pid, rsi = child pid) -> eax = 0 ok, -1 bad
; pid. Copies the session id and the working directory to the child.
procCopySession:
    push rbx
    push r12
    push r13
    push r14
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
    mov r14, rax
    mov ecx, [rbx + PROC_SID]
    mov [r14 + PROC_SID], ecx
    mov ecx, [rbx + PROC_CWDLEN]
    mov [r14 + PROC_CWDLEN], ecx
    lea rsi, [rbx + PROC_CWD]
    lea rdi, [r14 + PROC_CWD]
    mov ecx, PROC_CWD_SIZE / 8
    cld
    rep movsq
    mov ecx, [rbx + PROC_UID]
    mov [r14 + PROC_UID], ecx
    mov ecx, [rbx + PROC_GID]
    mov [r14 + PROC_GID], ecx
    mov ecx, [rbx + PROC_UMASK]
    mov [r14 + PROC_UMASK], ecx
    mov ecx, [rbx + PROC_SIGMASK]
    mov [r14 + PROC_SIGMASK], ecx
    lea rsi, [rbx + PROC_SIGHAND]
    lea rdi, [r14 + PROC_SIGHAND]
    mov ecx, (PROC_SIGREST + 32 * 8 - PROC_SIGHAND) / 8
    cld
    rep movsq
    xor eax, eax
    jmp .out
.bad:
    mov eax, -1
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; procGetPpid(rdi = pid) -> eax = parent pid, or -1 for a bad pid.
procGetPpid:
    call procGet
    test rax, rax
    jz .bad
    mov eax, [rax + PROC_PARENT]
    ret
.bad:
    mov eax, -1
    ret

; procGetSid(rdi = pid) -> eax = session id, or -1 for a bad pid.
procGetSid:
    call procGet
    test rax, rax
    jz .bad
    mov eax, [rax + PROC_SID]
    ret
.bad:
    mov eax, -1
    ret

; procSetSid(rdi = pid) -> eax = new session id, or -1 for a bad pid.
; The calling process becomes the leader of a new session.
procSetSid:
    call procGet
    test rax, rax
    jz .bad
    mov ecx, [rax + PROC_PID]
    mov [rax + PROC_SID], ecx
    mov eax, ecx
    ret
.bad:
    mov eax, -1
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
