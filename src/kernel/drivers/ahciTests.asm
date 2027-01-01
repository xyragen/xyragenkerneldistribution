; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; AHCI self test: controller, port and device setup, IDENTIFY results and
; reading the boot image sector zero MBR signature and partition marker.

global runAhciTests

extern testPass
extern testFail
extern ahciInit
extern ahciReadSector
extern ahciSectorCount
extern ahciSectorSize
extern ahciModel

section .rodata
tAhci: db "ahci disk", 0
rAhci: db "ahci init, identify or sector read failed", 0

section .bss
alignb 8
ahciSectorBuf: resb 512

section .text
runAhciTests:
    push rbx
    push r12
    push r13
    call ahciInit
    test eax, eax
    jnz .fail
    mov rax, [rel ahciSectorCount]
    cmp rax, 2048
    jb .fail
    cmp dword [rel ahciSectorSize], 512
    jne .fail
    cmp byte [rel ahciModel], 0
    je .fail
    xor edi, edi
    lea rsi, [rel ahciSectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .fail
    cmp dword [rel ahciSectorBuf + 440], 0x584B4431
    jne .fail
    cmp word [rel ahciSectorBuf + 510], 0xAA55
    jne .fail
    mov edi, 2048
    lea rsi, [rel ahciSectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .fail
    cmp word [rel ahciSectorBuf + 510], 0xAA55
    jne .fail
    mov rdi, [rel ahciSectorCount]
    lea rsi, [rel ahciSectorBuf]
    call ahciReadSector
    cmp eax, -1
    jne .fail
    xor edi, edi
    lea rsi, [rel ahciSectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .fail
    cmp dword [rel ahciSectorBuf + 440], 0x584B4431
    jne .fail
    lea rdi, [rel tAhci]
    call testPass
    jmp .out
.fail:
    lea rdi, [rel tAhci]
    lea rsi, [rel rAhci]
    call testFail
.out:
    pop r13
    pop r12
    pop rbx
    ret
