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
global memcpy
global memset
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
