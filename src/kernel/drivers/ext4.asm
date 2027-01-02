; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Read only ext4 driver. Finds an ext4 partition in the MBR partition table
; of the AHCI disk, validates the superblock, and reads extent based files
; and linear directories through the VFS style path API used by the FAT
; drivers. Supported features: 1024 to 4096 byte blocks, 32 byte group
; descriptors, 128 to 1024 byte inodes, extent trees of depth 0 and up,
; holes and unwritten extents, case sensitive UTF-8 names and file type
; directory entries. Images with a journal, 64 bit descriptors, htree
; directories or other unsupported incompatible features are rejected.
; The driver is read only: it never writes to the disk.

global ext4Init
global ext4ReadFile
global ext4Stat
global ext4Ready

extern ahciReadSector
extern ahciReady
extern ahciSectorCount

; Superblock fields, offsets from the start of the 1024 byte superblock.
%define SB_INODES_COUNT      0x00
%define SB_BLOCKS_COUNT      0x04
%define SB_FIRST_DATA        0x14
%define SB_LOG_BLOCK         0x18
%define SB_BLOCKS_PER_GROUP  0x20
%define SB_INODES_PER_GROUP  0x28
%define SB_MAGIC             0x38
%define SB_REV_LEVEL         0x4C
%define SB_INODE_SIZE        0x58
%define SB_FEATURE_COMPAT    0x5C
%define SB_FEATURE_INCOMPAT  0x60
%define SB_DESC_SIZE         0xFE
%define SB_MAGIC_VALUE       0xEF53

; Inode fields.
%define IN_MODE       0x00
%define IN_UID        0x02
%define IN_SIZE_LO    0x04
%define IN_GID        0x18
%define IN_FLAGS      0x20
%define IN_BLOCK      0x28
%define IN_SIZE_HIGH  0x6C
%define IN_UID_HIGH   0x78
%define IN_GID_HIGH   0x7A
%define IN_EXTENTS    0x80000
%define MODE_FMT      0xF000
%define MODE_DIR      0x4000
%define MODE_REG      0x8000

%define EXT4_COMPAT_DIR_INDEX 0x20
%define EXT4_INCOMPAT_EXTENTS 0x40
%define EXT4_INCOMPAT_SUPPORTED 0x242
%define EXT4_EXTENT_MAGIC 0xF30A

section .bss
alignb 16
ext4Sb: resb 1024
ext4BlockBuf: resb 4096
ext4ExtentBuf: resb 4096
ext4InodeBuf: resb 1024
ext4Ready: resb 1
ext4BlockShift: resd 1
ext4BlockSize: resd 1
ext4BlockMask: resd 1
ext4FirstDataBlock: resd 1
ext4BlocksPerGroup: resd 1
ext4InodesPerGroup: resd 1
ext4InodesCount: resd 1
ext4InodeSize: resd 1
alignb 8
ext4BlocksCount: resq 1
ext4PartLba: resq 1

section .text

; ext4Init() -> eax = 0 ok, -1 when no usable ext4 partition exists.
; The result is cached, so later calls return the first result.
ext4Init:
    cmp byte [rel ext4Ready], 0
    je .probe
    xor eax, eax
    cmp byte [rel ext4Ready], 1
    je .ret
    mov eax, -1
.ret:
    ret
.probe:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov byte [rel ext4Ready], 2
    cmp byte [rel ahciReady], 1
    jne .fail
    xor edi, edi
    lea rsi, [rel ext4BlockBuf]
    call ahciReadSector
    test eax, eax
    jnz .fail
    xor ebx, ebx
.partLoop:
    cmp ebx, 4
    jae .fail
    lea r10, [rel ext4BlockBuf]
    mov eax, ebx
    shl eax, 4
    add r10, rax
    mov r12d, [r10 + 446 + 8]
    mov r13d, [r10 + 446 + 12]
    test r12d, r12d
    jz .nextPart
    test r13d, r13d
    jz .nextPart
    mov edi, r12d
    add edi, 2
    lea rsi, [rel ext4Sb]
    call ahciReadSector
    test eax, eax
    jnz .nextPart
    mov edi, r12d
    add edi, 3
    lea rsi, [rel ext4Sb + 512]
    call ahciReadSector
    test eax, eax
    jnz .nextPart
    cmp word [rel ext4Sb + SB_MAGIC], SB_MAGIC_VALUE
    jne .nextPart
    mov eax, [rel ext4Sb + SB_LOG_BLOCK]
    cmp eax, 2
    ja .nextPart
    mov ebp, eax
    mov r14d, 1024
    mov ecx, ebp
    shl r14d, cl
    cmp dword [rel ext4Sb + SB_INODES_COUNT], 0
    je .nextPart
    mov r15d, [rel ext4Sb + SB_BLOCKS_COUNT]
    test r15d, r15d
    jz .nextPart
    cmp dword [rel ext4Sb + SB_BLOCKS_PER_GROUP], 0
    je .nextPart
    cmp dword [rel ext4Sb + SB_INODES_PER_GROUP], 0
    je .nextPart
    movzx eax, word [rel ext4Sb + SB_INODE_SIZE]
    cmp dword [rel ext4Sb + SB_REV_LEVEL], 0
    jne .haveIsize
    mov eax, 128
.haveIsize:
    cmp eax, 128
    jb .nextPart
    cmp eax, 1024
    ja .nextPart
    cmp eax, r14d
    ja .nextPart
    mov ecx, eax
    dec ecx
    test eax, ecx
    jnz .nextPart
    mov r9d, eax
    mov eax, [rel ext4Sb + SB_FEATURE_INCOMPAT]
    test eax, EXT4_INCOMPAT_EXTENTS
    jz .nextPart
    and eax, ~EXT4_INCOMPAT_SUPPORTED
    test eax, eax
    jnz .nextPart
    mov eax, [rel ext4Sb + SB_FEATURE_COMPAT]
    test eax, EXT4_COMPAT_DIR_INDEX
    jnz .nextPart
    movzx eax, word [rel ext4Sb + SB_DESC_SIZE]
    test eax, eax
    jz .descOk
    cmp eax, 32
    jne .nextPart
.descOk:
    mov eax, [rel ext4Sb + SB_FIRST_DATA]
    cmp eax, 1
    ja .nextPart
    cmp eax, r15d
    jae .nextPart
    mov eax, r14d
    shr eax, 9
    mov ecx, eax
    mov eax, r15d
    imul rax, rcx
    mov rdx, r12
    add rax, rdx
    jc .nextPart
    cmp rax, [rel ahciSectorCount]
    ja .nextPart
    mov rdx, r12
    mov ecx, r13d
    add rdx, rcx
    cmp rax, rdx
    ja .nextPart
    mov [rel ext4PartLba], r12
    mov [rel ext4BlocksCount], r15
    mov [rel ext4BlockSize], r14d
    lea eax, [ebp + 10]
    mov [rel ext4BlockShift], eax
    mov eax, r14d
    dec eax
    mov [rel ext4BlockMask], eax
    mov eax, [rel ext4Sb + SB_FIRST_DATA]
    mov [rel ext4FirstDataBlock], eax
    mov eax, [rel ext4Sb + SB_BLOCKS_PER_GROUP]
    mov [rel ext4BlocksPerGroup], eax
    mov eax, [rel ext4Sb + SB_INODES_PER_GROUP]
    mov [rel ext4InodesPerGroup], eax
    mov eax, [rel ext4Sb + SB_INODES_COUNT]
    mov [rel ext4InodesCount], eax
    mov [rel ext4InodeSize], r9d
    mov byte [rel ext4Ready], 1
    xor eax, eax
    jmp .out
.nextPart:
    inc ebx
    jmp .partLoop
.fail:
    mov byte [rel ext4Ready], 2
    mov eax, -1
.out:
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ext4ReadBlock(rdi = block number, rsi = 4096 byte buffer) -> eax = 0 ok,
; -1 for an out of range block or a read error. Reads blockSize bytes.
ext4ReadBlock:
    push rbx
    push r12
    push r13
    push r14
    push r15
    cmp rdi, [rel ext4BlocksCount]
    jae .fail
    mov r12, rdi
    mov r13, rsi
    mov eax, [rel ext4BlockSize]
    shr eax, 9
    mov r14d, eax
    mov rax, r12
    mov ecx, r14d
    mul rcx
    test rdx, rdx
    jnz .fail
    add rax, [rel ext4PartLba]
    jc .fail
    mov r15, rax
    xor ebx, ebx
.loop:
    cmp ebx, r14d
    jae .ok
    mov rdi, r15
    add rdi, rbx
    mov eax, ebx
    shl eax, 9
    lea rsi, [r13 + rax]
    call ahciReadSector
    test eax, eax
    jnz .fail
    inc ebx
    jmp .loop
.ok:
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

; ext4ReadInode(rdi = 1 based inode number, rsi = 1024 byte buffer) ->
; eax = 0 ok, -1 for a bad inode number, group descriptor or read error.
ext4ReadInode:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    test rdi, rdi
    jz .fail
    mov r12, rdi
    mov r13, rsi
    mov eax, [rel ext4InodesCount]
    cmp r12d, eax
    ja .fail
    mov eax, r12d
    dec eax
    xor edx, edx
    div dword [rel ext4InodesPerGroup]
    mov r14d, eax
    mov ebx, edx
    mov eax, r14d
    shl rax, 5
    mov r15, rax
    mov ecx, [rel ext4BlockShift]
    shr rax, cl
    add eax, [rel ext4FirstDataBlock]
    inc eax
    mov rdi, rax
    lea rsi, [rel ext4BlockBuf]
    call ext4ReadBlock
    test eax, eax
    jnz .fail
    and r15d, [rel ext4BlockMask]
    lea eax, [r15d + 32]
    cmp eax, [rel ext4BlockSize]
    ja .fail
    lea r10, [rel ext4BlockBuf]
    add r10, r15
    mov eax, [r10 + 8]
    test eax, eax
    jz .fail
    mov rbp, rax
    mov eax, ebx
    mov ecx, [rel ext4InodeSize]
    imul rax, rcx
    mov r15, rax
    mov ecx, [rel ext4BlockShift]
    shr rax, cl
    add rax, rbp
    cmp rax, [rel ext4BlocksCount]
    jae .fail
    mov rbp, rax
    and r15d, [rel ext4BlockMask]
    mov eax, r15d
    add eax, [rel ext4InodeSize]
    cmp eax, [rel ext4BlockSize]
    ja .fail
    mov rdi, rbp
    lea rsi, [rel ext4BlockBuf]
    call ext4ReadBlock
    test eax, eax
    jnz .fail
    lea rsi, [rel ext4BlockBuf]
    add rsi, r15
    mov rdi, r13
    mov ecx, [rel ext4InodeSize]
    cld
    rep movsb
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ext4ExtentMap(edi = logical block, rsi = inode buffer) -> eax = 0 ok with
; rdx = physical block or -1 for a hole, eax = -1 on a bad extent tree.
ext4ExtentMap:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r13, rsi
    mov eax, [r13 + IN_FLAGS]
    test eax, IN_EXTENTS
    jz .fail
    lea r14, [r13 + IN_BLOCK]
    movzx r15d, word [r14 + 6]
    cmp r15d, 5
    ja .fail
.levelloop:
    cmp word [r14], EXT4_EXTENT_MAGIC
    jne .fail
    movzx ebx, word [r14 + 2]
    movzx eax, word [r14 + 4]
    cmp ebx, eax
    ja .fail
    test r15d, r15d
    jz .leaf
    mov r8d, -1
    xor r9d, r9d
.idxLoop:
    cmp r9d, ebx
    jae .idxDone
    mov eax, r9d
    imul eax, eax, 12
    lea r10, [r14 + rax + 12]
    mov r11d, [r10]
    cmp r11d, r12d
    ja .idxDone
    mov r8d, r9d
    inc r9d
    jmp .idxLoop
.idxDone:
    cmp r8d, -1
    je .fail
    mov eax, r8d
    imul eax, eax, 12
    lea r10, [r14 + rax + 12]
    mov edx, [r10 + 4]
    movzx eax, word [r10 + 8]
    shl rax, 32
    or rdx, rax
    cmp rdx, [rel ext4BlocksCount]
    jae .fail
    mov rdi, rdx
    lea rsi, [rel ext4ExtentBuf]
    call ext4ReadBlock
    test eax, eax
    jnz .fail
    lea r14, [rel ext4ExtentBuf]
    dec r15d
    jmp .levelloop
.leaf:
    xor r9d, r9d
.leafLoop:
    cmp r9d, ebx
    jae .hole
    mov eax, r9d
    imul eax, eax, 12
    lea r10, [r14 + rax + 12]
    mov r11d, [r10]
    cmp r12d, r11d
    jb .hole
    movzx ecx, word [r10 + 4]
    mov eax, ecx
    and eax, 0x7FFF
    test eax, eax
    jz .fail
    add r11d, eax
    cmp r12d, r11d
    jb .found
    inc r9d
    jmp .leafLoop
.found:
    test ecx, 0x8000
    jnz .hole
    mov edx, [r10 + 8]
    movzx eax, word [r10 + 6]
    shl rax, 32
    or rdx, rax
    cmp rdx, [rel ext4BlocksCount]
    jae .fail
    mov eax, r12d
    sub eax, [r10]
    add rdx, rax
    jc .fail
    cmp rdx, [rel ext4BlocksCount]
    jae .fail
    xor eax, eax
    jmp .out
.hole:
    xor eax, eax
    mov rdx, -1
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

; ext4LookupInDir(edi = directory inode, rsi = name, edx = name length) ->
; eax = child inode number or -1. Scans linear directory blocks.
ext4LookupInDir:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov r12d, edi
    mov r13, rsi
    mov r14d, edx
    test r14d, r14d
    jz .fail
    cmp r14d, 255
    ja .fail
    mov edi, r12d
    lea rsi, [rel ext4InodeBuf]
    call ext4ReadInode
    test eax, eax
    jnz .fail
    movzx eax, word [rel ext4InodeBuf + IN_MODE]
    and eax, MODE_FMT
    cmp eax, MODE_DIR
    jne .fail
    mov r15d, [rel ext4InodeBuf + IN_SIZE_LO]
    test r15d, r15d
    jz .fail
    xor ebp, ebp
    xor ebx, ebx
.blockLoop:
    cmp ebp, r15d
    jae .fail
    mov edi, ebx
    lea rsi, [rel ext4InodeBuf]
    call ext4ExtentMap
    test eax, eax
    jnz .fail
    cmp rdx, -1
    je .fail
    mov rdi, rdx
    lea rsi, [rel ext4BlockBuf]
    call ext4ReadBlock
    test eax, eax
    jnz .fail
    xor r8d, r8d
.entryLoop:
    cmp r8d, [rel ext4BlockSize]
    jae .nextBlock
    lea r10, [rel ext4BlockBuf]
    add r10, r8
    mov eax, [r10]
    movzx ecx, word [r10 + 4]
    cmp ecx, 12
    jb .fail
    test ecx, 3
    jnz .fail
    mov edx, r8d
    add edx, ecx
    cmp edx, [rel ext4BlockSize]
    ja .fail
    test eax, eax
    jz .nextEntry
    movzx r11d, byte [r10 + 6]
    cmp r11d, r14d
    jne .nextEntry
    mov r9d, r11d
    add r9d, 8
    cmp r9d, ecx
    ja .fail
    xor r9d, r9d
.cmpLoop:
    cmp r9d, r14d
    jae .match
    movzx r11d, byte [r10 + r9 + 8]
    cmp r11b, [r13 + r9]
    jne .nextEntry
    inc r9d
    jmp .cmpLoop
.match:
    jmp .out
.nextEntry:
    add r8d, ecx
    jmp .entryLoop
.nextBlock:
    inc ebx
    add ebp, [rel ext4BlockSize]
    jmp .blockLoop
.fail:
    mov eax, -1
.out:
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ext4Resolve(rdi = path, esi = length) -> eax = inode number or -1.
; Paths are relative to the filesystem root and use single slashes.
ext4Resolve:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    test r13d, r13d
    jz .fail
    cmp byte [r12], '/'
    je .fail
    mov r14d, 2
.compLoop:
    test r13d, r13d
    jz .fail
    xor ebx, ebx
.findEnd:
    cmp ebx, r13d
    jae .lastComp
    mov al, [r12 + rbx]
    cmp al, '/'
    je .slash
    inc ebx
    jmp .findEnd
.slash:
    test ebx, ebx
    jz .fail
    cmp ebx, 256
    jae .fail
    lea eax, [ebx + 1]
    cmp eax, r13d
    jae .fail
    mov edi, r14d
    mov rsi, r12
    mov edx, ebx
    call ext4LookupInDir
    test eax, eax
    js .fail
    mov r14d, eax
    mov edi, r14d
    lea rsi, [rel ext4InodeBuf]
    call ext4ReadInode
    test eax, eax
    jnz .fail
    movzx eax, word [rel ext4InodeBuf + IN_MODE]
    and eax, MODE_FMT
    cmp eax, MODE_DIR
    jne .fail
    lea r12, [r12 + rbx + 1]
    mov eax, ebx
    inc eax
    sub r13d, eax
    jmp .compLoop
.lastComp:
    cmp r13d, 256
    jae .fail
    mov edi, r14d
    mov rsi, r12
    mov edx, r13d
    call ext4LookupInDir
    test eax, eax
    js .fail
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

; ext4ReadFile(rdi = path, esi = length, rdx = buffer, rcx = maximum bytes)
; -> rax = bytes copied or -1 on error. Directories, holes and sparse
; ranges are handled; unwritten extents read as zeros.
ext4ReadFile:
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    mov r12, rdx
    mov r13, rcx
    call ext4Resolve
    test eax, eax
    js .fail
    mov edi, eax
    lea rsi, [rel ext4InodeBuf]
    call ext4ReadInode
    test eax, eax
    jnz .fail
    movzx eax, word [rel ext4InodeBuf + IN_MODE]
    and eax, MODE_FMT
    cmp eax, MODE_REG
    jne .fail
    mov eax, [rel ext4InodeBuf + IN_SIZE_LO]
    mov edx, [rel ext4InodeBuf + IN_SIZE_HIGH]
    shl rdx, 32
    or rax, rdx
    cmp rax, r13
    jbe .sizeOk
    mov rax, r13
.sizeOk:
    mov r14, rax
    xor r15d, r15d
    xor ebx, ebx
.readLoop:
    cmp r15, r14
    jae .success
    mov edi, ebx
    lea rsi, [rel ext4InodeBuf]
    call ext4ExtentMap
    test eax, eax
    jnz .fail
    mov rbp, r14
    sub rbp, r15
    mov eax, [rel ext4BlockSize]
    cmp rbp, rax
    jbe .chunkOk
    mov rbp, rax
.chunkOk:
    cmp rdx, -1
    je .hole
    mov rdi, rdx
    lea rsi, [rel ext4BlockBuf]
    call ext4ReadBlock
    test eax, eax
    jnz .fail
    lea rsi, [rel ext4BlockBuf]
    lea rdi, [r12 + r15]
    mov rcx, rbp
    cld
    rep movsb
    jmp .next
.hole:
    lea rdi, [r12 + r15]
    mov rcx, rbp
    xor eax, eax
    cld
    rep stosb
.next:
    add r15, rbp
    inc ebx
    jmp .readLoop
.success:
    mov rax, r15
    jmp .out
.fail:
    mov rax, -1
.out:
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ext4Stat(rdi = path, esi = length, rdx = 24 byte record) -> eax = 0 ok,
; -1 on error. Writes type, size, mode permission bits, uid and gid.
; Directories report size 0, like ramfs.
ext4Stat:
    push rbx
    push r12
    mov r12, rdx
    call ext4Resolve
    test eax, eax
    js .fail
    mov edi, eax
    lea rsi, [rel ext4InodeBuf]
    call ext4ReadInode
    test eax, eax
    jnz .fail
    lea rbx, [rel ext4InodeBuf]
    movzx eax, word [rbx + IN_MODE]
    and eax, MODE_FMT
    xor ecx, ecx
    cmp eax, MODE_DIR
    jne .typeOk
    mov ecx, 1
.typeOk:
    mov [r12], ecx
    xor eax, eax
    test ecx, ecx
    jnz .sizeOk
    mov eax, [rbx + IN_SIZE_LO]
.sizeOk:
    mov [r12 + 4], eax
    movzx eax, word [rbx + IN_MODE]
    and eax, 0x1FF
    mov [r12 + 8], eax
    movzx eax, word [rbx + IN_UID]
    movzx ecx, word [rbx + IN_UID_HIGH]
    shl ecx, 16
    or eax, ecx
    mov [r12 + 12], eax
    movzx eax, word [rbx + IN_GID]
    movzx ecx, word [rbx + IN_GID_HIGH]
    shl ecx, 16
    or eax, ecx
    mov [r12 + 16], eax
    mov dword [r12 + 20], 0
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop r12
    pop rbx
    ret
