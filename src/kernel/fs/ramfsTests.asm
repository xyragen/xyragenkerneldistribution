; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Ramfs self tests: create, duplicate reject, lookup, write, read, offset
; reads, truncate, size and table limit.

global runFsTests

extern testPass
extern testFail
extern vfsInit
extern vfsFind
extern vfsCreate
extern vfsTruncate
extern vfsRead
extern vfsWrite
extern vfsSize

section .rodata
nameRamfs: db "ramfs files", 0
reasonRamfs: db "ramfs create, lookup, write, read, truncate or limit failed", 0
fileName: db "alpha"
fileData: db "hello"
fileRead: db "hello"

section .bss
alignb 16
readBuf: resb 16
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
