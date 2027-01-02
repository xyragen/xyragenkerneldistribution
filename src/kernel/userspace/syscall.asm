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
extern pipeRef
extern procCreate
extern procExit
extern procSignal
extern procDeliverSignal
extern procHasPending
extern procWait
extern procRemove
extern procClosePipes
extern procGet
extern procDropCaps
extern procCopyFds
extern procGetPgid
extern procSetPgid
extern procCopyPgid
extern procCopySession
extern procGetPpid
extern procGetSid
extern procSetSid
extern ofdAlloc
extern ofdRef
extern ofdRelease
extern ofdPtr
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
extern vfsChmod
extern vfsChown
extern kmalloc
extern kfree
extern pagingLevel
extern timerTicks
extern rtcUnixTime

section .rodata
strForkChild: db "fork-child", 0
strUnameSys: db "XKD"
strUnameNode: db "xkd"
strUnameRel: db "0.1.0"
strUnameVer: db "XKD 2026"
strUnameMach: db "x86_64"
strUnameDom: db "(none)"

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

; sysResolvePath(rdi = user path pointer, rsi = path length, rdx = kernel
; buffer of at least 96 bytes) -> eax = resolved length or negative errno.
; The resolved path sits at the buffer start and the raw user path is first
; copied to buffer + 48. An absolute path loses its leading slash; a
; relative path is joined with the current process working directory.
sysResolvePath:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    test r13, r13
    jz .empty
    cmp r13, RAMFS_NAME_MAX
    ja .tooLong
    mov rdi, r12
    mov rsi, r13
    mov edx, RAMFS_NAME_MAX
    call userCheckBuffer
    test eax, eax
    jz .fault
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    lea rdi, [r14 + 48]
    mov rsi, r12
    mov rdx, r13
    call userCopyFromUser
    test eax, eax
    jnz .fault
    cmp byte [r14 + 48], '/'
    jne .relative
    mov ecx, r13d
    dec ecx
    jz .empty
    lea rsi, [r14 + 49]
    mov rdi, r14
    mov eax, ecx
    cld
    rep movsb
    jmp .out
.relative:
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .plain
    call procGet
    test rax, rax
    jz .plain
    mov rbp, rax
    mov ecx, [rbp + PROC_CWDLEN]
    test ecx, ecx
    jz .plain
    mov eax, ecx
    add eax, r13d
    inc eax
    cmp eax, RAMFS_NAME_MAX
    ja .tooLong
    mov r15d, eax
    lea rsi, [rbp + PROC_CWD]
    mov rdi, r14
    mov ecx, [rbp + PROC_CWDLEN]
    cld
    rep movsb
    mov byte [rdi], '/'
    inc rdi
    lea rsi, [r14 + 48]
    mov ecx, r13d
    rep movsb
    mov eax, r15d
    jmp .out
.plain:
    lea rsi, [r14 + 48]
    mov rdi, r14
    mov ecx, r13d
    cld
    rep movsb
    mov eax, r13d
    jmp .out
.empty:
    xor eax, eax
    jmp .out
.tooLong:
    mov rax, -ENAMETOOLONG
    jmp .out
.fault:
    mov rax, -EFAULT
.out:
    test rax, rax
    jle .retDone
    push rax
    mov rdi, r14
    mov esi, eax
    call sysCheckDirs
    pop rcx
    test rax, rax
    js .retDone
    mov rax, rcx
.retDone:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

; sysCheckAccess(rdi = kernel path, rsi = length, edx = wanted bits, bit 0
; read, bit 1 write and bit 2 execute) -> rax = 0 allowed, -EACCES denied,
; -EIO stat fail.
; Root and processes without a process entry are always allowed. Otherwise
; the owner bits apply when the caller uid matches the node owner and the
; other bits apply for a different uid.
sysCheckAccess:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 32
    mov r12, rdi
    mov r13d, esi
    mov r14d, edx
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .allow
    call procGet
    test rax, rax
    jz .allow
    mov ebx, [rax + PROC_UID]
    test ebx, ebx
    jz .allow
    mov rdi, r12
    mov esi, r13d
    mov rdx, rsp
    call vfsStat
    test eax, eax
    jnz .statFail
    mov eax, [rsp + 8]
    mov ecx, [rsp + 12]
    cmp ebx, ecx
    jne .other
    test r14d, 1
    jz .ownWrite
    test eax, S_IRUSR
    jz .deny
.ownWrite:
    test r14d, 2
    jz .ownExec
    test eax, S_IWUSR
    jz .deny
.ownExec:
    test r14d, 4
    jz .allow
    test eax, S_IXUSR
    jz .deny
    jmp .allow
.other:
    test r14d, 1
    jz .othWrite
    test eax, S_IROTH
    jz .deny
.othWrite:
    test r14d, 2
    jz .othExec
    test eax, S_IWOTH
    jz .deny
.othExec:
    test r14d, 4
    jz .allow
    test eax, S_IXOTH
    jz .deny
.allow:
    xor eax, eax
    jmp .out
.deny:
    mov rax, -EACCES
    jmp .out
.statFail:
    mov rax, -EIO
.out:
    add rsp, 32
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; sysCheckDirs(rdi = resolved kernel path, rsi = length) -> rax = 0 when
; every existing directory prefix allows search by the caller, -EACCES when
; one lacks execute permission for the caller. Root and processes without
; a process entry pass. Missing prefixes are left for the caller operation
; to report.
sysCheckDirs:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 32
    mov r12, rdi
    mov r13d, esi
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .ok
    call procGet
    test rax, rax
    jz .ok
    mov ebx, [rax + PROC_UID]
    test ebx, ebx
    jz .ok
    xor r14d, r14d
.loop:
    cmp r14d, r13d
    jae .ok
    cmp byte [r12 + r14], '/'
    jne .next
    test r14d, r14d
    jz .next
    cmp byte [r12 + r14 - 1], '/'
    je .next
    mov rdi, r12
    mov esi, r14d
    mov rdx, rsp
    call vfsStat
    test eax, eax
    jnz .next
    cmp dword [rsp], 1
    jne .next
    mov eax, [rsp + 8]
    mov ecx, [rsp + 12]
    cmp ebx, ecx
    jne .other
    test eax, S_IXUSR
    jz .deny
    jmp .next
.other:
    test eax, S_IXOTH
    jz .deny
.next:
    inc r14d
    jmp .loop
.ok:
    xor eax, eax
    jmp .out
.deny:
    mov rax, -EACCES
.out:
    add rsp, 32
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; sysCheckParentWrite(rdi = resolved kernel path, rsi = length) -> rax = 0
; when the caller may create or remove children in the parent directory, or
; -EACCES when the parent denies write or search. A path with no slash uses
; the root directory, which is 0755 and denies non-root writers. Root callers
; pass; missing parents are left to the operation.
sysCheckParentWrite:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13d, esi
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .ok
    call procGet
    test rax, rax
    jz .ok
    cmp dword [rax + PROC_UID], 0
    je .ok
    xor ebx, ebx
    xor ecx, ecx
.scan:
    cmp ecx, r13d
    jae .scanDone
    cmp byte [r12 + rcx], '/'
    jne .next
    mov ebx, ecx
.next:
    inc ecx
    jmp .scan
.scanDone:
    test ebx, ebx
    jnz .parentCheck
    mov rax, -EACCES
    jmp .out
.parentCheck:
    mov rdi, r12
    mov esi, ebx
    mov edx, 6
    call sysCheckAccess
    cmp rax, -EACCES
    je .out
.ok:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret

; sysApplyCreate(rdi = kernel path, rsi = length, edx = base mode) -> eax = 0
; ok or -1. Applies the caller umask to the mode and gives the new node the
; caller uid and gid.
sysApplyCreate:
    push rbx
    push r12
    push r13
    push r14
    mov r12, rdi
    mov r13d, esi
    mov r14d, edx
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .chmod
    call procGet
    test rax, rax
    jz .chmod
    mov rbx, rax
    mov ecx, [rbx + PROC_UMASK]
    not ecx
    and r14d, ecx
    mov rdi, r12
    mov esi, r13d
    mov edx, r14d
    call vfsChmod
    test eax, eax
    js .out
    mov rdi, r12
    mov esi, r13d
    mov edx, [rbx + PROC_UID]
    mov ecx, [rbx + PROC_GID]
    call vfsChown
    jmp .out
.chmod:
    mov rdi, r12
    mov esi, r13d
    mov edx, r14d
    call vfsChmod
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; sysBuildStack(rdi = new root, rsi = stack top, rdx = kernel path,
; rcx = path length, r8 = argv block user pointer, r9 = envp block user
; pointer) -> rax = initial user RSP or negative errno. Writes argc, argv
; pointers terminated by NULL, envp pointers terminated by NULL, and the
; argument strings below them. A block is a u64 count followed by count
; entries of {u64 pointer, u64 length}; a zero argv block passes the path
; as the only argument and a zero envp block passes an empty environment.
sysBuildStack:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 352
    mov [rsp + 0], r8
    mov [rsp + 8], r9
    mov [rsp + 16], rdx
    mov [rsp + 24], rcx
    mov r12, rdi
    mov r13, rsi
    mov rax, [rel currentThread]
    mov rbx, [rax + THREAD_CR3]
    mov rax, [rsp + 0]
    test rax, rax
    jz .argvDefault
    lea rdi, [rsp + 304]
    mov rsi, [rsp + 0]
    mov edx, 8
    mov rcx, rbx
    call userCopyFromUser
    test eax, eax
    jnz .fault
    mov r14, [rsp + 304]
    cmp r14, 8
    ja .tooBig
    xor r15d, r15d
.argvLoop:
    cmp r15, r14
    jae .argvReady
    mov rax, r15
    shl rax, 4
    add rax, 8
    add rax, [rsp + 0]
    lea rdi, [rsp + 312]
    mov rsi, rax
    mov edx, 16
    mov rcx, rbx
    call userCopyFromUser
    test eax, eax
    jnz .fault
    mov rdx, [rsp + 320]
    cmp rdx, 120
    ja .tooBig
    lea rdi, [rsp + 176]
    mov rsi, [rsp + 312]
    mov rcx, rbx
    call userCopyFromUser
    test eax, eax
    jnz .fault
    mov rdx, [rsp + 320]
    mov byte [rsp + 176 + rdx], 0
    sub r13, rdx
    dec r13
    mov rdi, r13
    lea rsi, [rsp + 176]
    inc rdx
    mov rcx, r12
    call userCopyToUser
    test eax, eax
    jnz .fault
    mov [rsp + 32 + r15 * 8], r13
    inc r15
    jmp .argvLoop
.argvDefault:
    mov r14, [rsp + 24]
    cmp r14, 120
    ja .tooBig
    lea rdi, [rsp + 176]
    mov rsi, [rsp + 16]
    mov rcx, r14
    cld
    rep movsb
    mov byte [rsp + 176 + r14], 0
    sub r13, r14
    dec r13
    mov rdi, r13
    lea rsi, [rsp + 176]
    lea rdx, [r14 + 1]
    mov rcx, r12
    call userCopyToUser
    test eax, eax
    jnz .fault
    mov [rsp + 32], r13
    mov r14d, 1
.argvReady:
    mov rax, [rsp + 8]
    test rax, rax
    jz .envpEmpty
    lea rdi, [rsp + 304]
    mov rsi, [rsp + 8]
    mov edx, 8
    mov rcx, rbx
    call userCopyFromUser
    test eax, eax
    jnz .fault
    mov rbp, [rsp + 304]
    cmp rbp, 8
    ja .tooBig
    xor r15d, r15d
.envpLoop:
    cmp r15, rbp
    jae .envpReady
    mov rax, r15
    shl rax, 4
    add rax, 8
    add rax, [rsp + 8]
    lea rdi, [rsp + 312]
    mov rsi, rax
    mov edx, 16
    mov rcx, rbx
    call userCopyFromUser
    test eax, eax
    jnz .fault
    mov rdx, [rsp + 320]
    cmp rdx, 120
    ja .tooBig
    lea rdi, [rsp + 176]
    mov rsi, [rsp + 312]
    mov rcx, rbx
    call userCopyFromUser
    test eax, eax
    jnz .fault
    mov rdx, [rsp + 320]
    mov byte [rsp + 176 + rdx], 0
    sub r13, rdx
    dec r13
    mov rdi, r13
    lea rsi, [rsp + 176]
    inc rdx
    mov rcx, r12
    call userCopyToUser
    test eax, eax
    jnz .fault
    mov [rsp + 104 + r15 * 8], r13
    inc r15
    jmp .envpLoop
.envpEmpty:
    xor ebp, ebp
.envpReady:
    and r13, -16
    mov qword [rsp + 328], 0
    sub r13, 8
    mov rdi, r13
    lea rsi, [rsp + 328]
    mov edx, 8
    mov rcx, r12
    call userCopyToUser
    test eax, eax
    jnz .fault
    mov r15, rbp
.envPush:
    test r15, r15
    jz .envPushed
    dec r15
    mov rax, [rsp + 104 + r15 * 8]
    mov [rsp + 336], rax
    sub r13, 8
    mov rdi, r13
    lea rsi, [rsp + 336]
    mov edx, 8
    mov rcx, r12
    call userCopyToUser
    test eax, eax
    jnz .fault
    jmp .envPush
.envPushed:
    sub r13, 8
    mov rdi, r13
    lea rsi, [rsp + 328]
    mov edx, 8
    mov rcx, r12
    call userCopyToUser
    test eax, eax
    jnz .fault
    mov r15, r14
.argvPush:
    test r15, r15
    jz .argvPushed
    dec r15
    mov rax, [rsp + 32 + r15 * 8]
    mov [rsp + 336], rax
    sub r13, 8
    mov rdi, r13
    lea rsi, [rsp + 336]
    mov edx, 8
    mov rcx, r12
    call userCopyToUser
    test eax, eax
    jnz .fault
    jmp .argvPush
.argvPushed:
    mov [rsp + 336], r14
    sub r13, 8
    mov rdi, r13
    lea rsi, [rsp + 336]
    mov edx, 8
    mov rcx, r12
    call userCopyToUser
    test eax, eax
    jnz .fault
    mov rax, r13
    jmp .out
.tooBig:
    mov rax, -E2BIG
    jmp .out
.fault:
    mov rax, -EFAULT
.out:
    add rsp, 352
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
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
    je .execDefault
    cmp rax, SYS_EXECVE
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
    cmp rax, SYS_UNAME
    je .uname
    cmp rax, SYS_GETPPID
    je .getppid
    cmp rax, SYS_SETSID
    je .setsid
    cmp rax, SYS_GETSID
    je .getsid
    cmp rax, SYS_CHDIR
    je .chdir
    cmp rax, SYS_GETCWD
    je .getcwd
    cmp rax, SYS_CHMOD
    je .chmod
    cmp rax, SYS_CHOWN
    je .chown
    cmp rax, SYS_UMASK
    je .umask
    cmp rax, SYS_GETUID
    je .getuid
    cmp rax, SYS_GETGID
    je .getgid
    cmp rax, SYS_SETUID
    je .setuid
    cmp rax, SYS_SETGID
    je .setgid
    cmp rax, SYS_KILL
    je .kill
    cmp rax, SYS_DUP
    je .dup
    cmp rax, SYS_DUP2
    je .dup2
    cmp rax, SYS_SIGACTION
    je .sigaction
    cmp rax, SYS_SIGMASK
    je .sigmask
    cmp rax, SYS_SIGRETURN
    je .sigreturn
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
    call procHasPending
    test eax, eax
    jnz .sleepIntr
    mov rdi, [r12 + REGS_RDI]
    call threadSleep
    call procHasPending
    test eax, eax
    jnz .sleepIntr
    xor eax, eax
    jmp .ret
.sleepIntr:
    mov rax, -EINTR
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
    sub rsp, 32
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
    call ofdAlloc
    test eax, eax
    js .pipe2OfdFail
    mov [rsp + 8], eax
    call ofdAlloc
    test eax, eax
    js .pipe2OfdFailOne
    mov [rsp + 12], eax
    mov eax, [rsp]
    mov ecx, eax
    imul eax, eax, PROC_FD_SIZE
    mov edx, FD_SPECIAL | FD_PIPE
    or edx, r13d
    mov [r14 + rax + PROC_FDS], edx
    mov edx, [rsp + 8]
    mov [r14 + rax + PROC_FDS + 4], edx
    mov byte [r14 + PROC_FDFLAGS + rcx], FD_FL_READ
    mov eax, [rsp + 4]
    mov ecx, eax
    imul eax, eax, PROC_FD_SIZE
    mov edx, FD_SPECIAL | FD_PIPE | FD_PIPE_WRITE
    or edx, r13d
    mov [r14 + rax + PROC_FDS], edx
    mov edx, [rsp + 12]
    mov [r14 + rax + PROC_FDS + 4], edx
    mov byte [r14 + PROC_FDFLAGS + rcx], FD_FL_WRITE
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, rbx
    mov rsi, rsp
    mov edx, 8
    call userCopyToUser
    test eax, eax
    jnz .pipe2CopyFail
    add rsp, 32
    xor eax, eax
    jmp .ret
.pipe2CopyFail:
    mov eax, [rsp]
    mov ecx, eax
    imul eax, eax, PROC_FD_SIZE
    mov dword [r14 + rax + PROC_FDS], 0
    mov dword [r14 + rax + PROC_FDS + 4], 0
    mov byte [r14 + PROC_FDFLAGS + rcx], 0
    mov eax, [rsp + 4]
    mov ecx, eax
    imul eax, eax, PROC_FD_SIZE
    mov dword [r14 + rax + PROC_FDS], 0
    mov dword [r14 + rax + PROC_FDS + 4], 0
    mov byte [r14 + PROC_FDFLAGS + rcx], 0
    mov edi, [rsp + 8]
    call ofdRelease
    mov edi, [rsp + 12]
    call ofdRelease
    add rsp, 32
    mov edi, r13d
    xor esi, esi
    call pipeRelease
    mov edi, r13d
    mov esi, 1
    call pipeRelease
    mov rax, -EFAULT
    jmp .ret
.pipe2OfdFailOne:
    mov edi, [rsp + 8]
    call ofdRelease
.pipe2OfdFail:
    add rsp, 32
    mov edi, r13d
    xor esi, esi
    call pipeRelease
    mov edi, r13d
    mov esi, 1
    call pipeRelease
    mov rax, -ENFILE
    jmp .ret
.pipe2NoFd:
    add rsp, 32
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

; dup(rdi = old descriptor) -> new descriptor or negative errno. The new
; descriptor shares the open file description, offset and access flags.
.dup:
    mov rbx, [r12 + REGS_RDI]
    cmp rbx, PROC_FD_COUNT
    jae .dupBadFd
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .dupSrch
    call procGet
    test rax, rax
    jz .dupSrch
    mov r13, rax
    mov eax, ebx
    imul eax, eax, PROC_FD_SIZE
    mov r14d, [r13 + rax + PROC_FDS]
    test r14d, r14d
    jz .dupBadFd
    mov r8d, [r13 + rax + PROC_FDS + 4]
    movzx r15d, byte [r13 + PROC_FDFLAGS + rbx]
    xor ecx, ecx
.dupScan:
    cmp ecx, PROC_FD_COUNT
    jae .dupMfile
    mov eax, ecx
    imul eax, eax, PROC_FD_SIZE
    cmp dword [r13 + rax + PROC_FDS], 0
    je .dupFound
    inc ecx
    jmp .dupScan
.dupFound:
    mov [r13 + rax + PROC_FDS], r14d
    mov [r13 + rax + PROC_FDS + 4], r8d
    mov [r13 + PROC_FDFLAGS + rcx], r15b
    mov ebx, ecx
    mov edi, r8d
    call ofdRef
    mov edx, r14d
    and edx, FD_SPECIAL | FD_PIPE
    cmp edx, FD_SPECIAL | FD_PIPE
    jne .dupRet
    xor esi, esi
    test r14d, FD_PIPE_WRITE
    jz .dupRef
    mov esi, 1
.dupRef:
    and r14d, FD_KIND_MASK
    mov edi, r14d
    call pipeRef
.dupRet:
    mov eax, ebx
    jmp .ret
.dupBadFd:
    mov rax, -EBADF
    jmp .ret
.dupMfile:
    mov rax, -EMFILE
    jmp .ret
.dupSrch:
    mov rax, -ESRCH
    jmp .ret

; dup2(rdi = old descriptor, rsi = new descriptor): closes new when open and
; installs a shared reference to old into it. Returns new or a negative errno.
.dup2:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    cmp rbx, PROC_FD_COUNT
    jae .dup2BadFd
    cmp r13, PROC_FD_COUNT
    jae .dup2BadFd
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .dup2Srch
    call procGet
    test rax, rax
    jz .dup2Srch
    mov r14, rax
    mov eax, ebx
    imul eax, eax, PROC_FD_SIZE
    mov r15d, [r14 + rax + PROC_FDS]
    test r15d, r15d
    jz .dup2BadFd
    mov edx, [r14 + rax + PROC_FDS + 4]
    movzx ecx, byte [r14 + PROC_FDFLAGS + rbx]
    cmp rbx, r13
    je .dup2Same
    sub rsp, 16
    mov [rsp], edx
    mov [rsp + 4], ecx
    mov eax, r13d
    imul eax, eax, PROC_FD_SIZE
    mov edi, [r14 + rax + PROC_FDS]
    test edi, edi
    jz .dup2Install
    mov edx, edi
    and edx, FD_SPECIAL | FD_PIPE
    cmp edx, FD_SPECIAL | FD_PIPE
    jne .dup2ReleaseOfd
    xor esi, esi
    test edi, FD_PIPE_WRITE
    jz .dup2Rel
    mov esi, 1
.dup2Rel:
    and edi, FD_KIND_MASK
    call pipeRelease
.dup2ReleaseOfd:
    mov eax, r13d
    imul eax, eax, PROC_FD_SIZE
    mov edi, [r14 + rax + PROC_FDS + 4]
    call ofdRelease
    mov eax, r13d
    imul eax, eax, PROC_FD_SIZE
    mov dword [r14 + rax + PROC_FDS], 0
    mov dword [r14 + rax + PROC_FDS + 4], 0
.dup2Install:
    mov eax, r13d
    imul eax, eax, PROC_FD_SIZE
    mov [r14 + rax + PROC_FDS], r15d
    mov edx, [rsp]
    mov [r14 + rax + PROC_FDS + 4], edx
    mov ecx, [rsp + 4]
    mov [r14 + PROC_FDFLAGS + r13], cl
    add rsp, 16
    mov edi, edx
    call ofdRef
    mov edx, r15d
    and edx, FD_SPECIAL | FD_PIPE
    cmp edx, FD_SPECIAL | FD_PIPE
    jne .dup2Done
    xor esi, esi
    test r15d, FD_PIPE_WRITE
    jz .dup2Ref
    mov esi, 1
.dup2Ref:
    mov edi, r15d
    and edi, FD_KIND_MASK
    call pipeRef
.dup2Done:
    mov rax, r13
    jmp .ret
.dup2Same:
    mov rax, r13
    jmp .ret
.dup2BadFd:
    mov rax, -EBADF
    jmp .ret
.dup2Srch:
    mov rax, -ESRCH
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
    mov rdi, [rbx + PROC_PID]
    mov esi, r15d
    call procCopySession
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
    test r13, r13
    jz .openInval
    mov rax, r14
    shr rax, 32
    jnz .openInval
    test r14d, ~O_FLAG_MASK
    jnz .openInval
    mov eax, r14d
    and eax, O_ACCMODE
    cmp eax, O_ACCMODE
    je .openInval
    sub rsp, 128
    mov rdi, rbx
    mov rsi, r13
    mov rdx, rsp
    call sysResolvePath
    test eax, eax
    js .openPathErr
    mov r13d, eax
    test r13d, r13d
    jz .openInvalPop
    mov rdi, rsp
    mov esi, r13d
    call vfsFind
    test eax, eax
    jns .openExisting
    test r14, O_CREATE
    jz .openNoentPop
    mov rdi, rsp
    mov esi, r13d
    call sysCheckParentWrite
    test eax, eax
    js .openPopRet
    mov rdi, rsp
    mov rsi, r13
    call vfsCreate
    test eax, eax
    js .openNoentPop
    mov ebx, eax
    mov rdi, rsp
    mov esi, r13d
    mov edx, MODE_FILE_MASK
    call sysApplyCreate
    test eax, eax
    js .openIoPop
    mov eax, ebx
    jmp .openType
.openExisting:
    mov ebx, eax
    mov edx, 1
    mov eax, r14d
    and eax, O_ACCMODE
    cmp eax, O_WRONLY
    jne .openRwCheck
    mov edx, 2
    jmp .openWantTrunc
.openRwCheck:
    cmp eax, O_RDWR
    jne .openWantTrunc
    mov edx, 3
.openWantTrunc:
    test r14, O_TRUNC
    jz .openCheckAccess
    mov edx, 3
.openCheckAccess:
    mov rdi, rsp
    mov esi, r13d
    call sysCheckAccess
    movsxd rax, eax
    test eax, eax
    js .openPopRet
.openType:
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
    mov r9d, eax
    pop rdx
    pop r8
    pop rcx
    test r9d, r9d
    js .openIoPop
    push rcx
    push r8
    push rdx
    push r9
    call ofdAlloc
    pop r9
    pop rdx
    pop r8
    pop rcx
    test eax, eax
    js .openNfilePop
    mov [rcx + r8 + PROC_FDS], r9d
    mov [rcx + r8 + PROC_FDS + 4], eax
    mov r9d, FD_FL_READ
    mov r10d, r14d
    and r10d, O_ACCMODE
    cmp r10d, O_WRONLY
    jne .fdNotWrite
    mov r9d, FD_FL_WRITE
.fdNotWrite:
    cmp r10d, O_RDWR
    jne .fdNotRw
    mov r9d, FD_FL_READ | FD_FL_WRITE
.fdNotRw:
    test r14d, O_APPEND
    jz .fdNoAppend
    or r9d, FD_FL_APPEND
.fdNoAppend:
    mov [rcx + PROC_FDFLAGS + rdx], r9b
    mov eax, edx
    add rsp, 128
    jmp .ret
.openPathErr:
    movsxd rax, eax
    jmp .openPopRet
.openInvalPop:
    mov rax, -EINVAL
    jmp .openPopRet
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
.openNfilePop:
    mov rax, -ENFILE
    jmp .openPopRet
.openPopRet:
    add rsp, 128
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
    mov byte [r15 + PROC_FDFLAGS + rdx], 0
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
    mov edi, [r15 + r14 + PROC_FDS + 4]
    call ofdRelease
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
    test byte [rcx + PROC_FDFLAGS + rbx], FD_FL_READ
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
    mov edi, [r15 + 4]
    call ofdPtr
    test rax, rax
    jz .readBadPop
    mov esi, [rax]
    mov edi, ebx
    mov rdx, rsp
    mov ecx, r14d
    call vfsRead
    test eax, eax
    js .readIoPop
    test eax, eax
    jz .readZero
    mov r14d, eax
    mov edi, [r15 + 4]
    call ofdPtr
    test rax, rax
    jz .readNoAdvance
    add [rax], r14d
.readNoAdvance:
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
.readBadPop:
    add rsp, SYS_IO_BUF
    mov rax, -EBADF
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
    test byte [rcx + PROC_FDFLAGS + rbx], FD_FL_WRITE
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
    movzx ebx, byte [rcx + PROC_FDFLAGS + rbx]
    call vfsCheckFd
    test eax, eax
    js .writeFdBadFd
    mov edx, ebx
    mov ebx, eax
    test edx, FD_FL_APPEND
    jz .writeFdNoAppend
    mov edi, ebx
    call vfsSize
    test eax, eax
    js .writeFdBadFd
    mov edx, eax
    mov edi, [r15 + 4]
    call ofdPtr
    test rax, rax
    jz .writeFdBadFd
    mov [rax], edx
.writeFdNoAppend:
    sub rsp, SYS_IO_BUF
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, rsp
    mov rsi, r13
    mov rdx, r14
    call userCopyFromUser
    test eax, eax
    jnz .writeFdFaultPop
    mov edi, [r15 + 4]
    call ofdPtr
    test rax, rax
    jz .writeFdBadPop
    mov esi, [rax]
    mov edi, ebx
    mov rdx, rsp
    mov ecx, r14d
    call vfsWrite
    test eax, eax
    js .writeFdIoPop
    mov ebx, eax
    mov edi, [r15 + 4]
    call ofdPtr
    test rax, rax
    jz .writeFdAdvanceDone
    add [rax], ebx
.writeFdAdvanceDone:
    mov eax, ebx
    add rsp, SYS_IO_BUF
    jmp .ret
.writeFdBadPop:
    add rsp, SYS_IO_BUF
    mov rax, -EBADF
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
    mov r8, [r12 + REGS_RDX]
    mov r9, [r12 + REGS_RCX]
    jmp .execEntry
.execDefault:
    xor r8d, r8d
    xor r9d, r9d
.execEntry:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    test r13, r13
    jz .execInval
    sub rsp, 480
    mov [rsp + 136], r8
    mov [rsp + 144], r9
    mov rdi, rbx
    mov rsi, r13
    mov rdx, rsp
    call sysResolvePath
    test eax, eax
    js .execPathErr
    mov r13d, eax
    mov [rsp + 152], r13d
    test r13d, r13d
    jz .execInvalPop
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
    mov rdi, [rsp + 80]
    mov rsi, [rsp + 88]
    lea rdx, [rsp]
    mov ecx, [rsp + 152]
    mov r8, [rsp + 136]
    mov r9, [rsp + 144]
    call sysBuildStack
    test rax, rax
    js .execArgsFail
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
    add rsp, 480
    xor eax, eax
    jmp .ret
.execArgsFail:
    mov r15, rax
    jmp .execBadDestroy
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
    add rsp, 480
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
.execPathErr:
    movsxd rax, eax
    add rsp, 480
    jmp .ret
.execInvalPop:
    mov rax, -EINVAL
    jmp .execPopRet
.execFaultPop:
    mov rax, -EFAULT
    jmp .execPopRet
.execPopRet:
    add rsp, 480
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
    test r13, r13
    jz .mkdirInval
    sub rsp, 128
    mov rdi, rbx
    mov rsi, r13
    mov rdx, rsp
    call sysResolvePath
    test eax, eax
    js .mkdirPathErr
    mov r13d, eax
    test r13d, r13d
    jz .mkdirInvalPop
    mov rdi, rsp
    mov esi, r13d
    call sysCheckParentWrite
    test eax, eax
    js .mkdirPopRet
    mov rdi, rsp
    mov esi, r13d
    call vfsMkdir
    test eax, eax
    jns .mkdirCreated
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
.mkdirCreated:
    mov rdi, rsp
    mov esi, r13d
    mov edx, MODE_DIR_MASK
    call sysApplyCreate
    test eax, eax
    js .mkdirIoPop
    xor eax, eax
    jmp .mkdirPopRet
.mkdirIoPop:
    mov rax, -EIO
.mkdirPopRet:
    add rsp, 128
    jmp .ret
.mkdirPathErr:
    movsxd rax, eax
    jmp .mkdirPopRet
.mkdirInvalPop:
    mov rax, -EINVAL
    jmp .mkdirPopRet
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
    test r13, r13
    jz .unlinkInval
    sub rsp, 128
    mov rdi, rbx
    mov rsi, r13
    mov rdx, rsp
    call sysResolvePath
    test eax, eax
    js .unlinkPathErr
    mov r13d, eax
    test r13d, r13d
    jz .unlinkInvalPop
    mov rdi, rsp
    mov esi, r13d
    call sysCheckParentWrite
    test eax, eax
    js .unlinkPopRet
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
    add rsp, 128
    jmp .ret
.unlinkPathErr:
    movsxd rax, eax
    jmp .unlinkPopRet
.unlinkInvalPop:
    mov rax, -EINVAL
    jmp .unlinkPopRet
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
    mov rdi, rbx
    mov rsi, r13
    mov rdx, rsp
    call sysResolvePath
    test eax, eax
    js .rdPathErr
    mov r13d, eax
    test r13d, r13d
    jz .rdCheckDone
    mov rdi, rsp
    mov esi, r13d
    mov edx, 1
    call sysCheckAccess
    cmp rax, -EACCES
    je .rdPopRet
.rdCheckDone:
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
.rdPathErr:
    movsxd rax, eax
    jmp .rdPopRet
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
    test r13, r13
    jz .renInval
    test r15, r15
    jz .renInval
    sub rsp, 192
    mov rdi, rbx
    mov rsi, r13
    mov rdx, rsp
    call sysResolvePath
    test eax, eax
    js .renPathErr
    mov r13d, eax
    test r13d, r13d
    jz .renInvalPop
    mov rdi, r14
    mov rsi, r15
    lea rdx, [rsp + 64]
    call sysResolvePath
    test eax, eax
    js .renPathErr
    mov r15d, eax
    test r15d, r15d
    jz .renInvalPop
    mov rdi, rsp
    mov esi, r13d
    call sysCheckParentWrite
    test eax, eax
    js .renPopRet
    lea rdi, [rsp + 64]
    mov esi, r15d
    call sysCheckParentWrite
    test eax, eax
    js .renPopRet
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
    add rsp, 192
    jmp .ret
.renPathErr:
    movsxd rax, eax
    jmp .renPopRet
.renInvalPop:
    mov rax, -EINVAL
    jmp .renPopRet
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
    test r13, r13
    jz .statInval
    mov rdi, r14
    mov esi, STAT_SIZE
    mov edx, STAT_SIZE
    call userCheckBuffer
    test eax, eax
    jz .statFault
    sub rsp, 128
    mov rdi, rbx
    mov rsi, r13
    mov rdx, rsp
    call sysResolvePath
    test eax, eax
    js .statPathErr
    mov r13d, eax
    test r13d, r13d
    jz .statInvalPop
    mov qword [rsp + 64], 0
    mov qword [rsp + 72], 0
    mov qword [rsp + 80], 0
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
    mov edx, STAT_SIZE
    call userCopyToUser
    test eax, eax
    jnz .statFaultPop
    xor eax, eax
    add rsp, 128
    jmp .ret
.statPathErr:
    movsxd rax, eax
    jmp .statPopRet
.statInvalPop:
    mov rax, -EINVAL
    jmp .statPopRet
.statFaultPop:
    mov rax, -EFAULT
    jmp .statPopRet
.statNoentPop:
    mov rax, -ENOENT
.statPopRet:
    add rsp, 128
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

; seek(rdi = fd, rsi = offset): sets the shared open file offset and returns
; it, or a negative error number for a bad descriptor or offset.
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
    mov edi, [r15 + r8 + PROC_FDS + 4]
    call ofdPtr
    test rax, rax
    jz .seekBadFd
    mov [rax], r13d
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

; uname(rdi = user buffer for six 65 byte fields): fills sysname, nodename,
; release, version, machine and domain name.
.uname:
    mov rbx, [r12 + REGS_RDI]
    mov rdi, rbx
    mov esi, UTS_SIZE
    mov edx, UTS_SIZE
    call userCheckBuffer
    test eax, eax
    jz .unameFault
    sub rsp, 400
    mov rdi, rsp
    xor eax, eax
    mov ecx, 400 / 8
    cld
    rep stosq
    mov rdi, rsp
    lea rsi, [rel strUnameSys]
    mov ecx, 3
    rep movsb
    lea rdi, [rsp + UTS_FIELD_SIZE]
    lea rsi, [rel strUnameNode]
    mov ecx, 3
    rep movsb
    lea rdi, [rsp + 2 * UTS_FIELD_SIZE]
    lea rsi, [rel strUnameRel]
    mov ecx, 5
    rep movsb
    lea rdi, [rsp + 3 * UTS_FIELD_SIZE]
    lea rsi, [rel strUnameVer]
    mov ecx, 8
    rep movsb
    lea rdi, [rsp + 4 * UTS_FIELD_SIZE]
    lea rsi, [rel strUnameMach]
    mov ecx, 6
    rep movsb
    lea rdi, [rsp + 5 * UTS_FIELD_SIZE]
    lea rsi, [rel strUnameDom]
    mov ecx, 6
    rep movsb
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, rbx
    mov rsi, rsp
    mov edx, UTS_SIZE
    call userCopyToUser
    test eax, eax
    jnz .unameFaultPop
    add rsp, 400
    xor eax, eax
    jmp .ret
.unameFaultPop:
    add rsp, 400
.unameFault:
    mov rax, -EFAULT
    jmp .ret

.getppid:
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .getppidZero
    call procGetPpid
    cmp eax, -1
    je .getppidZero
    jmp .ret
.getppidZero:
    xor eax, eax
    jmp .ret

.setsid:
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .setsidSrch
    call procSetSid
    cmp eax, -1
    je .setsidSrch
    jmp .ret
.setsidSrch:
    mov rax, -ESRCH
    jmp .ret

.getsid:
    mov esi, [r12 + REGS_RDI]
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .getsidSrch
    test esi, esi
    jz .getsidOwn
    mov edi, esi
.getsidOwn:
    call procGetSid
    cmp eax, -1
    je .getsidSrch
    jmp .ret
.getsidSrch:
    mov rax, -ESRCH
    jmp .ret

; chdir(rdi = path pointer, rsi = length): resolves an absolute or relative
; path, requires an existing directory and stores it as the working
; directory. A slash resolves to the root.
.chdir:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    test r13, r13
    jz .chdirEmpty
    sub rsp, 128
    mov rdi, rbx
    mov rsi, r13
    mov rdx, rsp
    call sysResolvePath
    test eax, eax
    js .chdirPathErr
    mov r13d, eax
    test r13d, r13d
    jz .chdirSet
    mov rdi, rsp
    mov esi, r13d
    call vfsFind
    test eax, eax
    js .chdirNoent
    mov edi, eax
    call vfsType
    cmp eax, 1
    jne .chdirNotdir
.chdirSet:
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .chdirSrch
    call procGet
    test rax, rax
    jz .chdirSrch
    mov r14, rax
    lea rdi, [r14 + PROC_CWD]
    xor eax, eax
    mov ecx, PROC_CWD_SIZE / 8
    cld
    rep stosq
    mov dword [r14 + PROC_CWDLEN], r13d
    test r13d, r13d
    jz .chdirDone
    lea rdi, [r14 + PROC_CWD]
    mov rsi, rsp
    mov ecx, r13d
    cld
    rep movsb
.chdirDone:
    add rsp, 128
    xor eax, eax
    jmp .ret
.chdirEmpty:
    mov rax, -ENOENT
    jmp .ret
.chdirNoent:
    mov rax, -ENOENT
    jmp .chdirPopRet
.chdirNotdir:
    mov rax, -ENOTDIR
    jmp .chdirPopRet
.chdirSrch:
    mov rax, -ESRCH
    jmp .chdirPopRet
.chdirPathErr:
    movsxd rax, eax
.chdirPopRet:
    add rsp, 128
    jmp .ret

; getcwd(rdi = user buffer, rsi = size): copies the absolute working
; directory as a NUL terminated string and returns its length without the
; NUL. Root is a single slash.
.getcwd:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .getcwdSrch
    call procGet
    test rax, rax
    jz .getcwdSrch
    mov r14, rax
    sub rsp, 64
    mov byte [rsp], '/'
    mov r15d, [r14 + PROC_CWDLEN]
    test r15d, r15d
    jz .getcwdRoot
    lea rdi, [rsp + 1]
    lea rsi, [r14 + PROC_CWD]
    mov ecx, r15d
    cld
    rep movsb
    inc r15d
    jmp .getcwdHave
.getcwdRoot:
    mov r15d, 1
.getcwdHave:
    mov byte [rsp + r15], 0
    mov r14, r15
    inc r14
    cmp r13, r14
    jb .getcwdRange
    mov rdi, rbx
    mov rsi, r14
    mov rdx, r14
    call userCheckBuffer
    test eax, eax
    jz .getcwdFault
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    mov rdi, rbx
    mov rsi, rsp
    mov rdx, r14
    call userCopyToUser
    test eax, eax
    jnz .getcwdFault
    mov eax, r15d
    add rsp, 64
    jmp .ret
.getcwdFault:
    mov rax, -EFAULT
    add rsp, 64
    jmp .ret
.getcwdRange:
    mov rax, -ERANGE
    add rsp, 64
    jmp .ret
.getcwdSrch:
    mov rax, -ESRCH
    jmp .ret

; chmod(rdi = path pointer, rsi = length, rdx = mode): changes the
; permission bits. The caller must be root or the node owner.
.chmod:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov r14, [r12 + REGS_RDX]
    test r13, r13
    jz .chmodInval
    sub rsp, 128
    mov rdi, rbx
    mov rsi, r13
    mov rdx, rsp
    call sysResolvePath
    test eax, eax
    js .chmodPathErr
    mov r13d, eax
    test r13d, r13d
    jz .chmodInvalPop
    mov qword [rsp + 96], 0
    mov qword [rsp + 104], 0
    mov qword [rsp + 112], 0
    mov rdi, rsp
    mov esi, r13d
    lea rdx, [rsp + 96]
    call vfsStat
    test eax, eax
    jnz .chmodNoent
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .chmodDeny
    call procGet
    test rax, rax
    jz .chmodDeny
    mov ecx, [rax + PROC_UID]
    test ecx, ecx
    jz .chmodApply
    cmp ecx, [rsp + 96 + 12]
    jne .chmodDeny
.chmodApply:
    mov rdi, rsp
    mov esi, r13d
    mov edx, r14d
    call vfsChmod
    test eax, eax
    js .chmodIo
    add rsp, 128
    xor eax, eax
    jmp .ret
.chmodDeny:
    mov rax, -EPERM
    jmp .chmodPopRet
.chmodNoent:
    mov rax, -ENOENT
    jmp .chmodPopRet
.chmodIo:
    mov rax, -EIO
    jmp .chmodPopRet
.chmodInvalPop:
    mov rax, -EINVAL
    jmp .chmodPopRet
.chmodPathErr:
    movsxd rax, eax
.chmodPopRet:
    add rsp, 128
    jmp .ret
.chmodInval:
    mov rax, -EINVAL
    jmp .ret

; chown(rdi = path pointer, rsi = length, rdx = uid, rcx = gid): changes the
; owner. Only root may call it; an owner value of -1 leaves that field.
.chown:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov r14, [r12 + REGS_RDX]
    mov r15, [r12 + REGS_RCX]
    test r13, r13
    jz .chownInval
    cmp r14, -1
    je .chownUidOk
    mov rax, r14
    shr rax, 32
    jnz .chownInval
.chownUidOk:
    cmp r15, -1
    je .chownGidOk
    mov rax, r15
    shr rax, 32
    jnz .chownInval
.chownGidOk:
    sub rsp, 128
    mov rdi, rbx
    mov rsi, r13
    mov rdx, rsp
    call sysResolvePath
    test eax, eax
    js .chownPathErr
    mov r13d, eax
    test r13d, r13d
    jz .chownInvalPop
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .chownDeny
    call procGet
    test rax, rax
    jz .chownDeny
    cmp dword [rax + PROC_UID], 0
    jne .chownDeny
    mov rdi, rsp
    mov esi, r13d
    mov edx, r14d
    mov ecx, r15d
    call vfsChown
    test eax, eax
    js .chownNoent
    add rsp, 128
    xor eax, eax
    jmp .ret
.chownDeny:
    mov rax, -EPERM
    jmp .chownPopRet
.chownNoent:
    mov rax, -ENOENT
    jmp .chownPopRet
.chownInvalPop:
    mov rax, -EINVAL
    jmp .chownPopRet
.chownPathErr:
    movsxd rax, eax
.chownPopRet:
    add rsp, 128
    jmp .ret
.chownInval:
    mov rax, -EINVAL
    jmp .ret

; umask(rdi = new mask): stores the mask and returns the previous one.
.umask:
    mov r13, [r12 + REGS_RDI]
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .umaskSrch
    call procGet
    test rax, rax
    jz .umaskSrch
    mov ecx, [rax + PROC_UMASK]
    mov edx, r13d
    and edx, MODE_PERM_MASK
    mov [rax + PROC_UMASK], edx
    mov eax, ecx
    jmp .ret
.umaskSrch:
    mov rax, -ESRCH
    jmp .ret

.getuid:
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .getuidZero
    call procGet
    test rax, rax
    jz .getuidZero
    mov eax, [rax + PROC_UID]
    jmp .ret
.getuidZero:
    xor eax, eax
    jmp .ret

.getgid:
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .getgidZero
    call procGet
    test rax, rax
    jz .getgidZero
    mov eax, [rax + PROC_GID]
    jmp .ret
.getgidZero:
    xor eax, eax
    jmp .ret

; setuid(rdi = uid): root can set any uid; another caller can only keep
; its current uid.
.setuid:
    mov r13, [r12 + REGS_RDI]
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .setuidSrch
    call procGet
    test rax, rax
    jz .setuidSrch
    mov ecx, [rax + PROC_UID]
    test ecx, ecx
    jz .setuidApply
    cmp r13d, ecx
    jne .setuidPerm
.setuidApply:
    mov [rax + PROC_UID], r13d
    xor eax, eax
    jmp .ret
.setuidPerm:
    mov rax, -EPERM
    jmp .ret
.setuidSrch:
    mov rax, -ESRCH
    jmp .ret

; setgid(rdi = gid): the same rules as setuid for the group id.
.setgid:
    mov r13, [r12 + REGS_RDI]
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .setgidSrch
    call procGet
    test rax, rax
    jz .setgidSrch
    mov ecx, [rax + PROC_GID]
    test ecx, ecx
    jz .setgidApply
    cmp r13d, ecx
    jne .setgidPerm
.setgidApply:
    mov [rax + PROC_GID], r13d
    xor eax, eax
    jmp .ret
.setgidPerm:
    mov rax, -EPERM
    jmp .ret
.setgidSrch:
    mov rax, -ESRCH
    jmp .ret

; sigaction(rdi = signal, rsi = user act pointer or 0, rdx = user old
; action pointer or 0): the action record holds the handler and the restorer
; address as two 64 bit words. Handler SIG_DFL is 0, SIG_IGN is 1 and any
; other value is a user function entered with the signal number in RDI and
; a pointer to the saved register frame in RSI. Returning from the handler
; enters the restorer, which calls sigreturn.
.sigaction:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov r14, [r12 + REGS_RDX]
    cmp rbx, 1
    jb .sigactionInval
    cmp rbx, 31
    ja .sigactionInval
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .sigactionSrch
    call procGet
    test rax, rax
    jz .sigactionSrch
    mov r15, rax
    sub rsp, 48
    mov rcx, rbx
    dec rcx
    mov rax, [r15 + PROC_SIGHAND + rcx * 8]
    mov rdx, [r15 + PROC_SIGREST + rcx * 8]
    mov [rsp + 16], rax
    mov [rsp + 24], rdx
    test r13, r13
    jz .sigactionOld
    cmp rbx, SIGKILL
    je .sigactionInvalPop
    mov rdi, rsp
    mov rsi, r13
    mov edx, 16
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    call userCopyFromUser
    test eax, eax
    jnz .sigactionFaultPop
    mov rax, [rsp]
    cmp rax, SIG_IGN
    jbe .sigactionSet
    cmp qword [rsp + 8], 0
    je .sigactionInvalPop
.sigactionSet:
    mov rax, [rsp]
    mov rdx, [rsp + 8]
    mov rcx, rbx
    dec rcx
    mov [r15 + PROC_SIGHAND + rcx * 8], rax
    mov [r15 + PROC_SIGREST + rcx * 8], rdx
.sigactionOld:
    test r14, r14
    jz .sigactionOk
    mov rax, [rsp + 16]
    mov rdx, [rsp + 24]
    mov [rsp], rax
    mov [rsp + 8], rdx
    mov rdi, r14
    mov rsi, rsp
    mov edx, 16
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    call userCopyToUser
    test eax, eax
    jnz .sigactionFaultPop
.sigactionOk:
    add rsp, 48
    xor eax, eax
    jmp .ret
.sigactionInvalPop:
    add rsp, 48
    mov rax, -EINVAL
    jmp .ret
.sigactionFaultPop:
    add rsp, 48
    mov rax, -EFAULT
    jmp .ret
.sigactionInval:
    mov rax, -EINVAL
    jmp .ret
.sigactionSrch:
    mov rax, -ESRCH
    jmp .ret

; sigmask(rdi = how 1 block, 2 unblock, 3 set, rsi = user set pointer or
; 0, rdx = user old set pointer or 0): changes the blocked signal mask and
; returns the previous mask through the old set pointer.
.sigmask:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    mov r14, [r12 + REGS_RDX]
    cmp rbx, 1
    jb .sigmaskInval
    cmp rbx, 3
    ja .sigmaskInval
    sub rsp, 32
    mov qword [rsp], 0
    test r13, r13
    jz .sigmaskNoRead
    mov rdi, rsp
    mov rsi, r13
    mov edx, 8
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    call userCopyFromUser
    test eax, eax
    jnz .sigmaskFaultPop
.sigmaskNoRead:
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .sigmaskSrchPop
    call procGet
    test rax, rax
    jz .sigmaskSrchPop
    mov r15, rax
    mov r9d, [r15 + PROC_SIGMASK]
    mov [rsp + 8], r9
    test r13, r13
    jz .sigmaskOut
    mov ecx, [rsp]
    and ecx, ~(1 << (SIGKILL - 1))
    cmp ebx, 1
    jne .sigmaskNotBlock
    or r9d, ecx
    jmp .sigmaskStore
.sigmaskNotBlock:
    cmp ebx, 2
    jne .sigmaskSetBind
    not ecx
    and r9d, ecx
    jmp .sigmaskStore
.sigmaskSetBind:
    mov r9d, ecx
.sigmaskStore:
    and r9d, ~(1 << (SIGKILL - 1))
    mov [r15 + PROC_SIGMASK], r9d
.sigmaskOut:
    test r14, r14
    jz .sigmaskOk
    mov rdi, r14
    lea rsi, [rsp + 8]
    mov edx, 8
    mov rax, [rel currentThread]
    mov rcx, [rax + THREAD_CR3]
    call userCopyToUser
    test eax, eax
    jnz .sigmaskFaultPop
.sigmaskOk:
    add rsp, 32
    xor eax, eax
    jmp .ret
.sigmaskFaultPop:
    add rsp, 32
    mov rax, -EFAULT
    jmp .ret
.sigmaskSrchPop:
    add rsp, 32
    mov rax, -ESRCH
    jmp .ret
.sigmaskInval:
    mov rax, -EINVAL
    jmp .ret

; sigreturn(): restores the register frame saved below the user stack
; pointer and the signal mask stored in the frame error word. The restored
; frame replaces the current saved frame, so execution resumes where the
; signal handler interrupted it.
.sigreturn:
    mov rax, [rel currentThread]
    test rax, rax
    jz .sigreturnBad
    mov rcx, [rax + THREAD_CR3]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .sigreturnBad
    mov rdi, r12
    mov rsi, [r12 + REGS_RSP]
    mov edx, 176
    call userCopyFromUser
    test eax, eax
    jnz .sigreturnFault
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    call procGet
    test rax, rax
    jz .sigreturnGo
    mov ecx, [r12 + REGS_ERROR]
    mov [rax + PROC_SIGMASK], ecx
.sigreturnGo:
    mov rax, [r12 + REGS_RAX]
    jmp .ret
.sigreturnFault:
    mov rax, -EFAULT
    jmp .ret
.sigreturnBad:
    mov rax, -ESRCH
    jmp .ret

; kill(rdi = pid, rsi = signal): records a pending signal for the target
; process. Signal 0 only checks existence and permission. Root or a process
; with the same uid may signal a target. Pending signals are delivered when
; the target returns from a system call.
.kill:
    mov rbx, [r12 + REGS_RDI]
    mov r13, [r12 + REGS_RSI]
    cmp r13, 32
    ja .killInval
    mov rax, [rel currentThread]
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .killSrch
    call procGet
    test rax, rax
    jz .killSrch
    mov r14, rax
    mov edi, ebx
    call procGet
    test rax, rax
    jz .killSrch
    mov r15, rax
    mov ecx, [r14 + PROC_UID]
    test ecx, ecx
    jz .killAllowed
    cmp ecx, [r15 + PROC_UID]
    jne .killPerm
.killAllowed:
    test r13, r13
    jz .killOk
    mov ecx, r13d
    dec ecx
    mov eax, 1
    shl eax, cl
    or [r15 + PROC_PENDING], eax
.killOk:
    xor eax, eax
    jmp .ret
.killInval:
    mov rax, -EINVAL
    jmp .ret
.killPerm:
    mov rax, -EPERM
    jmp .ret
.killSrch:
    mov rax, -ESRCH
    jmp .ret

.time:
    call rtcUnixTime
    jmp .ret

.ticks:
    mov rax, [rel timerTicks]
    jmp .ret

.ret:
    mov [r12 + REGS_RAX], rax
    mov rax, [rel currentThread]
    test rax, rax
    jz .retDone
    mov edi, [rax + THREAD_PROC]
    test edi, edi
    jz .retDone
    mov r13d, edi
    call procGet
    test rax, rax
    jz .retDone
    mov r14, rax
.deliverLoop:
    mov ecx, [r14 + PROC_PENDING]
    mov edx, [r14 + PROC_SIGMASK]
    not edx
    and ecx, edx
    and ecx, 0x7FFFFFFF
    test ecx, ecx
    jz .retDone
    bsf edx, ecx
    mov r15d, edx
    inc r15d
    btr dword [r14 + PROC_PENDING], edx
    cmp r15d, SIGKILL
    je .deliverKill
    mov ecx, r15d
    dec ecx
    mov rax, [r14 + PROC_SIGHAND + rcx * 8]
    cmp rax, SIG_IGN
    je .deliverLoop
    test rax, rax
    jz .deliverKill
    mov rbx, rax
    mov r8, [r14 + PROC_SIGREST + rcx * 8]
    mov rdi, r14
    mov rsi, r12
    mov edx, r15d
    mov rcx, rbx
    call procDeliverSignal
    test eax, eax
    jz .retDone
.deliverKill:
    mov edi, r13d
    mov esi, r15d
    call procSignal
    xor edi, edi
    call threadExit
.retDone:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
