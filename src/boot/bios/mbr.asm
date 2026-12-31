; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Legacy BIOS MBR stage. Loads stage two from LBA 1 to 0x8000 and jumps there.
; The partition table at offset 446 is written by tools/buildImage.py.

%ifndef STAGE2_SECTORS
%define STAGE2_SECTORS 16
%endif

bits 16
org 0x7C00

start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7C00
    sti
    cld
    mov [bootDrive], dl

    ; Require INT 13h LBA extensions.
    mov ah, 0x41
    mov bx, 0x55AA
    mov dl, [bootDrive]
    int 0x13
    jc diskError
    cmp bx, 0xAA55
    jne diskError
    test cx, 1
    jz diskError

    ; Disk address packet at 0x0600: stage two sectors from LBA 1 to 0x0000:0x8000.
    mov word [0x0600], 16
    mov word [0x0602], STAGE2_SECTORS
    mov word [0x0604], 0x8000
    mov word [0x0606], 0
    mov dword [0x0608], 1
    mov dword [0x060C], 0
    mov si, 0x0600
    mov ah, 0x42
    mov dl, [bootDrive]
    int 0x13
    jc diskError

    mov dl, [bootDrive]
    jmp 0x0000:0x8000

diskError:
    mov si, msgError
.print:
    lodsb
    test al, al
    jz .halt
    mov ah, 0x0E
    mov bx, 0x0007
    int 0x10
    jmp .print
.halt:
    cli
    hlt
    jmp .halt

bootDrive: db 0
msgError: db "XKD boot error", 0

times 440 - ($ - $$) db 0
times 510 - ($ - $$) db 0
dw 0xAA55
