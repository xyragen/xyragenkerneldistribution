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
%include "vfs.inc"

global syscallDispatch

extern consolePutChar
extern threadYield
extern threadSleep
extern threadExit
extern threadCreate
extern privacyCheck
extern currentThread
extern userBase
extern userTestStatus
extern userCopyFromUser
extern userCopyToUser
extern userSpaceAlloc
extern userSpaceClone
extern userSpaceDestroy
extern userStackMap
extern userLoadElf
extern userForkEntry
extern pipeCreate
extern pipeWrite
extern pipeRead
extern pipeReadBlocking
extern pipeClose
extern procCreate
extern procExit
extern procWait
extern procRemove
extern procGet
extern procDropCaps
extern procCopyFds
extern procGetPgid
extern procSetPgid
extern procCopyPgid
extern vfsFind
extern vfsCreate
extern vfsPackId
extern vfsCheckFd
extern vfsMkdir
extern vfsUnlink
extern vfsReaddir
extern vfsRename
extern vfsType
extern vfsTruncate
extern vfsRead
extern vfsWrite
extern vfsSize
extern vfsStat
extern kmalloc
extern kfree
extern pagingLevel
extern timerTicks
extern rtcUnixTime

section .rodata
strForkChild: db "fork-child", 0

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
    cmp rax, SYS_FORK
    je .fork
    cmp rax, SYS_WAIT
    je .wait
    cmp rax, SYS_OPEN
    je .open
    cmp rax, SYS_CLOSE
    je .close
    cmp rax, SYS_READ
    je .read
    cmp rax, SYS_WRITE_FD
    je .writeFd
    cmp rax, SYS_EXEC
    je .exec
    cmp rax, SYS_MKDIR
    je .mkdir
    cmp rax, SYS_UNLINK
    je .unlink
    cmp rax, SYS_CAPS
    je .caps
    cmp rax, SYS_BRK
    je .brk
    cmp rax, SYS_TIME
    je .time
    cmp rax, SYS_READDIR
    je .readdir
    cmp rax, SYS_RENAME
    je .rename
    cmp rax, SYS_SETPGID
    je .setpgid
    cmp rax, SYS_GETPGID
    je .getpgid
    cmp rax, SYS_STAT
    je .stat
    cmp rax, SYS_SEEK
    je .seek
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
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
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
    mov r13d, [r12 + REGS_RDI]
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .exitNoProc
    mov esi, r13d
    call procExit
    jmp .exitThread
.exitNoProc:
    mov [rel userTestStatus], r13d
.exitThread:
    xor edi, edi
    call threadExit
.halt:
    cli
    hlt
    jmp .halt

.getpid:
    mov rax, [rel currentThread]
    mov ecx, [rax + THREAD_PROC]
    test ecx, ecx
    jnz .getpidDone
    mov ecx, [rax + THREAD_TID]
.getpidDone:
    mov eax, ecx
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
    mov edi, [rax + THREAD_PROC]
    xor edx, edx
    test edi, edi
    jz .hwidCheck
    push rsi
    call procGet
    pop rsi
    test rax, rax
    jz .hwidCheck
    mov edx, [rax + PROC_CAPS]
.hwidCheck:
    mov edi, PRIV_CLASS_HWID
    call privacyCheck
    test eax, eax
    jz .denied
    mov rax, 0x123456789ABCDEF0
    jmp .ret
.denied:
    mov rax, -1
    jmp .ret

.pipe:
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .pipeBad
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
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, rsp
    mov rsi, r13
    mov rdx, r14
    call userCopyFromUser
    test eax, eax
    jnz .pipeFault
    mov rax, [rel currentThread]
    mov ecx, [rax + THREAD_PROC]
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
    mov rax, [rel currentThread]
    mov ecx, [rax + THREAD_PROC]
    mov edi, ebx
    mov rsi, rsp
    mov rdx, r14
    call pipeReadBlocking
    test rax, rax
    js .pipeFault
    mov r15, rax
    test rax, rax
    jz .pipeReadDone
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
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
    mov rax, [rel currentThread]
    mov esi, [rax + THREAD_PROC]
    mov edi, [r12 + REGS_RDI]
    call pipeClose
    jmp .ret

.fork:
    mov rax, [rel currentThread]
    mov r15d, [rax + THREAD_PROC]
    test r15d, r15d
    jz .forkBad
    mov rdi, [rax + THREAD_CR3]
    movzx esi, byte [rel pagingLevel]
    call userSpaceClone
    test rax, rax
    jz .forkBad
    mov r13, rax
    mov edi, 192
    call kmalloc
    test rax, rax
    jz .forkFreeRoot
    mov r14, rax
    mov rdi, r14
    mov rsi, r12
    mov ecx, 22
    cld
    rep movsq
    mov qword [r14 + REGS_RAX], 0
    mov rdi, r13
    movzx esi, byte [rel pagingLevel]
    mov edx, r15d
    mov ecx, 1
    call procCreate
    test eax, eax
    js .forkFreeFrame
    mov r15d, eax
    mov [r14 + 176], rax
    mov [r14 + 184], r13
    ; The child inherits the capabilities and the heap break of the parent.
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    call procGet
    test rax, rax
    jz .forkNoCaps
    mov rbx, rax
    mov edi, r15d
    call procGet
    test rax, rax
    jz .forkNoCaps
    mov rcx, [rbx + PROC_CAPS]
    mov [rax + PROC_CAPS], rcx
    mov rcx, [rbx + PROC_BREAK]
    mov [rax + PROC_BREAK], rcx
    mov rdi, [rbx + PROC_PID]
    mov esi, r15d
    call procCopyFds
    mov rdi, [rbx + PROC_PID]
    mov esi, r15d
    call procCopyPgid
.forkNoCaps:
    lea rdi, [rel strForkChild]
    lea rsi, [rel userForkEntry]
    mov rdx, r14
    mov ecx, THREAD_POLICY_NORMAL
    mov r8d, NORMAL_PRIORITY_DEFAULT
    xor r9d, r9d
    call threadCreate
    test eax, eax
    js .forkThreadFail
    mov eax, r15d
    jmp .ret
.forkThreadFail:
    mov edi, r15d
    call procRemove
    mov rdi, r14
    call kfree
.forkFreeRoot:
    mov rdi, r13
    movzx esi, byte [rel pagingLevel]
    call userSpaceDestroy
.forkBad:
    mov rax, -1
    jmp .ret
.forkFreeFrame:
    mov rdi, r14
    call kfree
    jmp .forkFreeRoot

.wait:
    mov rax, [rel currentThread]
    mov esi, [rax + THREAD_PROC]
    test esi, esi
    jz .waitBad
    mov rdi, [r12 + REGS_RDI]
    call procWait
    movsxd rax, eax
    jmp .ret
.waitBad:
    mov rax, -1
    jmp .ret

.open:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov r14, [r12 + REGS_RDX]
    mov rdi, rbx
    mov rsi, r13
    mov edx, RAMFS_NAME_MAX
    call userCheckBuffer
    test eax, eax
    jz .openBad
    test r13, r13
    jz .openBad
    mov rax, r14
    shr rax, 32
    jnz .openBad
    test r14d, ~O_FLAG_MASK
    jnz .openBad
    sub rsp, 64
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, rsp
    mov rsi, rbx
    mov rdx, r13
    call userCopyFromUser
    test eax, eax
    jnz .openBadPop
    mov rdi, rsp
    mov rsi, r13
    call vfsFind
    test eax, eax
    jns .openFound
    test r14, O_CREATE
    jz .openBadPop
    mov rdi, rsp
    mov rsi, r13
    call vfsCreate
    test eax, eax
    js .openBadPop
.openFound:
    mov ebx, eax
    mov edi, ebx
    call vfsType
    test eax, eax
    jnz .openBadPop
    test r14, O_TRUNC
    jz .openNoTrunc
    mov edi, ebx
    call vfsTruncate
.openNoTrunc:
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .openBadPop
    call procGet
    test rax, rax
    jz .openBadPop
    mov rcx, rax
    xor edx, edx
.fdScan:
    cmp edx, PROC_FD_COUNT
    jae .openBadPop
    mov r8d, edx
    imul r8, r8, PROC_FD_SIZE
    cmp dword [rcx + r8 + PROC_FDS], 0
    je .fdFound
    inc edx
    jmp .fdScan
.fdFound:
    push rcx
    push r8
    push rdx
    mov edi, ebx
    call vfsPackId
    pop rdx
    pop r8
    pop rcx
    test eax, eax
    js .openBadPop
    mov [rcx + r8 + PROC_FDS], eax
    mov dword [rcx + r8 + PROC_FDS + 4], 0
    mov eax, edx
    add rsp, 64
    jmp .ret
.openBadPop:
    add rsp, 64
.openBad:
    mov rax, -1
    jmp .ret

.close:
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .closeBad
    call procGet
    test rax, rax
    jz .closeBad
    mov edx, [r12 + REGS_RDI]
    cmp edx, PROC_FD_COUNT
    jae .closeBad
    mov r8d, edx
    imul r8, r8, PROC_FD_SIZE
    cmp dword [rax + r8 + PROC_FDS], 0
    je .closeBad
    mov dword [rax + r8 + PROC_FDS], 0
    mov dword [rax + r8 + PROC_FDS + 4], 0
    xor eax, eax
    jmp .ret
.closeBad:
    mov rax, -1
    jmp .ret

.read:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov r14, [r12 + REGS_RDX]
    mov rdi, r13
    mov rsi, r14
    mov edx, SYS_IO_MAX
    call userCheckBuffer
    test eax, eax
    jz .readBad
    cmp r14, SYS_IO_BUF
    jbe .readLenOk
    mov r14d, SYS_IO_BUF
.readLenOk:
    cmp ebx, PROC_FD_COUNT
    jae .readBad
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .readBad
    call procGet
    test rax, rax
    jz .readBad
    mov rcx, rax
    mov r8d, ebx
    imul r8, r8, PROC_FD_SIZE
    lea r15, [rcx + r8 + PROC_FDS]
    mov edi, [r15]
    test edi, edi
    jz .readBad
    call vfsCheckFd
    test eax, eax
    js .readBad
    mov ebx, eax
    sub rsp, SYS_IO_BUF
    mov edi, ebx
    mov esi, [r15 + 4]
    mov rdx, rsp
    mov ecx, r14d
    call vfsRead
    test eax, eax
    js .readBadPop
    test eax, eax
    jz .readZero
    mov r14d, eax
    add [r15 + 4], eax
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, r13
    mov rsi, rsp
    mov rdx, r14
    call userCopyToUser
    test eax, eax
    jnz .readBadPop
    mov eax, r14d
    add rsp, SYS_IO_BUF
    jmp .ret
.readZero:
    xor eax, eax
    add rsp, SYS_IO_BUF
    jmp .ret
.readBadPop:
    add rsp, SYS_IO_BUF
.readBad:
    mov rax, -1
    jmp .ret

.writeFd:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov r14, [r12 + REGS_RDX]
    mov rdi, r13
    mov rsi, r14
    mov edx, SYS_IO_MAX
    call userCheckBuffer
    test eax, eax
    jz .writeFdBad
    cmp r14, SYS_IO_BUF
    jbe .writeFdLenOk
    mov r14d, SYS_IO_BUF
.writeFdLenOk:
    cmp ebx, PROC_FD_COUNT
    jae .writeFdBad
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .writeFdBad
    call procGet
    test rax, rax
    jz .writeFdBad
    mov rcx, rax
    mov r8d, ebx
    imul r8, r8, PROC_FD_SIZE
    lea r15, [rcx + r8 + PROC_FDS]
    mov edi, [r15]
    test edi, edi
    jz .writeFdBad
    call vfsCheckFd
    test eax, eax
    js .writeFdBad
    mov ebx, eax
    sub rsp, SYS_IO_BUF
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, rsp
    mov rsi, r13
    mov rdx, r14
    call userCopyFromUser
    test eax, eax
    jnz .writeFdBadPop
    mov edi, ebx
    mov esi, [r15 + 4]
    mov rdx, rsp
    mov ecx, r14d
    call vfsWrite
    test eax, eax
    js .writeFdBadPop
    add [r15 + 4], eax
    add rsp, SYS_IO_BUF
    jmp .ret
.writeFdBadPop:
    add rsp, SYS_IO_BUF
.writeFdBad:
    mov rax, -1
    jmp .ret

; exec(rdi = path pointer, rsi = path length): loads the ramfs ELF file into
; a fresh address space and replaces the current process image. The new
; space is installed before the old one is freed. Returns -1 on failure and
; leaves the caller address space unchanged.
.exec:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov rdi, rbx
    mov rsi, r13
    mov edx, RAMFS_NAME_MAX
    call userCheckBuffer
    test eax, eax
    jz .execBad
    test r13, r13
    jz .execBad
    sub rsp, 160
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, rsp
    mov rsi, rbx
    mov rdx, r13
    call userCopyFromUser
    test eax, eax
    jnz .execBadPop
    mov rdi, rsp
    mov esi, r13d
    call vfsFind
    test eax, eax
    js .execBadPop
    mov [rsp + 120], rax
    mov edi, eax
    call vfsSize
    test eax, eax
    jle .execBadPop
    cmp eax, EXEC_MAX_IMAGE
    ja .execBadPop
    mov r13d, eax
    mov edi, eax
    call kmalloc
    test rax, rax
    jz .execBadPop
    mov [rsp + 64], rax
    mov edi, [rsp + 120]
    xor esi, esi
    mov rdx, rax
    mov ecx, r13d
    call vfsRead
    cmp eax, r13d
    jne .execBadFree
    call userSpaceAlloc
    test rax, rax
    jz .execBadFree
    mov [rsp + 80], rax
    mov rdi, rax
    movzx esi, byte [rel pagingLevel]
    mov rdx, [rsp + 64]
    call userLoadElf
    test rax, rax
    jz .execBadDestroy
    mov [rsp + 72], rax
    mov rdi, [rsp + 80]
    movzx esi, byte [rel pagingLevel]
    call userStackMap
    test rax, rax
    jz .execBadDestroy
    mov [rsp + 88], rax
    mov rdi, [rsp + 64]
    call kfree
    mov qword [rsp + 64], 0

    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .execBadDestroy
    call procGet
    test rax, rax
    jz .execBadDestroy
    mov [rsp + 112], rax
    mov ecx, [rax + PROC_OWNSROOT]
    mov [rsp + 128], ecx
    mov rcx, [rax + PROC_ROOT]
    mov [rsp + 96], rcx
    mov ecx, [rax + PROC_LEVEL]
    mov [rsp + 104], ecx
    mov rcx, [rsp + 80]
    mov [rax + PROC_ROOT], rcx
    movzx ecx, byte [rel pagingLevel]
    mov [rax + PROC_LEVEL], ecx
    mov dword [rax + PROC_OWNSROOT], 1
    mov rcx, USER_HEAP_BASE
    mov [rax + PROC_BREAK], rcx
    lea rdi, [rax + PROC_FDS]
    xor eax, eax
    mov ecx, (PROC_FD_COUNT * PROC_FD_SIZE) / 8
    cld
    rep stosq

    mov rax, [rel currentThread]
    mov rcx, [rsp + 80]
    mov [rax + THREAD_CR3], rcx
    mov cr3, rcx
    mov ecx, [rsp + 128]
    test ecx, ecx
    jz .execNoDestroy
    mov rdi, [rsp + 96]
    mov esi, [rsp + 104]
    call userSpaceDestroy
.execNoDestroy:
    mov qword [r12 + REGS_R15], 0
    mov qword [r12 + REGS_R14], 0
    mov qword [r12 + REGS_R13], 0
    mov qword [r12 + REGS_R12], 0
    mov qword [r12 + REGS_R11], 0
    mov qword [r12 + REGS_R10], 0
    mov qword [r12 + REGS_R9], 0
    mov qword [r12 + REGS_R8], 0
    mov qword [r12 + REGS_RBP], 0
    mov qword [r12 + REGS_RDI], 0
    mov qword [r12 + REGS_RSI], 0
    mov qword [r12 + REGS_RDX], 0
    mov qword [r12 + REGS_RCX], 0
    mov qword [r12 + REGS_RBX], 0
    mov rax, [rsp + 72]
    mov [r12 + REGS_RIP], rax
    mov rax, [rsp + 88]
    mov [r12 + REGS_RSP], rax
    mov qword [r12 + REGS_RFLAGS], 0x202
    add rsp, 160
    xor eax, eax
    jmp .ret
.execBadDestroy:
    mov rdi, [rsp + 80]
    movzx esi, byte [rel pagingLevel]
    call userSpaceDestroy
.execBadFree:
    mov rdi, [rsp + 64]
    call kfree
.execBadPop:
    add rsp, 160
.execBad:
    mov rax, -1
    jmp .ret

; mkdir(rdi = path pointer, rsi = path length): creates a directory node.
.mkdir:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov rdi, rbx
    mov rsi, r13
    mov edx, RAMFS_NAME_MAX
    call userCheckBuffer
    test eax, eax
    jz .mkdirBad
    test r13, r13
    jz .mkdirBad
    sub rsp, 64
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, rsp
    mov rsi, rbx
    mov rdx, r13
    call userCopyFromUser
    test eax, eax
    jnz .mkdirBadPop
    mov rdi, rsp
    mov esi, r13d
    call vfsMkdir
    test eax, eax
    js .mkdirBadPop
    xor eax, eax
    add rsp, 64
    jmp .ret
.mkdirBadPop:
    add rsp, 64
.mkdirBad:
    mov rax, -1
    jmp .ret

; unlink(rdi = path pointer, rsi = path length): removes a file or an empty
; directory node.
.unlink:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov rdi, rbx
    mov rsi, r13
    mov edx, RAMFS_NAME_MAX
    call userCheckBuffer
    test eax, eax
    jz .unlinkBad
    test r13, r13
    jz .unlinkBad
    sub rsp, 64
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, rsp
    mov rsi, rbx
    mov rdx, r13
    call userCopyFromUser
    test eax, eax
    jnz .unlinkBadPop
    mov rdi, rsp
    mov esi, r13d
    call vfsUnlink
    movsxd rax, eax
    add rsp, 64
    jmp .ret
.unlinkBadPop:
    add rsp, 64
.unlinkBad:
    mov rax, -1
    jmp .ret

; readdir(rdi = path pointer, rsi = path length, rdx = index,
; rcx = user buffer, r8 = capacity): returns the child name length, 0 at
; the end of the directory or -1 on error.
.readdir:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov r14, [r12 + REGS_RDX]
    mov r15, [r12 + REGS_RCX]
    test r13, r13
    jz .rdPathOk
    mov rdi, rbx
    mov rsi, r13
    mov edx, RAMFS_NAME_MAX
    call userCheckBuffer
    test eax, eax
    jz .rdBad
.rdPathOk:
    mov rbp, [r12 + REGS_R8]
    test rbp, rbp
    jz .rdBad
    mov rax, RAMFS_NAME_MAX
    cmp rbp, rax
    jbe .rdCapOk
    mov rbp, rax
.rdCapOk:
    mov rdi, r15
    mov rsi, rbp
    mov edx, RAMFS_NAME_MAX
    call userCheckBuffer
    test eax, eax
    jz .rdBad
    sub rsp, 128
    test r13, r13
    jz .rdNoPath
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, rsp
    mov rsi, rbx
    mov rdx, r13
    call userCopyFromUser
    test eax, eax
    jnz .rdBadPop
.rdNoPath:
    mov rdi, rsp
    mov esi, r13d
    mov edx, r14d
    lea rcx, [rsp + 64]
    mov r8, rbp
    call vfsReaddir
    test rax, rax
    js .rdBadPop
    test rax, rax
    jz .rdDone
    mov r14, rax
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, r15
    lea rsi, [rsp + 64]
    mov rdx, r14
    call userCopyToUser
    test eax, eax
    jnz .rdBadPop
    mov rax, r14
    add rsp, 128
    jmp .ret
.rdDone:
    xor eax, eax
    add rsp, 128
    jmp .ret
.rdBadPop:
    add rsp, 128
.rdBad:
    mov rax, -1
    jmp .ret

; rename(rdi = old path pointer, rsi = old length, rdx = new path pointer,
; rcx = new length): renames a file or a directory and its children.
.rename:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov r14, [r12 + REGS_RDX]
    mov r15, [r12 + REGS_RCX]
    mov rdi, rbx
    mov rsi, r13
    mov edx, RAMFS_NAME_MAX
    call userCheckBuffer
    test eax, eax
    jz .renBad
    test r13, r13
    jz .renBad
    mov rdi, r14
    mov rsi, r15
    mov edx, RAMFS_NAME_MAX
    call userCheckBuffer
    test eax, eax
    jz .renBad
    test r15, r15
    jz .renBad
    sub rsp, 128
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, rsp
    mov rsi, rbx
    mov rdx, r13
    call userCopyFromUser
    test eax, eax
    jnz .renBadPop
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    lea rdi, [rsp + 64]
    mov rsi, r14
    mov rdx, r15
    call userCopyFromUser
    test eax, eax
    jnz .renBadPop
    mov rdi, rsp
    mov esi, r13d
    lea rdx, [rsp + 64]
    mov ecx, r15d
    call vfsRename
    movsxd rax, eax
    add rsp, 128
    jmp .ret
.renBadPop:
    add rsp, 128
.renBad:
    mov rax, -1
    jmp .ret

; brk(rdi = requested break, or 0 to query): sets the process heap break.
; Returns the new break or the current one, and -1 for a value outside the
; heap range. Pages are mapped on demand by the page fault handler.
.brk:
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .brkBad
    call procGet
    test rax, rax
    jz .brkBad
    mov rcx, [rax + PROC_BREAK]
    mov rdx, [r12 + REGS_RDI]
    test rdx, rdx
    jz .brkReport
    mov r8, USER_HEAP_BASE
    cmp rdx, r8
    jb .brkBad
    mov r8, USER_HEAP_MAX
    cmp rdx, r8
    ja .brkBad
    mov [rax + PROC_BREAK], rdx
    mov rcx, rdx
.brkReport:
    mov rax, rcx
    jmp .ret
.brkBad:
    mov rax, -1
    jmp .ret

; caps(rdi = keep mask): drops every capability not in the mask and
; returns the remaining mask. A mask of -1 just reports the current mask.
.caps:
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .capsBad
    mov rsi, [r12 + REGS_RDI]
    call procDropCaps
    jmp .ret
.capsBad:
    mov rax, -1
    jmp .ret

; stat(rdi = path pointer, rsi = path length, rdx = user buffer): fills a
; 16 byte record with the node type and size and returns 0 or -1.
.stat:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov r14, [r12 + REGS_RDX]
    mov rdi, rbx
    mov rsi, r13
    mov edx, RAMFS_NAME_MAX
    call userCheckBuffer
    test eax, eax
    jz .statBad
    test r13, r13
    jz .statBad
    mov rdi, r14
    mov esi, 16
    mov edx, 16
    call userCheckBuffer
    test eax, eax
    jz .statBad
    sub rsp, 80
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, rsp
    mov rsi, rbx
    mov rdx, r13
    call userCopyFromUser
    test eax, eax
    jnz .statBadPop
    mov qword [rsp + 64], 0
    mov qword [rsp + 72], 0
    mov rdi, rsp
    mov esi, r13d
    lea rdx, [rsp + 64]
    call vfsStat
    test eax, eax
    jnz .statBadPop
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, r14
    lea rsi, [rsp + 64]
    mov edx, 16
    call userCopyToUser
    test eax, eax
    jnz .statBadPop
    xor eax, eax
    add rsp, 80
    jmp .ret
.statBadPop:
    add rsp, 80
.statBad:
    mov rax, -1
    jmp .ret

; seek(rdi = fd, rsi = offset): sets the open file offset and returns it,
; or -1 for a bad descriptor, a negative offset or an offset above 8192.
.seek:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    cmp rbx, PROC_FD_COUNT
    jae .seekBad
    test r13, r13
    js .seekBad
    cmp r13, RAMFS_FILE_MAX
    ja .seekBad
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .seekBad
    call procGet
    test rax, rax
    jz .seekBad
    mov r15, rax
    mov r8d, ebx
    imul r8, r8, PROC_FD_SIZE
    mov edi, [r15 + r8 + PROC_FDS]
    test edi, edi
    jz .seekBad
    call vfsCheckFd
    test eax, eax
    js .seekBad
    mov r8d, ebx
    imul r8, r8, PROC_FD_SIZE
    mov [r15 + r8 + PROC_FDS + 4], r13d
    mov rax, r13
    jmp .ret
.seekBad:
    mov rax, -1
    jmp .ret

; setpgid(rdi = pid, rsi = group id): a process can only change its own
; process group. A pid of 0 means the caller.
.setpgid:
    mov rax, [rel currentThread]
    mov edx, [rax + THREAD_PROC]
    test edx, edx
    jz .pgBad
    mov rdi, [r12 + REGS_RDI]
    test rdi, rdi
    jnz .setpgCheck
    mov edi, edx
.setpgCheck:
    cmp edi, edx
    jne .pgBad
    mov esi, [r12 + REGS_RSI]
    call procSetPgid
    movsxd rax, eax
    jmp .ret

; getpgid(rdi = pid): returns the process group id of pid, or of the caller
; when pid is 0.
.getpgid:
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .pgBad
    mov rsi, [r12 + REGS_RDI]
    test rsi, rsi
    jz .getpgOwn
    mov edi, esi
.getpgOwn:
    call procGetPgid
    movsxd rax, eax
    jmp .ret
.pgBad:
    mov rax, -1
    jmp .ret

.time:
    call rtcUnixTime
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
