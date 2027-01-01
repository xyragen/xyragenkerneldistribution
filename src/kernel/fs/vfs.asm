; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Virtual filesystem layer. Routes relative paths to a mounted filesystem by
; longest mount prefix that ends on a path component boundary and dispatches
; node operations through the mount ops table. The root mount (slot 0) is a
; ramfs instance. vfsMount binds a fresh ramfs instance to an existing empty
; directory, vfsUnmount removes that binding, and both run with interrupts
; disabled so the selected filesystem context stays valid during an op.

%include "vfs.inc"

global vfsInit
global vfsMount
global vfsUnmount
global vfsFind
global vfsCreate
global vfsMkdir
global vfsUnlink
global vfsReaddir
global vfsRename
global vfsTruncate
global vfsRead
global vfsWrite
global vfsSize
global vfsType
global vfsStat
global vfsPackId
global vfsCheckFd
global vfsChmod
global vfsChown

extern ramfsInit
extern ramfsOps
extern ramfsBase

section .bss
alignb 16
vfsMounts: resb VFS_MAX_MOUNTS * MNT_STRIDE
vfsStatOut: resb 32
vfsDirBuf: resb 8

section .text

; vfsRoute(rdi = path, esi = length) -> rax = mount record pointer,
; rdx = relative path pointer, ecx = relative length. Falls back to the root
; mount. An exact mount path gives relative length 0.
vfsRoute:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    lea r14, [rel vfsMounts]
    xor r15d, r15d
    mov ebx, 1
.scan:
    cmp ebx, VFS_MAX_MOUNTS
    jae .resolved
    imul rax, rbx, MNT_STRIDE
    lea rcx, [rel vfsMounts]
    add rcx, rax
    cmp dword [rcx + MNT_USED], 0
    je .next
    mov eax, [rcx + MNT_PATHLEN]
    cmp r13d, eax
    jb .next
    cmp eax, r15d
    jbe .next
    xor edx, edx
.cmp:
    cmp edx, eax
    jae .cmpOk
    mov r8b, [r12 + rdx]
    cmp r8b, [rcx + rdx]
    jne .next
    inc edx
    jmp .cmp
.cmpOk:
    cmp r13d, eax
    je .match
    cmp byte [r12 + rax], '/'
    jne .next
.match:
    mov r14, rcx
    mov r15d, eax
.next:
    inc ebx
    jmp .scan
.resolved:
    test r15d, r15d
    jz .root
    cmp r13d, r15d
    je .exact
    lea rdx, [r12 + r15 + 1]
    mov ecx, r13d
    sub ecx, r15d
    dec ecx
    jmp .out
.exact:
    lea rdx, [r12 + r15]
    xor ecx, ecx
    jmp .out
.root:
    mov rdx, r12
    mov ecx, r13d
.out:
    mov rax, r14
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; vfsDecode(edi = node id) -> rax = mount pointer, ecx = raw id, or rax = 0
; when the id has bits outside the mount slot or the mount is unused.
vfsDecode:
    mov eax, edi
    shr eax, 20
    jnz .bad
    mov ecx, edi
    and ecx, 0xFFFF
    test ecx, ecx
    jz .bad
    mov eax, edi
    shr eax, 16
    and eax, 0x0F
    cmp eax, VFS_MAX_MOUNTS
    jae .bad
    imul rax, rax, MNT_STRIDE
    lea rdx, [rel vfsMounts]
    add rax, rdx
    cmp dword [rax + MNT_USED], 0
    je .bad
    ret
.bad:
    xor eax, eax
    ret

; vfsInit(): clears the mount table and mounts a fresh ramfs instance at the
; root.
vfsInit:
    push rdi
    push rcx
    push rax
    pushfq
    cli
    lea rdi, [rel vfsMounts]
    xor eax, eax
    mov ecx, (VFS_MAX_MOUNTS * MNT_STRIDE) / 8
    cld
    rep stosq
    xor edi, edi
    call ramfsInit
    lea rcx, [rel vfsMounts]
    mov dword [rcx + MNT_USED], 1
    mov dword [rcx + MNT_SLOT], 0
    mov dword [rcx + MNT_PATHLEN], 0
    lea rdx, [rel ramfsOps]
    mov [rcx + MNT_OPS], rdx
    mov [rcx + MNT_CTX], rax
    popfq
    pop rax
    pop rcx
    pop rdi
    ret

; vfsMount(rdi = path, esi = length, edx = fs type) -> eax = 0 ok, -1 fail.
; The path must name an existing empty directory. The new mount gets a fresh
; ramfs instance in the next free slot; fs type 1 is ramfs.
vfsMount:
    push rbx
    push r12
    push r13
    push r14
    pushfq
    cli
    mov r12, rdi
    mov r13d, esi
    mov r14d, edx
    cmp r14d, VFS_FS_RAMFS
    jne .fail
    test r13d, r13d
    jz .fail
    cmp r13d, RAMFS_NAME_MAX
    ja .fail
    mov rdi, r12
    mov esi, r13d
    call vfsFind
    cmp eax, -1
    je .fail
    mov rdi, r12
    mov esi, r13d
    lea rdx, [rel vfsStatOut]
    call vfsStat
    test eax, eax
    jnz .fail
    cmp dword [rel vfsStatOut], 1
    jne .fail
    mov rdi, r12
    mov esi, r13d
    xor edx, edx
    lea rcx, [rel vfsDirBuf]
    mov r8d, 1
    call vfsReaddir
    test rax, rax
    jnz .fail
    mov ebx, 1
.slotLoop:
    cmp ebx, VFS_MAX_MOUNTS
    jae .fail
    imul rax, rbx, MNT_STRIDE
    lea rcx, [rel vfsMounts]
    add rcx, rax
    cmp dword [rcx + MNT_USED], 0
    je .slotFound
    inc ebx
    jmp .slotLoop
.slotFound:
    push rcx
    mov edi, ebx
    call ramfsInit
    pop rcx
    test rax, rax
    jz .fail
    mov dword [rcx + MNT_PATHLEN], r13d
    mov dword [rcx + MNT_SLOT], ebx
    mov [rcx + MNT_CTX], rax
    lea rdx, [rel ramfsOps]
    mov [rcx + MNT_OPS], rdx
    xor edx, edx
.copy:
    cmp edx, r13d
    jae .copied
    mov al, [r12 + rdx]
    mov [rcx + rdx], al
    inc edx
    jmp .copy
.copied:
    mov dword [rcx + MNT_USED], 1
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    popfq
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; vfsUnmount(rdi = path, esi = length) -> eax = 0 ok, -1 when no mount has
; that exact path or another mount lies below it. The mount content is
; dropped and the mount point directory of the parent filesystem shows
; again.
vfsUnmount:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    pushfq
    cli
    mov r12, rdi
    mov r13d, esi
    test r13d, r13d
    jz .fail
    mov ebx, 1
.find:
    cmp ebx, VFS_MAX_MOUNTS
    jae .fail
    imul rax, rbx, MNT_STRIDE
    lea rcx, [rel vfsMounts]
    add rcx, rax
    cmp dword [rcx + MNT_USED], 0
    je .findNext
    cmp [rcx + MNT_PATHLEN], r13d
    jne .findNext
    xor edx, edx
.cmp:
    cmp edx, r13d
    jae .found
    mov al, [r12 + rdx]
    cmp al, [rcx + rdx]
    jne .findNext
    inc edx
    jmp .cmp
.findNext:
    inc ebx
    jmp .find
.found:
    mov rbp, rcx
    ; Reject when another mount path starts with this path plus a slash.
    mov r14d, 1
.nested:
    cmp r14d, VFS_MAX_MOUNTS
    jae .doUnmount
    imul rax, r14, MNT_STRIDE
    lea rcx, [rel vfsMounts]
    add rcx, rax
    cmp r14d, ebx
    je .nestedNext
    cmp dword [rcx + MNT_USED], 0
    je .nestedNext
    mov eax, [rcx + MNT_PATHLEN]
    cmp eax, r13d
    jbe .nestedNext
    cmp byte [rcx + r13], '/'
    jne .nestedNext
    xor edx, edx
.nestedCmp:
    cmp edx, r13d
    jae .fail
    mov al, [r12 + rdx]
    cmp al, [rcx + rdx]
    jne .nestedNext
    inc edx
    jmp .nestedCmp
.nestedNext:
    inc r14d
    jmp .nested
.doUnmount:
    mov dword [rbp + MNT_USED], 0
    mov dword [rbp + MNT_PATHLEN], 0
    mov dword [rbp + MNT_SLOT], 0
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    popfq
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; vfsFind(rdi = path, esi = length) -> eax = node id or -1.
vfsFind:
    push rbx
    pushfq
    cli
    call vfsRoute
    mov rbx, rax
    mov rdi, rdx
    mov esi, ecx
    mov rcx, [rbx + MNT_CTX]
    mov [rel ramfsBase], rcx
    mov rax, [rbx + MNT_OPS]
    call [rax + OPS_FIND]
    test eax, eax
    js .out
    mov ecx, [rbx + MNT_SLOT]
    shl ecx, VFS_NODE_SLOT_SHIFT
    or eax, ecx
.out:
    popfq
    pop rbx
    ret

; vfsCreate(rdi = path, esi = length) -> eax = node id or -1.
vfsCreate:
    push rbx
    pushfq
    cli
    call vfsRoute
    mov rbx, rax
    mov rdi, rdx
    mov esi, ecx
    mov rcx, [rbx + MNT_CTX]
    mov [rel ramfsBase], rcx
    mov rax, [rbx + MNT_OPS]
    call [rax + OPS_CREATE]
    test eax, eax
    js .out
    mov ecx, [rbx + MNT_SLOT]
    shl ecx, VFS_NODE_SLOT_SHIFT
    or eax, ecx
.out:
    popfq
    pop rbx
    ret

; vfsMkdir(rdi = path, esi = length) -> eax = node id or -1.
vfsMkdir:
    push rbx
    pushfq
    cli
    call vfsRoute
    mov rbx, rax
    mov rdi, rdx
    mov esi, ecx
    mov rcx, [rbx + MNT_CTX]
    mov [rel ramfsBase], rcx
    mov rax, [rbx + MNT_OPS]
    call [rax + OPS_MKDIR]
    test eax, eax
    js .out
    mov ecx, [rbx + MNT_SLOT]
    shl ecx, VFS_NODE_SLOT_SHIFT
    or eax, ecx
.out:
    popfq
    pop rbx
    ret

; vfsUnlink(rdi = path, esi = length) -> eax = 0 ok, -1 fail.
vfsUnlink:
    push rbx
    pushfq
    cli
    call vfsRoute
    mov rbx, rax
    mov rdi, rdx
    mov esi, ecx
    mov rcx, [rbx + MNT_CTX]
    mov [rel ramfsBase], rcx
    mov rax, [rbx + MNT_OPS]
    call [rax + OPS_UNLINK]
    popfq
    pop rbx
    ret

; vfsReaddir(rdi = path, esi = length, edx = index, rcx = buffer,
; r8 = capacity) -> rax = name length, 0 at end, or -1 fail.
vfsReaddir:
    push rbx
    push r12
    push r13
    push r14
    push r15
    pushfq
    cli
    mov r12, rdi
    mov r13d, esi
    mov r14d, edx
    mov r15, rcx
    mov rbx, r8
    call vfsRoute
    mov r9, rax
    mov rdi, rdx
    mov esi, ecx
    mov edx, r14d
    mov rcx, r15
    mov r8, rbx
    mov r10, [r9 + MNT_CTX]
    mov [rel ramfsBase], r10
    mov r11, [r9 + MNT_OPS]
    call [r11 + OPS_READDIR]
    popfq
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; vfsRename(rdi = old path, esi = old length, rdx = new path,
; ecx = new length) -> eax = 0 ok, -1 fail. Both paths must resolve to the
; same mount, so a rename cannot cross a mount point.
vfsRename:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    pushfq
    cli
    sub rsp, 8
    mov r12, rdi
    mov r13d, esi
    mov r14, rdx
    mov r15d, ecx
    call vfsRoute
    mov rbx, rax
    mov rbp, rdx
    mov [rsp], ecx
    mov rdi, r14
    mov esi, r15d
    call vfsRoute
    cmp rax, rbx
    jne .fail
    mov r9, rdx
    mov r10d, ecx
    mov rdi, rbp
    mov esi, [rsp]
    mov rdx, r9
    mov ecx, r10d
    mov r11, [rbx + MNT_CTX]
    mov [rel ramfsBase], r11
    mov rax, [rbx + MNT_OPS]
    call [rax + OPS_RENAME]
    jmp .out
.fail:
    mov eax, -1
.out:
    add rsp, 8
    popfq
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; vfsTruncate(edi = node id) -> eax = 0 ok, -1 fail.
vfsTruncate:
    push rbx
    pushfq
    cli
    call vfsDecode
    test rax, rax
    jz .fail
    mov rbx, rax
    mov edi, ecx
    mov rdx, [rbx + MNT_CTX]
    mov [rel ramfsBase], rdx
    mov rax, [rbx + MNT_OPS]
    call [rax + OPS_TRUNCATE]
    jmp .out
.fail:
    mov eax, -1
.out:
    popfq
    pop rbx
    ret

; vfsSize(edi = node id) -> eax = size or -1.
vfsSize:
    push rbx
    pushfq
    cli
    call vfsDecode
    test rax, rax
    jz .fail
    mov rbx, rax
    mov edi, ecx
    mov rdx, [rbx + MNT_CTX]
    mov [rel ramfsBase], rdx
    mov rax, [rbx + MNT_OPS]
    call [rax + OPS_SIZE]
    jmp .out
.fail:
    mov eax, -1
.out:
    popfq
    pop rbx
    ret

; vfsType(edi = node id) -> eax = 0 file, 1 directory, -1 fail.
vfsType:
    push rbx
    pushfq
    cli
    call vfsDecode
    test rax, rax
    jz .fail
    mov rbx, rax
    mov edi, ecx
    mov rdx, [rbx + MNT_CTX]
    mov [rel ramfsBase], rdx
    mov rax, [rbx + MNT_OPS]
    call [rax + OPS_TYPE]
    jmp .out
.fail:
    mov eax, -1
.out:
    popfq
    pop rbx
    ret

; vfsRead(edi = node id, esi = offset, rdx = kernel destination,
; ecx = length) -> eax = bytes read or -1.
vfsRead:
    push rbx
    push r12
    push r13
    pushfq
    cli
    mov r12, rdx
    mov r13d, ecx
    call vfsDecode
    test rax, rax
    jz .fail
    mov rbx, rax
    mov edi, ecx
    mov rdx, r12
    mov ecx, r13d
    mov r8, [rbx + MNT_CTX]
    mov [rel ramfsBase], r8
    mov rax, [rbx + MNT_OPS]
    call [rax + OPS_READ]
    jmp .out
.fail:
    mov eax, -1
.out:
    popfq
    pop r13
    pop r12
    pop rbx
    ret

; vfsWrite(edi = node id, esi = offset, rdx = kernel source,
; ecx = length) -> eax = bytes written or -1.
vfsWrite:
    push rbx
    push r12
    push r13
    pushfq
    cli
    mov r12, rdx
    mov r13d, ecx
    call vfsDecode
    test rax, rax
    jz .fail
    mov rbx, rax
    mov edi, ecx
    mov rdx, r12
    mov ecx, r13d
    mov r8, [rbx + MNT_CTX]
    mov [rel ramfsBase], r8
    mov rax, [rbx + MNT_OPS]
    call [rax + OPS_WRITE]
    jmp .out
.fail:
    mov eax, -1
.out:
    popfq
    pop r13
    pop r12
    pop rbx
    ret

; vfsStat(rdi = path, esi = length, rdx = out buffer) -> eax = 0 ok, -1 fail.
; Writes the node type at [rdx] and the size at [rdx + 4]. An exact mount
; path reports a directory with size 0.
vfsStat:
    push rbx
    push r12
    push r13
    pushfq
    cli
    mov r12, rdx
    mov r13d, esi
    call vfsRoute
    mov rbx, rax
    test ecx, ecx
    jnz .toFs
    test r13d, r13d
    jz .toFs
    mov dword [r12], 1
    mov dword [r12 + 4], 0
    mov dword [r12 + 8], MODE_DIR
    mov dword [r12 + 12], 0
    mov dword [r12 + 16], 0
    mov dword [r12 + 20], 0
    xor eax, eax
    jmp .out
.toFs:
    mov rdi, rdx
    mov esi, ecx
    mov rdx, r12
    mov rcx, [rbx + MNT_CTX]
    mov [rel ramfsBase], rcx
    mov rax, [rbx + MNT_OPS]
    call [rax + OPS_STAT]
.out:
    popfq
    pop r13
    pop r12
    pop rbx
    ret

; vfsPackId(edi = node id) -> eax = packed descriptor word or -1. The word
; holds the raw id in bits 0..7, the mount slot in bits 8..15 and the node
; generation in bits 16..31.
vfsPackId:
    push rbx
    push r12
    push r13
    pushfq
    cli
    mov r12d, edi
    call vfsDecode
    test rax, rax
    jz .fail
    mov rbx, rax
    mov r13d, ecx
    mov edi, ecx
    mov rdx, [rbx + MNT_CTX]
    mov [rel ramfsBase], rdx
    mov rax, [rbx + MNT_OPS]
    call [rax + OPS_PACKID]
    test eax, eax
    js .fail
    mov ecx, [rbx + MNT_SLOT]
    shl ecx, 8
    movzx edx, r13w
    or ecx, edx
    and eax, 0xFFFF0000
    or eax, ecx
    jmp .out
.fail:
    mov eax, -1
.out:
    popfq
    pop r13
    pop r12
    pop rbx
    ret

; vfsChmod(rdi = path, esi = length, edx = mode) -> eax = 0 ok, -1 fail.
vfsChmod:
    push rbx
    push r12
    pushfq
    cli
    mov r12d, edx
    call vfsFind
    test eax, eax
    js .fail
    mov edi, eax
    call vfsDecode
    test rax, rax
    jz .fail
    mov rbx, rax
    mov edi, ecx
    mov esi, r12d
    mov rdx, [rbx + MNT_CTX]
    mov [rel ramfsBase], rdx
    mov rax, [rbx + MNT_OPS]
    call [rax + OPS_CHMOD]
    jmp .out
.fail:
    mov eax, -1
.out:
    popfq
    pop r12
    pop rbx
    ret

; vfsChown(rdi = path, esi = length, edx = uid, ecx = gid) -> eax = 0 ok,
; -1 fail. A value of -1 leaves that owner field unchanged.
vfsChown:
    push rbx
    push r12
    push r13
    pushfq
    cli
    mov r12d, edx
    mov r13d, ecx
    call vfsFind
    test eax, eax
    js .fail
    mov edi, eax
    call vfsDecode
    test rax, rax
    jz .fail
    mov rbx, rax
    mov edi, ecx
    mov esi, r12d
    mov edx, r13d
    mov rcx, [rbx + MNT_CTX]
    mov [rel ramfsBase], rcx
    mov rax, [rbx + MNT_OPS]
    call [rax + OPS_CHOWN]
    jmp .out
.fail:
    mov eax, -1
.out:
    popfq
    pop r13
    pop r12
    pop rbx
    ret

; vfsCheckFd(edi = packed descriptor word) -> eax = node id or -1 when the
; mount slot is unused, the raw id is zero or the node is gone or its
; generation changed.
vfsCheckFd:
    push rbx
    push r12
    pushfq
    cli
    mov r12d, edi
    test r12d, 0xFF
    jz .fail
    mov ecx, r12d
    shr ecx, 8
    and ecx, 0xFF
    cmp ecx, VFS_MAX_MOUNTS
    jae .fail
    imul rbx, rcx, MNT_STRIDE
    lea rax, [rel vfsMounts]
    add rbx, rax
    cmp dword [rbx + MNT_USED], 0
    je .fail
    mov eax, r12d
    and eax, 0xFFFF0000
    mov ecx, r12d
    and ecx, 0xFF
    or eax, ecx
    mov edi, eax
    mov rdx, [rbx + MNT_CTX]
    mov [rel ramfsBase], rdx
    mov rax, [rbx + MNT_OPS]
    call [rax + OPS_CHECKFD]
    test eax, eax
    js .fail
    mov ecx, [rbx + MNT_SLOT]
    shl ecx, VFS_NODE_SLOT_SHIFT
    or eax, ecx
    jmp .out
.fail:
    mov eax, -1
.out:
    popfq
    pop r12
    pop rbx
    ret
