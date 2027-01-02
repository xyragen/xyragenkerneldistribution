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
global sleep
global malloc
global free
global calloc
global realloc
global opendir
global readdir
global closedir
global snprintf
global sprintf
global printf
global puts
global putchar

section .bss
alignb 4
errno: resd 1
alignb 8
mallocFree: resq 1

section .rodata
nullStr: db "(null)", 0
newlineChar: db 10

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

; unsigned int sleep(unsigned int seconds)
; Sleeps for the requested number of seconds at 1000 ticks per second.
; Returns 0 when the full delay completes, or the number of seconds left
; when an unblocked pending signal interrupts the sleep.
sleep:
    push rbx
    push r12
    push r13
    mov ebx, edi
    test ebx, ebx
    jnz .delay
    call sched_yield
    xor eax, eax
    jmp .out
.delay:
    mov eax, ebx
    imul rax, rax, XKD_TICKS_PER_SEC
    mov rdi, rax
    mov eax, SYS_SLEEP
    int 0x80
    test rax, rax
    jns .ok
    cmp eax, -EINTR
    jne .err
    mov eax, ebx
    jmp .out
.ok:
    xor eax, eax
    jmp .out
.err:
    neg eax
    mov [rel errno], eax
    mov rax, -1
.out:
    pop r13
    pop r12
    pop rbx
    ret

; void *malloc(size_t size)
; First fit allocator over the sbrk heap. Each block starts with a 16 byte
; header: total block size including the header, then the next free block.
malloc:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 8
    mov rax, rdi
    test rax, rax
    jnz .sizeOk
    mov eax, 16
.sizeOk:
    mov r12, USER_HEAP_MAX - USER_HEAP_BASE - 16
    cmp rax, r12
    ja .fail
    add rax, 15
    and rax, -16
    lea r12, [rax + 16]
    lea rbx, [rel mallocFree]
    mov r13, [rbx]
.loop:
    test r13, r13
    jz .grow
    mov r14, [r13]
    cmp r14, r12
    jb .next
    mov rax, r14
    sub rax, r12
    cmp rax, 32
    jb .whole
    lea rdx, [r13 + r12]
    mov [rdx], rax
    mov rcx, [r13 + 8]
    mov [rdx + 8], rcx
    mov [r13], r12
    mov [rbx], rdx
    lea rax, [r13 + 16]
    jmp .out
.whole:
    mov rcx, [r13 + 8]
    mov [rbx], rcx
    lea rax, [r13 + 16]
    jmp .out
.next:
    lea rbx, [r13 + 8]
    mov r13, [r13 + 8]
    jmp .loop
.grow:
    mov rdi, r12
    call sbrk
    cmp rax, -1
    je .fail
    mov [rax], r12
    mov qword [rax + 8], -1
    add rax, 16
    jmp .out
.fail:
    mov dword [rel errno], ENOMEM
    xor eax, eax
.out:
    add rsp, 8
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; void free(void *ptr)
; Inserts the block in address order and merges it with adjacent free blocks.
free:
    test rdi, rdi
    jz .ret
    push rbx
    push r12
    lea rbx, [rdi - 16]
    lea r12, [rel mallocFree]
.walk:
    mov rax, [r12]
    test rax, rax
    jz .insert
    cmp rax, rbx
    ja .insert
    lea r12, [rax + 8]
    jmp .walk
.insert:
    mov [rbx + 8], rax
    mov [r12], rbx
    test rax, rax
    jz .prev
    mov rcx, [rbx]
    lea rdx, [rbx + rcx]
    cmp rdx, rax
    jne .prev
    mov rcx, [rax]
    add [rbx], rcx
    mov rcx, [rax + 8]
    mov [rbx + 8], rcx
.prev:
    lea rdx, [rel mallocFree]
    cmp r12, rdx
    je .done
    lea rdx, [r12 - 8]
    mov rcx, [rdx]
    lea r8, [rdx + rcx]
    cmp r8, rbx
    jne .done
    mov rcx, [rbx]
    add [rdx], rcx
    mov rcx, [rbx + 8]
    mov [rdx + 8], rcx
.done:
    pop r12
    pop rbx
.ret:
    ret

; void *calloc(size_t nmemb, size_t size)
; Returns zeroed memory and rejects a size product that overflows.
calloc:
    push rbx
    mov rax, rdi
    mul rsi
    test rdx, rdx
    jnz .oom
    mov rbx, rax
    mov rdi, rax
    call malloc
    test rax, rax
    jz .out
    mov rdi, rax
    xor esi, esi
    mov rdx, rbx
    call memset
    jmp .out
.oom:
    mov dword [rel errno], ENOMEM
    xor eax, eax
.out:
    pop rbx
    ret

; void *realloc(void *ptr, size_t size)
; Allocates a new block, copies the smaller of the old and new sizes and
; frees the old block. A failed grow leaves the old block valid.
realloc:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    test rbx, rbx
    jnz .have
    mov rdi, r12
    call malloc
    jmp .out
.have:
    test r12, r12
    jnz .grow
    mov rdi, rbx
    call free
    xor eax, eax
    jmp .out
.grow:
    mov r13, [rbx - 16]
    sub r13, 16
    mov rdi, r12
    call malloc
    test rax, rax
    jz .out
    mov rdi, rax
    mov rsi, rbx
    mov rdx, r12
    cmp rdx, r13
    jbe .copy
    mov rdx, r13
.copy:
    call memcpy
    mov r13, rax
    mov rdi, rbx
    call free
    mov rax, r13
.out:
    pop r13
    pop r12
    pop rbx
    ret

; DIR *opendir(const char *path)
; A directory stream holds a 64 byte path, the next entry index and one
; 80 byte dirent with d_ino, d_type and a 64 byte name.
opendir:
    push rbx
    push r12
    push r13
    sub rsp, 32
    mov rbx, rdi
    test rbx, rbx
    jz .inval
    mov rdi, rbx
    call strlen
    mov r12, rax
    cmp r12, XKD_PATH_MAX
    ja .toolong
    mov rdi, rbx
    mov rsi, rsp
    call stat
    test rax, rax
    jnz .fail
    cmp dword [rsp], 1
    jne .notdir
    mov edi, 160
    call malloc
    test rax, rax
    jz .fail
    mov r13, rax
    mov rdi, r13
    xor esi, esi
    mov edx, 160
    call memset
    mov rdi, r13
    mov rsi, rbx
    mov rdx, r12
    call memcpy
    mov rax, r13
    jmp .out
.inval:
    mov dword [rel errno], EINVAL
    xor eax, eax
    jmp .out
.toolong:
    mov dword [rel errno], ENAMETOOLONG
    xor eax, eax
    jmp .out
.notdir:
    mov dword [rel errno], ENOTDIR
    xor eax, eax
    jmp .out
.fail:
    xor eax, eax
.out:
    add rsp, 32
    pop r13
    pop r12
    pop rbx
    ret

; struct dirent *readdir(DIR *dir)
; Returns the next entry, or NULL at the end and on error (errno set).
readdir:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, 8
    mov rbx, rdi
    test rbx, rbx
    jnz .ok
    mov dword [rel errno], EINVAL
    xor eax, eax
    jmp .out
.ok:
    mov rdi, rbx
    call strlen
    mov r12, rax
    mov r13, [rbx + 64]
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    lea rcx, [rbx + 72 + 16]
    mov r8d, XKD_PATH_MAX
    mov eax, SYS_READDIR
    int 0x80
    test rax, rax
    js .err
    jz .end
    inc r13
    mov [rbx + 64], r13
    mov byte [rbx + 72 + 16 + rax], 0
    mov qword [rbx + 72], 0
    mov byte [rbx + 72 + 8], 0
    lea rax, [rbx + 72]
    jmp .out
.end:
    xor eax, eax
    jmp .out
.err:
    neg eax
    mov [rel errno], eax
    xor eax, eax
.out:
    add rsp, 8
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; int closedir(DIR *dir)
closedir:
    test rdi, rdi
    jnz .ok
    mov dword [rel errno], EINVAL
    mov rax, -1
    ret
.ok:
    sub rsp, 8
    call free
    xor eax, eax
    add rsp, 8
    ret

; Internal printf core. rdi = output buffer, rsi = capacity, rdx = format,
; rcx = saved variadic argument slots. Supports %% %c %s %d %i %u %x %X %p
; with -, 0, width and the l, z and h length letters (ignored). Returns the
; length the full output needs, not counting the terminating NUL.
fmtCore:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 112
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov r15, rcx
    xor ebp, ebp
    xor ebx, ebx
.loop:
    movzx eax, byte [r14]
    test al, al
    jz .done
    inc r14
    cmp al, '%'
    jne .plain
    xor r8d, r8d
    xor r9d, r9d
.flags:
    movzx eax, byte [r14]
    cmp al, '-'
    jne .flagZero
    or r8d, 1
    inc r14
    jmp .flags
.flagZero:
    cmp al, '0'
    jne .flagSign
    or r8d, 2
    inc r14
    jmp .flags
.flagSign:
    cmp al, '+'
    je .flagSkip
    cmp al, ' '
    je .flagSkip
    jmp .width
.flagSkip:
    inc r14
    jmp .flags
.width:
    movzx eax, byte [r14]
    sub eax, '0'
    cmp eax, 9
    ja .length
    imul r9d, r9d, 10
    add r9d, eax
    cmp r9d, 255
    jbe .widthNext
    mov r9d, 255
.widthNext:
    inc r14
    jmp .width
.length:
    movzx eax, byte [r14]
    cmp al, 'l'
    je .lengthSkip
    cmp al, 'z'
    je .lengthSkip
    cmp al, 'h'
    je .lengthSkip
    jmp .spec
.lengthSkip:
    inc r14
    jmp .length
.spec:
    movzx eax, byte [r14]
    test al, al
    jz .done
    inc r14
    cmp al, '%'
    je .plain
    cmp al, 'c'
    je .specChar
    cmp al, 's'
    je .specStr
    cmp al, 'd'
    je .specDec
    cmp al, 'i'
    je .specDec
    cmp al, 'u'
    je .specUdec
    cmp al, 'x'
    je .specHex
    cmp al, 'X'
    je .specHexUpper
    cmp al, 'p'
    je .specPtr
    push rax
    mov al, '%'
    call .emit
    pop rax
    call .emit
    jmp .loop
.plain:
    call .emit
    jmp .loop
.emit:
    cmp rbp, r13
    jae .emitPast
    mov [r12 + rbp], al
.emitPast:
    inc rbp
    ret
.emitDigits:
    test r10, r10
    jz .digitsDone
    mov al, [rdi]
    call .emit
    inc rdi
    dec r10
    jmp .emitDigits
.digitsDone:
    ret
.emitRep:
    test rcx, rcx
    jz .repDone
.repLoop:
    call .emit
    dec rcx
    jnz .repLoop
.repDone:
    ret
; Fetch the next variadic argument into r10. r15 points at the argument
; descriptor: register argument count, five register slots, stack pointer.
.fetch:
    mov rax, [r15]
    cmp rbx, rax
    jae .fetchStack
    mov r10, [r15 + 8 + rbx * 8]
    inc rbx
    ret
.fetchStack:
    mov rax, rbx
    sub rax, [r15]
    mov r10, [r15 + 48]
    mov r10, [r10 + rax * 8]
    inc rbx
    ret
.specChar:
    call .fetch
    mov rcx, r9
    cmp rcx, 1
    jbe .charNoPad
    dec rcx
    test r8d, 1
    jnz .charNoPad
.charPad:
    mov al, ' '
    call .emit
    dec rcx
    jnz .charPad
.charNoPad:
    mov al, r10b
    call .emit
    test r8d, 1
    jz .loop
    mov rcx, r9
    cmp rcx, 1
    jbe .loop
    dec rcx
.charPad2:
    mov al, ' '
    call .emit
    dec rcx
    jnz .charPad2
    jmp .loop
.specStr:
    call .fetch
    test r10, r10
    jnz .strOk
    lea r10, [rel nullStr]
.strOk:
    mov rdi, r10
    call strlen
    mov r11, rax
    mov rcx, r9
    sub rcx, r11
    jbe .strNoPad
    test r8d, 1
    jnz .strNoPad
.strPad:
    mov al, ' '
    call .emit
    dec rcx
    jnz .strPad
.strNoPad:
    xor rcx, rcx
.strCopy:
    cmp rcx, r11
    jae .strTail
    mov al, [r10 + rcx]
    call .emit
    inc rcx
    jmp .strCopy
.strTail:
    test r8d, 1
    jz .loop
    mov rcx, r9
    sub rcx, r11
    jbe .loop
.strPad2:
    mov al, ' '
    call .emit
    dec rcx
    jnz .strPad2
    jmp .loop
.specDec:
    call .fetch
    xor esi, esi
    test r10, r10
    jns .decPos
    neg r10
    mov sil, '-'
.decPos:
    mov r11d, 10
    jmp .number
.specUdec:
    call .fetch
    xor esi, esi
    mov r11d, 10
    jmp .number
.specHex:
    call .fetch
    xor esi, esi
    mov r11d, 16
    jmp .number
.specHexUpper:
    call .fetch
    xor esi, esi
    mov r11d, 16
    or r8d, 4
    jmp .number
.specPtr:
    call .fetch
    xor esi, esi
    mov r11d, 16
    jmp .number
.number:
    lea rdi, [rsp + 96]
    mov rax, r10
    test rax, rax
    jnz .numLoop
    dec rdi
    mov byte [rdi], '0'
    jmp .numConverted
.numLoop:
    cmp r11d, 16
    jne .numDec
    mov rcx, rax
    and ecx, 15
    shr rax, 4
    jmp .numDigit
.numDec:
    xor edx, edx
    div r11
    mov rcx, rdx
.numDigit:
    cmp ecx, 9
    jbe .numDigitDec
    add ecx, 'a' - 10
    test r8d, 4
    jz .numStore
    sub ecx, 'a' - 'A'
    jmp .numStore
.numDigitDec:
    add ecx, '0'
.numStore:
    dec rdi
    mov [rdi], cl
    test rax, rax
    jnz .numLoop
.numConverted:
    lea rdx, [rsp + 96]
    sub rdx, rdi
    mov r10, rdx
    xor r11d, r11d
    test sil, sil
    setnz r11b
    add rdx, r11
    xor ecx, ecx
    cmp r9, rdx
    jbe .numNoPad
    mov rcx, r9
    sub rcx, rdx
.numNoPad:
    test r8d, 1
    jnz .numLeft
    test r8d, 2
    jz .numSpace
    test sil, sil
    jz .numZero
    mov al, sil
    call .emit
.numZero:
    mov al, '0'
    call .emitRep
    call .emitDigits
    jmp .loop
.numSpace:
    mov al, ' '
    call .emitRep
    test sil, sil
    jz .numSpaceDigits
    mov al, sil
    call .emit
.numSpaceDigits:
    call .emitDigits
    jmp .loop
.numLeft:
    test sil, sil
    jz .numLeftDigits
    mov al, sil
    call .emit
.numLeftDigits:
    call .emitDigits
    mov al, ' '
    call .emitRep
    jmp .loop
.done:
    test r13, r13
    jz .retCount
    mov rax, rbp
    cmp rax, r13
    jb .term
    lea rax, [r13 - 1]
.term:
    mov byte [r12 + rax], 0
.retCount:
    mov rax, rbp
    add rsp, 112
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; int snprintf(char *buf, size_t size, const char *fmt, ...)
snprintf:
    sub rsp, 72
    mov qword [rsp], 3
    mov [rsp + 8], rcx
    mov [rsp + 16], r8
    mov [rsp + 24], r9
    mov qword [rsp + 32], 0
    mov qword [rsp + 40], 0
    lea rax, [rsp + 80]
    mov [rsp + 48], rax
    mov rcx, rsp
    call fmtCore
    add rsp, 72
    ret

; int sprintf(char *buf, const char *fmt, ...)
sprintf:
    sub rsp, 72
    mov qword [rsp], 4
    mov [rsp + 8], rdx
    mov [rsp + 16], rcx
    mov [rsp + 24], r8
    mov [rsp + 32], r9
    mov qword [rsp + 40], 0
    lea rax, [rsp + 80]
    mov [rsp + 48], rax
    mov rdx, rsi
    mov rsi, 0x7fffffff
    mov rcx, rsp
    call fmtCore
    add rsp, 72
    ret

; int printf(const char *fmt, ...)
; Formats into a 1024 byte stack buffer and writes it to descriptor 1.
printf:
    sub rsp, 1096
    mov qword [rsp], 5
    mov [rsp + 8], rsi
    mov [rsp + 16], rdx
    mov [rsp + 24], rcx
    mov [rsp + 32], r8
    mov [rsp + 40], r9
    lea rax, [rsp + 1104]
    mov [rsp + 48], rax
    mov rdx, rdi
    lea rdi, [rsp + 64]
    mov esi, 1024
    mov rcx, rsp
    call fmtCore
    mov [rsp + 1088], rax
    mov rdx, rax
    cmp rdx, 1023
    jbe .lenOk
    mov edx, 1023
.lenOk:
    mov edi, 1
    lea rsi, [rsp + 64]
    mov eax, SYS_WRITE_FD
    int 0x80
    test rax, rax
    js .err
    mov rax, [rsp + 1088]
    add rsp, 1096
    ret
.err:
    neg eax
    mov [rel errno], eax
    mov rax, -1
    add rsp, 1096
    ret

; int puts(const char *s)
puts:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    call strlen
    mov r12, rax
    mov edi, 1
    mov rsi, rbx
    mov rdx, r12
    mov eax, SYS_WRITE_FD
    int 0x80
    test rax, rax
    js .err
    lea rsi, [rel newlineChar]
    mov edi, 1
    mov edx, 1
    mov eax, SYS_WRITE_FD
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
    pop r13
    pop r12
    pop rbx
    ret

; int putchar(int c)
putchar:
    sub rsp, 24
    mov [rsp], dil
    mov edi, 1
    mov rsi, rsp
    mov edx, 1
    mov eax, SYS_WRITE_FD
    int 0x80
    test rax, rax
    js .err
    movzx eax, byte [rsp]
    add rsp, 24
    ret
.err:
    neg eax
    mov [rel errno], eax
    mov rax, -1
    add rsp, 24
    ret
