; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Ring 3 demo program, linked as an ELF64 executable at USER_BASE.
; Exercises system calls: write, getpid, getticks, hwid denial, pipe
; create, pipe write, pipe read, pipe close, bad buffer rejection, yield,
; sleep, a long ring 3 loop and exit.

%include "userspace.inc"
%include "errno.inc"
%include "libxkd.inc"

extern errno
extern write
extern read
extern open
extern close
extern getpid
extern fork
extern waitpid
extern _exit
extern pipe
extern dup2
extern kill
extern sigaction
extern sigprocmask
extern strlen
extern strcmp
extern strcpy
extern strncpy
extern strcat
extern strchr
extern memcpy
extern memset
extern memcmp
extern memmove
extern unlink
extern stat
extern getppid
extern setsid
extern getsid
extern setpgid
extern getpgid
extern getuid
extern getgid
extern setuid
extern setgid
extern chmod
extern chown
extern rename
extern dup
extern uname
extern time
extern sched_yield
extern brk
extern sbrk
extern execve
extern sleep
extern malloc
extern free
extern calloc
extern realloc
extern opendir
extern readdir
extern closedir
extern snprintf
extern sprintf
extern printf
extern puts
extern putchar
extern pkgSelfTest

bits 64
default rel
global start

section .text

sigHandler:
    mov [rel sigReceived], rdi
    ret
faultSigHandler:
    mov [rel sigFaultSig], rdi
    lea rcx, [rel faultRecover]
    mov [rsi + 136], rcx
    ret
faultRecover:
    cmp qword [rel sigFaultSig], 11
    jne .faultHandlerBad
    mov edi, 61
    mov eax, SYS_EXIT
    int 0x80
.faultHandlerBad:
    mov edi, 62
    mov eax, SYS_EXIT
    int 0x80
sigRestorer:
    mov eax, SYS_SIGRETURN
    int 0x80
    jmp sigRestorer

start:
    lea rdi, [rel msgHello]
    mov esi, msgHelloEnd - msgHello
    mov eax, SYS_WRITE
    int 0x80

    ; Unknown system calls report ENOSYS as a negative error number.
    mov eax, 0x7FFF
    int 0x80
    cmp rax, -ENOSYS
    jne .failErrno

    ; Standard descriptors: descriptor 1 writes to the console, descriptor
    ; 0 reads end of file, wrong directions fail and lseek is rejected.
    mov edi, 1
    lea rsi, [rel msgStdout]
    mov edx, msgStdoutEnd - msgStdout
    mov eax, SYS_WRITE_FD
    int 0x80
    cmp rax, msgStdoutEnd - msgStdout
    jne .failStdFd
    xor edi, edi
    lea rsi, [rel stdBuf]
    mov edx, 4
    mov eax, SYS_READ
    int 0x80
    test rax, rax
    jnz .failStdFd
    xor edi, edi
    lea rsi, [rel msgStdout]
    mov edx, 1
    mov eax, SYS_WRITE_FD
    int 0x80
    cmp rax, -EBADF
    jne .failStdFd
    mov edi, 1
    lea rsi, [rel stdBuf]
    mov edx, 4
    mov eax, SYS_READ
    int 0x80
    cmp rax, -EBADF
    jne .failStdFd
    mov edi, 1
    xor esi, esi
    mov eax, SYS_SEEK
    int 0x80
    cmp rax, -ESPIPE
    jne .failStdFd

    ; uname returns the six POSIX fields.
    lea rdi, [rel unameBuf]
    mov eax, SYS_UNAME
    int 0x80
    test rax, rax
    jnz .failSys
    cmp byte [rel unameBuf], 'X'
    jne .failSys
    cmp byte [rel unameBuf + 65], 'x'
    jne .failSys
    cmp byte [rel unameBuf + 4 * 65], 'x'
    jne .failSys
    cmp byte [rel unameBuf + 4 * 65 + 5], '4'
    jne .failSys

    ; getppid returns the parent pid, zero for a top level process.
    xor edi, edi
    mov eax, SYS_GETPPID
    int 0x80
    test rax, rax
    jnz .failSys

    ; Session ids start at the process pid, setsid keeps it, and fork
    ; inherits it.
    mov eax, SYS_GETPID
    int 0x80
    mov r12, rax
    xor edi, edi
    mov eax, SYS_GETSID
    int 0x80
    cmp rax, r12
    jne .failSys
    mov eax, SYS_SETSID
    int 0x80
    cmp rax, r12
    jne .failSys
    xor edi, edi
    mov eax, SYS_GETSID
    int 0x80
    cmp rax, r12
    jne .failSys
    mov eax, SYS_FORK
    int 0x80
    test rax, rax
    js .failSys
    jnz .sidParent
    xor edi, edi
    mov eax, SYS_GETSID
    int 0x80
    cmp rax, r12
    jne .sidChildBad
    xor edi, edi
    mov eax, SYS_EXIT
    int 0x80
.sidChildBad:
    mov edi, 47
    mov eax, SYS_EXIT
    int 0x80
.sidParent:
    mov rdi, rax
    mov eax, SYS_WAIT
    int 0x80
    test rax, rax
    jnz .failSys

    ; Working directory: getcwd, chdir, relative and absolute paths.
    lea rdi, [rel cwdBuf]
    mov esi, 64
    mov eax, SYS_GETCWD
    int 0x80
    cmp rax, 1
    jne .failSys
    cmp byte [rel cwdBuf], '/'
    jne .failSys
    lea rdi, [rel wdDirName]
    mov esi, wdDirNameEnd - wdDirName
    mov eax, SYS_MKDIR
    int 0x80
    test rax, rax
    jnz .failSys
    lea rdi, [rel wdDirName]
    mov esi, wdDirNameEnd - wdDirName
    mov eax, SYS_CHDIR
    int 0x80
    test rax, rax
    jnz .failSys
    lea rdi, [rel cwdBuf]
    mov esi, 64
    mov eax, SYS_GETCWD
    int 0x80
    cmp rax, 5
    jne .failSys
    cmp byte [rel cwdBuf], '/'
    jne .failSys
    cmp byte [rel cwdBuf + 1], 'w'
    jne .failSys
    cmp byte [rel cwdBuf + 4], 'r'
    jne .failSys
    cmp byte [rel cwdBuf + 5], 0
    jne .failSys
    ; Create a file with a relative path inside the new directory.
    lea rdi, [rel wdFileRel]
    mov esi, wdFileRelEnd - wdFileRel
    mov edx, 1 | 2 | 0x100
    mov eax, SYS_OPEN
    int 0x80
    test rax, rax
    js .failSys
    mov r13, rax
    mov rdi, r13
    lea rsi, [rel wdData]
    mov edx, wdDataEnd - wdData
    mov eax, SYS_WRITE_FD
    int 0x80
    cmp rax, wdDataEnd - wdData
    jne .failSys
    mov rdi, r13
    mov eax, SYS_CLOSE
    int 0x80
    ; The same file is reachable through an absolute path.
    lea rdi, [rel wdFileAbs]
    mov esi, wdFileAbsEnd - wdFileAbs
    xor edx, edx
    mov eax, SYS_OPEN
    int 0x80
    test rax, rax
    js .failSys
    mov r13, rax
    mov rdi, r13
    lea rsi, [rel fileBuf]
    mov edx, 8
    mov eax, SYS_READ
    int 0x80
    cmp rax, wdDataEnd - wdData
    jne .failSys
    mov rdi, r13
    mov eax, SYS_CLOSE
    int 0x80
    ; chdir rejects a file and a missing path.
    lea rdi, [rel wdFileRel]
    mov esi, wdFileRelEnd - wdFileRel
    mov eax, SYS_CHDIR
    int 0x80
    cmp rax, -ENOTDIR
    jne .failSys
    lea rdi, [rel wdMissing]
    mov esi, wdMissingEnd - wdMissing
    mov eax, SYS_CHDIR
    int 0x80
    cmp rax, -ENOENT
    jne .failSys
    ; Return to root and remove the test tree with absolute paths.
    lea rdi, [rel wdRoot]
    mov esi, 1
    mov eax, SYS_CHDIR
    int 0x80
    test rax, rax
    jnz .failSys
    lea rdi, [rel cwdBuf]
    mov esi, 64
    mov eax, SYS_GETCWD
    int 0x80
    cmp rax, 1
    jne .failSys
    lea rdi, [rel wdFileAbs]
    mov esi, wdFileAbsEnd - wdFileAbs
    mov eax, SYS_UNLINK
    int 0x80
    test rax, rax
    jnz .failSys
    lea rdi, [rel wdDirAbs]
    mov esi, wdDirAbsEnd - wdDirAbs
    mov eax, SYS_UNLINK
    int 0x80
    test rax, rax
    jnz .failSys

    ; Permissions and ownership: creation mode from umask, chmod, chown,
    ; setuid and access checks for a non-root process.
    lea rdi, [rel permName]
    mov esi, permNameEnd - permName
    mov edx, 1 | 2
    mov eax, SYS_OPEN
    int 0x80
    test rax, rax
    js .failPerm
    mov rdi, rax
    mov eax, SYS_CLOSE
    int 0x80
    lea rdi, [rel permName]
    mov esi, permNameEnd - permName
    lea rdx, [rel statBuf]
    mov eax, SYS_STAT
    int 0x80
    test rax, rax
    jnz .failPerm
    cmp dword [rel statBuf + 8], 0x1A4
    jne .failPerm
    cmp dword [rel statBuf + 12], 0
    jne .failPerm
    lea rdi, [rel permName]
    mov esi, permNameEnd - permName
    mov edx, 0x180
    mov eax, SYS_CHMOD
    int 0x80
    test rax, rax
    jnz .failPerm
    lea rdi, [rel permName]
    mov esi, permNameEnd - permName
    lea rdx, [rel statBuf]
    mov eax, SYS_STAT
    int 0x80
    test rax, rax
    jnz .failPerm
    cmp dword [rel statBuf + 8], 0x180
    jne .failPerm
    mov edi, 0x3F
    mov eax, SYS_UMASK
    int 0x80
    cmp rax, 0x12
    jne .failPerm
    lea rdi, [rel umaskName]
    mov esi, umaskNameEnd - umaskName
    mov edx, 1 | 2
    mov eax, SYS_OPEN
    int 0x80
    test rax, rax
    js .failPerm
    mov rdi, rax
    mov eax, SYS_CLOSE
    int 0x80
    lea rdi, [rel umaskName]
    mov esi, umaskNameEnd - umaskName
    lea rdx, [rel statBuf]
    mov eax, SYS_STAT
    int 0x80
    test rax, rax
    jnz .failPerm
    cmp dword [rel statBuf + 8], 0x180
    jne .failPerm
    mov edi, 0x12
    mov eax, SYS_UMASK
    int 0x80
    cmp rax, 0x3F
    jne .failPerm
    lea rdi, [rel umaskName]
    mov esi, umaskNameEnd - umaskName
    mov eax, SYS_UNLINK
    int 0x80
    test rax, rax
    jnz .failPerm
    ; A non-root child may not read or change a root owned 0600 file.
    mov eax, SYS_FORK
    int 0x80
    test rax, rax
    js .failPerm
    jnz .permDenyParent
    mov edi, 1000
    mov eax, SYS_SETGID
    int 0x80
    test rax, rax
    jnz .permDenyChildBad
    mov edi, 1000
    mov eax, SYS_SETUID
    int 0x80
    test rax, rax
    jnz .permDenyChildBad
    mov eax, SYS_GETUID
    int 0x80
    cmp rax, 1000
    jne .permDenyChildBad
    mov eax, SYS_GETGID
    int 0x80
    cmp rax, 1000
    jne .permDenyChildBad
    lea rdi, [rel permName]
    mov esi, permNameEnd - permName
    xor edx, edx
    mov eax, SYS_OPEN
    int 0x80
    cmp rax, -EACCES
    jne .permDenyChildBad
    lea rdi, [rel permName]
    mov esi, permNameEnd - permName
    mov edx, 0x1A4
    mov eax, SYS_CHMOD
    int 0x80
    cmp rax, -EPERM
    jne .permDenyChildBad
    mov edi, 0
    mov eax, SYS_SETUID
    int 0x80
    cmp rax, -EPERM
    jne .permDenyChildBad
    mov edi, 48
    mov eax, SYS_EXIT
    int 0x80
.permDenyChildBad:
    mov edi, 49
    mov eax, SYS_EXIT
    int 0x80
.permDenyParent:
    mov rdi, rax
    mov eax, SYS_WAIT
    int 0x80
    cmp rax, 48 << 8
    jne .failPerm
    ; chown to uid and gid 1000 passes ownership and access to the child.
    lea rdi, [rel permName]
    mov esi, permNameEnd - permName
    mov edx, 1000
    mov ecx, 1000
    mov eax, SYS_CHOWN
    int 0x80
    test rax, rax
    jnz .failPerm
    lea rdi, [rel permName]
    mov esi, permNameEnd - permName
    lea rdx, [rel statBuf]
    mov eax, SYS_STAT
    int 0x80
    test rax, rax
    jnz .failPerm
    cmp dword [rel statBuf + 12], 1000
    jne .failPerm
    cmp dword [rel statBuf + 16], 1000
    jne .failPerm
    mov eax, SYS_FORK
    int 0x80
    test rax, rax
    js .failPerm
    jnz .permAllowParent
    mov edi, 1000
    mov eax, SYS_SETGID
    int 0x80
    test rax, rax
    jnz .permAllowChildBad
    mov edi, 1000
    mov eax, SYS_SETUID
    int 0x80
    test rax, rax
    jnz .permAllowChildBad
    lea rdi, [rel permName]
    mov esi, permNameEnd - permName
    xor edx, edx
    mov eax, SYS_OPEN
    int 0x80
    test rax, rax
    js .permAllowChildBad
    mov rdi, rax
    mov eax, SYS_CLOSE
    int 0x80
    lea rdi, [rel permName]
    mov esi, permNameEnd - permName
    mov edx, 0x1A4
    mov eax, SYS_CHMOD
    int 0x80
    test rax, rax
    jnz .permAllowChildBad
    mov edi, 50
    mov eax, SYS_EXIT
    int 0x80
.permAllowChildBad:
    mov edi, 51
    mov eax, SYS_EXIT
    int 0x80
.permAllowParent:
    mov rdi, rax
    mov eax, SYS_WAIT
    int 0x80
    cmp rax, 50 << 8
    jne .failPerm
    lea rdi, [rel permName]
    mov esi, permNameEnd - permName
    mov eax, SYS_UNLINK
    int 0x80
    test rax, rax
    jnz .failPerm

    ; Signals: existence check, SIGKILL delivery and wait status, invalid
    ; signal number and permission check for another uid.
    mov eax, SYS_FORK
    int 0x80
    test rax, rax
    js .failSig
    jnz .sigParent
.sigChildLoop:
    mov eax, SYS_YIELD
    int 0x80
    jmp .sigChildLoop
.sigParent:
    mov r12, rax
    mov rdi, r12
    xor esi, esi
    mov eax, SYS_KILL
    int 0x80
    test rax, rax
    jnz .failSig
    mov rdi, r12
    mov esi, 99
    mov eax, SYS_KILL
    int 0x80
    cmp rax, -EINVAL
    jne .failSig
    mov rdi, 0x12345
    xor esi, esi
    mov eax, SYS_KILL
    int 0x80
    cmp rax, -ESRCH
    jne .failSig
    mov rdi, r12
    mov esi, 9
    mov eax, SYS_KILL
    int 0x80
    test rax, rax
    jnz .failSig
    mov rdi, r12
    mov eax, SYS_WAIT
    int 0x80
    cmp rax, 9
    jne .failSig
    mov eax, SYS_GETPID
    int 0x80
    mov r12, rax
    mov eax, SYS_FORK
    int 0x80
    test rax, rax
    js .failSig
    jnz .sigPermParent
    mov edi, 1000
    mov eax, SYS_SETUID
    int 0x80
    test rax, rax
    jnz .sigPermChildBad
    mov rdi, r12
    xor esi, esi
    mov eax, SYS_KILL
    int 0x80
    cmp rax, -EPERM
    jne .sigPermChildBad
    mov edi, 52
    mov eax, SYS_EXIT
    int 0x80
.sigPermChildBad:
    mov edi, 53
    mov eax, SYS_EXIT
    int 0x80
.sigPermParent:
    mov rdi, rax
    mov eax, SYS_WAIT
    int 0x80
    cmp rax, 52 << 8
    jne .failSig

    mov eax, SYS_GETPID
    int 0x80
    test rax, rax
    jz .failPid

    mov eax, SYS_GETTICKS
    int 0x80
    test rax, rax
    jz .failTicks

    ; The wall clock returns a time between 2023 and 2100.
    mov eax, SYS_TIME
    int 0x80
    mov rcx, 1700000000
    cmp rax, rcx
    jb .failTime
    mov rcx, 4102444800
    cmp rax, rcx
    jae .failTime

    mov eax, SYS_HWID
    int 0x80
    cmp rax, -EPERM
    jne .failHwid

    ; Capabilities start empty, cannot be raised and are inherited by fork.
    mov rdi, -1
    mov eax, SYS_CAPS
    int 0x80
    test rax, rax
    jnz .failCaps
    mov rdi, 0x3F
    mov eax, SYS_CAPS
    int 0x80
    test rax, rax
    jnz .failCaps
    mov eax, SYS_HWID
    int 0x80
    cmp rax, -EPERM
    jne .failCaps
    mov eax, SYS_FORK
    int 0x80
    test rax, rax
    js .failCaps
    jnz .capsParent
    mov rdi, -1
    mov eax, SYS_CAPS
    int 0x80
    test rax, rax
    jnz .capsChildBad
    mov edi, 30
    mov eax, SYS_EXIT
    int 0x80
.capsChildBad:
    mov edi, 31
    mov eax, SYS_EXIT
    int 0x80
.capsParent:
    mov rdi, rax

    mov eax, SYS_WAIT
    int 0x80
    cmp rax, 30 << 8
    jne .failCaps

    mov eax, SYS_PIPE
    int 0x80
    test rax, rax
    js .failPipe
    mov r15, rax

    mov rdi, r15
    lea rsi, [rel msgPipe]
    mov edx, msgPipeEnd - msgPipe
    mov eax, SYS_PIPE_WRITE
    int 0x80
    cmp rax, msgPipeEnd - msgPipe
    jne .failPipe

    lea rdi, [rel pipeBuf]
    mov ecx, 32
    xor eax, eax
    rep stosb

    mov rdi, r15
    lea rsi, [rel pipeBuf]
    mov edx, 32
    mov eax, SYS_PIPE_READ
    int 0x80
    cmp rax, msgPipeEnd - msgPipe
    jne .failPipe

    lea rsi, [rel msgPipe]
    lea rdi, [rel pipeBuf]
    mov ecx, msgPipeEnd - msgPipe
.cmpLoop:
    mov al, [rsi]
    cmp al, [rdi]
    jne .failPipe
    inc rsi
    inc rdi
    dec ecx
    jnz .cmpLoop

    ; Close the pipe. Writes then fail and reads return 0.
    mov rdi, r15
    mov eax, SYS_PIPE_CLOSE
    int 0x80
    test rax, rax
    jnz .failClose

    mov rdi, r15
    lea rsi, [rel msgPipe]
    mov edx, msgPipeEnd - msgPipe
    mov eax, SYS_PIPE_WRITE
    int 0x80
    cmp rax, -EBADF
    jne .failClose

    mov rdi, r15
    lea rsi, [rel pipeBuf]
    mov edx, 32
    mov eax, SYS_PIPE_READ
    int 0x80
    test rax, rax
    jnz .failClose

    ; A forked child cannot use a pipe that belongs to the parent.
    mov eax, SYS_PIPE
    int 0x80
    test rax, rax
    js .failPipeOwner
    mov r15, rax
    mov eax, SYS_FORK
    int 0x80
    test rax, rax
    js .failPipeOwner
    jnz .pipeOwnerParent
    mov rdi, r15
    lea rsi, [rel msgPipe]
    mov edx, msgPipeEnd - msgPipe
    mov eax, SYS_PIPE_WRITE
    int 0x80
    cmp rax, -EBADF
    jne .pipeOwnerChildBad
    mov rdi, r15
    lea rsi, [rel pipeBuf]
    mov edx, 32
    mov eax, SYS_PIPE_READ
    int 0x80
    cmp rax, -EBADF
    jne .pipeOwnerChildBad
    mov edi, 32
    mov eax, SYS_EXIT
    int 0x80
.pipeOwnerChildBad:
    mov edi, 33
    mov eax, SYS_EXIT
    int 0x80
.pipeOwnerParent:
    mov rdi, rax
    mov eax, SYS_WAIT
    int 0x80
    cmp rax, 32 << 8
    jne .failPipeOwner
    ; The parent can still use its own pipe.
    mov rdi, r15
    lea rsi, [rel msgPipe]
    mov edx, msgPipeEnd - msgPipe
    mov eax, SYS_PIPE_WRITE
    int 0x80
    cmp rax, msgPipeEnd - msgPipe
    jne .failPipeOwner
    mov rdi, r15
    lea rsi, [rel pipeBuf]
    mov edx, 32
    mov eax, SYS_PIPE_READ
    int 0x80
    cmp rax, msgPipeEnd - msgPipe
    jne .failPipeOwner
    mov rdi, r15
    mov eax, SYS_PIPE_CLOSE
    int 0x80
    test rax, rax
    jnz .failPipeOwner

    ; POSIX pipe descriptors: pipe2 installs read and write ends and the
    ; descriptor calls move data, report EOF, reject lseek and write EPIPE.
    lea rdi, [rel pipePair]
    mov eax, SYS_PIPE2
    int 0x80
    test rax, rax
    jnz .failPipe2
    mov r12d, [rel pipePair]
    mov r13d, [rel pipePair + 4]
    mov edi, r13d
    lea rsi, [rel msgPipe]
    mov edx, msgPipeEnd - msgPipe
    mov eax, SYS_WRITE_FD
    int 0x80
    cmp rax, msgPipeEnd - msgPipe
    jne .failPipe2
    mov edi, r12d
    lea rsi, [rel pipeBuf]
    mov edx, 32
    mov eax, SYS_READ
    int 0x80
    cmp rax, msgPipeEnd - msgPipe
    jne .failPipe2
    lea rsi, [rel msgPipe]
    lea rdi, [rel pipeBuf]
    mov ecx, msgPipeEnd - msgPipe
.pipe2Cmp:
    mov al, [rsi]
    cmp al, [rdi]
    jne .failPipe2
    inc rsi
    inc rdi
    dec ecx
    jnz .pipe2Cmp
    ; Closing the write end turns an empty read into end of file.
    mov edi, r13d
    mov eax, SYS_CLOSE
    int 0x80
    test rax, rax
    jnz .failPipe2
    mov edi, r12d
    lea rsi, [rel pipeBuf]
    mov edx, 32
    mov eax, SYS_READ
    int 0x80
    test rax, rax
    jnz .failPipe2
    mov edi, r12d
    xor esi, esi
    mov eax, SYS_SEEK
    int 0x80
    cmp rax, -ESPIPE
    jne .failPipe2
    mov edi, r12d
    mov eax, SYS_CLOSE
    int 0x80
    test rax, rax
    jnz .failPipe2
    ; A write with no reader left fails with EPIPE.
    lea rdi, [rel pipePair]
    mov eax, SYS_PIPE2
    int 0x80
    test rax, rax
    jnz .failPipe2
    mov r12d, [rel pipePair]
    mov r13d, [rel pipePair + 4]
    mov edi, r12d
    mov eax, SYS_CLOSE
    int 0x80
    mov edi, r13d
    lea rsi, [rel msgPipe]
    mov edx, msgPipeEnd - msgPipe
    mov eax, SYS_WRITE_FD
    int 0x80
    cmp rax, -EPIPE
    jne .failPipe2
    mov edi, r13d
    mov eax, SYS_CLOSE
    int 0x80
    ; A forked child inherits both ends and sees EOF after the parent closes
    ; its write end.
    lea rdi, [rel pipePair]
    mov eax, SYS_PIPE2
    int 0x80
    test rax, rax
    jnz .failPipe2
    mov r12d, [rel pipePair]
    mov r13d, [rel pipePair + 4]
    mov edi, r13d
    lea rsi, [rel msgPipe]
    mov edx, msgPipeEnd - msgPipe
    mov eax, SYS_WRITE_FD
    int 0x80
    cmp rax, msgPipeEnd - msgPipe
    jne .failPipe2
    mov eax, SYS_FORK
    int 0x80
    test rax, rax
    js .failPipe2
    jnz .pipeForkParent
    mov edi, r13d
    mov eax, SYS_CLOSE
    int 0x80
    mov edi, r12d
    lea rsi, [rel pipeBuf]
    mov edx, 32
    mov eax, SYS_READ
    int 0x80
    cmp rax, msgPipeEnd - msgPipe
    jne .pipeForkChildBad
    mov edi, r12d
    lea rsi, [rel pipeBuf]
    mov edx, 32
    mov eax, SYS_READ
    int 0x80
    test rax, rax
    jnz .pipeForkChildBad
    mov edi, r12d
    mov eax, SYS_CLOSE
    int 0x80
    mov edi, 45
    mov eax, SYS_EXIT
    int 0x80
.pipeForkChildBad:
    mov edi, 46
    mov eax, SYS_EXIT
    int 0x80
.pipeForkParent:
    mov r14, rax
    mov edi, r13d
    mov eax, SYS_CLOSE
    int 0x80
    mov rdi, r14
    mov eax, SYS_WAIT
    int 0x80
    cmp rax, 45 << 8
    jne .failPipe2
    mov edi, r12d
    mov eax, SYS_CLOSE
    int 0x80
    test rax, rax
    jnz .failPipe2

    ; A buffer inside the region but on an unmapped page must fail cleanly.
    mov rdi, USER_BASE + 0x1F000
    mov esi, 8
    mov eax, SYS_WRITE
    int 0x80
    cmp rax, -EFAULT
    jne .failCopy

    ; Demand paging: brk sets the heap break and faults inside the range
    ; map zeroed pages. A fault above the break kills the process.
    xor edi, edi
    mov eax, SYS_BRK
    int 0x80
    mov rcx, USER_HEAP_BASE
    cmp rax, rcx
    jne .failDemand
    mov rdi, USER_HEAP_BASE + 0x3123
    mov eax, SYS_BRK
    int 0x80
    mov rcx, USER_HEAP_BASE + 0x3123
    cmp rax, rcx
    jne .failDemand
    mov rdi, USER_BASE + 0x1000
    mov eax, SYS_BRK
    int 0x80
    cmp rax, -ENOMEM
    jne .failDemand
    mov rdi, USER_HEAP_MAX + 16
    mov eax, SYS_BRK
    int 0x80
    cmp rax, -ENOMEM
    jne .failDemand
    xor edi, edi
    mov eax, SYS_BRK
    int 0x80
    mov rcx, USER_HEAP_BASE + 0x3123
    cmp rax, rcx
    jne .failDemand
    mov rbx, USER_HEAP_BASE
    mov rax, [rbx + 0xFF8]
    test rax, rax
    jnz .failDemand
    mov rax, 0x1122334455667788
    mov [rbx], rax
    cmp [rbx], rax
    jne .failDemand
    mov rax, 0xA1B2C3D4E5F60718
    mov [rbx + 0xFF8], rax
    cmp [rbx + 0xFF8], rax
    jne .failDemand
    mov rax, 0x0102030405060708
    mov [rbx + 0x311B], rax
    cmp [rbx + 0x311B], rax
    jne .failDemand
    ; A forked child gets a private copy and faults a fresh zero page.
    mov eax, SYS_FORK
    int 0x80
    test rax, rax
    js .failDemand
    jnz .demandParent
    mov rax, 0x5A
    mov [rbx + 0x2000], rax
    cmp [rbx + 0x2000], rax
    jne .demandChildBad
    mov edi, 30
    mov eax, SYS_EXIT
    int 0x80
.demandChildBad:
    mov edi, 31
    mov eax, SYS_EXIT
    int 0x80
.demandParent:
    mov rdi, rax
    mov eax, SYS_WAIT
    int 0x80
    cmp rax, 30 << 8
    jne .failDemand
    mov rax, [rbx + 0x2000]
    test rax, rax
    jnz .failDemand
    ; A child fault above the break dies with status 128 + 14.
    mov eax, SYS_FORK
    int 0x80
    test rax, rax
    js .failDemand
    jnz .demandAboveParent
    mov rax, [rbx + 0x4000]
    mov edi, 32
    jmp .exit
.demandAboveParent:
    mov rdi, rax
    mov eax, SYS_WAIT
    int 0x80
    cmp rax, 11
    jne .failDemand

    ; Stack growth: pages below the initial stack page fault in on demand
    ; down to the guard page. The guard page still kills the process.
    mov rbx, USER_STACK_GROW_MIN + 0xFF8
    mov rax, 0xCAFEBABE12345678
    mov [rbx], rax
    cmp [rbx], rax
    jne .failStack
    mov rbx, USER_STACK_BASE - 8
    mov rax, 0x8877665544332211
    mov [rbx], rax
    cmp [rbx], rax
    jne .failStack
    mov eax, SYS_FORK
    int 0x80
    test rax, rax
    js .failStack
    jnz .stackGuardParent
    mov rbx, USER_HEAP_MAX + 0xFF8
    mov rax, [rbx]
    mov edi, 33
    jmp .exit
.stackGuardParent:
    mov rdi, rax
    mov eax, SYS_WAIT
    int 0x80
    cmp rax, 11
    jne .failStack

    ; Ramfs: create and truncate a file, write it, close, reopen and read.
    lea rdi, [rel fileName]
    mov esi, fileNameEnd - fileName
    mov edx, 1 | 2 | 0x100
    mov eax, SYS_OPEN
    int 0x80
    test rax, rax
    js .failFile
    mov r15, rax
    mov rdi, r15
    lea rsi, [rel fileData]
    mov edx, fileDataEnd - fileData
    mov eax, SYS_WRITE_FD
    int 0x80
    cmp rax, fileDataEnd - fileData
    jne .failFile
    mov rdi, r15
    mov eax, SYS_CLOSE
    int 0x80
    test rax, rax
    jnz .failFile
    lea rdi, [rel fileName]
    mov esi, fileNameEnd - fileName
    xor edx, edx
    mov eax, SYS_OPEN
    int 0x80
    test rax, rax
    js .failFile
    mov r15, rax
    lea rdi, [rel fileBuf]
    mov ecx, 32
    xor eax, eax
    rep stosb
    mov rdi, r15
    lea rsi, [rel fileBuf]
    mov edx, 32
    mov eax, SYS_READ
    int 0x80
    cmp rax, fileDataEnd - fileData
    jne .failFile
    lea rsi, [rel fileData]
    lea rdi, [rel fileBuf]
    mov ecx, fileDataEnd - fileData
.fileCmp:
    mov al, [rsi]
    cmp al, [rdi]
    jne .failFile
    inc rsi
    inc rdi
    dec ecx
    jnz .fileCmp
    mov rdi, r15
    mov eax, SYS_CLOSE
    int 0x80
    test rax, rax
    jnz .failFile

    ; stat and lseek on a ramfs file.
    lea rdi, [rel fileName]
    mov esi, fileNameEnd - fileName
    lea rdx, [rel statBuf]
    mov eax, SYS_STAT
    int 0x80
    test rax, rax
    jnz .failStat
    cmp dword [rel statBuf], 0
    jne .failStat
    cmp dword [rel statBuf + 4], fileDataEnd - fileData
    jne .failStat
    lea rdi, [rel ghostName]
    mov esi, ghostNameEnd - ghostName
    lea rdx, [rel statBuf]
    mov eax, SYS_STAT
    int 0x80
    cmp rax, -ENOENT
    jne .failStat
    lea rdi, [rel fileName]
    mov esi, fileNameEnd - fileName
    xor edx, edx
    mov eax, SYS_OPEN
    int 0x80
    test rax, rax
    js .failStat
    mov r15, rax
    mov rdi, r15
    mov esi, 6
    mov eax, SYS_SEEK
    int 0x80
    cmp rax, 6
    jne .failStat
    mov rdi, r15
    lea rsi, [rel fileBuf]
    mov edx, 5
    mov eax, SYS_READ
    int 0x80
    cmp rax, 5
    jne .failStat
    lea rsi, [rel seekData]
    lea rdi, [rel fileBuf]
    mov ecx, 5
.seekCmp:
    mov al, [rsi]
    cmp al, [rdi]
    jne .failStat
    inc rsi
    inc rdi
    dec ecx
    jnz .seekCmp
    mov rdi, r15
    mov esi, 9000
    mov eax, SYS_SEEK
    int 0x80
    cmp rax, -EINVAL
    jne .failStat
    mov rdi, r15
    mov eax, SYS_CLOSE
    int 0x80

    ; Directories: mkdir, a file inside, missing parent reject, unlink.
    lea rdi, [rel dirName]
    mov esi, dirNameEnd - dirName
    mov eax, SYS_MKDIR
    int 0x80
    test rax, rax
    jnz .failDir
    lea rdi, [rel dirName]
    mov esi, dirNameEnd - dirName
    mov eax, SYS_MKDIR
    int 0x80
    cmp rax, -EEXIST
    jne .failDir
    ; Opening a directory is rejected.
    lea rdi, [rel dirName]
    mov esi, dirNameEnd - dirName
    xor edx, edx
    mov eax, SYS_OPEN
    int 0x80
    cmp rax, -EISDIR
    jne .failDir
    lea rdi, [rel nestedName]
    mov esi, nestedNameEnd - nestedName
    mov edx, 1 | 0x100
    mov eax, SYS_OPEN
    int 0x80
    test rax, rax
    js .failDir
    mov r15, rax
    mov rdi, r15
    lea rsi, [rel nestedData]
    mov edx, nestedDataEnd - nestedData
    mov eax, SYS_WRITE_FD
    int 0x80
    cmp rax, nestedDataEnd - nestedData
    jne .failDir
    mov rdi, r15
    mov eax, SYS_CLOSE
    int 0x80
    test rax, rax
    jnz .failDir
    ; Unlink of a non-empty directory is rejected.
    lea rdi, [rel dirName]
    mov esi, dirNameEnd - dirName
    mov eax, SYS_UNLINK
    int 0x80
    cmp rax, -ENOTEMPTY
    jne .failDir
    ; A file inside a missing directory cannot be created.
    lea rdi, [rel missingParentName]
    mov esi, missingParentNameEnd - missingParentName
    mov edx, 1
    mov eax, SYS_OPEN
    int 0x80
    cmp rax, -ENOENT
    jne .failDir
    ; Unlink the file first, then the directory.
    lea rdi, [rel nestedName]
    mov esi, nestedNameEnd - nestedName
    mov eax, SYS_UNLINK
    int 0x80
    test rax, rax
    jnz .failDir
    lea rdi, [rel nestedName]
    mov esi, nestedNameEnd - nestedName
    xor edx, edx
    mov eax, SYS_OPEN
    int 0x80
    cmp rax, -ENOENT
    jne .failDir
    lea rdi, [rel dirName]
    mov esi, dirNameEnd - dirName
    mov eax, SYS_UNLINK
    int 0x80
    test rax, rax
    jnz .failDir

    ; Directory listing and rename from ring 3.
    lea rdi, [rel listDir]
    mov esi, listDirEnd - listDir
    mov eax, SYS_MKDIR
    int 0x80
    test rax, rax
    jnz .failList
    lea rdi, [rel listA]
    mov esi, listAEnd - listA
    mov edx, 1
    mov eax, SYS_OPEN
    int 0x80
    test rax, rax
    js .failList
    mov rdi, rax
    mov eax, SYS_CLOSE
    int 0x80
    lea rdi, [rel listB]
    mov esi, listBEnd - listB
    mov edx, 1
    mov eax, SYS_OPEN
    int 0x80
    test rax, rax
    js .failList
    mov rdi, rax
    mov eax, SYS_CLOSE
    int 0x80
    lea rdi, [rel listDir]
    mov esi, listDirEnd - listDir
    xor edx, edx
    lea rcx, [rel listBuf]
    mov r8d, 8
    mov eax, SYS_READDIR
    int 0x80
    cmp rax, 1
    jne .failList
    cmp byte [rel listBuf], 'a'
    jne .failList
    lea rdi, [rel listDir]
    mov esi, listDirEnd - listDir
    mov edx, 1
    lea rcx, [rel listBuf]
    mov r8d, 8
    mov eax, SYS_READDIR
    int 0x80
    cmp rax, 1
    jne .failList
    cmp byte [rel listBuf], 'b'
    jne .failList
    lea rdi, [rel listDir]
    mov esi, listDirEnd - listDir
    mov edx, 2
    lea rcx, [rel listBuf]
    mov r8d, 8
    mov eax, SYS_READDIR
    int 0x80
    test rax, rax
    jnz .failList
    ; Rename onto an existing name fails.
    lea rdi, [rel listA]
    mov esi, listAEnd - listA
    lea rdx, [rel listB]
    mov ecx, listBEnd - listB
    mov eax, SYS_RENAME
    int 0x80
    cmp rax, -EEXIST
    jne .failList
    ; Rename the directory: the child path follows.
    lea rdi, [rel listDir]
    mov esi, listDirEnd - listDir
    lea rdx, [rel listDirNew]
    mov ecx, listDirNewEnd - listDirNew
    mov eax, SYS_RENAME
    int 0x80
    test rax, rax
    jnz .failList
    lea rdi, [rel listA]
    mov esi, listAEnd - listA
    xor edx, edx
    mov eax, SYS_OPEN
    int 0x80
    cmp rax, -ENOENT
    jne .failList
    lea rdi, [rel listANew]
    mov esi, listANewEnd - listANew
    xor edx, edx
    mov eax, SYS_OPEN
    int 0x80
    test rax, rax
    js .failList
    mov rdi, rax
    mov eax, SYS_CLOSE
    int 0x80
    ; Rename a file inside the renamed directory.
    lea rdi, [rel listANew]
    mov esi, listANewEnd - listANew
    lea rdx, [rel listAC]
    mov ecx, listACEnd - listAC
    mov eax, SYS_RENAME
    int 0x80
    test rax, rax
    jnz .failList
    lea rdi, [rel listAC]
    mov esi, listACEnd - listAC
    mov edx, 1
    mov eax, SYS_OPEN
    int 0x80
    test rax, rax
    js .failList
    mov rdi, rax
    mov eax, SYS_CLOSE
    int 0x80
    ; Clean up the renamed directory.
    lea rdi, [rel listBNew]
    mov esi, listBNewEnd - listBNew
    mov eax, SYS_UNLINK
    int 0x80
    lea rdi, [rel listAC]
    mov esi, listACEnd - listAC
    mov eax, SYS_UNLINK
    int 0x80
    lea rdi, [rel listDirNew]
    mov esi, listDirNewEnd - listDirNew
    mov eax, SYS_UNLINK
    int 0x80

    ; A forked child inherits open file descriptors that share one offset.
    lea rdi, [rel fileName]
    mov esi, fileNameEnd - fileName
    xor edx, edx
    mov eax, SYS_OPEN
    int 0x80
    test rax, rax
    js .failInherit
    mov r15, rax
    mov eax, SYS_FORK
    int 0x80
    test rax, rax
    js .failInherit
    jnz .inheritParent
    mov rdi, r15
    lea rsi, [rel inheritBuf]
    mov edx, 4
    mov eax, SYS_READ
    int 0x80
    cmp rax, 4
    jne .inheritChildBad
    cmp byte [rel inheritBuf], 'h'
    jne .inheritChildBad
    cmp byte [rel inheritBuf + 3], 'l'
    jne .inheritChildBad
    mov edi, 42
    mov eax, SYS_EXIT
    int 0x80
.inheritChildBad:
    mov edi, 43
    mov eax, SYS_EXIT
    int 0x80
.inheritParent:
    mov rdi, rax
    mov eax, SYS_WAIT
    int 0x80
    cmp rax, 42 << 8
    jne .failInherit
    mov rdi, r15
    lea rsi, [rel inheritBuf]
    mov edx, 4
    mov eax, SYS_READ
    int 0x80
    cmp rax, 4
    jne .failInherit
    cmp byte [rel inheritBuf], 'o'
    jne .failInherit
    cmp byte [rel inheritBuf + 3], 'a'
    jne .failInherit
    mov rdi, r15
    mov eax, SYS_CLOSE
    int 0x80

    ; Process groups: a fork child inherits the parent group id.
    mov eax, SYS_GETPID
    int 0x80
    mov r15, rax
    mov eax, SYS_FORK
    int 0x80
    test rax, rax
    js .failGroups
    jnz .groupsParent
    xor edi, edi
    mov eax, SYS_GETPGID
    int 0x80
    cmp rax, r15
    jne .groupsChildBad
    xor edi, edi
    mov rsi, 0x7777
    mov eax, SYS_SETPGID
    int 0x80
    cmp rax, -EPERM
    jne .groupsChildBad
    xor edi, edi
    mov eax, SYS_EXIT
    int 0x80
.groupsChildBad:
    mov edi, 44
    mov eax, SYS_EXIT
    int 0x80
.groupsParent:
    mov rdi, rax
    mov eax, SYS_WAIT
    int 0x80
    test rax, rax
    jnz .failGroups
    mov rdi, r15
    mov eax, SYS_GETPGID
    int 0x80
    cmp rax, r15
    jne .failGroups
    xor edi, edi
    xor esi, esi
    mov eax, SYS_SETPGID
    int 0x80
    test rax, rax
    jnz .failGroups

    ; exec: a missing file fails and leaves the process alive.
    lea rdi, [rel badExecName]
    mov esi, badExecNameEnd - badExecName
    mov eax, SYS_EXEC
    int 0x80
    cmp rax, -ENOENT
    jne .failExec

    ; fork, exec exec.elf in the child and collect its exit status 33.
    mov eax, SYS_FORK
    int 0x80
    test rax, rax
    js .failExec
    jnz .execParent
    lea rdi, [rel execFileName]
    mov esi, execFileNameEnd - execFileName
    mov eax, SYS_EXEC
    int 0x80
    mov edi, 13
    mov eax, SYS_EXIT
    int 0x80
.execParent:
    mov rdi, rax
    mov eax, SYS_WAIT
    int 0x80
    cmp rax, 33 << 8
    jne .failExec

    ; execve passes argv and envp to the new image. Build the user
    ; argument blocks in the data page first.
    lea rdi, [rel execArgBlock]
    mov qword [rdi], 2
    lea rax, [rel execArgName]
    mov [rdi + 8], rax
    mov qword [rdi + 16], 8
    lea rax, [rel execArgExtra]
    mov [rdi + 24], rax
    mov qword [rdi + 32], 5
    lea rdi, [rel execEnvBlock]
    mov qword [rdi], 1
    lea rax, [rel execEnvLine]
    mov [rdi + 8], rax
    mov qword [rdi + 16], 5
    mov eax, SYS_FORK
    int 0x80
    test rax, rax
    js .failExecve
    jnz .execveParent
    lea rdi, [rel execFileName]
    mov esi, execFileNameEnd - execFileName
    lea rdx, [rel execArgBlock]
    lea rcx, [rel execEnvBlock]
    mov eax, SYS_EXECVE
    int 0x80
    mov edi, 14
    mov eax, SYS_EXIT
    int 0x80
.execveParent:
    mov rdi, rax
    mov eax, SYS_WAIT
    int 0x80
    cmp rax, 54 << 8
    jne .failExecve

    mov eax, SYS_YIELD
    int 0x80
    mov edi, 2
    mov eax, SYS_SLEEP
    int 0x80

    ; Long ring 3 loop with no system calls. Timer interrupts must still
    ; arrive so getticks advances while the thread stays in ring 3.
    mov eax, SYS_GETTICKS
    int 0x80
    mov r14, rax
    mov ecx, 50000000
.spin:
    dec rcx
    jnz .spin
    mov eax, SYS_GETTICKS
    int 0x80
    cmp rax, r14
    jbe .failTicks

    ; Fork. The child exits with status 7; the parent collects it with wait.
    mov eax, SYS_FORK
    int 0x80
    test rax, rax
    js .failFork
    jnz .parent
    mov edi, 7
    mov eax, SYS_EXIT
    int 0x80
.hangChild:
    jmp .hangChild
.parent:
    mov r14, rax
    mov rdi, r14
    mov eax, SYS_WAIT
    int 0x80
    cmp rax, 7 << 8
    jne .failWait

    ; A child that touches an unmapped page must die with status 128 + 14.
    mov eax, SYS_FORK
    int 0x80
    test rax, rax
    js .failFault
    jnz .faultParent
    mov rax, USER_BASE + 0x1F000
    mov rax, [rax]
    mov edi, 9
    jmp .exit
.faultParent:
    mov rdi, rax
    mov eax, SYS_WAIT
    int 0x80
    cmp rax, 11
    jne .failFault

    ; A child that runs a privileged instruction must die with 128 + 13.
    mov eax, SYS_FORK
    int 0x80
    test rax, rax
    js .failFault
    jnz .privParent
    cli
    mov edi, 10
    jmp .exit
.privParent:
    mov rdi, rax
    mov eax, SYS_WAIT
    int 0x80
    cmp rax, 11
    jne .failFault

    ; Per-descriptor access modes: read-only rejects writes, write-only
    ; rejects reads, read-write allows both.
    lea rdi, [rel accName]
    mov esi, accNameEnd - accName
    mov edx, 1 | 2 | 0x100
    mov eax, SYS_OPEN
    int 0x80
    test rax, rax
    js .failAccess
    mov r15, rax
    mov rdi, r15
    lea rsi, [rel accData]
    mov edx, 3
    mov eax, SYS_WRITE_FD
    int 0x80
    cmp rax, 3
    jne .failAccess
    mov rdi, r15
    mov eax, SYS_CLOSE
    int 0x80
    lea rdi, [rel accName]
    mov esi, accNameEnd - accName
    xor edx, edx
    mov eax, SYS_OPEN
    int 0x80
    test rax, rax
    js .failAccess
    mov r15, rax
    mov rdi, r15
    lea rsi, [rel accData]
    mov edx, 3
    mov eax, SYS_WRITE_FD
    int 0x80
    cmp rax, -EBADF
    jne .failAccess
    mov rdi, r15
    lea rsi, [rel fileBuf]
    mov edx, 3
    mov eax, SYS_READ
    int 0x80
    cmp rax, 3
    jne .failAccess
    cmp byte [rel fileBuf], 'a'
    jne .failAccess
    ; dup shares the descriptor flags and returns the lowest free slot.
    mov rdi, r15
    xor esi, esi
    mov eax, SYS_SEEK
    int 0x80
    test rax, rax
    jnz .failAccess
    mov rdi, r15
    mov eax, SYS_DUP
    int 0x80
    test rax, rax
    js .failAccess
    mov r14, rax
    mov rdi, r14
    lea rsi, [rel fileBuf]
    mov edx, 3
    mov eax, SYS_READ
    int 0x80
    cmp rax, 3
    jne .failAccess
    ; dup reads and seeks through one shared open file offset.
    mov rdi, r15
    mov esi, 1
    mov eax, SYS_SEEK
    int 0x80
    cmp rax, 1
    jne .failAccess
    mov rdi, r14
    lea rsi, [rel fileBuf]
    mov edx, 1
    mov eax, SYS_READ
    int 0x80
    cmp rax, 1
    jne .failAccess
    cmp byte [rel fileBuf], 'b'
    jne .failAccess
    mov rdi, r14
    lea rsi, [rel accData]
    mov edx, 3
    mov eax, SYS_WRITE_FD
    int 0x80
    cmp rax, -EBADF
    jne .failAccess
    mov rdi, r14
    mov eax, SYS_CLOSE
    int 0x80
    mov rdi, r15
    mov eax, SYS_CLOSE
    int 0x80
    ; dup2 shares the same open file offset with the target descriptor.
    lea rdi, [rel accName]
    mov esi, accNameEnd - accName
    xor edx, edx
    mov eax, SYS_OPEN
    int 0x80
    test rax, rax
    js .failAccess
    mov r15, rax
    mov rdi, r15
    xor esi, esi
    mov eax, SYS_SEEK
    int 0x80
    test rax, rax
    jnz .failAccess
    mov rdi, r15
    mov esi, 6
    mov eax, SYS_DUP2
    int 0x80
    cmp rax, 6
    jne .failAccess
    mov rdi, r15
    lea rsi, [rel fileBuf]
    mov edx, 2
    mov eax, SYS_READ
    int 0x80
    cmp rax, 2
    jne .failAccess
    mov rdi, 6
    mov esi, 1
    mov eax, SYS_SEEK
    int 0x80
    cmp rax, 1
    jne .failAccess
    mov rdi, r15
    lea rsi, [rel fileBuf]
    mov edx, 1
    mov eax, SYS_READ
    int 0x80
    cmp rax, 1
    jne .failAccess
    cmp byte [rel fileBuf], 'b'
    jne .failAccess
    mov edi, 6
    mov eax, SYS_CLOSE
    int 0x80
    mov rdi, r15
    mov eax, SYS_CLOSE
    int 0x80
    ; Write-only rejects reads and O_APPEND writes at the end.
    lea rdi, [rel accName]
    mov esi, accNameEnd - accName
    mov edx, 0x100 | 4
    mov eax, SYS_OPEN
    int 0x80
    test rax, rax
    js .failAccess
    mov r15, rax
    mov rdi, r15
    lea rsi, [rel fileBuf]
    mov edx, 3
    mov eax, SYS_READ
    int 0x80
    cmp rax, -EBADF
    jne .failAccess
    mov rdi, r15
    lea rsi, [rel accAppend]
    mov edx, 2
    mov eax, SYS_WRITE_FD
    int 0x80
    cmp rax, 2
    jne .failAccess
    mov rdi, r15
    mov eax, SYS_CLOSE
    int 0x80
    lea rdi, [rel accName]
    mov esi, accNameEnd - accName
    xor edx, edx
    mov eax, SYS_OPEN
    int 0x80
    test rax, rax
    js .failAccess
    mov r15, rax
    mov rdi, r15
    lea rsi, [rel fileBuf]
    mov edx, 5
    mov eax, SYS_READ
    int 0x80
    cmp rax, 5
    jne .failAccess
    cmp byte [rel fileBuf + 3], 'd'
    jne .failAccess
    cmp byte [rel fileBuf + 4], 'e'
    jne .failAccess
    mov rdi, r15
    mov eax, SYS_CLOSE
    int 0x80
    ; O_RDWR allows reads and writes on the same descriptor.
    lea rdi, [rel accName]
    mov esi, accNameEnd - accName
    mov edx, 0x200
    mov eax, SYS_OPEN
    int 0x80
    test rax, rax
    js .failAccess
    mov r15, rax
    mov rdi, r15
    lea rsi, [rel fileBuf]
    mov edx, 5
    mov eax, SYS_READ
    int 0x80
    cmp rax, 5
    jne .failAccess
    mov rdi, r15
    lea rsi, [rel accData]
    mov edx, 1
    mov eax, SYS_WRITE_FD
    int 0x80
    cmp rax, 1
    jne .failAccess
    mov rdi, r15
    mov eax, SYS_CLOSE
    int 0x80
    ; dup2 moves a pipe end to a chosen descriptor and closes the target.
    lea rdi, [rel pipePair]
    mov eax, SYS_PIPE2
    int 0x80
    test eax, eax
    jnz .failAccess
    mov r12d, [rel pipePair]
    mov r13d, [rel pipePair + 4]
    mov edi, r13d
    mov esi, 6
    mov eax, SYS_DUP2
    int 0x80
    cmp rax, 6
    jne .failAccess
    mov edi, r13d
    mov eax, SYS_CLOSE
    int 0x80
    mov edi, 6
    lea rsi, [rel accPipe]
    mov edx, 2
    mov eax, SYS_WRITE_FD
    int 0x80
    cmp rax, 2
    jne .failAccess
    mov edi, r12d
    lea rsi, [rel fileBuf]
    mov edx, 2
    mov eax, SYS_READ
    int 0x80
    cmp rax, 2
    jne .failAccess
    cmp byte [rel fileBuf], 'p'
    jne .failAccess
    mov edi, 6
    mov eax, SYS_CLOSE
    int 0x80
    mov edi, r12d
    mov eax, SYS_CLOSE
    int 0x80
    mov edi, 7
    mov esi, 7
    mov eax, SYS_DUP2
    int 0x80
    cmp rax, -EBADF
    jne .failAccess
    mov edi, 7
    mov esi, 0xFF
    mov eax, SYS_DUP2
    int 0x80
    cmp rax, -EBADF
    jne .failAccess

    ; Signal dispositions, blocked mask, pending delivery and sigreturn.
    xor eax, eax
    mov [rel sigReceived], rax
    lea rdi, [rel sigAct]
    lea rax, [rel sigHandler]
    mov [rdi], rax
    lea rax, [rel sigRestorer]
    mov [rdi + 8], rax
    mov edi, 10
    lea rsi, [rel sigAct]
    lea rdx, [rel sigOld]
    mov eax, SYS_SIGACTION
    int 0x80
    test rax, rax
    jnz .failSignal
    cmp qword [rel sigOld], 0
    jne .failSignal
    ; SIGKILL cannot be caught and bad signal numbers are rejected.
    mov edi, 9
    lea rsi, [rel sigAct]
    xor edx, edx
    mov eax, SYS_SIGACTION
    int 0x80
    cmp rax, -EINVAL
    jne .failSignal
    xor edi, edi
    lea rsi, [rel sigAct]
    xor edx, edx
    mov eax, SYS_SIGACTION
    int 0x80
    cmp rax, -EINVAL
    jne .failSignal
    mov edi, 32
    lea rsi, [rel sigAct]
    xor edx, edx
    mov eax, SYS_SIGACTION
    int 0x80
    cmp rax, -EINVAL
    jne .failSignal
    ; Block SIGUSR1 and send it to self: the handler must stay pending.
    lea rdi, [rel sigSet]
    mov qword [rdi], 1 << 9
    mov edi, 1
    lea rsi, [rel sigSet]
    lea rdx, [rel sigOldSet]
    mov eax, SYS_SIGMASK
    int 0x80
    test rax, rax
    jnz .failSignal
    cmp qword [rel sigOldSet], 0
    jne .failSignal
    mov eax, SYS_GETPID
    int 0x80
    mov rdi, rax
    mov esi, 10
    mov eax, SYS_KILL
    int 0x80
    test rax, rax
    jnz .failSignal
    cmp qword [rel sigReceived], 0
    jne .failSignal
    ; Unblocking delivers the pending signal and sigreturn resumes here.
    mov edi, 2
    lea rsi, [rel sigSet]
    xor edx, edx
    mov eax, SYS_SIGMASK
    int 0x80
    test rax, rax
    jnz .failSignal
    cmp qword [rel sigReceived], 10
    jne .failSignal
    ; The old mask restored by sigreturn must have no blocked bits.
    lea rdi, [rel sigSet]
    mov qword [rdi], 0
    mov edi, 1
    lea rsi, [rel sigSet]
    lea rdx, [rel sigOldSet]
    mov eax, SYS_SIGMASK
    int 0x80
    test rax, rax
    jnz .failSignal
    cmp qword [rel sigOldSet], 0
    jne .failSignal
    ; SIG_IGN ignores SIGTERM.
    lea rdi, [rel sigAct]
    mov qword [rdi], 1
    mov qword [rdi + 8], 0
    mov edi, 15
    lea rsi, [rel sigAct]
    lea rdx, [rel sigOld]
    mov eax, SYS_SIGACTION
    int 0x80
    test rax, rax
    jnz .failSignal
    cmp qword [rel sigOld], 0
    jne .failSignal
    mov eax, SYS_GETPID
    int 0x80
    mov rdi, rax
    mov esi, 15
    mov eax, SYS_KILL
    int 0x80
    test rax, rax
    jnz .failSignal
    mov edi, 15
    xor esi, esi
    lea rdx, [rel sigOld]
    mov eax, SYS_SIGACTION
    int 0x80
    test rax, rax
    jnz .failSignal
    cmp qword [rel sigOld], 1
    jne .failSignal
    ; A child with SIGTERM reset to default dies from signal 15.
    mov eax, SYS_FORK
    int 0x80
    test rax, rax
    js .failSignal
    jnz .sigDefParent
    lea rdi, [rel sigAct]
    mov qword [rdi], 0
    mov qword [rdi + 8], 0
    mov edi, 15
    lea rsi, [rel sigAct]
    xor edx, edx
    mov eax, SYS_SIGACTION
    int 0x80
    test rax, rax
    jnz .sigDefBad
    mov eax, SYS_GETPID
    int 0x80
    mov rdi, rax
    mov esi, 15
    mov eax, SYS_KILL
    int 0x80
    mov edi, 63
    mov eax, SYS_EXIT
    int 0x80
.sigDefBad:
    mov edi, 62
    mov eax, SYS_EXIT
    int 0x80
.sigDefParent:
    mov rdi, rax
    mov eax, SYS_WAIT
    int 0x80
    cmp rax, 15
    jne .failSignal

    ; A hardware page fault enters a user SIGSEGV handler. The handler sets
    ; the saved RIP in the frame to a recovery address and sigreturn resumes
    ; there.
    xor eax, eax
    mov [rel sigFaultSig], rax
    lea rdi, [rel sigAct]
    lea rax, [rel faultSigHandler]
    mov [rdi], rax
    lea rax, [rel sigRestorer]
    mov [rdi + 8], rax
    mov edi, 11
    lea rsi, [rel sigAct]
    xor edx, edx
    mov eax, SYS_SIGACTION
    int 0x80
    test rax, rax
    jnz .failFaultHandler
    mov eax, SYS_FORK
    int 0x80
    test rax, rax
    js .failFaultHandler
    jnz .faultHandlerParent
    mov rax, USER_BASE + 0x1F000
    mov rax, [rax]
    mov edi, 60
    mov eax, SYS_EXIT
    int 0x80
.faultHandlerParent:
    mov rdi, rax
    mov eax, SYS_WAIT
    int 0x80
    cmp rax, 61 << 8
    jne .failFaultHandler
    lea rdi, [rel sigAct]
    mov qword [rdi], 0
    mov qword [rdi + 8], 0
    mov edi, 11
    lea rsi, [rel sigAct]
    xor edx, edx
    mov eax, SYS_SIGACTION
    int 0x80

    ; Directory search permission is checked on every path component.
    lea rdi, [rel travDir]
    mov esi, travDirEnd - travDir
    mov edx, 0x1ED
    mov eax, SYS_MKDIR
    int 0x80
    test rax, rax
    jnz .failDirPerm
    lea rdi, [rel travFile]
    mov esi, travFileEnd - travFile
    mov edx, 1 | 2 | 0x100
    mov eax, SYS_OPEN
    int 0x80
    test rax, rax
    js .failDirPerm
    mov rdi, rax
    mov eax, SYS_CLOSE
    int 0x80
    lea rdi, [rel travDir]
    mov esi, travDirEnd - travDir
    mov edx, 0x180
    mov eax, SYS_CHMOD
    int 0x80
    test rax, rax
    jnz .failDirPerm
    mov eax, SYS_FORK
    int 0x80
    test rax, rax
    js .failDirPerm
    jnz .travDenyParent
    mov edi, 1000
    mov eax, SYS_SETUID
    int 0x80
    test rax, rax
    jnz .travDenyBad
    lea rdi, [rel travFile]
    mov esi, travFileEnd - travFile
    xor edx, edx
    mov eax, SYS_OPEN
    int 0x80
    cmp rax, -EACCES
    jne .travDenyBad
    mov edi, 56
    mov eax, SYS_EXIT
    int 0x80
.travDenyBad:
    mov edi, 55
    mov eax, SYS_EXIT
    int 0x80
.travDenyParent:
    mov rdi, rax
    mov eax, SYS_WAIT
    int 0x80
    cmp rax, 56 << 8
    jne .failDirPerm
    lea rdi, [rel travDir]
    mov esi, travDirEnd - travDir
    mov edx, 0x1ED
    mov eax, SYS_CHMOD
    int 0x80
    test rax, rax
    jnz .failDirPerm
    mov eax, SYS_FORK
    int 0x80
    test rax, rax
    js .failDirPerm
    jnz .travAllowParent
    mov edi, 1000
    mov eax, SYS_SETUID
    int 0x80
    test rax, rax
    jnz .travAllowBad
    lea rdi, [rel travFile]
    mov esi, travFileEnd - travFile
    xor edx, edx
    mov eax, SYS_OPEN
    int 0x80
    test rax, rax
    js .travAllowBad
    mov rdi, rax
    mov eax, SYS_CLOSE
    int 0x80
    lea rdi, [rel travNew]
    mov esi, travNewEnd - travNew
    mov edx, 1 | 2 | 0x100
    mov eax, SYS_OPEN
    int 0x80
    cmp rax, -EACCES
    jne .travAllowBad
    lea rdi, [rel rootNew]
    mov esi, rootNewEnd - rootNew
    mov edx, 1 | 2 | 0x100
    mov eax, SYS_OPEN
    int 0x80
    cmp rax, -EACCES
    jne .travAllowBad
    lea rdi, [rel travFile]
    mov esi, travFileEnd - travFile
    mov eax, SYS_UNLINK
    int 0x80
    cmp rax, -EACCES
    jne .travAllowBad
    mov edi, 57
    mov eax, SYS_EXIT
    int 0x80
.travAllowBad:
    mov edi, 54
    mov eax, SYS_EXIT
    int 0x80
.travAllowParent:
    mov rdi, rax
    mov eax, SYS_WAIT
    int 0x80
    cmp rax, 57 << 8
    jne .failDirPerm
    lea rdi, [rel travFile]
    mov esi, travFileEnd - travFile
    mov eax, SYS_UNLINK
    int 0x80
    test rax, rax
    jnz .failDirPerm
    lea rdi, [rel travDir]
    mov esi, travDirEnd - travDir
    mov eax, SYS_UNLINK
    int 0x80
    test rax, rax
    jnz .failDirPerm

    ; A blocking pipe read returns EINTR after a caught signal arrives.
    mov qword [rel sigReceived], 0
    lea rdi, [rel pipePair]
    mov eax, SYS_PIPE2
    int 0x80
    test eax, eax
    jnz .failEintr
    mov r12d, [rel pipePair]
    mov r13d, [rel pipePair + 4]
    mov eax, SYS_FORK
    int 0x80
    test rax, rax
    js .failEintr
    jnz .eintrParent
    mov edi, 2
    mov eax, SYS_SLEEP
    int 0x80
    mov eax, SYS_GETPPID
    int 0x80
    mov rdi, rax
    mov esi, 10
    mov eax, SYS_KILL
    int 0x80
    xor edi, edi
    mov eax, SYS_EXIT
    int 0x80
.eintrParent:
    mov rbx, rax
    mov edi, r12d
    lea rsi, [rel fileBuf]
    mov edx, 1
    mov eax, SYS_READ
    int 0x80
    cmp rax, -EINTR
    jne .failEintr
    cmp qword [rel sigReceived], 10
    jne .failEintr
    mov rdi, rbx
    mov eax, SYS_WAIT
    int 0x80
    test rax, rax
    jnz .failEintr
    mov edi, r12d
    mov eax, SYS_CLOSE
    int 0x80
    mov edi, r13d
    mov eax, SYS_CLOSE
    int 0x80

    ; C ABI wrappers from libxkd: string and memory helpers, stdio, file
    ; calls, pipes, fork and waitpid, and signal masks.
    mov edi, 1
    lea rsi, [rel libMsg]
    mov edx, libMsgEnd - libMsg
    call write
    cmp rax, libMsgEnd - libMsg
    jne .failLib
    lea rdi, [rel libStr]
    call strlen
    cmp rax, 3
    jne .failLib
    lea rdi, [rel libBuf]
    lea rsi, [rel libStr]
    mov edx, 3
    call memcpy
    lea rdi, [rel libBuf]
    lea rsi, [rel libStr]
    call strcmp
    test eax, eax
    jnz .failLib
    lea rdi, [rel libBuf]
    mov esi, 'X'
    mov edx, 3
    call memset
    cmp byte [rel libBuf], 'X'
    jne .failLib
    lea rdi, [rel libPath]
    mov esi, XKD_O_RDONLY
    xor edx, edx
    call open
    test rax, rax
    js .failLib
    mov r15, rax
    mov rdi, r15
    lea rsi, [rel libBuf]
    mov edx, 5
    call read
    cmp rax, 5
    jne .failLib
    mov rdi, r15
    call close
    test rax, rax
    jnz .failLib
    call getpid
    test rax, rax
    jle .failLib
    lea rdi, [rel libFds]
    call pipe
    test rax, rax
    jnz .failLib
    mov edi, [rel libFds + 4]
    lea rsi, [rel libStr]
    mov edx, 3
    call write
    cmp rax, 3
    jne .failLib
    mov edi, [rel libFds]
    lea rsi, [rel libBuf]
    mov edx, 3
    call read
    cmp rax, 3
    jne .failLib
    mov edi, [rel libFds]
    call close
    mov edi, [rel libFds + 4]
    call close
    call fork
    test rax, rax
    js .failLib
    jnz .libParent
    mov edi, 9
    call _exit
.libParent:
    mov r12, rax
    mov rdi, r12
    lea rsi, [rel libStatus]
    xor edx, edx
    call waitpid
    cmp rax, r12
    jne .failLib
    cmp dword [rel libStatus], 9 << 8
    jne .failLib
    mov qword [rel libSet], 1 << 9
    mov edi, XKD_SIG_BLOCK
    lea rsi, [rel libSet]
    lea rdx, [rel libOldSet]
    call sigprocmask
    test rax, rax
    jnz .failLib
    mov qword [rel libSet], 0
    mov edi, XKD_SIG_SETMASK
    lea rsi, [rel libSet]
    xor edx, edx
    call sigprocmask
    test rax, rax
    jnz .failLib

    ; String and memory helpers: copy, concatenation, bounded copy with
    ; zero padding, character search, comparison and overlapping move.
    lea rdi, [rel libBuf2]
    lea rsi, [rel libStr]
    call strcpy
    lea rdi, [rel libBuf2]
    lea rsi, [rel libStr]
    call strcmp
    test eax, eax
    jnz .failLib2
    lea rdi, [rel libBuf2]
    lea rsi, [rel libBang]
    call strcat
    lea rdi, [rel libBuf2]
    lea rsi, [rel libStrCat]
    call strcmp
    test eax, eax
    jnz .failLib2
    lea rdi, [rel libBuf2]
    mov esi, 'Z'
    mov edx, 8
    call memset
    lea rdi, [rel libBuf2]
    lea rsi, [rel libStr]
    mov edx, 6
    call strncpy
    cmp byte [rel libBuf2], 'x'
    jne .failLib2
    cmp byte [rel libBuf2 + 3], 0
    jne .failLib2
    cmp byte [rel libBuf2 + 5], 0
    jne .failLib2
    lea rdi, [rel libStr]
    mov esi, 'd'
    call strchr
    test rax, rax
    jz .failLib2
    cmp byte [rax], 'd'
    jne .failLib2
    lea rdi, [rel libStr]
    mov esi, 'q'
    call strchr
    test rax, rax
    jnz .failLib2
    lea rdi, [rel libStr]
    xor esi, esi
    call strchr
    test rax, rax
    jz .failLib2
    cmp byte [rax], 0
    jne .failLib2
    lea rdi, [rel libStr]
    lea rsi, [rel libStrCat]
    mov edx, 3
    call memcmp
    test eax, eax
    jnz .failLib2
    lea rdi, [rel libStr]
    lea rsi, [rel libBang]
    mov edx, 3
    call memcmp
    test eax, eax
    jz .failLib2
    lea rdi, [rel libBuf2]
    lea rsi, [rel libMoveSrc]
    mov edx, 6
    call memcpy
    lea rdi, [rel libBuf2 + 2]
    lea rsi, [rel libBuf2]
    mov edx, 4
    call memmove
    cmp byte [rel libBuf2 + 2], 'a'
    jne .failLib2
    cmp byte [rel libBuf2 + 5], 'd'
    jne .failLib2

    ; Process ids, groups, credentials, uname and the wall clock.
    call getppid
    test rax, rax
    jnz .failLib2
    call setsid
    test rax, rax
    jle .failLib2
    mov r15, rax
    xor edi, edi
    call getsid
    cmp rax, r15
    jne .failLib2
    call getpid
    mov r15, rax
    xor edi, edi
    call getpgid
    cmp rax, r15
    jne .failLib2
    xor edi, edi
    xor esi, esi
    call setpgid
    test rax, rax
    jnz .failLib2
    call getuid
    test rax, rax
    jnz .failLib2
    call getgid
    test rax, rax
    jnz .failLib2
    xor edi, edi
    call setuid
    test rax, rax
    jnz .failLib2
    xor edi, edi
    call setgid
    test rax, rax
    jnz .failLib2
    lea rdi, [rel libUname]
    call uname
    test rax, rax
    jnz .failLib2
    cmp byte [rel libUname], 'X'
    jne .failLib2
    cmp byte [rel libUname + 65], 'x'
    jne .failLib2
    xor edi, edi
    call time
    mov rcx, 1700000000
    cmp rax, rcx
    jb .failLib2
    mov rcx, 4102444800
    cmp rax, rcx
    jae .failLib2
    lea rdi, [rel libTime]
    call time
    mov rcx, 1700000000
    cmp rax, rcx
    jb .failLib2
    cmp [rel libTime], rax
    jne .failLib2

    ; chmod, chown, stat, rename and unlink through the wrappers.
    lea rdi, [rel libPath]
    mov esi, 0x180
    call chmod
    test rax, rax
    jnz .failLib2
    lea rdi, [rel libPath]
    lea rsi, [rel libStat]
    call stat
    test rax, rax
    jnz .failLib2
    cmp dword [rel libStat + 8], 0x180
    jne .failLib2
    lea rdi, [rel libPath]
    xor esi, esi
    xor edx, edx
    call chown
    test rax, rax
    jnz .failLib2
    lea rdi, [rel libOld]
    mov esi, XKD_O_WRONLY | XKD_O_CREAT
    xor edx, edx
    call open
    test rax, rax
    js .failLib2
    mov rdi, rax
    call close
    lea rdi, [rel libOld]
    lea rsi, [rel libNew]
    call rename
    test rax, rax
    jnz .failLib2
    lea rdi, [rel libOld]
    lea rsi, [rel libStat]
    call stat
    cmp rax, -1
    jne .failLib2
    cmp dword [rel errno], ENOENT
    jne .failLib2
    lea rdi, [rel libNew]
    lea rsi, [rel libStat]
    call stat
    test rax, rax
    jnz .failLib2
    lea rdi, [rel libNew]
    call unlink
    test rax, rax
    jnz .failLib2
    lea rdi, [rel libNew]
    lea rsi, [rel libStat]
    call stat
    cmp rax, -1
    jne .failLib2
    cmp dword [rel errno], ENOENT
    jne .failLib2

    ; dup, yield, brk and sbrk.
    lea rdi, [rel libPath]
    mov esi, XKD_O_RDONLY
    xor edx, edx
    call open
    test rax, rax
    js .failLib2
    mov r15, rax
    mov rdi, r15
    call dup
    test rax, rax
    js .failLib2
    mov r14, rax
    cmp r14, r15
    je .failLib2
    mov rdi, r14
    call close
    mov rdi, r15
    call close
    call sched_yield
    test rax, rax
    jnz .failLib2
    xor edi, edi
    call sbrk
    test rax, rax
    jz .failLib2
    mov r15, rax
    mov rdi, 0x800
    call sbrk
    cmp rax, r15
    jne .failLib2
    xor edi, edi
    call sbrk
    lea rcx, [r15 + 0x800]
    cmp rax, rcx
    jne .failLib2
    mov rdi, -0x800
    call sbrk
    cmp rax, rcx
    jne .failLib2
    mov rdi, USER_HEAP_BASE + 0x3123
    call brk
    test rax, rax
    jnz .failLib2
    mov rdi, USER_HEAP_MAX + 16
    call brk
    cmp rax, -1
    jne .failLib2
    cmp dword [rel errno], ENOMEM
    jne .failLib2

    ; execve builds argv and envp blocks from NULL terminated arrays.
    lea rdi, [rel libMissing]
    xor esi, esi
    xor edx, edx
    call execve
    cmp rax, -1
    jne .failLib2
    cmp dword [rel errno], ENOENT
    jne .failLib2
    lea rax, [rel libExecPath]
    mov [rel libArgv], rax
    lea rax, [rel libExecArg]
    mov [rel libArgv + 8], rax
    mov qword [rel libArgv + 16], 0
    lea rax, [rel libExecEnv]
    mov [rel libEnvp], rax
    mov qword [rel libEnvp + 8], 0
    call fork
    test rax, rax
    js .failLib2
    jnz .libExecParent
    lea rdi, [rel libExecPath]
    lea rsi, [rel libArgv]
    lea rdx, [rel libEnvp]
    call execve
    mov edi, 66
    call _exit
.libExecParent:
    mov r12, rax
    mov rdi, r12
    lea rsi, [rel libStatus]
    xor edx, edx
    call waitpid
    cmp rax, r12
    jne .failLib2
    cmp dword [rel libStatus], 54 << 8
    jne .failLib2

    ; sleep in seconds at 1000 ticks per second.
    mov eax, SYS_GETTICKS
    int 0x80
    mov r14, rax
    mov edi, 1
    call sleep
    test rax, rax
    jnz .failLib3
    mov eax, SYS_GETTICKS
    int 0x80
    sub rax, r14
    cmp rax, 900
    jb .failLib3
    xor edi, edi
    call sleep
    test rax, rax
    jnz .failLib3

    ; malloc, realloc, calloc and free on the sbrk heap.
    mov rdi, USER_HEAP_BASE
    call brk
    test rax, rax
    jnz .failLib3
    mov edi, 64
    call malloc
    test rax, rax
    jz .failLib3
    mov r14, rax
    mov rdi, r14
    mov esi, 'A'
    mov edx, 64
    call memset
    mov rdi, r14
    mov esi, 128
    call realloc
    test rax, rax
    jz .failLib3
    cmp byte [rax], 'A'
    jne .failLib3
    cmp byte [rax + 63], 'A'
    jne .failLib3
    mov r14, rax
    mov rdi, r14
    call free
    mov edi, 4
    mov esi, 32
    call calloc
    test rax, rax
    jz .failLib3
    cmp qword [rax], 0
    jne .failLib3
    cmp byte [rax + 127], 0
    jne .failLib3
    mov rdi, rax
    call free
    xor edi, edi
    call free
    mov edi, 0x10000
    call malloc
    test rax, rax
    jnz .failLib3
    cmp dword [rel errno], ENOMEM
    jne .failLib3

    ; directory stream API.
    lea rdi, [rel libDir]
    call strlen
    mov rsi, rax
    lea rdi, [rel libDir]
    mov edx, 0x1ff
    mov eax, SYS_MKDIR
    int 0x80
    test rax, rax
    jnz .failLib3
    lea rdi, [rel libDirA]
    mov esi, XKD_O_WRONLY | XKD_O_CREAT
    xor edx, edx
    call open
    test rax, rax
    js .failLib3
    mov rdi, rax
    call close
    lea rdi, [rel libDirB]
    mov esi, XKD_O_WRONLY | XKD_O_CREAT
    xor edx, edx
    call open
    test rax, rax
    js .failLib3
    mov rdi, rax
    call close
    lea rdi, [rel libDirA]
    call opendir
    test rax, rax
    jnz .failLib3
    cmp dword [rel errno], ENOTDIR
    jne .failLib3
    lea rdi, [rel libMissing]
    call opendir
    test rax, rax
    jnz .failLib3
    cmp dword [rel errno], ENOENT
    jne .failLib3
    lea rdi, [rel libDir]
    call opendir
    test rax, rax
    jz .failLib3
    mov r14, rax
    mov rdi, r14
    call readdir
    test rax, rax
    jz .failLib3
    movzx r15d, byte [rax + 16]
    cmp byte [rax + 17], 0
    jne .failLib3
    mov rdi, r14
    call readdir
    test rax, rax
    jz .failLib3
    cmp byte [rax + 17], 0
    jne .failLib3
    movzx ecx, byte [rax + 16]
    cmp ecx, r15d
    je .failLib3
    mov rdi, r14
    call readdir
    test rax, rax
    jnz .failLib3
    mov rdi, r14
    call closedir
    test rax, rax
    jnz .failLib3
    lea rdi, [rel libDirA]
    call unlink
    test rax, rax
    jnz .failLib3
    lea rdi, [rel libDirB]
    call unlink
    test rax, rax
    jnz .failLib3
    lea rdi, [rel libDir]
    call unlink
    test rax, rax
    jnz .failLib3

    ; printf family.
    lea rdi, [rel libFmtBuf]
    mov esi, 128
    lea rdx, [rel libFmt]
    lea rcx, [rel libStr]
    mov r8d, 'Z'
    mov r9, -42
    push qword 0x2a
    push qword 7
    xor eax, eax
    call snprintf
    add rsp, 16
    cmp rax, 18
    jne .failLib3
    lea rdi, [rel libFmtBuf]
    lea rsi, [rel libFmtExpect]
    call strcmp
    test eax, eax
    jnz .failLib3
    lea rdi, [rel libFmtBuf]
    mov esi, 4
    lea rdx, [rel libFmtStr]
    lea rcx, [rel libMoveSrc]
    xor eax, eax
    call snprintf
    cmp rax, 6
    jne .failLib3
    cmp byte [rel libFmtBuf + 3], 0
    jne .failLib3
    lea rdi, [rel libFmtBuf]
    lea rsi, [rel libAbc]
    call strcmp
    test eax, eax
    jnz .failLib3
    lea rdi, [rel libFmtBuf]
    lea rsi, [rel libFmtSprint]
    mov edx, 12
    lea rcx, [rel libAbc]
    xor eax, eax
    call sprintf
    cmp rax, 6
    jne .failLib3
    lea rdi, [rel libFmtBuf]
    lea rsi, [rel libFmtSprintExp]
    call strcmp
    test eax, eax
    jnz .failLib3
    lea rdi, [rel libFmtPrint]
    mov esi, 7
    lea rdx, [rel libStr]
    xor eax, eax
    call printf
    test rax, rax
    jle .failLib3
    mov edi, '!'
    call putchar
    cmp rax, '!'
    jne .failLib3
    lea rdi, [rel libPuts]
    call puts
    test rax, rax
    js .failLib3

    ; User-space package manager over the kernel file system calls.
    call pkgSelfTest
    test eax, eax
    jnz .failPkg

    lea rdi, [rel msgOk]
    mov esi, msgOkEnd - msgOk
    mov eax, SYS_WRITE
    int 0x80

    xor edi, edi
    mov eax, SYS_EXIT
    int 0x80
.hang:
    jmp .hang

.failPid:
    mov edi, 1
    jmp .exit
.failTicks:
    mov edi, 2
    jmp .exit
.failHwid:
    mov edi, 3
    jmp .exit
.failCaps:
    mov edi, 15
    jmp .exit
.failPipe:
    mov edi, 4
    jmp .exit
.failCopy:
    mov edi, 5
    jmp .exit
.failClose:
    mov edi, 6
    jmp .exit
.failFork:
    mov edi, 7
    jmp .exit
.failWait:
    mov edi, 8
    jmp .exit
.failFault:
    mov edi, 9
    jmp .exit
.failFile:
    mov edi, 11
    jmp .exit
.failExec:
    mov edi, 12
    jmp .exit
.failDir:
    mov edi, 14
    jmp .exit
.failPipeOwner:
    mov edi, 16
    jmp .exit
.failDemand:
    mov edi, 17
    jmp .exit
.failList:
    mov edi, 18
    jmp .exit
.failTime:
    mov edi, 19
    jmp .exit
.failInherit:
    mov edi, 20
    jmp .exit
.failGroups:
    mov edi, 21
    jmp .exit
.failStat:
    mov edi, 22
    jmp .exit
.failStack:
    mov edi, 23
    jmp .exit
.failErrno:
    mov edi, 24
    jmp .exit
.failStdFd:
    mov edi, 25
    jmp .exit
.failPipe2:
    mov edi, 26
    jmp .exit
.failSys:
    mov edi, 27
    jmp .exit
.failPerm:
    mov edi, 28
    jmp .exit
.failSig:
    mov edi, 29
    jmp .exit
.failExecve:
    mov edi, 30
    jmp .exit
.failAccess:
    mov edi, 31
    jmp .exit
.failSignal:
    mov edi, 32
    jmp .exit
.failDirPerm:
    mov edi, 33
    jmp .exit
.failEintr:
    mov edi, 34
    jmp .exit
.failLib:
    mov edi, 35
    jmp .exit
.failLib2:
    mov edi, 37
    jmp .exit
.failLib3:
    mov edi, 38
    jmp .exit
.failPkg:
    mov edi, 39
    jmp .exit
.failFaultHandler:
    mov edi, 36
.exit:
    mov eax, SYS_EXIT
    int 0x80
    jmp .hang

section .rodata
msgHello: db "user: hello from ring 3", 10
msgHelloEnd:
msgStdout: db "user: stdout fd", 10
msgStdoutEnd:
wdDirName: db "wdir"
wdDirNameEnd:
wdDirAbs: db "/wdir"
wdDirAbsEnd:
wdFileRel: db "note"
wdFileRelEnd:
wdFileAbs: db "/wdir/note"
wdFileAbsEnd:
wdMissing: db "nodir"
wdMissingEnd:
wdRoot: db "/"
wdData: db "cwddata"
wdDataEnd:
execArgName: db "exec.elf"
execArgExtra: db "hello"
execEnvLine: db "XKD=1"
permName: db "permf"
permNameEnd:
umaskName: db "umaskf"
umaskNameEnd:
msgPipe: db "pid through pipe"
msgPipeEnd:
msgOk: db "user: ring 3 checks ok", 10
msgOkEnd:
fileName: db "demo.txt"
fileNameEnd:
fileData: db "hello ramfs"
fileDataEnd:
ghostName: db "ghost"
ghostNameEnd:
seekData: db "ramfs"
execFileName: db "exec.elf"
execFileNameEnd:
badExecName: db "missing.elf"
badExecNameEnd:
dirName: db "mydir"
dirNameEnd:
nestedName: db "mydir/note.txt"
nestedNameEnd:
missingParentName: db "nodir/x"
missingParentNameEnd:
accName: db "accf"
accNameEnd:
accData: db "abc"
accAppend: db "de"
accPipe: db "pq"
travDir: db "trav"
travDirEnd:
travFile: db "trav/f"
travFileEnd:
travNew: db "trav/new"
travNewEnd:
rootNew: db "rootnew"
rootNewEnd:
libMsg: db "user: libc abi ok", 10
libMsgEnd:
libStr: db "xkd", 0
libStrCat: db "xkd!", 0
libBang: db "!", 0
libMoveSrc: db "abcdef", 0
libPath: db "accf", 0
libOld: db "libold", 0
libNew: db "libnew", 0
libExecPath: db "exec.elf", 0
libMissing: db "missing.elf", 0
libExecArg: db "hello", 0
libExecEnv: db "XKD=1", 0
libDir: db "libdir", 0
libDirA: db "libdir/a", 0
libDirB: db "libdir/b", 0
libFmt: db "%s %c %d %05u %x", 0
libFmtExpect: db "xkd Z -42 00007 2a", 0
libFmtStr: db "%s", 0
libFmtSprint: db "%d-%s", 0
libFmtSprintExp: db "12-abc", 0
libFmtPrint: db "user: printf %d %s", 10, 0
libPuts: db "user: puts ok", 0
libAbc: db "abc", 0
nestedData: db "nested file"
nestedDataEnd:
listDir: db "ldir"
listDirEnd:
listDirNew: db "mdir"
listDirNewEnd:
listA: db "ldir/a"
listAEnd:
listB: db "ldir/b"
listBEnd:
listANew: db "mdir/a"
listANewEnd:
listBNew: db "mdir/b"
listBNewEnd:
listAC: db "mdir/c"
listACEnd:

section .bss
alignb 8
pipeBuf: resb 32
unameBuf: resb 400
cwdBuf: resb 64
pipePair: resb 8
stdBuf: resb 16
fileBuf: resb 32
listBuf: resb 8
inheritBuf: resb 8
statBuf: resb 24
execArgBlock: resb 48
execEnvBlock: resb 24
sigReceived: resq 1
sigFaultSig: resq 1
sigAct: resb 16
sigOld: resb 16
sigSet: resb 8
sigOldSet: resb 8
libBuf: resb 16
libBuf2: resb 16
libFds: resb 8
libStatus: resd 1
libSet: resq 1
libOldSet: resq 1
libUname: resb 400
libTime: resq 1
libStat: resb 24
libArgv: resq 3
libEnvp: resq 2
libFmtBuf: resb 160
