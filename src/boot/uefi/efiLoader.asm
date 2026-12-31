; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; UEFI loader for XKD. Reads \EFI\XKD\KERNEL.BIN through the simple file system
; protocol, converts the UEFI memory map to E820, exits boot services, copies
; the kernel to 1 MiB, fills bootInfo and jumps to the 64-bit entry stored at
; kernel offset 8.

default rel

global efiMain

%define ST_BOOTSERVICES     0x60
%define BS_GETMEMORYMAP     0x38
%define BS_ALLOCATEPOOL     0x40
%define BS_EXITBOOTSERVICES 0xE8
%define BS_HANDLEPROTOCOL   0x98

%define KERNEL_MAX          0x80000
%define MAP_POOL_SIZE       0x20000
%define KERNEL_DEST         0x100000
%define BOOTINFO_PTR        0x500
%define E820_PTR            0x1000
%define E820_MAX            120
%define TEMP_STACK          0x90000

section .text

; EFI_STATUS efiMain(EFI_HANDLE ImageHandle, EFI_SYSTEM_TABLE *SystemTable)
; Boot services functions take no This pointer. Protocol functions do.
efiMain:
    push rbx
    push rbp
    push rsi
    push rdi
    push r12
    push r13
    push r14
    push r15
    sub rsp, 0x408

    mov r12, rcx                    ; image handle
    mov r13, rdx                    ; system table
    mov r14, [r13 + ST_BOOTSERVICES]

    call serialInit

    ; EFI_LOADED_IMAGE_PROTOCOL on our image handle.
    mov rcx, r12
    lea rdx, [rel guidLoadedImage]
    lea r8, [rsp + 0x30]
    call qword [r14 + BS_HANDLEPROTOCOL]
    test rax, rax
    jnz fail

    ; EFI_SIMPLE_FILE_SYSTEM_PROTOCOL on the device the image was loaded from.
    mov rax, [rsp + 0x30]
    mov rcx, [rax + 0x18]           ; DeviceHandle
    lea rdx, [rel guidSimpleFs]
    lea r8, [rsp + 0x38]
    call qword [r14 + BS_HANDLEPROTOCOL]
    test rax, rax
    jnz fail
    mov r15, [rsp + 0x38]

    ; Open the root directory.
    mov rcx, r15
    lea rdx, [rsp + 0x40]
    call qword [r15 + 0x08]
    test rax, rax
    jnz fail
    mov r15, [rsp + 0x40]

    ; Open \EFI\XKD\KERNEL.BIN read only. Fifth argument is the attributes slot.
    mov qword [rsp + 0x20], 0
    mov rcx, r15
    lea rdx, [rsp + 0x48]
    lea r8, [rel kernelPath]
    mov r9d, 1
    call qword [r15 + 0x08]
    test rax, rax
    jnz fail
    mov r15, [rsp + 0x48]

    ; Kernel buffer.
    mov ecx, 2                      ; EfiLoaderData
    mov rdx, KERNEL_MAX
    lea r8, [rsp + 0x50]
    call qword [r14 + BS_ALLOCATEPOOL]
    test rax, rax
    jnz fail
    mov rbx, [rsp + 0x50]

    ; Read the file.
    mov qword [rsp + 0x58], KERNEL_MAX
    mov rcx, r15
    lea rdx, [rsp + 0x58]
    mov r8, rbx
    call qword [r15 + 0x20]
    test rax, rax
    jnz fail
    mov rbp, [rsp + 0x58]
    test rbp, rbp
    jz failSize
    cmp rbp, KERNEL_MAX
    ja failSize

    ; Memory map buffer.
    mov ecx, 2
    mov rdx, MAP_POOL_SIZE
    lea r8, [rsp + 0x60]
    call qword [r14 + BS_ALLOCATEPOOL]
    test rax, rax
    jnz fail
    mov r15, [rsp + 0x60]
    mov qword [rsp + 0x88], 8       ; ExitBootServices retry budget

.mapRetry:
    mov qword [rsp + 0x78], 0       ; descriptor size
    mov qword [rsp + 0x80], 0       ; descriptor version
    mov qword [rsp + 0x68], MAP_POOL_SIZE
    lea rax, [rsp + 0x80]
    mov [rsp + 0x20], rax           ; fifth argument: &descriptor version
    lea rcx, [rsp + 0x68]           ; &memory map size
    mov rdx, r15                    ; memory map buffer
    lea r8, [rsp + 0x70]            ; &map key
    lea r9, [rsp + 0x78]            ; &descriptor size
    call qword [r14 + BS_GETMEMORYMAP]
    test rax, rax
    jnz fail

    mov rcx, r12
    mov rdx, [rsp + 0x70]
    call qword [r14 + BS_EXITBOOTSERVICES]
    test rax, rax
    jz .bootExited
    dec qword [rsp + 0x88]
    jnz .mapRetry
    mov rax, 0x584B4401             ; exit boot services kept failing
    jmp fail

.bootExited:
    cli

    ; Convert the UEFI memory map to E820 entries at 0x1000.
    mov r8, [rsp + 0x68]            ; map size
    mov r9, [rsp + 0x78]            ; descriptor size
    mov r10, r15                    ; current descriptor
    xor ecx, ecx                    ; entry count
    mov edi, E820_PTR
.convLoop:
    cmp r8, r9
    jb .convDone
    mov eax, [r10]                  ; EfiMemoryType
    mov rdx, [r10 + 8]              ; PhysicalStart
    mov r11, [r10 + 24]             ; NumberOfPages
    test r11, r11
    jz .convNext
    shl r11, 12

    mov esi, 2                      ; reserved
    cmp eax, 7                      ; EfiConventionalMemory
    je .convUsable
    cmp eax, 1                      ; EfiLoaderCode
    je .convUsable
    cmp eax, 2                      ; EfiLoaderData
    je .convUsable
    cmp eax, 9                      ; EfiACPIReclaimMemory
    jne .convNotReclaim
    mov esi, 3
    jmp .convStore
.convNotReclaim:
    cmp eax, 10                     ; EfiACPIMemoryNVS
    jne .convStore
    mov esi, 4
    jmp .convStore
.convUsable:
    mov esi, 1
.convStore:
    ; Merge with the previous entry when it is adjacent and has the same type.
    test ecx, ecx
    jz .convNew
    cmp dword [rdi - 8], esi
    jne .convNew
    mov rax, [rdi - 24]
    add rax, [rdi - 16]
    cmp rax, rdx
    jne .convNew
    add [rdi - 16], r11
    jmp .convNext
.convNew:
    mov [rdi], rdx
    mov [rdi + 8], r11
    mov [rdi + 16], esi
    mov dword [rdi + 20], 0
    add rdi, 24
    inc ecx
    cmp ecx, E820_MAX
    jae .convDone
.convNext:
    add r10, r9
    sub r8, r9
    jmp .convLoop
.convDone:
    mov [rsp + 0x90], rcx

    ; Zero and fill bootInfo at 0x500.
    mov edi, BOOTINFO_PTR
    xor eax, eax
    mov ecx, 16
    rep stosq

    mov rax, 0x544F4F4231444B58     ; "XKD1BOOT"
    mov rdi, BOOTINFO_PTR
    mov [rdi + 0x00], rax
    mov dword [rdi + 0x08], 1       ; version
    mov rax, [rsp + 0x90]
    mov [rdi + 0x0C], eax           ; memory map entry count
    mov qword [rdi + 0x10], E820_PTR
    mov dword [rdi + 0x18], 24      ; entry size
    mov qword [rdi + 0x20], KERNEL_DEST
    mov [rdi + 0x28], rbp           ; kernel bytes
    mov dword [rdi + 0x48], 0x69666575  ; "uefi"

    ; Copy the kernel image to 1 MiB.
    cld
    mov rsi, rbx
    mov edi, KERNEL_DEST
    mov rcx, rbp
    rep movsb

    ; Jump through the 64-bit entry stored at kernel offset 8.
    mov rax, [abs KERNEL_DEST + 8]
    test rax, rax
    jz failEntry
    mov ebx, BOOTINFO_PTR
    mov esp, TEMP_STACK
    jmp rax

failSize:
    mov rax, 0x584B4402             ; empty or oversized kernel
    jmp fail
failEntry:
    mov rax, 0x584B4403             ; missing entry address
fail:
    mov rbx, rax
    lea rdi, [rel errMsg]
    call serialPrint
    mov rdi, rbx
    call serialPrintHex
    mov dil, 10
    call serialPutChar
.halt:
    cli
    hlt
    jmp .halt

serialInit:
    mov dx, 0x3F9
    xor al, al
    out dx, al
    mov dx, 0x3FB
    mov al, 0x80
    out dx, al
    mov dx, 0x3F8
    mov al, 1
    out dx, al
    mov dx, 0x3F9
    xor al, al
    out dx, al
    mov dx, 0x3FB
    mov al, 0x03
    out dx, al
    mov dx, 0x3FA
    mov al, 0xC7
    out dx, al
    mov dx, 0x3FC
    mov al, 0x0B
    out dx, al
    ret

; serialPutChar(dil)
serialPutChar:
    mov al, dil
    mov dx, 0x3F8
    out dx, al
    ret

; serialPrint(rdi = zero terminated string)
serialPrint:
    push rbx
    mov rbx, rdi
.loop:
    mov dil, [rbx]
    test dil, dil
    jz .done
    call serialPutChar
    inc rbx
    jmp .loop
.done:
    pop rbx
    ret

; serialPrintHex(rdi = value), 16 uppercase hex digits
serialPrintHex:
    push rbx
    push rcx
    mov rbx, rdi
    mov ecx, 16
.digit:
    rol rbx, 4
    mov eax, ebx
    and eax, 0x0F
    lea rdx, [rel hexDigits]
    mov dil, [rdx + rax]
    call serialPutChar
    dec ecx
    jnz .digit
    pop rcx
    pop rbx
    ret

section .rdata
align 8
guidLoadedImage:
    db 0xA1, 0x31, 0x1B, 0x5B, 0x62, 0x95, 0xD2, 0x11
    db 0x8E, 0x3F, 0x00, 0xA0, 0xC9, 0x69, 0x72, 0x3B
guidSimpleFs:
    db 0x22, 0x5B, 0x4E, 0x96, 0x59, 0x64, 0xD2, 0x11
    db 0x8E, 0x39, 0x00, 0xA0, 0xC9, 0x69, 0x72, 0x3B
kernelPath:
    dw 0x005C, 0x0045, 0x0046, 0x0049, 0x005C, 0x0058, 0x004B, 0x0044
    dw 0x005C, 0x004B, 0x0045, 0x0052, 0x004E, 0x0045, 0x004C, 0x002E
    dw 0x0042, 0x0049, 0x004E, 0x0000
errMsg: db "XKD UEFI loader error ", 0
hexDigits: db "0123456789ABCDEF"
