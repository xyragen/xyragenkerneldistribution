; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Small user-space C ABI library in NASM. Functions follow the System V
; AMD64 calling convention and the POSIX calling shapes for the supported
; subset. Kernel system calls return negative error numbers; the wrappers
; store the positive error in errno and return -1 like a C library.
; Path arguments are NUL terminated here; the kernel interface takes an
; explicit path length, so the wrappers compute it with strlen.

%include "userspace.inc"
%include "errno.inc"
%include "libxkd.inc"

bits 64
default rel

global errno
global strlen
global strcmp
global strcpy
global strncpy
global strcat
global strchr
global memcpy
global memset
global memcmp
global memmove
global write
global read
global open
global close
global getpid
global fork
global waitpid
global _exit
global pipe
global dup2
global kill
global sigaction
global sigprocmask
global unlink
global mkdir
global chdir
global getcwd
global stat
global umask
global lseek
global getppid
global setsid
global getsid
global setpgid
global getpgid
global getuid
global getgid
global setuid
global setgid
global chmod
global chown
global rename
global dup
global uname
global time
global sched_yield
global brk
global sbrk
global execve

section .bss
alignb 4
errno: resd 1

section .text

%macro ERRNO_CHECK 0
    test rax, rax
    jns %%ok
    neg eax
    mov [rel errno], eax
    mov rax, -1
%%ok:
%endmacro

; size_t strlen(const char *s)
strlen:
    xor eax, eax
.loop:
    cmp byte [rdi + rax], 0
    je .done
    inc rax
    jmp .loop
.done:
    ret

; int strcmp(const char *a, const char *b)
strcmp:
    xor ecx, ecx
.loop:
    movzx eax, byte [rdi + rcx]
    movzx edx, byte [rsi + rcx]
    sub eax, edx
    jnz .done
    test edx, edx
    jz .done
    inc rcx
    jmp .loop
.done:
    ret

; void *memcpy(void *dst, const void *src, size_t n)
memcpy:
    mov rax, rdi
    mov rcx, rdx
    cld
    rep movsb
    ret

; void *memset(void *dst, int c, size_t n)
memset:
    mov r8, rdi
    mov eax, esi
    mov rcx, rdx
    cld
    rep stosb
    mov rax, r8
    ret

; char *strcpy(char *dst, const char *src)
strcpy:
    mov rax, rdi
.copy:
    mov cl, [rsi]
    mov [rdi], cl
    inc rsi
    inc rdi
    test cl, cl
    jnz .copy
    ret

; char *strncpy(char *dst, const char *src, size_t n)
strncpy:
    mov rax, rdi
    mov rcx, rdx
    test rcx, rcx
    jz .done
.copy:
    mov r8b, [rsi]
    mov [rdi], r8b
    inc rdi
    inc rsi
    dec rcx
    jz .done
    test r8b, r8b
    jnz .copy
.pad:
    mov byte [rdi], 0
    inc rdi
    dec rcx
    jnz .pad
.done:
    ret

; char *strcat(char *dst, const char *src)
strcat:
    mov rax, rdi
.find:
    cmp byte [rdi], 0
    je .copy
    inc rdi
    jmp .find
.copy:
    mov cl, [rsi]
    mov [rdi], cl
    inc rsi
    inc rdi
    test cl, cl
    jnz .copy
    ret

; char *strchr(const char *s, int c)
strchr:
.loop:
    movzx eax, byte [rdi]
    cmp al, sil
    je .found
    test al, al
    jz .none
    inc rdi
    jmp .loop
.found:
    mov rax, rdi
    ret
.none:
    xor eax, eax
    ret

; int memcmp(const void *a, const void *b, size_t n)
memcmp:
    xor ecx, ecx
.loop:
    cmp rcx, rdx
    jae .equal
    movzx eax, byte [rdi + rcx]
    movzx r8d, byte [rsi + rcx]
    sub eax, r8d
    jnz .done
    inc rcx
    jmp .loop
.equal:
    xor eax, eax
.done:
    ret

; void *memmove(void *dst, const void *src, size_t n)
memmove:
    mov rax, rdi
    cmp rdi, rsi
    jbe .forward
    lea r8, [rsi + rdx]
    cmp rdi, r8
    jae .forward
    mov rcx, rdx
    test rcx, rcx
    jz .done
.backward:
    dec rcx
    mov r8b, [rsi + rcx]
    mov [rdi + rcx], r8b
    test rcx, rcx
    jnz .backward
.done:
    ret
.forward:
    mov rcx, rdx
    cld
    rep movsb
    ret

; ssize_t write(int fd, const void *buf, size_t count)
write:
    mov eax, SYS_WRITE_FD
    int 0x80
    ERRNO_CHECK
    ret

; ssize_t read(int fd, void *buf, size_t count)
read:
    mov eax, SYS_READ
    int 0x80
    ERRNO_CHECK
    ret

; int open(const char *path, int flags, ...)
open:
    mov r9d, esi
    call strlen
    mov edx, 0
    test r9d, XKD_O_CREAT
    jz .noCreate
    or edx, 1
.noCreate:
    test r9d, XKD_O_TRUNC
    jz .noTrunc
    or edx, 2
.noTrunc:
    test r9d, XKD_O_APPEND
    jz .noAppend
    or edx, 4
.noAppend:
    mov ecx, r9d
    and ecx, 3
    cmp ecx, 1
    jne .notWrite
    or edx, 0x100
    jmp .accessDone
.notWrite:
    cmp ecx, 2
    jne .accessDone
    or edx, 0x200
.accessDone:
    mov rsi, rax
    mov eax, SYS_OPEN
    int 0x80
    ERRNO_CHECK
    ret

; int close(int fd)
close:
    mov eax, SYS_CLOSE
    int 0x80
    ERRNO_CHECK
    ret

; pid_t getpid(void)
getpid:
    mov eax, SYS_GETPID
    int 0x80
    ERRNO_CHECK
    ret

; pid_t fork(void)
fork:
    mov eax, SYS_FORK
    int 0x80
    ERRNO_CHECK
    ret

; pid_t waitpid(pid_t pid, int *status, int options)
waitpid:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    mov eax, SYS_WAIT
    int 0x80
    test rax, rax
    js .err
    test r12, r12
    jz .ok
    mov [r12], eax
.ok:
    mov rax, rbx
    jmp .out
.err:
    neg eax
    mov [rel errno], eax
    mov rax, -1
.out:
    pop r12
    pop rbx
    ret

; void _exit(int status)
_exit:
    mov eax, SYS_EXIT
    int 0x80
.hang:
    jmp .hang

; int pipe(int fds[2])
pipe:
    mov eax, SYS_PIPE2
    int 0x80
    ERRNO_CHECK
    ret

; int dup2(int oldfd, int newfd)
dup2:
    mov eax, SYS_DUP2
    int 0x80
    ERRNO_CHECK
    ret

; int kill(pid_t pid, int sig)
kill:
    mov eax, SYS_KILL
    int 0x80
    ERRNO_CHECK
    ret

; int sigaction(int sig, const void *act, void *oldact)
sigaction:
    mov eax, SYS_SIGACTION
    int 0x80
    ERRNO_CHECK
    ret

; int sigprocmask(int how, const void *set, void *oldset)
sigprocmask:
    cmp edi, 2
    ja .bad
    inc edi
    mov eax, SYS_SIGMASK
    int 0x80
    ERRNO_CHECK
    ret
.bad:
    mov dword [rel errno], EINVAL
    mov rax, -1
    ret

; int unlink(const char *path)
unlink:
    mov rdx, rdi
    mov rdi, rdx
    call strlen
    mov rsi, rax
    mov eax, SYS_UNLINK
    int 0x80
    ERRNO_CHECK
    ret

; int mkdir(const char *path, mode_t mode)
mkdir:
    mov r9d, esi
    call strlen
    mov rsi, rax
    mov edx, r9d
    mov eax, SYS_MKDIR
    int 0x80
    ERRNO_CHECK
    ret

; int chdir(const char *path)
chdir:
    call strlen
    mov rsi, rax
    mov eax, SYS_CHDIR
    int 0x80
    ERRNO_CHECK
    ret

; char *getcwd(char *buf, size_t size)
getcwd:
    mov rax, SYS_GETCWD
    int 0x80
    test rax, rax
    js .err
    mov rax, rdi
    ret
.err:
    neg eax
    mov [rel errno], eax
    mov rax, -1
    ret

; int stat(const char *path, void *buf)
stat:
    mov rdx, rsi
    call strlen
    mov rsi, rax
    mov eax, SYS_STAT
    int 0x80
    ERRNO_CHECK
    ret

; mode_t umask(mode_t mask)
umask:
    mov eax, SYS_UMASK
    int 0x80
    ERRNO_CHECK
    ret

; off_t lseek(int fd, off_t offset, int whence)
lseek:
    test edx, edx
    jnz .bad
    mov eax, SYS_SEEK
    int 0x80
    ERRNO_CHECK
    ret
.bad:
    mov dword [rel errno], EINVAL
    mov rax, -1
    ret

; pid_t getppid(void)
getppid:
    mov eax, SYS_GETPPID
    int 0x80
    ERRNO_CHECK
    ret

; pid_t setsid(void)
setsid:
    mov eax, SYS_SETSID
    int 0x80
    ERRNO_CHECK
    ret

; pid_t getsid(pid_t pid)
getsid:
    mov eax, SYS_GETSID
    int 0x80
    ERRNO_CHECK
    ret

; int setpgid(pid_t pid, pid_t pgid)
setpgid:
    mov eax, SYS_SETPGID
    int 0x80
    ERRNO_CHECK
    ret

; pid_t getpgid(pid_t pid)
getpgid:
    mov eax, SYS_GETPGID
    int 0x80
    ERRNO_CHECK
    ret

; uid_t getuid(void)
getuid:
    mov eax, SYS_GETUID
    int 0x80
    ERRNO_CHECK
    ret

; gid_t getgid(void)
getgid:
    mov eax, SYS_GETGID
    int 0x80
    ERRNO_CHECK
    ret

; int setuid(uid_t uid)
setuid:
    mov eax, SYS_SETUID
    int 0x80
    ERRNO_CHECK
    ret

; int setgid(gid_t gid)
setgid:
    mov eax, SYS_SETGID
    int 0x80
    ERRNO_CHECK
    ret

; int chmod(const char *path, mode_t mode)
chmod:
    mov r9d, esi
    call strlen
    mov rsi, rax
    mov edx, r9d
    mov eax, SYS_CHMOD
    int 0x80
    ERRNO_CHECK
    ret

; int chown(const char *path, uid_t uid, gid_t gid)
chown:
    mov r9d, esi
    mov r10d, edx
    call strlen
    mov rsi, rax
    mov edx, r9d
    mov ecx, r10d
    mov eax, SYS_CHOWN
    int 0x80
    ERRNO_CHECK
    ret

; int rename(const char *oldpath, const char *newpath)
rename:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    call strlen
    mov r13, rax
    mov rdi, r12
    call strlen
    mov rcx, rax
    mov rdi, rbx
    mov rsi, r13
    mov rdx, r12
    mov eax, SYS_RENAME
    int 0x80
    pop r13
    pop r12
    pop rbx
    ERRNO_CHECK
    ret

; int dup(int oldfd)
dup:
    mov eax, SYS_DUP
    int 0x80
    ERRNO_CHECK
    ret

; int uname(void *buf)
uname:
    mov eax, SYS_UNAME
    int 0x80
    ERRNO_CHECK
    ret

; time_t time(time_t *t)
time:
    push rbx
    mov rbx, rdi
    mov eax, SYS_TIME
    int 0x80
    test rbx, rbx
    jz .done
    mov [rbx], rax
.done:
    pop rbx
    ret

; int sched_yield(void)
sched_yield:
    mov eax, SYS_YIELD
    int 0x80
    ERRNO_CHECK
    ret

; int brk(void *addr)
brk:
    push rbx
    mov rbx, rdi
    mov eax, SYS_BRK
    int 0x80
    test rax, rax
    js .err
    cmp rax, rbx
    jne .nomem
    xor eax, eax
    pop rbx
    ret
.nomem:
    mov dword [rel errno], ENOMEM
    mov rax, -1
    pop rbx
    ret
.err:
    neg eax
    mov [rel errno], eax
    mov rax, -1
    pop rbx
    ret

; void *sbrk(intptr_t increment)
sbrk:
    push rbx
    push r12
    mov r12, rdi
    xor edi, edi
    mov eax, SYS_BRK
    int 0x80
    test rax, rax
    js .err
    mov rbx, rax
    lea rdi, [rbx + r12]
    mov eax, SYS_BRK
    int 0x80
    test rax, rax
    js .err
    mov rax, rbx
    pop r12
    pop rbx
    ret
.err:
    neg eax
    mov [rel errno], eax
    mov rax, -1
    pop r12
    pop rbx
    ret

; Build a kernel execve argument block from a NULL terminated pointer array.
; rdi = array pointer or 0, rsi = 136 byte block buffer. Returns 0 or -E2BIG.
execBuildBlock:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov qword [r12], 0
    test rbx, rbx
    jz .ok
    xor r13d, r13d
.loop:
    mov rdi, [rbx + r13 * 8]
    test rdi, rdi
    jz .ok
    cmp r13, 8
    jae .tooBig
    push rdi
    call strlen
    pop rdi
    cmp rax, 120
    ja .tooBig
    mov rcx, r13
    inc rcx
    mov [r12], rcx
    mov rdx, r13
    shl rdx, 4
    mov [r12 + rdx + 8], rdi
    mov [r12 + rdx + 16], rax
    inc r13
    jmp .loop
.ok:
    xor eax, eax
    jmp .out
.tooBig:
    mov rax, -E2BIG
.out:
    pop r13
    pop r12
    pop rbx
    ret

; int execve(const char *path, char *const argv[], char *const envp[])
; Builds the argv and envp blocks in the local stack frame and calls the
; kernel execve with the explicit path length.
execve:
    push rbp
    mov rbp, rsp
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 272
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov rdi, r12
    mov rsi, rsp
    call execBuildBlock
    test rax, rax
    jnz .err
    mov rdi, r13
    lea rsi, [rsp + 136]
    call execBuildBlock
    test rax, rax
    jnz .err
    mov r14, rsp
    mov rdi, rbx
    call strlen
    mov rdi, rbx
    mov rsi, rax
    mov rdx, r14
    lea rcx, [r14 + 136]
    mov eax, SYS_EXECVE
    int 0x80
    test rax, rax
    js .err
    xor eax, eax
    jmp .out
.err:
    neg eax
    mov [rel errno], eax
    mov rax, -1
.out:
    add rsp, 272
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
