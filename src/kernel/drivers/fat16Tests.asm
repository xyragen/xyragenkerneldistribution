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
extern __kernel_start

section .rodata
tFat: db "fat16 volume", 0
rFat: db "fat16 mount, path lookup or file read failed", 0
fatPathKernel: db "EFI/XKD/KERNEL.BIN"
fatPathBoot: db "EFI/BOOT/BOOTX64.EFI"
fatPathMissing: db "EFI/NOPE.TXT"
fatPathDir: db "EFI/XKD"
fatPathLong: db "EFI/XKD/Long File Name.txt"
fatPathLongLower: db "efi/xkd/long file name.txt"
fatPathLongShort: db "EFI/XKD/LONGFI~1.TXT"
fatLongExpect: db "long file data", 10

section .bss
alignb 8
fatFileBuf: resb 512

section .text
runFat16Tests:
    push rbx
    push r12
    push r13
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
    lea rsi, [rel fatFileBuf]
    lea rdi, [rel __kernel_start]
    mov ecx, 64
    cld
    repe cmpsq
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
    jmp .out
.fail:
    lea rdi, [rel tFat]
    lea rsi, [rel rFat]
    call testFail
.out:
    pop r13
    pop r12
    pop rbx
    ret
