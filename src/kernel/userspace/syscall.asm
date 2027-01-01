; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; System call dispatcher for int 0x80. The interrupt frame holds the user
; registers; the return value goes back in the saved RAX slot. User buffer
; pointers are checked against the user region before the kernel reads or
; writes them.

%include "interrupts.inc"
%include "userspace.inc"
%include "errno.inc"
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
extern pipeAlloc
extern pipeFdWrite
extern pipeFdRead
extern pipeRelease
extern procCreate
extern procExit
extern procSignal
extern procWait
extern procRemove
extern procClosePipes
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
    cmp rax, SYS_PIPE2
    je .pipe2
    mov rax, -ENOSYS
    jmp .ret

.write:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    cmp r13, USER_WRITE_MAX
    ja .writeInval
    mov rdi, rbx
    mov rsi, r13
    mov edx, USER_WRITE_MAX
    call userCheckBuffer
    test eax, eax
    jz .writeFaultNoStack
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
.writeFaultNoStack:
    mov rax, -EFAULT
    jmp .ret
.writeInval:
    mov rax, -EINVAL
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
    mov rax, -EPERM
    jmp .ret

.pipe:
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .pipeSrch
    call pipeCreate
    test rax, rax
    js .pipeFull
    jmp .ret
.pipeFull:
    mov rax, -ENFILE
    jmp .ret
.pipeSrch:
    mov rax, -ESRCH
    jmp .ret

.pipeWrite:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov r14, [r12 + REGS_RDX]
    cmp r14, USER_PIPE_MAX
    ja .pipeInval
    mov rdi, r13
    mov rsi, r14
    mov edx, USER_PIPE_MAX
    call userCheckBuffer
    test eax, eax
    jz .pipeFaultNoStack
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
    test rax, rax
    js .pipeBadId
    add rsp, 512
    jmp .ret
.pipeBadId:
    add rsp, 512
    mov rax, -EBADF
    jmp .ret
.pipeFault:
    add rsp, 512
.pipeFaultNoStack:
    mov rax, -EFAULT
    jmp .ret
.pipeInval:
    mov rax, -EINVAL
    jmp .ret

.pipeRead:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov r14, [r12 + REGS_RDX]
    cmp r14, USER_PIPE_MAX
    ja .pipeInval
    mov rdi, r13
    mov rsi, r14
    mov edx, USER_PIPE_MAX
    call userCheckBuffer
    test eax, eax
    jz .pipeFaultNoStack
    sub rsp, 512
    mov rax, [rel currentThread]
    mov ecx, [rax + THREAD_PROC]
    mov edi, ebx
    mov rsi, rsp
    mov rdx, r14
    call pipeReadBlocking
    test rax, rax
    js .pipeBadId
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

.pipeClose:
    mov rax, [rel currentThread]
    mov esi, [rax + THREAD_PROC]
    mov edi, [r12 + REGS_RDI]
    call pipeClose
    test rax, rax
    js .pipeCloseBad
    jmp .ret
.pipeCloseBad:
    mov rax, -EBADF
    jmp .ret

; pipe2(rdi = user pointer to two 32 bit descriptors): creates a pipe and
; installs a read end and a write end in the process descriptor table.
.pipe2:
    mov rbx, [r12 + REGS_RDI]
    mov rdi, rbx
    mov esi, 8
    mov edx, 8
    call userCheckBuffer
    test eax, eax
    jz .pipe2Fault
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .pipe2Srch
    call pipeAlloc
    test rax, rax
    js .pipe2Enfile
    mov r13d, eax
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    call procGet
    test rax, rax
    jz .pipe2SrchRelease
    mov r14, rax
    sub rsp, 16
    mov dword [rsp], -1
    mov dword [rsp + 4], -1
    xor ecx, ecx
.pipe2Scan:
    cmp ecx, PROC_FD_COUNT
    jae .pipe2NoFd
    mov eax, ecx
    imul eax, eax, PROC_FD_SIZE
    cmp dword [r14 + rax + PROC_FDS], 0
    jne .pipe2Next
    cmp dword [rsp], -1
    jne .pipe2Second
    mov [rsp], ecx
    jmp .pipe2Next
.pipe2Second:
    mov [rsp + 4], ecx
    jmp .pipe2Have
.pipe2Next:
    inc ecx
    jmp .pipe2Scan
.pipe2Have:
    mov eax, [rsp]
    imul eax, eax, PROC_FD_SIZE
    mov ecx, FD_SPECIAL | FD_PIPE
    or ecx, r13d
    mov [r14 + rax + PROC_FDS], ecx
    mov dword [r14 + rax + PROC_FDS + 4], 0
    mov eax, [rsp + 4]
    imul eax, eax, PROC_FD_SIZE
    mov ecx, FD_SPECIAL | FD_PIPE | FD_PIPE_WRITE
    or ecx, r13d
    mov [r14 + rax + PROC_FDS], ecx
    mov dword [r14 + rax + PROC_FDS + 4], 0
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, rbx
    mov rsi, rsp
    mov edx, 8
    call userCopyToUser
    test eax, eax
    jnz .pipe2CopyFail
    add rsp, 16
    xor eax, eax
    jmp .ret
.pipe2CopyFail:
    mov eax, [rsp]
    imul eax, eax, PROC_FD_SIZE
    mov dword [r14 + rax + PROC_FDS], 0
    mov dword [r14 + rax + PROC_FDS + 4], 0
    mov eax, [rsp + 4]
    imul eax, eax, PROC_FD_SIZE
    mov dword [r14 + rax + PROC_FDS], 0
    mov dword [r14 + rax + PROC_FDS + 4], 0
    add rsp, 16
    mov edi, r13d
    xor esi, esi
    call pipeRelease
    mov edi, r13d
    mov esi, 1
    call pipeRelease
    mov rax, -EFAULT
    jmp .ret
.pipe2NoFd:
    add rsp, 16
    mov edi, r13d
    xor esi, esi
    call pipeRelease
    mov edi, r13d
    mov esi, 1
    call pipeRelease
    mov rax, -EMFILE
    jmp .ret
.pipe2SrchRelease:
    mov edi, r13d
    xor esi, esi
    call pipeRelease
    mov edi, r13d
    mov esi, 1
    call pipeRelease
.pipe2Srch:
    mov rax, -ESRCH
    jmp .ret
.pipe2Enfile:
    mov rax, -ENFILE
    jmp .ret
.pipe2Fault:
    mov rax, -EFAULT
    jmp .ret

.fork:
    mov rax, [rel currentThread]
    mov r15d, [rax + THREAD_PROC]
    test r15d, r15d
    jz .forkAgain
    mov rdi, [rax + THREAD_CR3]
    movzx esi, byte [rel pagingLevel]
    call userSpaceClone
    test rax, rax
    jz .forkEnomem
    mov r13, rax
    mov edi, 192
    call kmalloc
    test rax, rax
    jz .forkEnomemRoot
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
    call procClosePipes
    mov edi, r15d
    call procRemove
    mov rdi, r14
    call kfree
.forkAgainCleanup:
    mov rdi, r13
    movzx esi, byte [rel pagingLevel]
    call userSpaceDestroy
.forkAgain:
    mov rax, -EAGAIN
    jmp .ret
.forkFreeFrame:
    mov rdi, r14
    call kfree
    jmp .forkAgainCleanup
.forkEnomemRoot:
    mov rdi, r13
    movzx esi, byte [rel pagingLevel]
    call userSpaceDestroy
.forkEnomem:
    mov rax, -ENOMEM
    jmp .ret

.wait:
    mov rax, [rel currentThread]
    mov esi, [rax + THREAD_PROC]
    test esi, esi
    jz .waitNoChild
    mov rdi, [r12 + REGS_RDI]
    call procWait
    cmp eax, -1
    je .waitNoChild
    movsxd rax, eax
    jmp .ret
.waitNoChild:
    mov rax, -ECHILD
    jmp .ret

.open:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov r14, [r12 + REGS_RDX]
    cmp r13, RAMFS_NAME_MAX
    ja .openNametoolong
    mov rdi, rbx
    mov rsi, r13
    mov edx, RAMFS_NAME_MAX
    call userCheckBuffer
    test eax, eax
    jz .openFault
    test r13, r13
    jz .openInval
    mov rax, r14
    shr rax, 32
    jnz .openInval
    test r14d, ~O_FLAG_MASK
    jnz .openInval
    sub rsp, 64
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, rsp
    mov rsi, rbx
    mov rdx, r13
    call userCopyFromUser
    test eax, eax
    jnz .openFaultPop
    mov rdi, rsp
    mov rsi, r13
    call vfsFind
    test eax, eax
    jns .openFound
    test r14, O_CREATE
    jz .openNoentPop
    mov rdi, rsp
    mov rsi, r13
    call vfsCreate
    test eax, eax
    js .openNoentPop
.openFound:
    mov ebx, eax
    mov edi, ebx
    call vfsType
    test eax, eax
    js .openIoPop
    jnz .openIsdirPop
    test r14, O_TRUNC
    jz .openNoTrunc
    mov edi, ebx
    call vfsTruncate
.openNoTrunc:
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .openSrchPop
    call procGet
    test rax, rax
    jz .openSrchPop
    mov rcx, rax
    xor edx, edx
.fdScan:
    cmp edx, PROC_FD_COUNT
    jae .openMfilePop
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
    js .openIoPop
    mov [rcx + r8 + PROC_FDS], eax
    mov dword [rcx + r8 + PROC_FDS + 4], 0
    mov eax, edx
    add rsp, 64
    jmp .ret
.openFaultPop:
    mov rax, -EFAULT
    jmp .openPopRet
.openNoentPop:
    mov rax, -ENOENT
    jmp .openPopRet
.openIsdirPop:
    mov rax, -EISDIR
    jmp .openPopRet
.openIoPop:
    mov rax, -EIO
    jmp .openPopRet
.openSrchPop:
    mov rax, -ESRCH
    jmp .openPopRet
.openMfilePop:
    mov rax, -EMFILE
    jmp .openPopRet
.openPopRet:
    add rsp, 64
    jmp .ret
.openNametoolong:
    mov rax, -ENAMETOOLONG
    jmp .ret
.openInval:
    mov rax, -EINVAL
    jmp .ret
.openFault:
    mov rax, -EFAULT
    jmp .ret

.close:
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .closeBad
    call procGet
    test rax, rax
    jz .closeBad
    mov r15, rax
    mov edx, [r12 + REGS_RDI]
    cmp edx, PROC_FD_COUNT
    jae .closeBad
    mov r8d, edx
    imul r8, r8, PROC_FD_SIZE
    mov r14, r8
    mov edi, [r15 + r8 + PROC_FDS]
    test edi, edi
    jz .closeBad
    test edi, FD_SPECIAL
    jz .closeClear
    test edi, FD_PIPE
    jz .closeClear
    xor esi, esi
    test edi, FD_PIPE_WRITE
    jz .closeRelease
    mov esi, 1
.closeRelease:
    and edi, FD_KIND_MASK
    call pipeRelease
.closeClear:
    mov dword [r15 + r14 + PROC_FDS], 0
    mov dword [r15 + r14 + PROC_FDS + 4], 0
    xor eax, eax
    jmp .ret
.closeBad:
    mov rax, -EBADF
    jmp .ret

.read:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov r14, [r12 + REGS_RDX]
    cmp r14, SYS_IO_MAX
    ja .readInval
    mov rdi, r13
    mov rsi, r14
    mov edx, SYS_IO_MAX
    call userCheckBuffer
    test eax, eax
    jz .readFault
    cmp r14, SYS_IO_BUF
    jbe .readLenOk
    mov r14d, SYS_IO_BUF
.readLenOk:
    cmp ebx, PROC_FD_COUNT
    jae .readBadFd
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .readSrch
    call procGet
    test rax, rax
    jz .readSrch
    mov rcx, rax
    mov r8d, ebx
    imul r8, r8, PROC_FD_SIZE
    lea r15, [rcx + r8 + PROC_FDS]
    mov edi, [r15]
    test edi, edi
    jz .readBadFd
    test edi, FD_SPECIAL
    jz .readVfsFd
    test edi, FD_PIPE
    jz .readConsoleFd
    test edi, FD_PIPE_WRITE
    jnz .readBadFd
    mov ebx, edi
    and ebx, FD_KIND_MASK
    sub rsp, SYS_IO_BUF
    mov edi, ebx
    mov rsi, rsp
    mov rdx, r14
    call pipeFdRead
    test rax, rax
    js .readPipeErr
    test rax, rax
    jz .readPipeZero
    mov r14, rax
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, r13
    mov rsi, rsp
    mov rdx, r14
    call userCopyToUser
    test eax, eax
    jnz .readPipeFault
    mov eax, r14d
    add rsp, SYS_IO_BUF
    jmp .ret
.readPipeZero:
    xor eax, eax
    add rsp, SYS_IO_BUF
    jmp .ret
.readPipeErr:
    add rsp, SYS_IO_BUF
    jmp .ret
.readPipeFault:
    add rsp, SYS_IO_BUF
    mov rax, -EFAULT
    jmp .ret
.readConsoleFd:
    and edi, FD_KIND_MASK
    test edi, edi
    jnz .readBadFd
    xor eax, eax
    jmp .ret
.readVfsFd:
    call vfsCheckFd
    test eax, eax
    js .readBadFd
    mov ebx, eax
    sub rsp, SYS_IO_BUF
    mov edi, ebx
    mov esi, [r15 + 4]
    mov rdx, rsp
    mov ecx, r14d
    call vfsRead
    test eax, eax
    js .readIoPop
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
    jnz .readFaultPop
    mov eax, r14d
    add rsp, SYS_IO_BUF
    jmp .ret
.readZero:
    xor eax, eax
    add rsp, SYS_IO_BUF
    jmp .ret
.readIoPop:
    mov rax, -EIO
    jmp .readPopRet
.readFaultPop:
    mov rax, -EFAULT
    jmp .readPopRet
.readPopRet:
    add rsp, SYS_IO_BUF
    jmp .ret
.readBadFd:
    mov rax, -EBADF
    jmp .ret
.readSrch:
    mov rax, -ESRCH
    jmp .ret
.readFault:
    mov rax, -EFAULT
    jmp .ret
.readInval:
    mov rax, -EINVAL
    jmp .ret

.writeFd:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov r14, [r12 + REGS_RDX]
    cmp r14, SYS_IO_MAX
    ja .writeFdInval
    mov rdi, r13
    mov rsi, r14
    mov edx, SYS_IO_MAX
    call userCheckBuffer
    test eax, eax
    jz .writeFdFault
    cmp r14, SYS_IO_BUF
    jbe .writeFdLenOk
    mov r14d, SYS_IO_BUF
.writeFdLenOk:
    cmp ebx, PROC_FD_COUNT
    jae .writeFdBadFd
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .writeFdSrch
    call procGet
    test rax, rax
    jz .writeFdSrch
    mov rcx, rax
    mov r8d, ebx
    imul r8, r8, PROC_FD_SIZE
    lea r15, [rcx + r8 + PROC_FDS]
    mov edi, [r15]
    test edi, edi
    jz .writeFdBadFd
    test edi, FD_SPECIAL
    jz .writeFdVfsFd
    test edi, FD_PIPE
    jz .writeFdConsole
    test edi, FD_PIPE_WRITE
    jz .writeFdBadFd
    mov ebx, edi
    and ebx, FD_KIND_MASK
    sub rsp, SYS_IO_BUF
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, rsp
    mov rsi, r13
    mov rdx, r14
    call userCopyFromUser
    test eax, eax
    jnz .writeFdFaultPop
    mov edi, ebx
    mov rsi, rsp
    mov rdx, r14
    call pipeFdWrite
    add rsp, SYS_IO_BUF
    jmp .ret
.writeFdConsole:
    and edi, FD_KIND_MASK
    test edi, edi
    jz .writeFdBadFd
    sub rsp, 256
    xor ebx, ebx
.writeFdConLoop:
    cmp rbx, r14
    jae .writeFdConDone
    mov r15, r14
    sub r15, rbx
    cmp r15, 256
    jbe .writeFdConLen
    mov r15d, 256
.writeFdConLen:
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, rsp
    lea rsi, [r13 + rbx]
    mov rdx, r15
    call userCopyFromUser
    test eax, eax
    jnz .writeFdConFault
    xor ecx, ecx
.writeFdConPrint:
    cmp rcx, r15
    jae .writeFdConNext
    movzx edi, byte [rsp + rcx]
    push rcx
    call consolePutChar
    pop rcx
    inc rcx
    jmp .writeFdConPrint
.writeFdConNext:
    add rbx, r15
    jmp .writeFdConLoop
.writeFdConDone:
    add rsp, 256
    mov rax, r14
    jmp .ret
.writeFdConFault:
    add rsp, 256
    mov rax, -EFAULT
    jmp .ret
.writeFdVfsFd:
    call vfsCheckFd
    test eax, eax
    js .writeFdBadFd
    mov ebx, eax
    sub rsp, SYS_IO_BUF
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, rsp
    mov rsi, r13
    mov rdx, r14
    call userCopyFromUser
    test eax, eax
    jnz .writeFdFaultPop
    mov edi, ebx
    mov esi, [r15 + 4]
    mov rdx, rsp
    mov ecx, r14d
    call vfsWrite
    test eax, eax
    js .writeFdIoPop
    add [r15 + 4], eax
    add rsp, SYS_IO_BUF
    jmp .ret
.writeFdIoPop:
    mov rax, -EIO
    jmp .writeFdPopRet
.writeFdFaultPop:
    mov rax, -EFAULT
    jmp .writeFdPopRet
.writeFdPopRet:
    add rsp, SYS_IO_BUF
    jmp .ret
.writeFdBadFd:
    mov rax, -EBADF
    jmp .ret
.writeFdSrch:
    mov rax, -ESRCH
    jmp .ret
.writeFdFault:
    mov rax, -EFAULT
    jmp .ret
.writeFdInval:
    mov rax, -EINVAL
    jmp .ret

; exec(rdi = path pointer, rsi = path length): loads the ramfs ELF file into
; a fresh address space and replaces the current process image. The new
; space is installed before the old one is freed. Errors use POSIX negative
; error numbers and leave the caller address space unchanged.
.exec:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    cmp r13, RAMFS_NAME_MAX
    ja .execNametoolong
    mov rdi, rbx
    mov rsi, r13
    mov edx, RAMFS_NAME_MAX
    call userCheckBuffer
    test eax, eax
    jz .execFault
    test r13, r13
    jz .execInval
    sub rsp, 160
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, rsp
    mov rsi, rbx
    mov rdx, r13
    call userCopyFromUser
    test eax, eax
    jnz .execFaultPop
    mov rdi, rsp
    mov esi, r13d
    call vfsFind
    test eax, eax
    js .execNoentPop
    mov [rsp + 120], rax
    mov edi, eax
    call vfsSize
    test eax, eax
    js .execNoexecPop
    jz .execNoexecPop
    cmp eax, EXEC_MAX_IMAGE
    ja .execBigPop
    mov r13d, eax
    mov edi, eax
    call kmalloc
    test rax, rax
    jz .execEnomemPop
    mov [rsp + 64], rax
    mov edi, [rsp + 120]
    xor esi, esi
    mov rdx, rax
    mov ecx, r13d
    call vfsRead
    cmp eax, r13d
    jne .execReadFail
    call userSpaceAlloc
    test rax, rax
    jz .execRootFail
    mov [rsp + 80], rax
    mov rdi, rax
    movzx esi, byte [rel pagingLevel]
    mov rdx, [rsp + 64]
    call userLoadElf
    test rax, rax
    jz .execElfFail
    mov [rsp + 72], rax
    mov rdi, [rsp + 80]
    movzx esi, byte [rel pagingLevel]
    call userStackMap
    test rax, rax
    jz .execStackFail
    mov [rsp + 88], rax
    mov rdi, [rsp + 64]
    call kfree
    mov qword [rsp + 64], 0

    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .execSrchDestroy
    call procGet
    test rax, rax
    jz .execSrchDestroy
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
.execSrchDestroy:
    mov r15, -ESRCH
    jmp .execBadDestroy
.execStackFail:
    mov r15, -ENOMEM
    jmp .execBadDestroy
.execElfFail:
    mov r15, -ENOEXEC
    jmp .execBadDestroy
.execRootFail:
    mov r15, -ENOMEM
    jmp .execBadFree
.execReadFail:
    mov r15, -EIO
    jmp .execBadFree
.execBadDestroy:
    mov rdi, [rsp + 80]
    movzx esi, byte [rel pagingLevel]
    call userSpaceDestroy
.execBadFree:
    mov rdi, [rsp + 64]
    call kfree
    mov rax, r15
    add rsp, 160
    jmp .ret
.execNoentPop:
    mov rax, -ENOENT
    jmp .execPopRet
.execNoexecPop:
    mov rax, -ENOEXEC
    jmp .execPopRet
.execBigPop:
    mov rax, -E2BIG
    jmp .execPopRet
.execEnomemPop:
    mov rax, -ENOMEM
    jmp .execPopRet
.execFaultPop:
    mov rax, -EFAULT
    jmp .execPopRet
.execPopRet:
    add rsp, 160
    jmp .ret
.execNametoolong:
    mov rax, -ENAMETOOLONG
    jmp .ret
.execInval:
    mov rax, -EINVAL
    jmp .ret
.execFault:
    mov rax, -EFAULT
    jmp .ret

; mkdir(rdi = path pointer, rsi = path length): creates a directory node.
.mkdir:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    cmp r13, RAMFS_NAME_MAX
    ja .mkdirNametoolong
    mov rdi, rbx
    mov rsi, r13
    mov edx, RAMFS_NAME_MAX
    call userCheckBuffer
    test eax, eax
    jz .mkdirFault
    test r13, r13
    jz .mkdirInval
    sub rsp, 64
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, rsp
    mov rsi, rbx
    mov rdx, r13
    call userCopyFromUser
    test eax, eax
    jnz .mkdirFaultPop
    mov rdi, rsp
    mov esi, r13d
    call vfsMkdir
    test eax, eax
    jns .mkdirOk
    mov rdi, rsp
    mov esi, r13d
    call vfsFind
    test eax, eax
    jns .mkdirExistsPop
    mov rax, -ENOENT
    jmp .mkdirPopRet
.mkdirExistsPop:
    mov rax, -EEXIST
    jmp .mkdirPopRet
.mkdirOk:
    xor eax, eax
.mkdirPopRet:
    add rsp, 64
    jmp .ret
.mkdirFaultPop:
    mov rax, -EFAULT
    jmp .mkdirPopRet
.mkdirNametoolong:
    mov rax, -ENAMETOOLONG
    jmp .ret
.mkdirFault:
    mov rax, -EFAULT
    jmp .ret
.mkdirInval:
    mov rax, -EINVAL
    jmp .ret

; unlink(rdi = path pointer, rsi = path length): removes a file or an empty
; directory node.
.unlink:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    cmp r13, RAMFS_NAME_MAX
    ja .unlinkNametoolong
    mov rdi, rbx
    mov rsi, r13
    mov edx, RAMFS_NAME_MAX
    call userCheckBuffer
    test eax, eax
    jz .unlinkFault
    test r13, r13
    jz .unlinkInval
    sub rsp, 64
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, rsp
    mov rsi, rbx
    mov rdx, r13
    call userCopyFromUser
    test eax, eax
    jnz .unlinkFaultPop
    mov rdi, rsp
    mov esi, r13d
    call vfsUnlink
    test eax, eax
    jns .unlinkOk
    mov rdi, rsp
    mov esi, r13d
    call vfsFind
    test eax, eax
    js .unlinkNoentPop
    mov edi, eax
    call vfsType
    cmp eax, 1
    je .unlinkNotEmptyPop
    mov rax, -EIO
    jmp .unlinkPopRet
.unlinkNotEmptyPop:
    mov rax, -ENOTEMPTY
    jmp .unlinkPopRet
.unlinkNoentPop:
    mov rax, -ENOENT
    jmp .unlinkPopRet
.unlinkOk:
    xor eax, eax
.unlinkPopRet:
    add rsp, 64
    jmp .ret
.unlinkFaultPop:
    mov rax, -EFAULT
    jmp .unlinkPopRet
.unlinkNametoolong:
    mov rax, -ENAMETOOLONG
    jmp .ret
.unlinkFault:
    mov rax, -EFAULT
    jmp .ret
.unlinkInval:
    mov rax, -EINVAL
    jmp .ret

; readdir(rdi = path pointer, rsi = path length, rdx = index,
; rcx = user buffer, r8 = capacity): returns the child name length, 0 at
; the end of the directory or a negative error number.
.readdir:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov r14, [r12 + REGS_RDX]
    mov r15, [r12 + REGS_RCX]
    cmp r13, RAMFS_NAME_MAX
    ja .rdNametoolong
    test r13, r13
    jz .rdPathOk
    mov rdi, rbx
    mov rsi, r13
    mov edx, RAMFS_NAME_MAX
    call userCheckBuffer
    test eax, eax
    jz .rdFault
.rdPathOk:
    mov rbp, [r12 + REGS_R8]
    test rbp, rbp
    jz .rdInval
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
    jz .rdFault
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
    jnz .rdFaultPop
.rdNoPath:
    mov rdi, rsp
    mov esi, r13d
    mov edx, r14d
    lea rcx, [rsp + 64]
    mov r8, rbp
    call vfsReaddir
    test rax, rax
    jns .rdHave
    mov rdi, rsp
    mov esi, r13d
    call vfsFind
    test eax, eax
    js .rdNoentPop
    mov edi, eax
    call vfsType
    cmp eax, 1
    jne .rdNotdirPop
    mov rax, -EIO
    jmp .rdPopRet
.rdNotdirPop:
    mov rax, -ENOTDIR
    jmp .rdPopRet
.rdNoentPop:
    mov rax, -ENOENT
    jmp .rdPopRet
.rdHave:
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
    jnz .rdFaultPop
    mov rax, r14
    add rsp, 128
    jmp .ret
.rdDone:
    xor eax, eax
    add rsp, 128
    jmp .ret
.rdFaultPop:
    mov rax, -EFAULT
    jmp .rdPopRet
.rdPopRet:
    add rsp, 128
    jmp .ret
.rdNametoolong:
    mov rax, -ENAMETOOLONG
    jmp .ret
.rdFault:
    mov rax, -EFAULT
    jmp .ret
.rdInval:
    mov rax, -EINVAL
    jmp .ret

; rename(rdi = old path pointer, rsi = old length, rdx = new path pointer,
; rcx = new length): renames a file or a directory and its children.
.rename:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov r14, [r12 + REGS_RDX]
    mov r15, [r12 + REGS_RCX]
    cmp r13, RAMFS_NAME_MAX
    ja .renNametoolong
    cmp r15, RAMFS_NAME_MAX
    ja .renNametoolong
    mov rdi, rbx
    mov rsi, r13
    mov edx, RAMFS_NAME_MAX
    call userCheckBuffer
    test eax, eax
    jz .renFault
    test r13, r13
    jz .renInval
    mov rdi, r14
    mov rsi, r15
    mov edx, RAMFS_NAME_MAX
    call userCheckBuffer
    test eax, eax
    jz .renFault
    test r15, r15
    jz .renInval
    sub rsp, 128
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, rsp
    mov rsi, rbx
    mov rdx, r13
    call userCopyFromUser
    test eax, eax
    jnz .renFaultPop
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    lea rdi, [rsp + 64]
    mov rsi, r14
    mov rdx, r15
    call userCopyFromUser
    test eax, eax
    jnz .renFaultPop
    mov rdi, rsp
    mov esi, r13d
    lea rdx, [rsp + 64]
    mov ecx, r15d
    call vfsRename
    test eax, eax
    jns .renOk
    mov rdi, rsp
    mov esi, r13d
    call vfsFind
    test eax, eax
    js .renNoentPop
    lea rdi, [rsp + 64]
    mov esi, r15d
    call vfsFind
    test eax, eax
    jns .renExistPop
    mov rax, -EIO
    jmp .renPopRet
.renExistPop:
    mov rax, -EEXIST
    jmp .renPopRet
.renNoentPop:
    mov rax, -ENOENT
    jmp .renPopRet
.renOk:
    xor eax, eax
.renPopRet:
    add rsp, 128
    jmp .ret
.renFaultPop:
    mov rax, -EFAULT
    jmp .renPopRet
.renNametoolong:
    mov rax, -ENAMETOOLONG
    jmp .ret
.renFault:
    mov rax, -EFAULT
    jmp .ret
.renInval:
    mov rax, -EINVAL
    jmp .ret

; brk(rdi = requested break, or 0 to query): sets the process heap break.
; Returns the new break or the current one, and -ENOMEM for a value outside
; the heap range. Pages are mapped on demand by the page fault handler.
.brk:
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .brkSrch
    call procGet
    test rax, rax
    jz .brkSrch
    mov rcx, [rax + PROC_BREAK]
    mov rdx, [r12 + REGS_RDI]
    test rdx, rdx
    jz .brkReport
    mov r8, USER_HEAP_BASE
    cmp rdx, r8
    jb .brkRange
    mov r8, USER_HEAP_MAX
    cmp rdx, r8
    ja .brkRange
    mov [rax + PROC_BREAK], rdx
    mov rcx, rdx
.brkReport:
    mov rax, rcx
    jmp .ret
.brkRange:
    mov rax, -ENOMEM
    jmp .ret
.brkSrch:
    mov rax, -ESRCH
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
    mov rax, -EPERM
    jmp .ret

; stat(rdi = path pointer, rsi = path length, rdx = user buffer): fills a
; 16 byte record with the node type and size and returns 0 or a negative
; error number.
.stat:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov r14, [r12 + REGS_RDX]
    cmp r13, RAMFS_NAME_MAX
    ja .statNametoolong
    mov rdi, rbx
    mov rsi, r13
    mov edx, RAMFS_NAME_MAX
    call userCheckBuffer
    test eax, eax
    jz .statFault
    test r13, r13
    jz .statInval
    mov rdi, r14
    mov esi, 16
    mov edx, 16
    call userCheckBuffer
    test eax, eax
    jz .statFault
    sub rsp, 80
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, rsp
    mov rsi, rbx
    mov rdx, r13
    call userCopyFromUser
    test eax, eax
    jnz .statFaultPop
    mov qword [rsp + 64], 0
    mov qword [rsp + 72], 0
    mov rdi, rsp
    mov esi, r13d
    lea rdx, [rsp + 64]
    call vfsStat
    test eax, eax
    jnz .statNoentPop
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, r14
    lea rsi, [rsp + 64]
    mov edx, 16
    call userCopyToUser
    test eax, eax
    jnz .statFaultPop
    xor eax, eax
    add rsp, 80
    jmp .ret
.statFaultPop:
    mov rax, -EFAULT
    jmp .statPopRet
.statNoentPop:
    mov rax, -ENOENT
.statPopRet:
    add rsp, 80
    jmp .ret
.statNametoolong:
    mov rax, -ENAMETOOLONG
    jmp .ret
.statFault:
    mov rax, -EFAULT
    jmp .ret
.statInval:
    mov rax, -EINVAL
    jmp .ret

; seek(rdi = fd, rsi = offset): sets the open file offset and returns it,
; or a negative error number for a bad descriptor or offset.
.seek:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    cmp rbx, PROC_FD_COUNT
    jae .seekBadFd
    test r13, r13
    js .seekInval
    cmp r13, RAMFS_FILE_MAX
    ja .seekInval
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .seekSrch
    call procGet
    test rax, rax
    jz .seekSrch
    mov r15, rax
    mov r8d, ebx
    imul r8, r8, PROC_FD_SIZE
    mov edi, [r15 + r8 + PROC_FDS]
    test edi, edi
    jz .seekBadFd
    test edi, FD_SPECIAL
    jnz .seekPipe
    call vfsCheckFd
    test eax, eax
    js .seekBadFd
    mov r8d, ebx
    imul r8, r8, PROC_FD_SIZE
    mov [r15 + r8 + PROC_FDS + 4], r13d
    mov rax, r13
    jmp .ret
.seekBadFd:
    mov rax, -EBADF
    jmp .ret
.seekPipe:
    mov rax, -ESPIPE
    jmp .ret
.seekSrch:
    mov rax, -ESRCH
    jmp .ret
.seekInval:
    mov rax, -EINVAL
    jmp .ret

; setpgid(rdi = pid, rsi = group id): a process can only change its own
; process group. A pid of 0 means the caller.
.setpgid:
    mov rax, [rel currentThread]
    mov edx, [rax + THREAD_PROC]
    test edx, edx
    jz .pgSrch
    mov rdi, [r12 + REGS_RDI]
    test rdi, rdi
    jnz .setpgCheck
    mov edi, edx
.setpgCheck:
    cmp edi, edx
    jne .pgPerm
    mov esi, [r12 + REGS_RSI]
    call procSetPgid
    test eax, eax
    js .pgPerm
    jmp .ret

; getpgid(rdi = pid): returns the process group id of pid, or of the caller
; when pid is 0.
.getpgid:
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .pgSrch
    mov rsi, [r12 + REGS_RDI]
    test rsi, rsi
    jz .getpgOwn
    mov edi, esi
.getpgOwn:
    call procGetPgid
    test eax, eax
    js .pgSrch
    movsxd rax, eax
    jmp .ret
.pgSrch:
    mov rax, -ESRCH
    jmp .ret
.pgPerm:
    mov rax, -EPERM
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
