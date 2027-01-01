; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Ramfs self tests: create, duplicate reject, lookup, write, read, offset
; reads, truncate, size and table limit.

global runFsTests
global runFsDirTests
global runFsListTests
global runFsStatTests
global runFsGenTests

extern testPass
extern testFail
extern vfsInit
extern vfsFind
extern vfsCreate
extern vfsMkdir
extern vfsUnlink
extern vfsReaddir
extern vfsRename
extern vfsStat
extern vfsWrite
extern vfsTruncate
extern vfsRead
extern vfsWrite
extern vfsSize
extern vfsType
extern vfsPackId
extern vfsCheckFd

section .rodata
nameRamfs: db "ramfs files", 0
reasonRamfs: db "ramfs create, lookup, write, read, truncate or limit failed", 0
fileName: db "alpha"
fileData: db "hello"
fileRead: db "hello"
betaName: db "beta"
holeData: db "xyz"

section .bss
alignb 16
readBuf: resb 16
holeBuf: resb 128
fillName: resb 8
alignb 4
fillCounter: resd 1

section .text
runFsTests:
    push rbx
    push r12
    push r13
    push r14

    call vfsInit
    mov byte [rel fillName], 'x'
    mov byte [rel fillName + 1], '0'
    lea rdi, [rel fileName]
    mov esi, 5
    call vfsCreate
    test eax, eax
    js .fail
    mov r12d, eax
    ; Duplicate create fails.
    lea rdi, [rel fileName]
    mov esi, 5
    call vfsCreate
    cmp eax, -1
    jne .fail
    ; Lookup finds the file and misses another name.
    lea rdi, [rel fileName]
    mov esi, 5
    call vfsFind
    cmp eax, r12d
    jne .fail
    lea rdi, [rel fillName]
    mov esi, 3
    call vfsFind
    cmp eax, -1
    jne .fail
    ; Write and read back at offset 0.
    mov edi, r12d
    xor esi, esi
    lea rdx, [rel fileData]
    mov ecx, 5
    call vfsWrite
    cmp eax, 5
    jne .fail
    mov edi, r12d
    call vfsSize
    cmp eax, 5
    jne .fail
    lea rdi, [rel readBuf]
    mov ecx, 8
    xor eax, eax
    rep stosb
    mov edi, r12d
    xor esi, esi
    lea rdx, [rel readBuf]
    mov ecx, 8
    call vfsRead
    cmp eax, 5
    jne .fail
    lea rsi, [rel fileRead]
    lea rdi, [rel readBuf]
    xor ecx, ecx
.cmpLoop:
    cmp ecx, 5
    jae .cmpDone
    mov al, [rsi + rcx]
    cmp al, [rdi + rcx]
    jne .fail
    inc ecx
    jmp .cmpLoop
.cmpDone:
    ; Read from offset 2 returns 3 bytes.
    mov edi, r12d
    mov esi, 2
    lea rdx, [rel readBuf]
    mov ecx, 8
    call vfsRead
    cmp eax, 3
    jne .fail
    ; Truncate clears the size.
    mov edi, r12d
    call vfsTruncate
    test eax, eax
    jnz .fail
    mov edi, r12d
    call vfsSize
    test eax, eax
    jnz .fail
    ; Stale data from a removed node must not leak through a write gap.
    mov edi, r12d
    xor esi, esi
    lea rdx, [rel fileData]
    mov ecx, 5
    call vfsWrite
    cmp eax, 5
    jne .fail
    lea rdi, [rel fileName]
    mov esi, 5
    call vfsUnlink
    test eax, eax
    jnz .fail
    lea rdi, [rel betaName]
    mov esi, 4
    call vfsCreate
    test eax, eax
    js .fail
    mov r12d, eax
    mov edi, r12d
    mov esi, 100
    lea rdx, [rel holeData]
    mov ecx, 3
    call vfsWrite
    cmp eax, 3
    jne .fail
    mov edi, r12d
    call vfsSize
    cmp eax, 103
    jne .fail
    lea rdi, [rel holeBuf]
    mov ecx, 16
    xor eax, eax
    rep stosq
    mov edi, r12d
    xor esi, esi
    lea rdx, [rel holeBuf]
    mov ecx, 100
    call vfsRead
    cmp eax, 100
    jne .fail
    lea rsi, [rel holeBuf]
    xor ecx, ecx
.holeLoop:
    cmp ecx, 100
    jae .holeDone
    cmp byte [rsi + rcx], 0
    jne .fail
    inc ecx
    jmp .holeLoop
.holeDone:
    mov edi, r12d
    mov esi, 100
    lea rdx, [rel holeBuf]
    mov ecx, 3
    call vfsRead
    cmp eax, 3
    jne .fail
    cmp byte [rel holeBuf], 'x'
    jne .fail
    cmp byte [rel holeBuf + 2], 'z'
    jne .fail
    ; Fill the remaining 15 slots, then the 17th create fails.
    mov dword [rel fillCounter], 0
.fillLoop:
    cmp dword [rel fillCounter], 15
    jae .fillDone
    mov eax, [rel fillCounter]
    add eax, '0'
    mov [rel fillName + 1], al
    lea rdi, [rel fillName]
    mov esi, 3
    call vfsCreate
    test eax, eax
    js .fail
    inc dword [rel fillCounter]
    jmp .fillLoop
.fillDone:
    lea rdi, [rel fillName]
    mov esi, 3
    call vfsCreate
    cmp eax, -1
    jne .fail
    call vfsInit
    lea rdi, [rel nameRamfs]
    call testPass
    jmp .done
.fail:
    call vfsInit
    lea rdi, [rel nameRamfs]
    lea rsi, [rel reasonRamfs]
    call testFail
.done:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

section .rodata
nameDirs: db "ramfs directories", 0
reasonDirs: db "ramfs mkdir, path parent, unlink, type or directory write failed", 0
nameD1: db "d1"
nameD2: db "d2"
nameSub: db "d2/sub"
nameNested: db "d1/f"
nameMissing: db "nodir/f"
nameTrail: db "d4/"
nameAbs: db "/abs"
dirData: db "abc"

section .text

; Directory tests: mkdir, duplicate reject, trailing slash reject, file in a
; missing parent reject, type checks, directory write reject, unlink of a
; non-empty directory reject, unlink order and nested directories.
runFsDirTests:
    push rbx
    push r12
    push r13
    push r14
    call vfsInit
    lea rdi, [rel nameD1]
    mov esi, 2
    call vfsMkdir
    test eax, eax
    js .fail
    lea rdi, [rel nameD1]
    mov esi, 2
    call vfsMkdir
    cmp eax, -1
    jne .fail
    lea rdi, [rel nameTrail]
    mov esi, 3
    call vfsMkdir
    cmp eax, -1
    jne .fail
    lea rdi, [rel nameAbs]
    mov esi, 4
    call vfsMkdir
    cmp eax, -1
    jne .fail
    lea rdi, [rel nameAbs]
    mov esi, 4
    call vfsCreate
    cmp eax, -1
    jne .fail
    lea rdi, [rel nameD1]
    mov esi, 2
    lea rdx, [rel nameAbs]
    mov ecx, 4
    call vfsRename
    cmp eax, -1
    jne .fail
    lea rdi, [rel nameD1]
    mov esi, 2
    call vfsFind
    test eax, eax
    js .fail
    mov ebx, eax
    mov edi, eax
    call vfsType
    cmp eax, 1
    jne .fail
    mov edi, ebx
    xor esi, esi
    lea rdx, [rel dirData]
    mov ecx, 2
    call vfsWrite
    cmp eax, -1
    jne .fail
    lea rdi, [rel nameMissing]
    mov esi, 7
    call vfsCreate
    cmp eax, -1
    jne .fail
    lea rdi, [rel nameNested]
    mov esi, 4
    call vfsCreate
    test eax, eax
    js .fail
    mov r12d, eax
    mov edi, eax
    call vfsType
    test eax, eax
    jnz .fail
    mov edi, r12d
    xor esi, esi
    lea rdx, [rel dirData]
    mov ecx, 3
    call vfsWrite
    cmp eax, 3
    jne .fail
    mov edi, r12d
    call vfsSize
    cmp eax, 3
    jne .fail
    lea rdi, [rel nameD1]
    mov esi, 2
    call vfsUnlink
    cmp eax, -1
    jne .fail
    lea rdi, [rel nameNested]
    mov esi, 4
    call vfsUnlink
    test eax, eax
    jnz .fail
    lea rdi, [rel nameNested]
    mov esi, 4
    call vfsFind
    cmp eax, -1
    jne .fail
    lea rdi, [rel nameD1]
    mov esi, 2
    call vfsUnlink
    test eax, eax
    jnz .fail
    lea rdi, [rel nameD1]
    mov esi, 2
    call vfsUnlink
    cmp eax, -1
    jne .fail
    lea rdi, [rel nameD2]
    mov esi, 2
    call vfsMkdir
    test eax, eax
    js .fail
    lea rdi, [rel nameSub]
    mov esi, 6
    call vfsMkdir
    test eax, eax
    js .fail
    lea rdi, [rel nameD2]
    mov esi, 2
    call vfsUnlink
    cmp eax, -1
    jne .fail
    lea rdi, [rel nameSub]
    mov esi, 6
    call vfsUnlink
    test eax, eax
    jnz .fail
    lea rdi, [rel nameD2]
    mov esi, 2
    call vfsUnlink
    test eax, eax
    jnz .fail
    call vfsInit
    lea rdi, [rel nameDirs]
    call testPass
    jmp .out
.fail:
    call vfsInit
    lea rdi, [rel nameDirs]
    lea rsi, [rel reasonDirs]
    call testFail
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

section .rodata
nameList: db "ramfs readdir and rename", 0
reasonList: db "ramfs readdir order, rename rules or child path rewrite failed", 0
lNameDir: db "ld"
lNameA: db "ld/a"
lNameB: db "ld/b"
lNameSub: db "ld/sub"
lNameC: db "ld/sub/c"
lNameNew: db "newd"
lNameNewA: db "newd/a"
lNameNewSubC: db "newd/sub/c"
lNameNewSub: db "newd/sub"
lNameSub2: db "newd/sub2"
lNameSub2C: db "newd/sub2/c"
lNameMoved: db "moved"
lNameInto: db "ld/sub/x"

section .bss
alignb 8
listOut: resb 16

section .text

; Directory listing and rename tests: readdir order, end of listing, file and
; missing path reject, small buffer reject, rename onto an existing path
; reject, rename into itself reject, directory rename with child rewrite,
; subdirectory rename, file rename and missing source reject.
runFsListTests:
    push rbx
    push r12
    push r13
    call vfsInit
    lea rdi, [rel lNameDir]
    mov esi, 2
    call vfsMkdir
    test eax, eax
    js .fail
    lea rdi, [rel lNameA]
    mov esi, 4
    call vfsCreate
    test eax, eax
    js .fail
    lea rdi, [rel lNameB]
    mov esi, 4
    call vfsCreate
    test eax, eax
    js .fail
    lea rdi, [rel lNameSub]
    mov esi, 6
    call vfsMkdir
    test eax, eax
    js .fail
    lea rdi, [rel lNameC]
    mov esi, 8
    call vfsCreate
    test eax, eax
    js .fail
    ; Root listing returns only top level children.
    xor edi, edi
    xor esi, esi
    xor edx, edx
    lea rcx, [rel listOut]
    mov r8d, 8
    call vfsReaddir
    cmp rax, 2
    jne .fail
    cmp byte [rel listOut], 'l'
    jne .fail
    cmp byte [rel listOut + 1], 'd'
    jne .fail
    xor edi, edi
    xor esi, esi
    mov edx, 1
    lea rcx, [rel listOut]
    mov r8d, 8
    call vfsReaddir
    test rax, rax
    jnz .fail
    xor edi, edi
    xor esi, esi
    xor edx, edx
    lea rcx, [rel listOut]
    mov r8d, 1
    call vfsReaddir
    cmp rax, -1
    jne .fail
    lea rdi, [rel lNameDir]
    mov esi, 2
    xor edx, edx
    lea rcx, [rel listOut]
    mov r8d, 8
    call vfsReaddir
    cmp rax, 1
    jne .fail
    cmp byte [rel listOut], 'a'
    jne .fail
    lea rdi, [rel lNameDir]
    mov esi, 2
    mov edx, 1
    lea rcx, [rel listOut]
    mov r8d, 8
    call vfsReaddir
    cmp rax, 1
    jne .fail
    cmp byte [rel listOut], 'b'
    jne .fail
    lea rdi, [rel lNameDir]
    mov esi, 2
    mov edx, 2
    lea rcx, [rel listOut]
    mov r8d, 8
    call vfsReaddir
    cmp rax, 3
    jne .fail
    cmp byte [rel listOut], 's'
    jne .fail
    lea rdi, [rel lNameDir]
    mov esi, 2
    mov edx, 3
    lea rcx, [rel listOut]
    mov r8d, 8
    call vfsReaddir
    test rax, rax
    jnz .fail
    lea rdi, [rel lNameA]
    mov esi, 4
    xor edx, edx
    lea rcx, [rel listOut]
    mov r8d, 8
    call vfsReaddir
    cmp rax, -1
    jne .fail
    lea rdi, [rel lNameNew]
    mov esi, 4
    xor edx, edx
    lea rcx, [rel listOut]
    mov r8d, 8
    call vfsReaddir
    cmp rax, -1
    jne .fail
    lea rdi, [rel lNameDir]
    mov esi, 2
    mov edx, 2
    lea rcx, [rel listOut]
    mov r8d, 2
    call vfsReaddir
    cmp rax, -1
    jne .fail
    lea rdi, [rel lNameA]
    mov esi, 4
    lea rdx, [rel lNameB]
    mov ecx, 4
    call vfsRename
    cmp eax, -1
    jne .fail
    lea rdi, [rel lNameDir]
    mov esi, 2
    lea rdx, [rel lNameInto]
    mov ecx, 8
    call vfsRename
    cmp eax, -1
    jne .fail
    lea rdi, [rel lNameDir]
    mov esi, 2
    lea rdx, [rel lNameNew]
    mov ecx, 4
    call vfsRename
    test eax, eax
    jnz .fail
    lea rdi, [rel lNameDir]
    mov esi, 2
    call vfsFind
    cmp eax, -1
    jne .fail
    lea rdi, [rel lNameA]
    mov esi, 4
    call vfsFind
    cmp eax, -1
    jne .fail
    lea rdi, [rel lNameNewA]
    mov esi, 6
    call vfsFind
    test eax, eax
    js .fail
    lea rdi, [rel lNameNewSubC]
    mov esi, 10
    call vfsFind
    test eax, eax
    js .fail
    lea rdi, [rel lNameNew]
    mov esi, 4
    mov edx, 2
    lea rcx, [rel listOut]
    mov r8d, 8
    call vfsReaddir
    cmp rax, 3
    jne .fail
    lea rdi, [rel lNameNewSub]
    mov esi, 8
    lea rdx, [rel lNameSub2]
    mov ecx, 9
    call vfsRename
    test eax, eax
    jnz .fail
    lea rdi, [rel lNameSub2C]
    mov esi, 11
    call vfsFind
    test eax, eax
    js .fail
    lea rdi, [rel lNameNewA]
    mov esi, 6
    lea rdx, [rel lNameMoved]
    mov ecx, 5
    call vfsRename
    test eax, eax
    jnz .fail
    lea rdi, [rel lNameMoved]
    mov esi, 5
    call vfsFind
    test eax, eax
    js .fail
    lea rdi, [rel lNameNewA]
    mov esi, 6
    call vfsFind
    cmp eax, -1
    jne .fail
    lea rdi, [rel lNameNewA]
    mov esi, 6
    lea rdx, [rel lNameMoved]
    mov ecx, 5
    call vfsRename
    cmp eax, -1
    jne .fail
    call vfsInit
    lea rdi, [rel nameList]
    call testPass
    jmp .out
.fail:
    call vfsInit
    lea rdi, [rel nameList]
    lea rsi, [rel reasonList]
    call testFail
.out:
    pop r13
    pop r12
    pop rbx
    ret

section .rodata
nameGen: db "ramfs fd generation", 0
reasonGen: db "fd generation check accepted a reused or bad node", 0
genNameA: db "g1"
genNameB: db "g2"

section .bss
alignb 4
genOldFd: resd 1
genNewFd: resd 1

section .text

; Generation tag tests: a packed descriptor resolves to its node, becomes
; invalid after unlink, and stays invalid after the slot is reused.
runFsGenTests:
    push rbx
    push r12
    call vfsInit
    lea rdi, [rel genNameA]
    mov esi, 2
    call vfsCreate
    test eax, eax
    js .fail
    mov r12d, eax
    mov edi, eax
    call vfsPackId
    test eax, eax
    jz .fail
    cmp eax, -1
    je .fail
    mov [rel genOldFd], eax
    mov edi, eax
    call vfsCheckFd
    cmp eax, r12d
    jne .fail
    lea rdi, [rel genNameA]
    mov esi, 2
    call vfsUnlink
    test eax, eax
    jnz .fail
    mov edi, [rel genOldFd]
    call vfsCheckFd
    cmp eax, -1
    jne .fail
    lea rdi, [rel genNameB]
    mov esi, 2
    call vfsCreate
    test eax, eax
    js .fail
    cmp eax, r12d
    jne .fail
    mov edi, eax
    call vfsPackId
    test eax, eax
    jz .fail
    cmp eax, -1
    je .fail
    mov [rel genNewFd], eax
    mov edi, [rel genOldFd]
    call vfsCheckFd
    cmp eax, -1
    jne .fail
    mov edi, [rel genNewFd]
    call vfsCheckFd
    cmp eax, r12d
    jne .fail
    xor edi, edi
    call vfsCheckFd
    cmp eax, -1
    jne .fail
    mov edi, 0x00010000
    call vfsCheckFd
    cmp eax, -1
    jne .fail
    call vfsInit
    lea rdi, [rel nameGen]
    call testPass
    jmp .out
.fail:
    call vfsInit
    lea rdi, [rel nameGen]
    lea rsi, [rel reasonGen]
    call testFail
.out:
    pop r12
    pop rbx
    ret

section .rodata
nameStat: db "ramfs stat", 0
reasonStat: db "stat type, size, missing path or empty path check failed", 0
statDirName: db "sd"
statFileName: db "sd/f"
statMissing: db "sd/x"
statData: db "abc"

section .bss
alignb 8
statOut: resb 16

section .text

; Stat tests: directory type and zero size, file type and written size, a
; missing path reject and an empty path reject.
runFsStatTests:
    push rbx
    push r12
    push r13
    call vfsInit
    lea rdi, [rel statDirName]
    mov esi, 2
    call vfsMkdir
    test eax, eax
    js .fail
    lea rdi, [rel statFileName]
    mov esi, 4
    call vfsCreate
    test eax, eax
    js .fail
    mov r12d, eax
    mov edi, r12d
    xor esi, esi
    lea rdx, [rel statData]
    mov ecx, 3
    call vfsWrite
    cmp eax, 3
    jne .fail
    lea rdi, [rel statDirName]
    mov esi, 2
    lea rdx, [rel statOut]
    call vfsStat
    test eax, eax
    jnz .fail
    cmp dword [rel statOut], 1
    jne .fail
    cmp dword [rel statOut + 4], 0
    jne .fail
    lea rdi, [rel statFileName]
    mov esi, 4
    lea rdx, [rel statOut]
    call vfsStat
    test eax, eax
    jnz .fail
    cmp dword [rel statOut], 0
    jne .fail
    cmp dword [rel statOut + 4], 3
    jne .fail
    lea rdi, [rel statMissing]
    mov esi, 4
    lea rdx, [rel statOut]
    call vfsStat
    cmp eax, -1
    jne .fail
    lea rdi, [rel statDirName]
    xor esi, esi
    lea rdx, [rel statOut]
    call vfsStat
    cmp eax, -1
    jne .fail
    call vfsInit
    lea rdi, [rel nameStat]
    call testPass
    jmp .out
.fail:
    call vfsInit
    lea rdi, [rel nameStat]
    lea rsi, [rel reasonStat]
    call testFail
.out:
    pop r13
    pop r12
    pop rbx
    ret
