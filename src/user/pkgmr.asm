; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; User-space package manager for XKD. The kernel owns storage: block
; drivers, filesystems and the file system calls. This ring 3 module owns
; package handling on top of those calls: install a binary package file
; into pkg/<name>, list installed packages from pkgdb, and remove a package
; together with its files and database record.
;
; Package file format:
;   0..7    magic "XKDPKG1" and a zero byte
;   8..11   u32 package name length, 1 to 32
;   12..15  u32 file count, 1 to 16
;   16..19  u32 reserved, zero
;   20..    package name bytes
;   then for each file: u32 path length, u32 data length, path bytes,
;   data bytes. Paths are single path components with no slash.

%include "userspace.inc"
%include "errno.inc"
%include "libxkd.inc"

extern open
extern close
extern read
extern write
extern mkdir
extern unlink
extern stat
extern strlen
extern memcmp
extern printf
extern puts
extern errno

global pkgSelfTest

section .rodata
pkgRepoDir: db "repo", 0
pkgRepoFile: db "repo/hello.xkp", 0
pkgBadFile: db "repo/bad.xkp", 0
pkgMissingFile: db "repo/missing.xkp", 0
pkgDirName: db "pkg", 0
pkgDbDirName: db "pkgdb", 0
pkgHelloName: db "hello", 0
pkgMissingName: db "nope", 0
pkgHelloDirPath: db "pkg/hello", 0
pkgAppPath: db "pkg/hello/app", 0
pkgDataPath: db "pkg/hello/data", 0
pkgDbHelloPath: db "pkgdb/hello", 0
pkgAppExpect: db "hello app", 10
pkgDataExpect: db "pkg data", 10
pkgListFmt: db "pkg: installed %s", 10, 0
pkgOkMsg: db "user: pkg manager ok", 0

align 4
pkgPackageBlob:
    db "XKDPKG1", 0
    dd 5
    dd 2
    dd 0
    db "hello"
    dd 3
    dd 10
    db "app"
    db "hello app", 10
    dd 4
    dd 9
    db "data"
    db "pkg data", 10
pkgPackageBlobEnd:
pkgBadBlob:
    db "XKDBAD01"
pkgBadBlobEnd:

align 8
pkgStaleTable:
    dq pkgAppPath
    dq pkgDataPath
    dq pkgHelloDirPath
    dq pkgDbHelloPath
    dq pkgRepoFile
    dq pkgBadFile
    dq pkgDirName
    dq pkgDbDirName
    dq pkgRepoDir
    dq 0

section .bss
alignb 8
pkgBuf: resb 4096
pkgReadBuf: resb 128
pkgPathBuf: resb 128
pkgDirBuf: resb 128
pkgNameBuf: resb 64
pkgEntryBuf: resb 64
pkgStatBuf: resb 24
pkgTmpFd: resd 1

section .text

; pkgPath3(rdi = out, rsi = a, rdx = b or 0, rcx = c or 0) -> rax = out.
; Joins up to three components with slashes and appends a NUL byte.
pkgPath3:
    push rbx
    mov rbx, rdi
.copyA:
    mov al, [rsi]
    test al, al
    jz .afterA
    mov [rdi], al
    inc rdi
    inc rsi
    jmp .copyA
.afterA:
    test rdx, rdx
    jz .done
    mov byte [rdi], '/'
    inc rdi
.copyB:
    mov al, [rdx]
    test al, al
    jz .afterB
    mov [rdi], al
    inc rdi
    inc rdx
    jmp .copyB
.afterB:
    test rcx, rcx
    jz .done
    mov byte [rdi], '/'
    inc rdi
.copyC:
    mov al, [rcx]
    test al, al
    jz .done
    mov [rdi], al
    inc rdi
    inc rcx
    jmp .copyC
.done:
    mov byte [rdi], 0
    mov rax, rbx
    pop rbx
    ret

; pkgValidName(rdi = pointer, esi = length) -> eax = 1 valid, 0 bad.
; Allows letters, digits, dot, underscore and dash.
pkgValidName:
    test esi, esi
    jz .bad
    cmp esi, 32
    ja .bad
    xor ecx, ecx
.loop:
    cmp ecx, esi
    jae .good
    movzx eax, byte [rdi + rcx]
    cmp al, 'a'
    jb .notLower
    cmp al, 'z'
    jbe .next
.notLower:
    cmp al, 'A'
    jb .notUpper
    cmp al, 'Z'
    jbe .next
.notUpper:
    cmp al, '0'
    jb .notDigit
    cmp al, '9'
    jbe .next
.notDigit:
    cmp al, '.'
    je .next
    cmp al, '_'
    je .next
    cmp al, '-'
    je .next
    jmp .bad
.next:
    inc ecx
    jmp .loop
.good:
    mov eax, 1
    ret
.bad:
    xor eax, eax
    ret

; pkgReadAll(rdi = path, rsi = buffer, edx = capacity) -> rax = bytes read
; or -1. Reads through the kernel file system calls one chunk at a time.
pkgReadAll:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rsi
    mov r13d, edx
    xor esi, esi
    call open
    test rax, rax
    js .fail
    mov rbx, rax
    xor r14d, r14d
.loop:
    cmp r14d, r13d
    jae .done
    mov rdi, rbx
    lea rsi, [r12 + r14]
    mov edx, r13d
    sub edx, r14d
    cmp edx, 1024
    jbe .chunk
    mov edx, 1024
.chunk:
    call read
    test rax, rax
    js .closeFail
    jz .done
    add r14, rax
    jmp .loop
.done:
    mov rdi, rbx
    call close
    test rax, rax
    jnz .fail
    mov rax, r14
    jmp .out
.closeFail:
    mov rdi, rbx
    call close
.fail:
    mov rax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; pkgWriteAll(edi = fd, rsi = buffer, rdx = length) -> eax = 0 ok, -1 fail.
pkgWriteAll:
    push rbx
    push r12
    push r13
    push r14
    mov ebx, edi
    mov r12, rsi
    mov r13, rdx
    xor r14d, r14d
.loop:
    cmp r14, r13
    jae .ok
    mov rdi, rbx
    lea rsi, [r12 + r14]
    mov rdx, r13
    sub rdx, r14
    cmp rdx, 1024
    jbe .chunk
    mov edx, 1024
.chunk:
    call write
    test rax, rax
    jle .fail
    add r14, rax
    jmp .loop
.ok:
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; pkgWriteFile(rdi = path, rsi = data, edx = length) -> eax = 0 ok, -1 fail.
pkgWriteFile:
    push rbx
    push r12
    push r13
    mov r12, rsi
    mov r13d, edx
    mov esi, XKD_O_WRONLY | XKD_O_CREAT | XKD_O_TRUNC
    call open
    test rax, rax
    js .fail
    mov rbx, rax
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    call pkgWriteAll
    test eax, eax
    jnz .closeFail
    mov rdi, rbx
    call close
    test rax, rax
    jnz .fail
    xor eax, eax
    jmp .out
.closeFail:
    mov rdi, rbx
    call close
.fail:
    mov eax, -1
.out:
    pop r13
    pop r12
    pop rbx
    ret

; pkgInstall(rdi = package file path) -> eax = 0 ok, -1 fail.
; Validates the package header and all entries before it creates any node.
pkgInstall:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov rdi, rdi
    lea rsi, [rel pkgBuf]
    mov edx, 4096
    call pkgReadAll
    test rax, rax
    js .fail
    mov r13, rax
    cmp r13, 20
    jb .fail
    lea rbp, [rel pkgBuf]
    mov rax, [rbp]
    mov rcx, 0x0031474B50444B58
    cmp rax, rcx
    jne .fail
    mov r14d, [rbp + 8]
    test r14d, r14d
    jz .fail
    cmp r14d, 32
    ja .fail
    mov r15d, [rbp + 12]
    test r15d, r15d
    jz .fail
    cmp r15d, 16
    ja .fail
    lea rdi, [rbp + 20]
    mov esi, r14d
    call pkgValidName
    test eax, eax
    jz .fail
    lea rdi, [rel pkgNameBuf]
    lea rsi, [rbp + 20]
    mov ecx, r14d
    cld
    rep movsb
    mov byte [rdi], 0
    ; Validate every entry and the exact file length.
    mov ebx, 20
    add ebx, r14d
    mov r12d, r15d
.validLoop:
    test r12d, r12d
    jz .validDone
    lea rax, [rbx + 8]
    cmp rax, r13
    ja .fail
    mov eax, [rbp + rbx]
    test eax, eax
    jz .fail
    cmp eax, 32
    ja .fail
    mov ecx, [rbp + rbx + 4]
    mov edx, eax
    add rdx, rbx
    add rdx, 8
    add rdx, rcx
    cmp rdx, r13
    ja .fail
    push rdx
    lea rdi, [rbp + rbx + 8]
    mov esi, eax
    call pkgValidName
    pop rdx
    test eax, eax
    jz .fail
    mov rbx, rdx
    dec r12d
    jmp .validLoop
.validDone:
    cmp rbx, r13
    jne .fail
    ; Create the package root and the package directory.
    lea rdi, [rel pkgDirName]
    mov esi, 0x1ED
    call mkdir
    test rax, rax
    jz .pkgDirOk
    cmp dword [rel errno], EEXIST
    jne .fail
.pkgDirOk:
    lea rdi, [rel pkgPathBuf]
    lea rsi, [rel pkgDirName]
    lea rdx, [rel pkgNameBuf]
    xor ecx, ecx
    call pkgPath3
    lea rdi, [rel pkgPathBuf]
    mov esi, 0x1ED
    call mkdir
    test rax, rax
    jnz .fail
    lea rdi, [rel pkgDbDirName]
    mov esi, 0x1ED
    call mkdir
    test rax, rax
    jz .dbOk
    cmp dword [rel errno], EEXIST
    jne .fail
.dbOk:
    ; Write each file into the package directory.
    mov ebx, 20
    add ebx, r14d
    mov r12d, r15d
.entryLoop:
    test r12d, r12d
    jz .entriesDone
    mov eax, [rbp + rbx]
    mov ecx, [rbp + rbx + 4]
    mov r15d, ecx
    lea rsi, [rbp + rbx + 8]
    lea rdi, [rel pkgEntryBuf]
    mov ecx, eax
    cld
    rep movsb
    mov byte [rdi], 0
    lea rdi, [rel pkgPathBuf]
    lea rsi, [rel pkgDirName]
    lea rdx, [rel pkgNameBuf]
    lea rcx, [rel pkgEntryBuf]
    call pkgPath3
    lea rdi, [rel pkgPathBuf]
    mov esi, XKD_O_WRONLY | XKD_O_CREAT | XKD_O_TRUNC
    call open
    test rax, rax
    js .fail
    mov [rel pkgTmpFd], eax
    mov edx, [rbp + rbx]
    lea rsi, [rbp + rbx + 8]
    add rsi, rdx
    mov edx, r15d
    mov edi, [rel pkgTmpFd]
    call pkgWriteAll
    test eax, eax
    jnz .closeTmpFail
    mov edi, [rel pkgTmpFd]
    call close
    test rax, rax
    jnz .fail
    mov edx, [rbp + rbx]
    add rdx, r15
    lea rbx, [rbx + rdx + 8]
    dec r12d
    jmp .entryLoop
.closeTmpFail:
    mov edi, [rel pkgTmpFd]
    call close
    jmp .fail
.entriesDone:
    ; Record the installed package in the package database.
    lea rdi, [rel pkgPathBuf]
    lea rsi, [rel pkgDbDirName]
    lea rdx, [rel pkgNameBuf]
    xor ecx, ecx
    call pkgPath3
    lea rdi, [rel pkgPathBuf]
    lea rsi, [rel pkgNameBuf]
    mov edx, r14d
    call pkgWriteFile
    test eax, eax
    jnz .fail
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; pkgList() -> eax = number of installed packages. Prints each name.
pkgList:
    push rbx
    push r12
    xor ebx, ebx
    xor r12d, r12d
.loop:
    lea rdi, [rel pkgDbDirName]
    mov esi, 5
    mov edx, ebx
    lea rcx, [rel pkgEntryBuf]
    mov r8d, 48
    mov eax, SYS_READDIR
    int 0x80
    test rax, rax
    jle .done
    lea rdx, [rel pkgEntryBuf]
    mov byte [rdx + rax], 0
    lea rdi, [rel pkgListFmt]
    mov rsi, rdx
    xor eax, eax
    call printf
    inc ebx
    inc r12d
    jmp .loop
.done:
    mov eax, r12d
    pop r12
    pop rbx
    ret

; pkgRemove(rdi = package name, NUL terminated) -> eax = 0 ok, -1 fail.
; Unlinks every file in pkg/<name>, then the directory and the db record.
pkgRemove:
    push rbx
    push r12
    push r13
    mov r12, rdi
    lea rdi, [rel pkgPathBuf]
    lea rsi, [rel pkgDbDirName]
    mov rdx, r12
    xor ecx, ecx
    call pkgPath3
    lea rdi, [rel pkgPathBuf]
    lea rsi, [rel pkgStatBuf]
    call stat
    test rax, rax
    jnz .fail
    lea rdi, [rel pkgDirBuf]
    lea rsi, [rel pkgDirName]
    mov rdx, r12
    xor ecx, ecx
    call pkgPath3
.childLoop:
    lea rdi, [rel pkgDirBuf]
    call strlen
    mov rsi, rax
    lea rdi, [rel pkgDirBuf]
    xor edx, edx
    lea rcx, [rel pkgEntryBuf]
    mov r8d, 48
    mov eax, SYS_READDIR
    int 0x80
    test rax, rax
    js .fail
    jz .dirEmpty
    lea rdx, [rel pkgEntryBuf]
    mov byte [rdx + rax], 0
    lea rdi, [rel pkgPathBuf]
    lea rsi, [rel pkgDirBuf]
    lea rdx, [rel pkgEntryBuf]
    xor ecx, ecx
    call pkgPath3
    lea rdi, [rel pkgPathBuf]
    call unlink
    test rax, rax
    jnz .fail
    jmp .childLoop
.dirEmpty:
    lea rdi, [rel pkgDirBuf]
    call unlink
    test rax, rax
    jnz .fail
    lea rdi, [rel pkgPathBuf]
    lea rsi, [rel pkgDbDirName]
    mov rdx, r12
    xor ecx, ecx
    call pkgPath3
    lea rdi, [rel pkgPathBuf]
    call unlink
    test rax, rax
    jnz .fail
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop r13
    pop r12
    pop rbx
    ret

; pkgSelfTest() -> eax = 0 ok, -1 fail. Installs, verifies, lists and
; removes a package in the shared file system through the kernel calls.
pkgSelfTest:
    push rbx
    push r12
    push r13
    ; Remove stale nodes from earlier runs.
    lea rbx, [rel pkgStaleTable]
.staleLoop:
    mov rdi, [rbx]
    test rdi, rdi
    jz .staleDone
    call unlink
    add rbx, 8
    jmp .staleLoop
.staleDone:
    ; A missing package file and a short bad package are rejected.
    lea rdi, [rel pkgMissingFile]
    call pkgInstall
    cmp eax, -1
    jne .fail
    lea rdi, [rel pkgRepoDir]
    mov esi, 0x1ED
    call mkdir
    test rax, rax
    jnz .fail
    lea rdi, [rel pkgBadFile]
    lea rsi, [rel pkgBadBlob]
    mov edx, pkgBadBlobEnd - pkgBadBlob
    call pkgWriteFile
    test eax, eax
    jnz .fail
    lea rdi, [rel pkgBadFile]
    call pkgInstall
    cmp eax, -1
    jne .fail
    ; Put a package in the repository and install it.
    lea rdi, [rel pkgRepoFile]
    lea rsi, [rel pkgPackageBlob]
    mov edx, pkgPackageBlobEnd - pkgPackageBlob
    call pkgWriteFile
    test eax, eax
    jnz .fail
    lea rdi, [rel pkgRepoFile]
    call pkgInstall
    test eax, eax
    jnz .fail
    ; The installed files exist with the right size and contents.
    lea rdi, [rel pkgAppPath]
    lea rsi, [rel pkgStatBuf]
    call stat
    test eax, eax
    jnz .fail
    cmp dword [rel pkgStatBuf], 0
    jne .fail
    cmp dword [rel pkgStatBuf + 4], 10
    jne .fail
    lea rdi, [rel pkgAppPath]
    lea rsi, [rel pkgReadBuf]
    mov edx, 64
    call pkgReadAll
    cmp rax, 10
    jne .fail
    lea rdi, [rel pkgReadBuf]
    lea rsi, [rel pkgAppExpect]
    mov edx, 10
    call memcmp
    test eax, eax
    jnz .fail
    lea rdi, [rel pkgDataPath]
    lea rsi, [rel pkgStatBuf]
    call stat
    test eax, eax
    jnz .fail
    cmp dword [rel pkgStatBuf + 4], 9
    jne .fail
    lea rdi, [rel pkgDataPath]
    lea rsi, [rel pkgReadBuf]
    mov edx, 64
    call pkgReadAll
    cmp rax, 9
    jne .fail
    lea rdi, [rel pkgReadBuf]
    lea rsi, [rel pkgDataExpect]
    mov edx, 9
    call memcmp
    test eax, eax
    jnz .fail
    call pkgList
    cmp eax, 1
    jne .fail
    ; A second install of the same package is rejected.
    lea rdi, [rel pkgRepoFile]
    call pkgInstall
    cmp eax, -1
    jne .fail
    ; Removing a missing package fails.
    lea rdi, [rel pkgMissingName]
    call pkgRemove
    cmp eax, -1
    jne .fail
    ; Remove the package and check that its nodes are gone.
    lea rdi, [rel pkgHelloName]
    call pkgRemove
    test eax, eax
    jnz .fail
    lea rdi, [rel pkgAppPath]
    lea rsi, [rel pkgStatBuf]
    call stat
    cmp eax, -1
    jne .fail
    lea rdi, [rel pkgDbHelloPath]
    lea rsi, [rel pkgStatBuf]
    call stat
    cmp eax, -1
    jne .fail
    ; Remove the test repository and the empty package directories.
    lea rdi, [rel pkgBadFile]
    call unlink
    test eax, eax
    jnz .fail
    lea rdi, [rel pkgRepoFile]
    call unlink
    test eax, eax
    jnz .fail
    lea rdi, [rel pkgRepoDir]
    call unlink
    test eax, eax
    jnz .fail
    lea rdi, [rel pkgDirName]
    call unlink
    test eax, eax
    jnz .fail
    lea rdi, [rel pkgDbDirName]
    call unlink
    test eax, eax
    jnz .fail
    lea rdi, [rel pkgOkMsg]
    call puts
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop r13
    pop r12
    pop rbx
    ret
