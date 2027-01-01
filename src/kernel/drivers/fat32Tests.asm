; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; FAT32 self test: mount partition 1, read a short name file, a long file
; name by exact name, lower case and alias, a file in a subdirectory,
; honour the output limit and reject a directory and a missing path.

global runFat32Tests

extern testPass
extern testFail
extern fat32Init
extern fat32ReadFile

section .rodata
tFat32: db "fat32 volume", 0
rFat32: db "fat32 mount, path lookup or file read failed", 0
fat32PathHello: db "HELLO.TXT"
fat32PathLong: db "Long Fat32 Name.txt"
fat32PathLongLower: db "long fat32 name.txt"
fat32PathLongAlias: db "LONGFA~1.TXT"
fat32PathInner: db "SUB/INNER.TXT"
fat32PathDir: db "SUB"
fat32PathMissing: db "NOPE.TXT"
fat32HelloExpect: db "fat32 hello", 10
fat32LongExpect: db "long fat32 data", 10
fat32InnerExpect: db "inner file", 10

section .bss
alignb 8
fat32FileBuf: resb 1024

section .text
runFat32Tests:
    push rbx
    push r12
    push r13
    push r14
    call fat32Init
    test eax, eax
    jnz .fail
    lea rdi, [rel fat32PathHello]
    mov esi, 9
    lea rdx, [rel fat32FileBuf]
    mov ecx, 512
    call fat32ReadFile
    cmp rax, 12
    jne .fail
    lea rsi, [rel fat32FileBuf]
    lea rdi, [rel fat32HelloExpect]
    mov ecx, 12
    cld
    repe cmpsb
    jne .fail
    ; Byte limit.
    lea rdi, [rel fat32PathHello]
    mov esi, 9
    lea rdx, [rel fat32FileBuf]
    mov ecx, 5
    call fat32ReadFile
    cmp rax, 5
    jne .fail
    ; Long file name spanning two clusters: exact name, a read that ends
    ; on the cluster boundary, lower case and the generated alias.
    lea rdi, [rel fat32PathLong]
    mov esi, 19
    lea rdx, [rel fat32FileBuf]
    mov ecx, 1024
    call fat32ReadFile
    cmp rax, 704
    jne .fail
    lea rsi, [rel fat32FileBuf]
    lea rdi, [rel fat32LongExpect]
    mov ecx, 16
    repe cmpsb
    jne .fail
    lea rdi, [rel fat32PathLong]
    mov esi, 19
    lea rdx, [rel fat32FileBuf]
    mov ecx, 512
    call fat32ReadFile
    cmp rax, 512
    jne .fail
    lea rdi, [rel fat32PathLongLower]
    mov esi, 19
    lea rdx, [rel fat32FileBuf]
    mov ecx, 1024
    call fat32ReadFile
    cmp rax, 704
    jne .fail
    lea rsi, [rel fat32FileBuf]
    lea rdi, [rel fat32LongExpect]
    mov ecx, 16
    repe cmpsb
    jne .fail
    lea rdi, [rel fat32PathLongAlias]
    mov esi, 12
    lea rdx, [rel fat32FileBuf]
    mov ecx, 1024
    call fat32ReadFile
    cmp rax, 704
    jne .fail
    lea rsi, [rel fat32FileBuf + 688]
    lea rdi, [rel fat32LongExpect]
    mov ecx, 16
    repe cmpsb
    jne .fail
    ; File in a subdirectory.
    lea rdi, [rel fat32PathInner]
    mov esi, 13
    lea rdx, [rel fat32FileBuf]
    mov ecx, 512
    call fat32ReadFile
    cmp rax, 11
    jne .fail
    lea rsi, [rel fat32FileBuf]
    lea rdi, [rel fat32InnerExpect]
    mov ecx, 11
    repe cmpsb
    jne .fail
    lea rdi, [rel fat32PathDir]
    mov esi, 3
    lea rdx, [rel fat32FileBuf]
    mov ecx, 512
    call fat32ReadFile
    cmp rax, -1
    jne .fail
    lea rdi, [rel fat32PathMissing]
    mov esi, 8
    lea rdx, [rel fat32FileBuf]
    mov ecx, 512
    call fat32ReadFile
    cmp rax, -1
    jne .fail
    lea rdi, [rel tFat32]
    call testPass
    jmp .out
.fail:
    lea rdi, [rel tFat32]
    lea rsi, [rel rFat32]
    call testFail
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
