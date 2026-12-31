; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; System call dispatcher for int 0x80. The interrupt frame holds the user
; registers; the return value goes back in the saved RAX slot. User buffer
; pointers are checked against the user region before the kernel reads or
; writes them.

%include "interrupts.inc"
%include "userspace.inc"
%include "privacy.inc"
%include "scheduler.inc"

global syscallDispatch

extern consolePutChar
extern threadYield
extern threadSleep
extern threadExit
extern privacyCheck
extern currentThread
extern userBase
extern userTestStatus
extern userCopyFromUser
extern userCopyToUser
extern pipeCreate
extern pipeWrite
extern pipeRead
extern pipeReadBlocking
extern pipeClose
extern timerTicks

section .text

; userCheckBuffer(rdi = buffer, rsi = length, rdx = max length)
; Returns eax = 1 when the range is inside the user region and within the
; maximum length, 0 otherwise. Clobbers only r8, r9 and eax.
userCheckBuffer:
    cmp rsi, rdx
    ja .bad
    mov r8, [rel userBase]
    cmp rdi, r8
    jb .bad
    lea r9, [rdi + rsi]
    lea r8, [r8 + USER_REGION_SIZE]
    cmp r9, r8
    ja .bad
    mov eax, 1
    ret
.bad:
    xor eax, eax
    ret

; syscallDispatch(rdi = pointer to saved register frame)
syscallDispatch:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov rax, [r12 + REGS_RAX]
    cmp rax, SYS_WRITE
    je .write
    cmp rax, SYS_EXIT
    je .exit
    cmp rax, SYS_GETPID
    je .getpid
    cmp rax, SYS_YIELD
    je .yield
    cmp rax, SYS_SLEEP
    je .sleep
    cmp rax, SYS_HWID
    je .hwid
    cmp rax, SYS_PIPE
    je .pipe
    cmp rax, SYS_PIPE_WRITE
    je .pipeWrite
    cmp rax, SYS_PIPE_READ
    je .pipeRead
    cmp rax, SYS_GETTICKS
    je .ticks
    cmp rax, SYS_PIPE_CLOSE
    je .pipeClose
    mov rax, -1
    jmp .ret

.write:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov rdi, rbx
    mov rsi, r13
    mov edx, USER_WRITE_MAX
    call userCheckBuffer
    test eax, eax
    jz .writeBad
    sub rsp, 256
    xor r14d, r14d
.writeLoop:
    cmp r14, r13
    jae .writeDone
    mov rdx, r13
    sub rdx, r14
    cmp rdx, 256
    jbe .writeLenOk
    mov edx, 256
.writeLenOk:
    mov r15, rdx
    mov rdi, rsp
    lea rsi, [rbx + r14]
    call userCopyFromUser
    test eax, eax
    jnz .writeFault
    xor ecx, ecx
.writePrint:
    cmp rcx, r15
    jae .writeNext
    movzx edi, byte [rsp + rcx]
    push rcx
    call consolePutChar
    pop rcx
    inc rcx
    jmp .writePrint
.writeNext:
    add r14, r15
    jmp .writeLoop
.writeDone:
    add rsp, 256
    mov rax, r13
    jmp .ret
.writeFault:
    add rsp, 256
.writeBad:
    mov rax, -1
    jmp .ret

.exit:
    mov eax, [r12 + REGS_RDI]
    mov [rel userTestStatus], eax
    xor edi, edi
    call threadExit
.halt:
    cli
    hlt
    jmp .halt

.getpid:
    mov rax, [rel currentThread]
    mov eax, [rax + THREAD_TID]
    jmp .ret

.yield:
    call threadYield
    xor eax, eax
    jmp .ret

.sleep:
    mov rdi, [r12 + REGS_RDI]
    call threadSleep
    xor eax, eax
    jmp .ret

.hwid:
    mov rax, [rel currentThread]
    mov esi, [rax + THREAD_TID]
    mov edi, PRIV_CLASS_HWID
    xor edx, edx
    call privacyCheck
    test eax, eax
    jz .denied
    mov rax, 0x123456789ABCDEF0
    jmp .ret
.denied:
    mov rax, -1
    jmp .ret

.pipe:
    call pipeCreate
    jmp .ret

.pipeWrite:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov r14, [r12 + REGS_RDX]
    mov rdi, r13
    mov rsi, r14
    mov edx, USER_PIPE_MAX
    call userCheckBuffer
    test eax, eax
    jz .pipeBad
    sub rsp, 512
    mov rdi, rsp
    mov rsi, r13
    mov rdx, r14
    call userCopyFromUser
    test eax, eax
    jnz .pipeFault
    mov edi, ebx
    mov rsi, rsp
    mov rdx, r14
    call pipeWrite
    add rsp, 512
    jmp .ret
.pipeFault:
    add rsp, 512
    mov rax, -1
    jmp .ret

.pipeRead:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov r14, [r12 + REGS_RDX]
    mov rdi, r13
    mov rsi, r14
    mov edx, USER_PIPE_MAX
    call userCheckBuffer
    test eax, eax
    jz .pipeBad
    sub rsp, 512
    mov edi, ebx
    mov rsi, rsp
    mov rdx, r14
    call pipeReadBlocking
    test rax, rax
    js .pipeFault
    mov r15, rax
    test rax, rax
    jz .pipeReadDone
    mov rdi, r13
    mov rsi, rsp
    mov rdx, r15
    call userCopyToUser
    test eax, eax
    jnz .pipeFault
.pipeReadDone:
    mov rax, r15
    add rsp, 512
    jmp .ret

.pipeBad:
    mov rax, -1
    jmp .ret

.pipeClose:
    mov edi, [r12 + REGS_RDI]
    call pipeClose
    jmp .ret

.ticks:
    mov rax, [rel timerTicks]
    jmp .ret

.ret:
    mov [r12 + REGS_RAX], rax
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
