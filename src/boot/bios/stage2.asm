; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Legacy BIOS second stage. Loaded at 0x8000 by the MBR.
; Collects the E820 map, loads the kernel into low memory, enters flat 32-bit
; protected mode, copies the kernel to 1 MiB and jumps to it with EBX = bootInfo.

%include "bootInfo.inc"
%include "kernelMeta.inc"

bits 16
org 0x8000

stage2Start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7C00
    sti
    cld
    mov [bootDrive], dl

    call enableA20

    ; Fill the bootInfo block.
    mov dword [BOOTINFO_ADDR + BOOTINFO_OFF_MAGIC], BOOTINFO_MAGIC & 0xFFFFFFFF
    mov dword [BOOTINFO_ADDR + BOOTINFO_OFF_MAGIC + 4], BOOTINFO_MAGIC >> 32
    mov dword [BOOTINFO_ADDR + BOOTINFO_OFF_VERSION], BOOTINFO_VERSION
    mov dword [BOOTINFO_ADDR + BOOTINFO_OFF_MEMMAPADDR], E820_ADDR
    mov dword [BOOTINFO_ADDR + BOOTINFO_OFF_MEMMAPADDR + 4], 0
    mov dword [BOOTINFO_ADDR + BOOTINFO_OFF_MEMMAPENTSIZE], E820_ENTRY_SIZE
    mov dword [BOOTINFO_ADDR + BOOTINFO_OFF_KERNELBASE], 0x100000
    mov dword [BOOTINFO_ADDR + BOOTINFO_OFF_KERNELBASE + 4], 0
    mov dword [BOOTINFO_ADDR + BOOTINFO_OFF_KERNELSIZE], KERNEL_SIZE_BYTES
    mov dword [BOOTINFO_ADDR + BOOTINFO_OFF_KERNELSIZE + 4], 0
    mov dword [BOOTINFO_ADDR + BOOTINFO_OFF_KERNELENTRY], 0x100000
    mov dword [BOOTINFO_ADDR + BOOTINFO_OFF_KERNELENTRY + 4], 0
    mov dword [BOOTINFO_ADDR + BOOTINFO_OFF_LOADERNAME], 0x736F6962  ; "bios"
    mov dword [BOOTINFO_ADDR + BOOTINFO_OFF_LOADERNAME + 4], 0

    movzx eax, byte [bootDrive]
    mov [BOOTINFO_ADDR + BOOTINFO_OFF_BOOTDRIVE], eax

    ; E820 map.
    xor ebx, ebx
    xor bp, bp
.e820Loop:
    mov di, bp
    imul di, di, E820_ENTRY_SIZE
    add di, E820_ADDR
    mov eax, 0xE820
    mov ecx, E820_ENTRY_SIZE
    mov edx, 0x534D4150
    mov dword [di + 20], 1
    int 0x15
    jc .e820Done
    cmp eax, 0x534D4150
    jne .e820Done
    ; Skip zero length entries.
    cmp dword [di + 8], 0
    jne .e820Keep
    cmp dword [di + 12], 0
    je .e820Next
.e820Keep:
    inc bp
    cmp bp, E820_MAX_ENTRIES
    jae .e820Done
.e820Next:
    test ebx, ebx
    jnz .e820Loop
.e820Done:
    movzx eax, bp
    mov [BOOTINFO_ADDR + BOOTINFO_OFF_MEMMAPCOUNT], eax

    ; Load the kernel into the 0x10000 staging buffer in 32 KiB chunks.
    mov dword [dapLba], KERNEL_LBA
    mov dword [dapLba + 4], 0
    mov cx, KERNEL_SECTORS
    mov ax, 0x1000
.loadLoop:
    test cx, cx
    jz .loadDone
    mov dx, 64
    cmp cx, dx
    jae .chunk
    mov dx, cx
.chunk:
    mov word [dapCount], dx
    mov word [dapSeg], ax
    mov word [dapOff], 0
    push ax
    push cx
    push dx
    mov si, dap
    mov ah, 0x42
    mov dl, [bootDrive]
    int 0x13
    pop dx
    pop cx
    pop ax
    jc diskError
    sub cx, dx
    add ax, 0x800
    movzx edx, dx
    add dword [dapLba], edx
    adc dword [dapLba + 4], 0
    jmp .loadLoop
.loadDone:

    ; Enter flat 32-bit protected mode.
    cli
    lgdt [gdtDesc]
    mov eax, cr0
    or eax, 1
    mov cr0, eax
    jmp 0x08:pmEntry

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

; Enable A20 through the keyboard controller and the fast A20 port.
enableA20:
    call .waitIn
    mov al, 0xAD
    out 0x64, al
    call .waitIn
    mov al, 0xD0
    out 0x64, al
    call .waitOut
    in al, 0x60
    push ax
    call .waitIn
    mov al, 0xD1
    out 0x64, al
    call .waitIn
    pop ax
    or al, 2
    out 0x60, al
    call .waitIn
    mov al, 0xAE
    out 0x64, al
    call .waitIn
    in al, 0x92
    or al, 2
    and al, 0xFE
    out 0x92, al
    ret
.waitIn:
    in al, 0x64
    test al, 2
    jnz .waitIn
    ret
.waitOut:
    in al, 0x64
    test al, 1
    jz .waitOut
    ret

bits 32
pmEntry:
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    mov ss, ax
    cld
    mov esi, 0x10000
    mov edi, 0x100000
    mov ecx, KERNEL_SIZE_BYTES
    rep movsb
    mov esp, 0x90000
    mov ebx, BOOTINFO_ADDR
    jmp 0x100000

align 8
gdt:
    dq 0
    dq 0x00CF9A000000FFFF   ; 0x08 32-bit code
    dq 0x00CF92000000FFFF   ; 0x10 32-bit data
gdtEnd:
gdtDesc:
    dw gdtEnd - gdt - 1
    dd gdt

bootDrive: db 0
msgError: db "XKD stage2 error", 0

align 4
dap:
    db 16, 0
dapCount: dw 0
dapOff: dw 0
dapSeg: dw 0
dapLba: dq 0
dapEnd:
