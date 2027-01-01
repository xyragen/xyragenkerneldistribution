; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; In-memory file system. Sixteen fixed nodes per instance with paths up to
; 48 bytes and files up to 8192 bytes. A node is a file or a directory; the
; root directory is implicit. Paths are slash separated relative names such
; as "dir/file". A node can be created only when its parent directory
; exists. Each mount slot owns one instance table selected through the
; global ramfsBase pointer.

%include "vfs.inc"

global ramfsInit
global ramfsOps
global ramfsBase

%define NODE_NAME       0
%define NODE_NAMELEN    48
%define NODE_SIZE       52
%define NODE_GEN        56
%define NODE_USED       60
%define NODE_TYPE       64
%define NODE_MODE       68
%define NODE_UID        72
%define NODE_GID        76
%define NODE_DATA       80
%define NODE_STRIDE     8272

global ramfsNode
global ramfsPackId
global ramfsCheckFd
global ramfsFind
global ramfsCreate
global ramfsMkdir
global ramfsUnlink
global ramfsReaddir
global ramfsRename
global ramfsTruncate
global ramfsRead
global ramfsWrite
global ramfsSize
global ramfsType
global ramfsStat
global ramfsChmod
global ramfsChown

%define NODE_TYPE_FILE  0
%define NODE_TYPE_DIR   1
%define RAMFS_INSTANCE_STRIDE (RAMFS_MAX_FILES * NODE_STRIDE)

section .bss
alignb 16
ramfsNodes: resb RAMFS_INSTANCES * RAMFS_INSTANCE_STRIDE
ramfsBase: resq 1
ramfsGen: resd 1

section .rodata
align 8
ramfsOps:
    dq ramfsFind
    dq ramfsCreate
    dq ramfsMkdir
    dq ramfsUnlink
    dq ramfsReaddir
    dq ramfsRename
    dq ramfsTruncate
    dq ramfsRead
    dq ramfsWrite
    dq ramfsSize
    dq ramfsType
    dq ramfsStat
    dq ramfsPackId
    dq ramfsCheckFd
    dq ramfsChmod
    dq ramfsChown

section .text

; ramfsInit(edi = instance) -> rax = instance base pointer, or 0 for an out
; of range instance. Selects the instance as active and clears its nodes.
; Instance 0 also resets the generation counter.
ramfsInit:
    push rcx
    push rdx
    xor eax, eax
    cmp edi, RAMFS_INSTANCES
    jae .out
    imul rax, rdi, RAMFS_INSTANCE_STRIDE
    lea rcx, [rel ramfsNodes]
    add rax, rcx
    mov [rel ramfsBase], rax
    test edi, edi
    jnz .keepGen
    mov dword [rel ramfsGen], 0
.keepGen:
    mov rdx, rax
    mov rdi, rax
    xor eax, eax
    mov ecx, RAMFS_INSTANCE_STRIDE / 8
    cld
    rep stosq
    mov rax, rdx
.out:
    pop rdx
    pop rcx
    ret

; ramfsNode(edi = id) -> rax = node pointer or 0 for a bad or free id.
ramfsNode:
    mov eax, edi
    dec eax
    cmp eax, RAMFS_MAX_FILES
    jae .bad
    imul rax, rax, NODE_STRIDE
    mov rcx, [rel ramfsBase]
    add rax, rcx
    cmp dword [rax + NODE_USED], 0
    je .bad
    ret
.bad:
    xor eax, eax
    ret

; ramfsPackId(edi = node id) -> eax = node id in the low 16 bits and the
; node generation in the high 16 bits, or -1 for a bad id.
ramfsPackId:
    push rbx
    mov ebx, edi
    and ebx, 0xFFFF
    mov edi, ebx
    call ramfsNode
    test rax, rax
    jz .bad
    mov eax, [rax + NODE_GEN]
    and eax, 0xFFFF
    test eax, eax
    jz .bad
    shl eax, 16
    or eax, ebx
    pop rbx
    ret
.bad:
    mov eax, -1
    pop rbx
    ret

; ramfsCheckFd(edi = packed fd word) -> eax = node id, or -1 when the node is
; free or its slot was reused with a new generation.
ramfsCheckFd:
    push rbx
    push r12
    mov ebx, edi
    mov r12d, edi
    shr r12d, 16
    and ebx, 0xFFFF
    test ebx, ebx
    jz .bad
    mov edi, ebx
    call ramfsNode
    test rax, rax
    jz .bad
    cmp [rax + NODE_GEN], r12d
    jne .bad
    mov eax, ebx
    jmp .out
.bad:
    mov eax, -1
.out:
    pop r12
    pop rbx
    ret

; ramfsFind(rdi = path, esi = length) -> eax = id 1..16, or -1.
ramfsFind:
    push rbx
    push r12
    push r13
    push r14
    push r15
    test esi, esi
    jz .notFound
    cmp esi, RAMFS_NAME_MAX
    ja .notFound
    mov r12, rdi
    mov r13d, esi
    mov rbx, [rel ramfsBase]
    mov r14d, 1
.loop:
    cmp r14d, RAMFS_MAX_FILES
    ja .notFound
    cmp dword [rbx + NODE_USED], 0
    je .next
    cmp [rbx + NODE_NAMELEN], r13d
    jne .next
    xor ecx, ecx
.cmp:
    cmp ecx, r13d
    jae .found
    mov al, [r12 + rcx]
    cmp al, [rbx + rcx]
    jne .next
    inc ecx
    jmp .cmp
.found:
    mov eax, r14d
    jmp .out
.next:
    add rbx, NODE_STRIDE
    inc r14d
    jmp .loop
.notFound:
    mov eax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ramfsParentOk(rdi = path, esi = length) -> eax = 1 when the parent directory
; exists or is the implicit root, 0 otherwise. A trailing slash is rejected.
ramfsParentOk:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13d, esi
    test r13d, r13d
    jz .bad
    cmp byte [r12], '/'
    je .bad
    cmp r13d, 1
    je .root
    mov ecx, r13d
    dec ecx
.scan:
    cmp ecx, 0
    jl .root
    cmp byte [r12 + rcx], '/'
    je .found
    dec ecx
    jmp .scan
.found:
    lea eax, [ecx + 1]
    cmp eax, r13d
    je .bad
    test ecx, ecx
    jz .root
    mov rdi, r12
    mov esi, ecx
    call ramfsFind
    cmp eax, -1
    je .bad
    mov edi, eax
    call ramfsNode
    test rax, rax
    jz .bad
    cmp dword [rax + NODE_TYPE], NODE_TYPE_DIR
    jne .bad
.root:
    mov eax, 1
    jmp .out
.bad:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret

; ramfsCreateNode(rdi = path, esi = length, edx = node type) -> eax = id or -1.
ramfsCreateNode:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    mov r14d, edx
    test r13d, r13d
    jz .fail
    cmp r13d, RAMFS_NAME_MAX
    ja .fail
    call ramfsFind
    cmp eax, -1
    jne .fail
    mov rdi, r12
    mov esi, r13d
    call ramfsParentOk
    test eax, eax
    jz .fail
    mov rbx, [rel ramfsBase]
    mov r15d, 1
.loop:
    cmp r15d, RAMFS_MAX_FILES
    ja .fail
    cmp dword [rbx + NODE_USED], 0
    je .found
    add rbx, NODE_STRIDE
    inc r15d
    jmp .loop
.found:
    lea rdi, [rbx + NODE_DATA]
    xor eax, eax
    mov ecx, RAMFS_FILE_MAX / 8
    cld
    rep stosq
    xor ecx, ecx
.copy:
    cmp ecx, r13d
    jae .copied
    mov al, [r12 + rcx]
    mov [rbx + rcx], al
    inc ecx
    jmp .copy
.copied:
    mov eax, [rel ramfsGen]
    inc eax
    and eax, 0xFFFF
    jnz .genOk
    inc eax
.genOk:
    mov [rel ramfsGen], eax
    mov [rbx + NODE_GEN], eax
    mov [rbx + NODE_NAMELEN], r13d
    mov dword [rbx + NODE_SIZE], 0
    mov dword [rbx + NODE_USED], 1
    mov [rbx + NODE_TYPE], r14d
    mov eax, MODE_FILE
    cmp r14d, NODE_TYPE_DIR
    jne .modeOk
    mov eax, MODE_DIR
.modeOk:
    mov [rbx + NODE_MODE], eax
    mov dword [rbx + NODE_UID], 0
    mov dword [rbx + NODE_GID], 0
    mov eax, r15d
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

; ramfsCreate(rdi = path, esi = length) -> eax = id or -1 when full, present
; or the parent directory is missing.
ramfsCreate:
    mov edx, NODE_TYPE_FILE
    jmp ramfsCreateNode

; ramfsMkdir(rdi = path, esi = length) -> eax = id or -1.
ramfsMkdir:
    mov edx, NODE_TYPE_DIR
    jmp ramfsCreateNode

; ramfsUnlink(rdi = path, esi = length) -> eax = 0 ok, -1 when missing or the
; directory still has children.
ramfsUnlink:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    call ramfsFind
    cmp eax, -1
    je .fail
    mov edi, eax
    call ramfsNode
    test rax, rax
    jz .fail
    mov r15, rax
    cmp dword [r15 + NODE_TYPE], NODE_TYPE_DIR
    jne .remove
    mov rbx, [rel ramfsBase]
    xor ebp, ebp
.childLoop:
    cmp ebp, RAMFS_MAX_FILES
    jae .remove
    cmp dword [rbx + NODE_USED], 0
    je .next
    cmp rbx, r15
    je .next
    mov eax, [rbx + NODE_NAMELEN]
    lea ecx, [r13d + 1]
    cmp eax, ecx
    jb .next
    xor ecx, ecx
.cmp:
    cmp ecx, r13d
    jae .cmpSlash
    mov al, [rbx + rcx]
    cmp al, [r12 + rcx]
    jne .next
    inc ecx
    jmp .cmp
.cmpSlash:
    cmp byte [rbx + r13], '/'
    je .fail
.next:
    add rbx, NODE_STRIDE
    inc ebp
    jmp .childLoop
.remove:
    mov dword [r15 + NODE_USED], 0
    mov dword [r15 + NODE_NAMELEN], 0
    mov dword [r15 + NODE_SIZE], 0
    mov dword [r15 + NODE_TYPE], 0
    mov dword [r15 + NODE_MODE], 0
    mov dword [r15 + NODE_UID], 0
    mov dword [r15 + NODE_GID], 0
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

; ramfsTruncate(edi = id) -> eax = 0 ok, -1 bad id or directory.
ramfsTruncate:
    call ramfsNode
    test rax, rax
    jz .fail
    cmp dword [rax + NODE_TYPE], NODE_TYPE_FILE
    jne .fail
    mov dword [rax + NODE_SIZE], 0
    xor eax, eax
    ret
.fail:
    mov eax, -1
    ret

; ramfsSize(edi = id) -> eax = size or -1.
ramfsSize:
    call ramfsNode
    test rax, rax
    jz .fail
    mov eax, [rax + NODE_SIZE]
    ret
.fail:
    mov eax, -1
    ret

; ramfsType(edi = id) -> eax = 0 file, 1 directory, -1 bad id.
ramfsType:
    call ramfsNode
    test rax, rax
    jz .fail
    mov eax, [rax + NODE_TYPE]
    ret
.fail:
    mov eax, -1
    ret

; ramfsRead(edi = id, esi = offset, rdx = kernel destination, ecx = length)
; -> eax = bytes read or -1.
ramfsRead:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r13d, esi
    mov r14, rdx
    mov r15d, ecx
    mov edi, r12d
    call ramfsNode
    test rax, rax
    jz .fail
    cmp dword [rax + NODE_TYPE], NODE_TYPE_FILE
    jne .fail
    mov rbx, rax
    mov eax, [rbx + NODE_SIZE]
    cmp r13d, eax
    jae .zero
    sub eax, r13d
    mov ecx, r15d
    cmp ecx, eax
    jbe .lenOk
    mov ecx, eax
.lenOk:
    mov r15d, ecx
    lea rsi, [rbx + NODE_DATA]
    add rsi, r13
    mov rdi, r14
    cld
    rep movsb
    mov eax, r15d
    jmp .out
.zero:
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ramfsWrite(edi = id, esi = offset, rdx = kernel source, ecx = length)
; -> eax = bytes written or -1.
ramfsWrite:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r13d, esi
    mov r14, rdx
    mov r15d, ecx
    mov edi, r12d
    call ramfsNode
    test rax, rax
    jz .fail
    cmp dword [rax + NODE_TYPE], NODE_TYPE_FILE
    jne .fail
    mov rbx, rax
    cmp r13d, RAMFS_FILE_MAX
    jae .zero
    mov eax, RAMFS_FILE_MAX
    sub eax, r13d
    mov ecx, r15d
    cmp ecx, eax
    jbe .lenOk
    mov ecx, eax
.lenOk:
    mov r15d, ecx
    lea rdi, [rbx + NODE_DATA]
    add rdi, r13
    mov rsi, r14
    cld
    rep movsb
    mov eax, r13d
    add eax, r15d
    cmp eax, [rbx + NODE_SIZE]
    jbe .sizeOk
    mov [rbx + NODE_SIZE], eax
.sizeOk:
    mov eax, r15d
    jmp .out
.zero:
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ramfsReaddir(rdi = dir path, esi = dir path length, edx = index,
; rcx = out buffer, r8 = out capacity) -> rax = child name length, 0 at end,
; or -1 for a bad path, a non directory or a buffer that is too small.
ramfsReaddir:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    mov r14d, edx
    mov r15, rcx
    mov rbx, r8
    test r13d, r13d
    jz .rootDir
    call ramfsFind
    cmp eax, -1
    je .fail
    mov edi, eax
    call ramfsNode
    test rax, rax
    jz .fail
    cmp dword [rax + NODE_TYPE], NODE_TYPE_DIR
    jne .fail
    mov rbp, [rel ramfsBase]
    xor r10d, r10d
    xor r11d, r11d
.loop:
    cmp r11d, RAMFS_MAX_FILES
    jae .end
    cmp dword [rbp + NODE_USED], 0
    je .next
    mov eax, [rbp + NODE_NAMELEN]
    lea ecx, [r13d + 1]
    cmp eax, ecx
    jbe .next
    xor ecx, ecx
.cmpPrefix:
    cmp ecx, r13d
    jae .cmpSlash
    mov al, [rbp + rcx]
    cmp al, [r12 + rcx]
    jne .next
    inc ecx
    jmp .cmpPrefix
.cmpSlash:
    cmp byte [rbp + r13], '/'
    jne .next
    mov ecx, r13d
    inc ecx
.hasSlash:
    cmp ecx, [rbp + NODE_NAMELEN]
    jae .direct
    cmp byte [rbp + rcx], '/'
    je .next
    inc ecx
    jmp .hasSlash
.direct:
    cmp r10d, r14d
    je .found
    inc r10d
.next:
    add rbp, NODE_STRIDE
    inc r11d
    jmp .loop
.found:
    mov eax, [rbp + NODE_NAMELEN]
    sub eax, r13d
    dec eax
    cmp rax, rbx
    ja .fail
    mov r9, rax
    lea rsi, [rbp + r13 + 1]
    xor ecx, ecx
.copyName:
    cmp rcx, r9
    jae .copied
    mov al, [rsi + rcx]
    mov [r15 + rcx], al
    inc rcx
    jmp .copyName
.copied:
    mov rax, r9
    jmp .out
.rootDir:
    mov rbp, [rel ramfsBase]
    xor r10d, r10d
    xor r11d, r11d
.rootLoop:
    cmp r11d, RAMFS_MAX_FILES
    jae .end
    cmp dword [rbp + NODE_USED], 0
    je .rootNext
    xor ecx, ecx
.rootScan:
    cmp ecx, [rbp + NODE_NAMELEN]
    jae .rootDirect
    cmp byte [rbp + rcx], '/'
    je .rootNext
    inc ecx
    jmp .rootScan
.rootDirect:
    cmp r10d, r14d
    je .rootFound
    inc r10d
.rootNext:
    add rbp, NODE_STRIDE
    inc r11d
    jmp .rootLoop
.rootFound:
    mov eax, [rbp + NODE_NAMELEN]
    cmp rax, rbx
    ja .fail
    mov r9, rax
    xor ecx, ecx
.rootCopy:
    cmp rcx, r9
    jae .rootCopied
    mov al, [rbp + rcx]
    mov [r15 + rcx], al
    inc rcx
    jmp .rootCopy
.rootCopied:
    mov rax, r9
    jmp .out
.end:
    xor eax, eax
    jmp .out
.fail:
    mov rax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ramfsRename(rdi = old path, esi = old length, rdx = new path,
; ecx = new length) -> eax = 0 ok, -1 when the source is missing, the
; target exists, the new parent is missing, the new path lies inside a
; moved directory or a child path would not fit.
ramfsRename:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 72
    mov r12, rdi
    mov r13d, esi
    mov r14, rdx
    mov r15d, ecx
    test r13d, r13d
    jz .fail
    test r15d, r15d
    jz .fail
    cmp r13d, RAMFS_NAME_MAX
    ja .fail
    cmp r15d, RAMFS_NAME_MAX
    ja .fail
    mov rdi, r12
    mov esi, r13d
    call ramfsFind
    cmp eax, -1
    je .fail
    mov edi, eax
    call ramfsNode
    test rax, rax
    jz .fail
    mov rbx, rax
    mov rdi, r14
    mov esi, r15d
    call ramfsFind
    cmp eax, -1
    jne .fail
    mov rdi, r14
    mov esi, r15d
    call ramfsParentOk
    test eax, eax
    jz .fail
    cmp dword [rbx + NODE_TYPE], NODE_TYPE_DIR
    jne .fileRename
    cmp r15d, r13d
    jbe .dirOk
    xor ecx, ecx
.subCmp:
    cmp ecx, r13d
    jae .subSlash
    mov al, [r14 + rcx]
    cmp al, [r12 + rcx]
    jne .dirOk
    inc ecx
    jmp .subCmp
.subSlash:
    cmp byte [r14 + r13], '/'
    je .fail
.dirOk:
    mov rbp, [rel ramfsBase]
    xor r10d, r10d
.childCheck:
    cmp r10d, RAMFS_MAX_FILES
    jae .applyDir
    cmp dword [rbp + NODE_USED], 0
    je .childNext
    cmp rbp, rbx
    je .childNext
    mov eax, [rbp + NODE_NAMELEN]
    lea ecx, [r13d + 1]
    cmp eax, ecx
    jbe .childNext
    xor ecx, ecx
.ccmp:
    cmp ecx, r13d
    jae .cslash
    mov al, [rbp + rcx]
    cmp al, [r12 + rcx]
    jne .childNext
    inc ecx
    jmp .ccmp
.cslash:
    cmp byte [rbp + r13], '/'
    jne .childNext
    mov eax, [rbp + NODE_NAMELEN]
    sub eax, r13d
    add eax, r15d
    cmp eax, RAMFS_NAME_MAX
    ja .fail
.childNext:
    add rbp, NODE_STRIDE
    inc r10d
    jmp .childCheck
.applyDir:
    mov rbp, [rel ramfsBase]
    xor r10d, r10d
.childApply:
    cmp r10d, RAMFS_MAX_FILES
    jae .renameSelf
    cmp dword [rbp + NODE_USED], 0
    je .caNext
    cmp rbp, rbx
    je .caNext
    mov eax, [rbp + NODE_NAMELEN]
    lea ecx, [r13d + 1]
    cmp eax, ecx
    jbe .caNext
    xor ecx, ecx
.cacmp:
    cmp ecx, r13d
    jae .caslash
    mov al, [rbp + rcx]
    cmp al, [r12 + rcx]
    jne .caNext
    inc ecx
    jmp .cacmp
.caslash:
    cmp byte [rbp + r13], '/'
    jne .caNext
    xor ecx, ecx
.copyNew:
    cmp ecx, r15d
    jae .copySuffix
    mov al, [r14 + rcx]
    mov [rsp + rcx], al
    inc ecx
    jmp .copyNew
.copySuffix:
    mov eax, [rbp + NODE_NAMELEN]
    sub eax, r13d
    mov r9d, eax
    lea rsi, [rbp + r13]
    lea rdi, [rsp + r15]
    mov rcx, r9
    cld
    rep movsb
    mov edx, r9d
    add edx, r15d
    mov [rbp + NODE_NAMELEN], edx
    xor ecx, ecx
.store:
    cmp ecx, edx
    jae .caNext
    mov al, [rsp + rcx]
    mov [rbp + rcx], al
    inc ecx
    jmp .store
.caNext:
    add rbp, NODE_STRIDE
    inc r10d
    jmp .childApply
.renameSelf:
    xor ecx, ecx
.selfCopy:
    cmp ecx, r15d
    jae .selfDone
    mov al, [r14 + rcx]
    mov [rbx + rcx], al
    inc ecx
    jmp .selfCopy
.selfDone:
    mov [rbx + NODE_NAMELEN], r15d
    xor eax, eax
    jmp .out
.fileRename:
    xor ecx, ecx
.fileCopy:
    cmp ecx, r15d
    jae .fileDone
    mov al, [r14 + rcx]
    mov [rbx + rcx], al
    inc ecx
    jmp .fileCopy
.fileDone:
    mov [rbx + NODE_NAMELEN], r15d
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    add rsp, 72
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; ramfsStat(rdi = path, esi = length, rdx = out buffer) -> eax = 0 ok, -1 bad
; path. Writes type, size, mode, uid and gid into the 24 byte record.
ramfsStat:
    push rbx
    mov rbx, rdx
    call ramfsFind
    cmp eax, -1
    je .bad
    mov edi, eax
    call ramfsNode
    test rax, rax
    jz .bad
    mov ecx, [rax + NODE_TYPE]
    mov [rbx], ecx
    mov ecx, [rax + NODE_SIZE]
    mov [rbx + 4], ecx
    mov ecx, [rax + NODE_MODE]
    mov [rbx + 8], ecx
    mov ecx, [rax + NODE_UID]
    mov [rbx + 12], ecx
    mov ecx, [rax + NODE_GID]
    mov [rbx + 16], ecx
    mov dword [rbx + 20], 0
    xor eax, eax
    jmp .out
.bad:
    mov eax, -1
.out:
    pop rbx
    ret

; ramfsChmod(edi = node id, esi = mode) -> eax = 0 ok, -1 bad id. Stores
; the low nine permission bits.
ramfsChmod:
    push rbx
    mov ebx, esi
    call ramfsNode
    test rax, rax
    jz .bad
    and ebx, MODE_PERM_MASK
    mov [rax + NODE_MODE], ebx
    xor eax, eax
    pop rbx
    ret
.bad:
    mov eax, -1
    pop rbx
    ret

; ramfsChown(edi = node id, esi = uid, edx = gid) -> eax = 0 ok, -1 bad id.
; A value of -1 leaves that owner field unchanged.
ramfsChown:
    push rbx
    mov ebx, esi
    push rdx
    call ramfsNode
    pop rdx
    test rax, rax
    jz .bad
    cmp ebx, -1
    je .keepUid
    mov [rax + NODE_UID], ebx
.keepUid:
    cmp edx, -1
    je .keepGid
    mov [rax + NODE_GID], edx
.keepGid:
    xor eax, eax
    pop rbx
    ret
.bad:
    mov eax, -1
    pop rbx
    ret
