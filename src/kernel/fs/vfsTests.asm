; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Virtual filesystem and mount point tests: mount rejects, path routing by
; longest mount prefix, per mount isolation, mount point directory stat and
; readdir, cross mount rename reject, packed descriptor mount bits, nested
; mounts and unmount rules.

global runVfsTests

extern testPass
extern testFail
extern vfsInit
extern vfsMount
extern vfsUnmount
extern vfsFind
extern vfsCreate
extern vfsMkdir
extern vfsUnlink
extern vfsReaddir
extern vfsRename
extern vfsRead
extern vfsWrite
extern vfsSize
extern vfsType
extern vfsStat
extern vfsPackId
extern vfsCheckFd

section .rodata
nameVfs: db "vfs mount points", 0
reasonVfs: db "vfs mount routing, isolation, descriptor or unmount check failed", 0

mntName: db "mnt"
rootFileName: db "rootf"
busyName: db "busy"
busyFile: db "busy/f"
missingName: db "nope"
mntFile: db "mnt/inner"
innerName: db "inner"
mntRename: db "mnt/inner2"
mntCross: db "mnt/x"
mntNew: db "mnt/new"
nestedMnt: db "mnt/sub"
nestedFile: db "mnt/sub/deep"
nestedNew: db "mnt/sub/nf"
nestedData: db "nest"
nestedOuter: db "mnt/nf"
keepFile: db "mnt/keep"
freshFile: db "mnt/fresh"
freshName: db "fresh"
rootData: db "root"
mntData: db "mnt"
keepData: db "keep"

section .bss
alignb 16
ioBuf: resb 16
statBuf: resb 16
dirBuf: resb 16
alignb 4
rootId: resd 1
mntId: resd 1
oldFd: resd 1
newFd: resd 1

section .text
runVfsTests:
    push rbx
    push r12
    push r13
    push r14

    call vfsInit

    ; Root files and a non-empty directory for mount rejects.
    lea rdi, [rel mntName]
    mov esi, 3
    call vfsMkdir
    test eax, eax
    js .fail
    lea rdi, [rel rootFileName]
    mov esi, 5
    call vfsCreate
    test eax, eax
    js .fail
    mov [rel rootId], eax
    mov edi, eax
    xor esi, esi
    lea rdx, [rel rootData]
    mov ecx, 4
    call vfsWrite
    cmp eax, 4
    jne .fail
    lea rdi, [rel busyName]
    mov esi, 4
    call vfsMkdir
    test eax, eax
    js .fail
    lea rdi, [rel busyFile]
    mov esi, 6
    call vfsCreate
    test eax, eax
    js .fail

    ; Mount rejects: missing path, file, non-empty directory, bad fs type.
    lea rdi, [rel missingName]
    mov esi, 4
    mov edx, 1
    call vfsMount
    cmp eax, -1
    jne .fail
    lea rdi, [rel rootFileName]
    mov esi, 5
    mov edx, 1
    call vfsMount
    cmp eax, -1
    jne .fail
    lea rdi, [rel busyName]
    mov esi, 4
    mov edx, 1
    call vfsMount
    cmp eax, -1
    jne .fail
    lea rdi, [rel mntName]
    mov esi, 3
    mov edx, 2
    call vfsMount
    cmp eax, -1
    jne .fail

    ; Mount a fresh ramfs instance on mnt and reject a duplicate mount.
    lea rdi, [rel mntName]
    mov esi, 3
    mov edx, 1
    call vfsMount
    test eax, eax
    jnz .fail
    lea rdi, [rel mntName]
    mov esi, 3
    mov edx, 1
    call vfsMount
    cmp eax, -1
    jne .fail

    ; Files created under mnt live in the mounted instance only.
    lea rdi, [rel mntFile]
    mov esi, 9
    call vfsCreate
    test eax, eax
    js .fail
    mov [rel mntId], eax
    mov edi, eax
    xor esi, esi
    lea rdx, [rel mntData]
    mov ecx, 3
    call vfsWrite
    cmp eax, 3
    jne .fail
    lea rdi, [rel innerName]
    mov esi, 5
    call vfsFind
    cmp eax, -1
    jne .fail
    lea rdi, [rel mntFile]
    mov esi, 9
    call vfsFind
    cmp eax, [rel mntId]
    jne .fail
    mov edi, [rel mntId]
    call vfsSize
    cmp eax, 3
    jne .fail
    mov edi, [rel mntId]
    call vfsType
    test eax, eax
    jnz .fail
    mov edi, [rel rootId]
    call vfsSize
    cmp eax, 4
    jne .fail
    mov edi, [rel rootId]
    xor esi, esi
    lea rdx, [rel ioBuf]
    mov ecx, 8
    call vfsRead
    cmp eax, 4
    jne .fail
    cmp dword [rel ioBuf], 'root'
    jne .fail
    mov edi, [rel mntId]
    xor esi, esi
    lea rdx, [rel ioBuf]
    mov ecx, 8
    call vfsRead
    cmp eax, 3
    jne .fail
    cmp byte [rel ioBuf], 'm'
    jne .fail
    cmp byte [rel ioBuf + 2], 't'
    jne .fail

    ; Stat of an exact mount path reports a directory and its files work.
    lea rdi, [rel mntName]
    mov esi, 3
    lea rdx, [rel statBuf]
    call vfsStat
    test eax, eax
    jnz .fail
    cmp dword [rel statBuf], 1
    jne .fail
    cmp dword [rel statBuf + 4], 0
    jne .fail
    lea rdi, [rel mntFile]
    mov esi, 9
    lea rdx, [rel statBuf]
    call vfsStat
    test eax, eax
    jnz .fail
    cmp dword [rel statBuf], 0
    jne .fail
    cmp dword [rel statBuf + 4], 3
    jne .fail

    ; Root readdir shows the mount point directory but not mounted files.
    xor edi, edi
    xor esi, esi
    xor edx, edx
    lea rcx, [rel dirBuf]
    mov r8d, 8
    call vfsReaddir
    cmp rax, 3
    jne .fail
    cmp byte [rel dirBuf], 'm'
    jne .fail
    xor edi, edi
    xor esi, esi
    mov edx, 3
    lea rcx, [rel dirBuf]
    mov r8d, 8
    call vfsReaddir
    test rax, rax
    jnz .fail
    ; Readdir of the exact mount path lists the mounted root.
    lea rdi, [rel mntName]
    mov esi, 3
    xor edx, edx
    lea rcx, [rel dirBuf]
    mov r8d, 8
    call vfsReaddir
    cmp rax, 5
    jne .fail
    cmp byte [rel dirBuf], 'i'
    jne .fail
    lea rdi, [rel mntName]
    mov esi, 3
    mov edx, 1
    lea rcx, [rel dirBuf]
    mov r8d, 8
    call vfsReaddir
    test rax, rax
    jnz .fail

    ; The mount point cannot be unlinked and a rename cannot cross mounts.
    lea rdi, [rel mntName]
    mov esi, 3
    call vfsUnlink
    cmp eax, -1
    jne .fail
    lea rdi, [rel rootFileName]
    mov esi, 5
    lea rdx, [rel mntCross]
    mov ecx, 5
    call vfsRename
    cmp eax, -1
    jne .fail

    ; Rename inside the mount keeps the data and the node id.
    lea rdi, [rel mntFile]
    mov esi, 9
    lea rdx, [rel mntRename]
    mov ecx, 10
    call vfsRename
    test eax, eax
    jnz .fail
    lea rdi, [rel mntFile]
    mov esi, 9
    call vfsFind
    cmp eax, -1
    jne .fail
    lea rdi, [rel mntRename]
    mov esi, 10
    call vfsFind
    cmp eax, [rel mntId]
    jne .fail

    ; Packed descriptors carry the mount slot and are invalidated on unlink.
    mov edi, [rel mntId]
    call vfsPackId
    test eax, eax
    js .fail
    jz .fail
    mov [rel oldFd], eax
    mov edi, eax
    call vfsCheckFd
    cmp eax, [rel mntId]
    jne .fail
    mov edi, [rel rootId]
    call vfsPackId
    test eax, eax
    js .fail
    mov [rel newFd], eax
    mov edi, eax
    call vfsCheckFd
    cmp eax, [rel rootId]
    jne .fail
    lea rdi, [rel mntRename]
    mov esi, 10
    call vfsUnlink
    test eax, eax
    jnz .fail
    mov edi, [rel oldFd]
    call vfsCheckFd
    cmp eax, -1
    jne .fail
    mov edi, [rel newFd]
    call vfsCheckFd
    cmp eax, [rel rootId]
    jne .fail
    ; Reusing the slot in the mounted instance gives a new generation.
    lea rdi, [rel mntNew]
    mov esi, 7
    call vfsCreate
    test eax, eax
    js .fail
    mov r12d, eax
    mov edi, eax
    call vfsPackId
    test eax, eax
    js .fail
    cmp eax, [rel oldFd]
    je .fail
    mov [rel oldFd], eax
    mov edi, eax
    call vfsCheckFd
    cmp eax, r12d
    jne .fail

    ; Nested mount on the empty directory mnt/sub routes longer paths to a
    ; third ramfs instance while shorter paths stay in the parent mount.
    lea rdi, [rel nestedMnt]
    mov esi, 7
    call vfsMkdir
    test eax, eax
    js .fail
    lea rdi, [rel keepFile]
    mov esi, 8
    call vfsCreate
    test eax, eax
    js .fail
    mov edi, eax
    xor esi, esi
    lea rdx, [rel keepData]
    mov ecx, 4
    call vfsWrite
    cmp eax, 4
    jne .fail
    lea rdi, [rel nestedMnt]
    mov esi, 7
    mov edx, 1
    call vfsMount
    test eax, eax
    jnz .fail
    lea rdi, [rel nestedNew]
    mov esi, 10
    call vfsCreate
    test eax, eax
    js .fail
    mov r12d, eax
    mov edi, eax
    xor esi, esi
    lea rdx, [rel nestedData]
    mov ecx, 4
    call vfsWrite
    cmp eax, 4
    jne .fail
    lea rdi, [rel nestedFile]
    mov esi, 12
    call vfsFind
    cmp eax, -1
    jne .fail
    lea rdi, [rel nestedOuter]
    mov esi, 6
    call vfsFind
    cmp eax, -1
    jne .fail
    lea rdi, [rel keepFile]
    mov esi, 8
    call vfsFind
    test eax, eax
    js .fail
    mov edi, eax
    xor esi, esi
    lea rdx, [rel ioBuf]
    mov ecx, 8
    call vfsRead
    cmp eax, 4
    jne .fail
    cmp dword [rel ioBuf], 'keep'
    jne .fail

    ; Unmount rules: a mount with a nested mount stays, unmount restores the
    ; hidden inner files and remounting gives an empty instance.
    lea rdi, [rel mntName]
    mov esi, 3
    call vfsUnmount
    cmp eax, -1
    jne .fail
    lea rdi, [rel nestedMnt]
    mov esi, 7
    call vfsUnmount
    test eax, eax
    jnz .fail
    lea rdi, [rel nestedNew]
    mov esi, 10
    call vfsFind
    cmp eax, -1
    jne .fail
    lea rdi, [rel nestedMnt]
    mov esi, 7
    lea rdx, [rel statBuf]
    call vfsStat
    test eax, eax
    jnz .fail
    cmp dword [rel statBuf], 1
    jne .fail
    lea rdi, [rel mntName]
    mov esi, 3
    call vfsUnmount
    test eax, eax
    jnz .fail
    lea rdi, [rel keepFile]
    mov esi, 8
    call vfsFind
    cmp eax, -1
    jne .fail
    lea rdi, [rel mntName]
    mov esi, 3
    lea rdx, [rel statBuf]
    call vfsStat
    test eax, eax
    jnz .fail
    cmp dword [rel statBuf], 1
    jne .fail
    lea rdi, [rel mntName]
    mov esi, 3
    xor edx, edx
    lea rcx, [rel dirBuf]
    mov r8d, 8
    call vfsReaddir
    test rax, rax
    jnz .fail
    lea rdi, [rel mntName]
    mov esi, 3
    call vfsUnmount
    cmp eax, -1
    jne .fail
    lea rdi, [rel mntName]
    mov esi, 3
    mov edx, 1
    call vfsMount
    test eax, eax
    jnz .fail
    lea rdi, [rel keepFile]
    mov esi, 8
    call vfsFind
    cmp eax, -1
    jne .fail
    lea rdi, [rel freshFile]
    mov esi, 9
    call vfsCreate
    test eax, eax
    js .fail
    call vfsInit
    lea rdi, [rel nameVfs]
    call testPass
    jmp .out
.fail:
    call vfsInit
    lea rdi, [rel nameVfs]
    lea rsi, [rel reasonVfs]
    call testFail
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
