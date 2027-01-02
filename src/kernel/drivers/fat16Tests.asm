; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; FAT16 self test: mount the boot image volume, read the first sector of
; EFI/XKD/KERNEL.BIN and compare it with the kernel image in memory, read
; the EFI/BOOT/BOOTX64.EFI header, reject a directory and a missing path
; and honour the output limit.

global runFat16Tests

extern testPass
extern testFail
extern fat16Init
extern fat16ReadFile
extern fat16WriteFile
extern fat16DeleteFile
extern __kernel_start

section .rodata
tFat: db "fat16 volume", 0
rFat: db "fat16 mount, path lookup or file read failed", 0
tFatWrite: db "fat16 write and delete", 0
rFatWrite: db "fat16 write, truncate or delete failed", 0
fatPathKernel: db "EFI/XKD/KERNEL.BIN"
fatPathBoot: db "EFI/BOOT/BOOTX64.EFI"
fatPathMissing: db "EFI/NOPE.TXT"
fatPathDir: db "EFI/XKD"
fatPathLong: db "EFI/XKD/Long File Name.txt"
fatPathLongLower: db "efi/xkd/long file name.txt"
fatPathLongShort: db "EFI/XKD/LONGFI~1.TXT"
fatLongExpect: db "long file data", 10
fatPathTmp: db "EFI/XKD/TMP.TXT"
fatPathNew: db "EFI/XKD/NEWFILE.TXT"
fatPathBadParent: db "EFI/NOPE/X.TXT"
fatPathLongWrite: db "EFI/XKD/Long Write Name.txt"
fatPathLongWriteLower: db "efi/xkd/long write name.txt"
fatPathLongWriteAlias: db "EFI/XKD/LONGWR~1.TXT"
fatPathLongOther: db "EFI/XKD/Long Write Other.txt"
fatPathLongOtherAlias: db "EFI/XKD/LONGWR~2.TXT"
fatPathUnicode: db "EFI/XKD/Caf", 0xC3, 0xA9, " Name.txt"
fatPathUnicodeAlias: db "EFI/XKD/CAFNAM~1.TXT"

section .bss
alignb 8
fatFileBuf: resb 512
fatWriteBuf: resb 4096
fatReadBuf: resb 4096

section .text
runFat16Tests:
    push rbx
    push r12
    push r13
    push r14
    call fat16Init
    test eax, eax
    jnz .fail
    lea rdi, [rel fatPathKernel]
    mov esi, 18
    lea rdx, [rel fatFileBuf]
    mov ecx, 512
    call fat16ReadFile
    cmp rax, 512
    jne .fail
    ; Skip the bootstrap GDT descriptors at offset 0x1C8: the CPU sets
    ; their accessed bits when it loads the descriptors.
    lea rsi, [rel fatFileBuf]
    lea rdi, [rel __kernel_start]
    mov ecx, 57
    cld
    repe cmpsq
    jne .fail
    lea rsi, [rel fatFileBuf + 0x1E0]
    lea rdi, [rel __kernel_start + 0x1E0]
    mov ecx, 4
    repe cmpsq
    jne .fail
    lea rdi, [rel fatPathKernel]
    mov esi, 18
    lea rdx, [rel fatReadBuf]
    mov ecx, 2048
    call fat16ReadFile
    cmp rax, 2048
    jne .fail
    lea rdi, [rel fatPathKernel]
    mov esi, 18
    lea rdx, [rel fatReadBuf]
    mov ecx, 4096
    call fat16ReadFile
    cmp rax, 4096
    jne .fail
    lea rdi, [rel fatPathBoot]
    mov esi, 20
    lea rdx, [rel fatFileBuf]
    mov ecx, 8
    call fat16ReadFile
    cmp rax, 8
    jne .fail
    cmp word [rel fatFileBuf], 0x5A4D
    jne .fail
    ; Long file name lookup: exact case, lower case and the 8.3 alias.
    lea rdi, [rel fatPathLong]
    mov esi, 26
    lea rdx, [rel fatFileBuf]
    mov ecx, 512
    call fat16ReadFile
    cmp rax, 15
    jne .fail
    lea rsi, [rel fatFileBuf]
    lea rdi, [rel fatLongExpect]
    mov ecx, 15
    cld
    repe cmpsb
    jne .fail
    lea rdi, [rel fatPathLongLower]
    mov esi, 26
    lea rdx, [rel fatFileBuf]
    mov ecx, 512
    call fat16ReadFile
    cmp rax, 15
    jne .fail
    lea rsi, [rel fatFileBuf]
    lea rdi, [rel fatLongExpect]
    mov ecx, 15
    repe cmpsb
    jne .fail
    lea rdi, [rel fatPathLongShort]
    mov esi, 20
    lea rdx, [rel fatFileBuf]
    mov ecx, 512
    call fat16ReadFile
    cmp rax, 15
    jne .fail
    lea rsi, [rel fatFileBuf]
    lea rdi, [rel fatLongExpect]
    mov ecx, 15
    repe cmpsb
    jne .fail
    lea rdi, [rel fatPathDir]
    mov esi, 7
    lea rdx, [rel fatFileBuf]
    mov ecx, 512
    call fat16ReadFile
    cmp rax, -1
    jne .fail
    lea rdi, [rel fatPathMissing]
    mov esi, 12
    lea rdx, [rel fatFileBuf]
    mov ecx, 512
    call fat16ReadFile
    cmp rax, -1
    jne .fail
    lea rdi, [rel tFat]
    call testPass
    ; Write, read back, shorten and truncate TMP.TXT; then create,
    ; read back and delete NEWFILE.TXT. Both restore the image contents.
    xor ecx, ecx
.fill:
    mov eax, ecx
    imul eax, eax, 7
    add eax, 3
    and eax, 0xFF
    lea rdi, [rel fatWriteBuf]
    mov [rdi + rcx], al
    inc ecx
    cmp ecx, 3000
    jb .fill
    lea rdi, [rel fatPathTmp]
    mov esi, 15
    lea rdx, [rel fatWriteBuf]
    mov ecx, 3000
    call fat16WriteFile
    cmp rax, 3000
    jne .writeFail
    lea rdi, [rel fatPathTmp]
    mov esi, 15
    lea rdx, [rel fatReadBuf]
    mov ecx, 4096
    call fat16ReadFile
    cmp rax, 3000
    jne .writeFail
    lea rsi, [rel fatReadBuf]
    lea rdi, [rel fatWriteBuf]
    mov ecx, 3000
    cld
    repe cmpsb
    jne .writeFail
    lea rdi, [rel fatPathTmp]
    mov esi, 15
    lea rdx, [rel fatWriteBuf]
    mov ecx, 100
    call fat16WriteFile
    cmp rax, 100
    jne .writeFail
    lea rdi, [rel fatPathTmp]
    mov esi, 15
    lea rdx, [rel fatReadBuf]
    mov ecx, 4096
    call fat16ReadFile
    cmp rax, 100
    jne .writeFail
    lea rsi, [rel fatReadBuf]
    lea rdi, [rel fatWriteBuf]
    mov ecx, 100
    repe cmpsb
    jne .writeFail
    lea rdi, [rel fatPathTmp]
    mov esi, 15
    lea rdx, [rel fatWriteBuf]
    xor ecx, ecx
    call fat16WriteFile
    test rax, rax
    jnz .writeFail
    lea rdi, [rel fatPathTmp]
    mov esi, 15
    lea rdx, [rel fatReadBuf]
    mov ecx, 4096
    call fat16ReadFile
    test rax, rax
    jnz .writeFail
    ; New file creation uses the next free directory slot.
    lea rdi, [rel fatPathNew]
    mov esi, 19
    lea rdx, [rel fatWriteBuf]
    mov ecx, 700
    call fat16WriteFile
    cmp rax, 700
    jne .writeFail
    lea rdi, [rel fatPathNew]
    mov esi, 19
    lea rdx, [rel fatReadBuf]
    mov ecx, 4096
    call fat16ReadFile
    cmp rax, 700
    jne .writeFail
    lea rsi, [rel fatReadBuf]
    lea rdi, [rel fatWriteBuf]
    mov ecx, 700
    repe cmpsb
    jne .writeFail
    lea rdi, [rel fatPathNew]
    mov esi, 19
    call fat16DeleteFile
    test eax, eax
    jnz .writeFail
    lea rdi, [rel fatPathNew]
    mov esi, 19
    lea rdx, [rel fatReadBuf]
    mov ecx, 4096
    call fat16ReadFile
    cmp rax, -1
    jne .writeFail
    ; Reject a directory, a missing parent and a name longer than 8.3.
    lea rdi, [rel fatPathDir]
    mov esi, 7
    lea rdx, [rel fatWriteBuf]
    mov ecx, 10
    call fat16WriteFile
    cmp rax, -1
    jne .writeFail
    lea rdi, [rel fatPathBadParent]
    mov esi, 14
    lea rdx, [rel fatWriteBuf]
    mov ecx, 10
    call fat16WriteFile
    cmp rax, -1
    jne .writeFail
    lea rdi, [rel fatPathMissing]
    mov esi, 12
    call fat16DeleteFile
    cmp eax, -1
    jne .writeFail
    ; Long name creation: write, read by exact name, lower case and alias,
    ; replace, then create a second name with the same alias base.
    lea rdi, [rel fatPathLongWrite]
    mov esi, 27
    lea rdx, [rel fatWriteBuf]
    mov ecx, 900
    call fat16WriteFile
    cmp rax, 900
    jne .writeFail
    lea rdi, [rel fatPathLongWrite]
    mov esi, 27
    lea rdx, [rel fatReadBuf]
    mov ecx, 4096
    call fat16ReadFile
    cmp rax, 900
    jne .writeFail
    lea rsi, [rel fatReadBuf]
    lea rdi, [rel fatWriteBuf]
    mov ecx, 900
    cld
    repe cmpsb
    jne .writeFail
    lea rdi, [rel fatPathLongWriteLower]
    mov esi, 27
    lea rdx, [rel fatReadBuf]
    mov ecx, 4096
    call fat16ReadFile
    cmp rax, 900
    jne .writeFail
    lea rsi, [rel fatReadBuf]
    lea rdi, [rel fatWriteBuf]
    mov ecx, 900
    repe cmpsb
    jne .writeFail
    lea rdi, [rel fatPathLongWriteAlias]
    mov esi, 20
    lea rdx, [rel fatReadBuf]
    mov ecx, 4096
    call fat16ReadFile
    cmp rax, 900
    jne .writeFail
    lea rsi, [rel fatReadBuf]
    lea rdi, [rel fatWriteBuf]
    mov ecx, 900
    repe cmpsb
    jne .writeFail
    lea rdi, [rel fatPathLongWrite]
    mov esi, 27
    lea rdx, [rel fatWriteBuf]
    mov ecx, 150
    call fat16WriteFile
    cmp rax, 150
    jne .writeFail
    lea rdi, [rel fatPathLongWrite]
    mov esi, 27
    lea rdx, [rel fatReadBuf]
    mov ecx, 4096
    call fat16ReadFile
    cmp rax, 150
    jne .writeFail
    lea rsi, [rel fatReadBuf]
    lea rdi, [rel fatWriteBuf]
    mov ecx, 150
    repe cmpsb
    jne .writeFail
    lea rdi, [rel fatPathLongOther]
    mov esi, 28
    lea rdx, [rel fatWriteBuf]
    mov ecx, 200
    call fat16WriteFile
    cmp rax, 200
    jne .writeFail
    lea rdi, [rel fatPathLongOtherAlias]
    mov esi, 20
    lea rdx, [rel fatReadBuf]
    mov ecx, 4096
    call fat16ReadFile
    cmp rax, 200
    jne .writeFail
    lea rsi, [rel fatReadBuf]
    lea rdi, [rel fatWriteBuf]
    mov ecx, 200
    repe cmpsb
    jne .writeFail
    lea rdi, [rel fatPathLongOther]
    mov esi, 28
    call fat16DeleteFile
    test eax, eax
    jnz .writeFail
    lea rdi, [rel fatPathLongOther]
    mov esi, 28
    lea rdx, [rel fatReadBuf]
    mov ecx, 4096
    call fat16ReadFile
    cmp rax, -1
    jne .writeFail
    lea rdi, [rel fatPathLongWrite]
    mov esi, 27
    call fat16DeleteFile
    test eax, eax
    jnz .writeFail
    lea rdi, [rel fatPathLongWriteAlias]
    mov esi, 20
    lea rdx, [rel fatReadBuf]
    mov ecx, 4096
    call fat16ReadFile
    cmp rax, -1
    jne .writeFail
    ; Non-ASCII UTF-8 name: write, read back by exact name and by the
    ; generated alias, then delete.
    lea rdi, [rel fatPathUnicode]
    mov esi, 22
    lea rdx, [rel fatWriteBuf]
    mov ecx, 250
    call fat16WriteFile
    cmp rax, 250
    jne .writeFail
    lea rdi, [rel fatPathUnicode]
    mov esi, 22
    lea rdx, [rel fatReadBuf]
    mov ecx, 4096
    call fat16ReadFile
    cmp rax, 250
    jne .writeFail
    lea rsi, [rel fatReadBuf]
    lea rdi, [rel fatWriteBuf]
    mov ecx, 250
    cld
    repe cmpsb
    jne .writeFail
    lea rdi, [rel fatPathUnicodeAlias]
    mov esi, 20
    lea rdx, [rel fatReadBuf]
    mov ecx, 4096
    call fat16ReadFile
    cmp rax, 250
    jne .writeFail
    lea rdi, [rel fatPathUnicode]
    mov esi, 22
    call fat16DeleteFile
    test eax, eax
    jnz .writeFail
    lea rdi, [rel fatPathUnicode]
    mov esi, 22
    lea rdx, [rel fatReadBuf]
    mov ecx, 4096
    call fat16ReadFile
    cmp rax, -1
    jne .writeFail
    lea rdi, [rel tFatWrite]
    call testPass
    jmp .out
.writeFail:
    lea rdi, [rel tFatWrite]
    lea rsi, [rel rFatWrite]
    call testFail
    jmp .out
.fail:
    lea rdi, [rel tFat]
    lea rsi, [rel rFat]
    call testFail
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
