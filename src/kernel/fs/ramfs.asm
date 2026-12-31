; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; In-memory file system. Sixteen fixed nodes with names up to 24 bytes and
; files up to 1024 bytes. Reads and writes take a byte offset; writes extend
; the file up to the limit and truncate resets the size.

%include "vfs.inc"

global vfsInit
global vfsFind
global vfsCreate
global vfsTruncate
global vfsRead
global vfsWrite
global vfsSize

%define NODE_NAME       0
%define NODE_NAMELEN    24
%define NODE_SIZE       28
%define NODE_USED       32
%define NODE_DATA       36
%define NODE_STRIDE     1060

section .bss
alignb 16
vfsNodes: resb RAMFS_MAX_FILES * NODE_STRIDE

section .text

; vfsInit(): clears every node.
vfsInit:
    push rdi
    push rcx
    push rax
    lea rdi, [rel vfsNodes]
    xor eax, eax
    mov ecx, (RAMFS_MAX_FILES * NODE_STRIDE) / 8
    rep stosq
    pop rax
    pop rcx
    pop rdi
    ret

; vfsNode(edi = id) -> rax = node pointer or 0 for a bad or free id.
vfsNode:
    mov eax, edi
    dec eax
    cmp eax, RAMFS_MAX_FILES
    jae .bad
    imul rax, rax, NODE_STRIDE
    lea rcx, [rel vfsNodes]
    add rax, rcx
    cmp dword [rax + NODE_USED], 0
    je .bad
    ret
.bad:
    xor eax, eax
    ret

; vfsFind(rdi = name, esi = length) -> eax = id 1..16, or -1.
vfsFind:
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
    lea rbx, [rel vfsNodes]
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

; vfsCreate(rdi = name, esi = length) -> eax = id or -1 when full or present.
vfsCreate:
    push rbx
    push r12
    push r13
    push r14
    push r15
    test esi, esi
    jz .fail
    cmp esi, RAMFS_NAME_MAX
    ja .fail
    mov r12, rdi
    mov r13d, esi
    call vfsFind
    cmp eax, -1
    jne .fail
    lea rbx, [rel vfsNodes]
    mov r14d, 1
.loop:
    cmp r14d, RAMFS_MAX_FILES
    ja .fail
    cmp dword [rbx + NODE_USED], 0
    je .found
    add rbx, NODE_STRIDE
    inc r14d
    jmp .loop
.found:
    xor ecx, ecx
.copy:
    cmp ecx, r13d
    jae .copied
    mov al, [r12 + rcx]
    mov [rbx + rcx], al
    inc ecx
    jmp .copy
.copied:
    mov [rbx + NODE_NAMELEN], r13d
    mov dword [rbx + NODE_SIZE], 0
    mov dword [rbx + NODE_USED], 1
    mov eax, r14d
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

; vfsTruncate(edi = id) -> eax = 0 ok, -1 bad id.
vfsTruncate:
    call vfsNode
    test rax, rax
    jz .fail
    mov dword [rax + NODE_SIZE], 0
    xor eax, eax
    ret
.fail:
    mov eax, -1
    ret

; vfsSize(edi = id) -> eax = size or -1.
vfsSize:
    call vfsNode
    test rax, rax
    jz .fail
    mov eax, [rax + NODE_SIZE]
    ret
.fail:
    mov eax, -1
    ret

; vfsRead(edi = id, esi = offset, rdx = kernel destination, ecx = length)
; -> eax = bytes read or -1.
vfsRead:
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
    call vfsNode
    test rax, rax
    jz .fail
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

; vfsWrite(edi = id, esi = offset, rdx = kernel source, ecx = length)
; -> eax = bytes written or -1.
vfsWrite:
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
    call vfsNode
    test rax, rax
    jz .fail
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
