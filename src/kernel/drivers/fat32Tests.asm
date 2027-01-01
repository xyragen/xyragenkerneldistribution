; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; FAT32 self test: mount partition 1, read a short name file, a long file
; name by exact name, lower case and alias, a file in a subdirectory,
; honour the output limit and reject a directory and a missing path. The
; write test covers replacement, truncation, creation, deletion, long name
; creation with generated aliases, non-ASCII UTF-8 names and directory
; growth, and restores the image contents.

global runFat32Tests

extern testPass
extern testFail
extern fat32Init
extern fat32ReadFile
extern fat32WriteFile
extern fat32DeleteFile

section .rodata
tFat32: db "fat32 volume", 0
rFat32: db "fat32 mount, path lookup or file read failed", 0
tFat32Write: db "fat32 write and delete", 0
rFat32Write: db "fat32 write, truncate or delete failed", 0
fat32PathHello: db "HELLO.TXT"
fat32PathLong: db "Long Fat32 Name.txt"
fat32PathLongLower: db "long fat32 name.txt"
fat32PathLongAlias: db "LONGFA~1.TXT"
fat32PathInner: db "SUB/INNER.TXT"
fat32PathDir: db "SUB"
fat32PathMissing: db "NOPE.TXT"
fat32PathTmp: db "TMP.TXT"
fat32PathNew: db "NEWFILE.TXT"
fat32PathBadParent: db "NOPE/X.TXT"
fat32PathLongWrite: db "Long Write Name.txt"
fat32PathLongWriteLower: db "long write name.txt"
fat32PathLongWriteAlias: db "LONGWR~1.TXT"
fat32PathLongOther: db "Long Write Other.txt"
fat32PathLongOtherAlias: db "LONGWR~2.TXT"
fat32PathUni: db "Caf", 0xC3, 0xA9, " ", 0xE6, 0x97, 0xA5, 0xE6, 0x9C, 0xAC, ".txt"
fat32PathUniAlias: db "CAF~1.TXT"
fat32UniExpect: db "unicode file", 10
fat32PathEmoji: db "Star ", 0xF0, 0x9F, 0x98, 0x80, ".txt"
fat32PathEmojiAlias: db "STAR~1.TXT"
fat32PathBadUtf8: db "Bad", 0xFF, ".txt"
fat32HelloExpect: db "fat32 hello", 10
fat32LongExpect: db "long fat32 data", 10
fat32InnerExpect: db "inner file", 10

section .bss
alignb 8
fat32FileBuf: resb 1024
fat32WriteBuf: resb 4096
fat32ReadBuf: resb 4096
fat32TestName: resb 8

section .text

; fat32FillTestName(edi = index, rsi = buffer): builds F0.TXT to F9.TXT
; for index 0 to 9 and FA.TXT for index 10.
fat32FillTestName:
    mov byte [rsi], 'F'
    cmp edi, 10
    jb .digit
    mov byte [rsi + 1], 'A'
    jmp .rest
.digit:
    mov eax, edi
    add eax, '0'
    mov [rsi + 1], al
.rest:
    mov byte [rsi + 2], '.'
    mov byte [rsi + 3], 'T'
    mov byte [rsi + 4], 'X'
    mov byte [rsi + 5], 'T'
    ret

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
    ; Non-ASCII long name stored as UTF-16 by the image builder.
    lea rdi, [rel fat32PathUni]
    mov esi, 16
    lea rdx, [rel fat32FileBuf]
    mov ecx, 512
    call fat32ReadFile
    cmp rax, 13
    jne .fail
    lea rsi, [rel fat32FileBuf]
    lea rdi, [rel fat32UniExpect]
    mov ecx, 13
    cld
    repe cmpsb
    jne .fail
    lea rdi, [rel fat32PathUniAlias]
    mov esi, 9
    lea rdx, [rel fat32FileBuf]
    mov ecx, 512
    call fat32ReadFile
    cmp rax, 13
    jne .fail
    lea rsi, [rel fat32FileBuf]
    lea rdi, [rel fat32UniExpect]
    mov ecx, 13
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
    ; Fill the pattern buffer used by the write tests.
    xor ecx, ecx
.fill:
    mov eax, ecx
    imul eax, eax, 7
    add eax, 3
    and eax, 0xFF
    lea rdi, [rel fat32WriteBuf]
    mov [rdi + rcx], al
    inc ecx
    cmp ecx, 3000
    jb .fill
    ; Write, read back, shorten and truncate TMP.TXT.
    lea rdi, [rel fat32PathTmp]
    mov esi, 7
    lea rdx, [rel fat32WriteBuf]
    mov ecx, 3000
    call fat32WriteFile
    cmp rax, 3000
    jne .writeFail
    lea rdi, [rel fat32PathTmp]
    mov esi, 7
    lea rdx, [rel fat32ReadBuf]
    mov ecx, 4096
    call fat32ReadFile
    cmp rax, 3000
    jne .writeFail
    lea rsi, [rel fat32ReadBuf]
    lea rdi, [rel fat32WriteBuf]
    mov ecx, 3000
    cld
    repe cmpsb
    jne .writeFail
    lea rdi, [rel fat32PathTmp]
    mov esi, 7
    lea rdx, [rel fat32WriteBuf]
    mov ecx, 100
    call fat32WriteFile
    cmp rax, 100
    jne .writeFail
    lea rdi, [rel fat32PathTmp]
    mov esi, 7
    lea rdx, [rel fat32ReadBuf]
    mov ecx, 4096
    call fat32ReadFile
    cmp rax, 100
    jne .writeFail
    lea rsi, [rel fat32ReadBuf]
    lea rdi, [rel fat32WriteBuf]
    mov ecx, 100
    repe cmpsb
    jne .writeFail
    lea rdi, [rel fat32PathTmp]
    mov esi, 7
    lea rdx, [rel fat32WriteBuf]
    xor ecx, ecx
    call fat32WriteFile
    test rax, rax
    jnz .writeFail
    lea rdi, [rel fat32PathTmp]
    mov esi, 7
    lea rdx, [rel fat32ReadBuf]
    mov ecx, 4096
    call fat32ReadFile
    test rax, rax
    jnz .writeFail
    ; Create, read back and delete a new file.
    lea rdi, [rel fat32PathNew]
    mov esi, 11
    lea rdx, [rel fat32WriteBuf]
    mov ecx, 700
    call fat32WriteFile
    cmp rax, 700
    jne .writeFail
    lea rdi, [rel fat32PathNew]
    mov esi, 11
    lea rdx, [rel fat32ReadBuf]
    mov ecx, 4096
    call fat32ReadFile
    cmp rax, 700
    jne .writeFail
    lea rsi, [rel fat32ReadBuf]
    lea rdi, [rel fat32WriteBuf]
    mov ecx, 700
    repe cmpsb
    jne .writeFail
    lea rdi, [rel fat32PathNew]
    mov esi, 11
    call fat32DeleteFile
    test eax, eax
    jnz .writeFail
    lea rdi, [rel fat32PathNew]
    mov esi, 11
    lea rdx, [rel fat32ReadBuf]
    mov ecx, 4096
    call fat32ReadFile
    cmp rax, -1
    jne .writeFail
    ; Reject a directory, a missing parent and a missing delete target.
    lea rdi, [rel fat32PathDir]
    mov esi, 3
    lea rdx, [rel fat32WriteBuf]
    mov ecx, 10
    call fat32WriteFile
    cmp rax, -1
    jne .writeFail
    lea rdi, [rel fat32PathBadParent]
    mov esi, 10
    lea rdx, [rel fat32WriteBuf]
    mov ecx, 10
    call fat32WriteFile
    cmp rax, -1
    jne .writeFail
    lea rdi, [rel fat32PathMissing]
    mov esi, 8
    call fat32DeleteFile
    cmp eax, -1
    jne .writeFail
    lea rdi, [rel fat32PathDir]
    mov esi, 3
    call fat32DeleteFile
    cmp eax, -1
    jne .writeFail
    ; Long name creation: write, read by exact name, lower case and alias,
    ; replace, then create a second name with the same alias base.
    lea rdi, [rel fat32PathLongWrite]
    mov esi, 19
    lea rdx, [rel fat32WriteBuf]
    mov ecx, 900
    call fat32WriteFile
    cmp rax, 900
    jne .writeFail
    lea rdi, [rel fat32PathLongWrite]
    mov esi, 19
    lea rdx, [rel fat32ReadBuf]
    mov ecx, 4096
    call fat32ReadFile
    cmp rax, 900
    jne .writeFail
    lea rsi, [rel fat32ReadBuf]
    lea rdi, [rel fat32WriteBuf]
    mov ecx, 900
    cld
    repe cmpsb
    jne .writeFail
    lea rdi, [rel fat32PathLongWriteLower]
    mov esi, 19
    lea rdx, [rel fat32ReadBuf]
    mov ecx, 4096
    call fat32ReadFile
    cmp rax, 900
    jne .writeFail
    lea rsi, [rel fat32ReadBuf]
    lea rdi, [rel fat32WriteBuf]
    mov ecx, 900
    repe cmpsb
    jne .writeFail
    lea rdi, [rel fat32PathLongWriteAlias]
    mov esi, 12
    lea rdx, [rel fat32ReadBuf]
    mov ecx, 4096
    call fat32ReadFile
    cmp rax, 900
    jne .writeFail
    lea rsi, [rel fat32ReadBuf]
    lea rdi, [rel fat32WriteBuf]
    mov ecx, 900
    repe cmpsb
    jne .writeFail
    lea rdi, [rel fat32PathLongWrite]
    mov esi, 19
    lea rdx, [rel fat32WriteBuf]
    mov ecx, 150
    call fat32WriteFile
    cmp rax, 150
    jne .writeFail
    lea rdi, [rel fat32PathLongWrite]
    mov esi, 19
    lea rdx, [rel fat32ReadBuf]
    mov ecx, 4096
    call fat32ReadFile
    cmp rax, 150
    jne .writeFail
    lea rsi, [rel fat32ReadBuf]
    lea rdi, [rel fat32WriteBuf]
    mov ecx, 150
    repe cmpsb
    jne .writeFail
    lea rdi, [rel fat32PathLongOther]
    mov esi, 20
    lea rdx, [rel fat32WriteBuf]
    mov ecx, 200
    call fat32WriteFile
    cmp rax, 200
    jne .writeFail
    lea rdi, [rel fat32PathLongOtherAlias]
    mov esi, 12
    lea rdx, [rel fat32ReadBuf]
    mov ecx, 4096
    call fat32ReadFile
    cmp rax, 200
    jne .writeFail
    lea rsi, [rel fat32ReadBuf]
    lea rdi, [rel fat32WriteBuf]
    mov ecx, 200
    repe cmpsb
    jne .writeFail
    lea rdi, [rel fat32PathLongOther]
    mov esi, 20
    call fat32DeleteFile
    test eax, eax
    jnz .writeFail
    lea rdi, [rel fat32PathLongOther]
    mov esi, 20
    lea rdx, [rel fat32ReadBuf]
    mov ecx, 4096
    call fat32ReadFile
    cmp rax, -1
    jne .writeFail
    lea rdi, [rel fat32PathLongWrite]
    mov esi, 19
    call fat32DeleteFile
    test eax, eax
    jnz .writeFail
    lea rdi, [rel fat32PathLongWriteAlias]
    mov esi, 12
    lea rdx, [rel fat32ReadBuf]
    mov ecx, 4096
    call fat32ReadFile
    cmp rax, -1
    jne .writeFail
    ; Non-ASCII name with a four byte UTF-8 sequence: write, read back by
    ; exact name, read by the generated alias, then delete.
    lea rdi, [rel fat32PathEmoji]
    mov esi, 13
    lea rdx, [rel fat32WriteBuf]
    mov ecx, 120
    call fat32WriteFile
    cmp rax, 120
    jne .writeFail
    lea rdi, [rel fat32PathEmoji]
    mov esi, 13
    lea rdx, [rel fat32ReadBuf]
    mov ecx, 4096
    call fat32ReadFile
    cmp rax, 120
    jne .writeFail
    lea rsi, [rel fat32ReadBuf]
    lea rdi, [rel fat32WriteBuf]
    mov ecx, 120
    cld
    repe cmpsb
    jne .writeFail
    lea rdi, [rel fat32PathEmojiAlias]
    mov esi, 10
    lea rdx, [rel fat32ReadBuf]
    mov ecx, 4096
    call fat32ReadFile
    cmp rax, 120
    jne .writeFail
    lea rsi, [rel fat32ReadBuf]
    lea rdi, [rel fat32WriteBuf]
    mov ecx, 120
    repe cmpsb
    jne .writeFail
    lea rdi, [rel fat32PathEmoji]
    mov esi, 13
    call fat32DeleteFile
    test eax, eax
    jnz .writeFail
    lea rdi, [rel fat32PathEmojiAlias]
    mov esi, 10
    lea rdx, [rel fat32ReadBuf]
    mov ecx, 4096
    call fat32ReadFile
    cmp rax, -1
    jne .writeFail
    ; Invalid UTF-8 must be rejected.
    lea rdi, [rel fat32PathBadUtf8]
    mov esi, 8
    lea rdx, [rel fat32WriteBuf]
    mov ecx, 10
    call fat32WriteFile
    cmp rax, -1
    jne .writeFail
    ; Directory growth: the root cluster has eight free slots after the
    ; image files, so the ninth short name entry grows the directory
    ; chain. Delete in reverse order so the grown cluster empties and
    ; shrinks again.
    xor r12d, r12d
.createLoop:
    mov edi, r12d
    lea rsi, [rel fat32TestName]
    call fat32FillTestName
    lea rdi, [rel fat32TestName]
    mov esi, 6
    lea rdx, [rel fat32WriteBuf]
    mov ecx, 40
    call fat32WriteFile
    cmp rax, 40
    jne .writeFail
    inc r12d
    cmp r12d, 11
    jb .createLoop
    lea rdi, [rel fat32TestName]
    mov esi, 6
    lea rdx, [rel fat32ReadBuf]
    mov ecx, 64
    call fat32ReadFile
    cmp rax, 40
    jne .writeFail
    lea rsi, [rel fat32ReadBuf]
    lea rdi, [rel fat32WriteBuf]
    mov ecx, 40
    cld
    repe cmpsb
    jne .writeFail
    mov r12d, 10
.deleteLoop:
    mov edi, r12d
    lea rsi, [rel fat32TestName]
    call fat32FillTestName
    lea rdi, [rel fat32TestName]
    mov esi, 6
    call fat32DeleteFile
    test eax, eax
    jnz .writeFail
    dec r12d
    jns .deleteLoop
    lea rdi, [rel fat32TestName]
    mov esi, 6
    lea rdx, [rel fat32ReadBuf]
    mov ecx, 64
    call fat32ReadFile
    cmp rax, -1
    jne .writeFail
    lea rdi, [rel tFat32Write]
    call testPass
    jmp .out
.writeFail:
    lea rdi, [rel tFat32Write]
    lea rsi, [rel rFat32Write]
    call testFail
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
