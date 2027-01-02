; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; AHCI SATA block driver. Probes the PCI bus for an AHCI controller,
; enables memory space and bus mastering, resets the HBA, maps the ABAR
; page uncached and NX, finds the first port with a device, sets up a
; one entry command list, a command table and a FIS receive area, then
; issues IDENTIFY DEVICE, READ DMA (LBA28), WRITE DMA (LBA28) and FLUSH
; CACHE commands through polled command issue. Interrupts stay unused, so the driver has no IRQ hook.

%include "vfs.inc"

global ahciInit
global ahciReadSector
global ahciWriteSector
global ahciFlush
global ahciReady
global ahciPortCount
global ahciSectorCount
global ahciSectorSize
global ahciModel

extern pciConfigRead32
extern pciConfigWrite32
extern pagingMapPage
extern pagingTranslate
extern pagingNxFlag
extern kmalloc
extern timerTicks

%define AHCI_CAP      0x00
%define AHCI_GHC      0x04
%define AHCI_PI       0x0C
%define PORT_BASE     0x100
%define PORT_STRIDE   0x80
%define PX_CLB        0x00
%define PX_CLBU       0x04
%define PX_FB         0x08
%define PX_FBU        0x0C
%define PX_IS         0x10
%define PX_CMD        0x18
%define PX_TFD        0x20
%define PX_SSTS       0x28
%define PX_SERR       0x30
%define PX_CI         0x38
%define PX_CMD_ST     0x01
%define PX_CMD_FRE    0x10
%define PX_CMD_CR     0x8000
%define GHC_AE        0x80000000
%define GHC_HR        0x01
%define PX_IS_TFES    0x40000000
%define PX_TFD_ERR    0x01
%define AHCI_PTE_FLAGS (0x1 | 0x2 | 0x10)

section .bss
alignb 8
ahciBase: resq 1
ahciPortBase: resq 1
ahciCmdListVA: resq 1
ahciCmdListPhys: resq 1
ahciCmdTableVA: resq 1
ahciCmdTablePhys: resq 1
ahciFisVA: resq 1
ahciFisPhys: resq 1
ahciDataVA: resq 1
ahciDataPhys: resq 1
ahciSectorCount: resq 1
alignb 4
ahciSectorSize: resd 1
ahciPortCount: resd 1
ahciReady: resb 1
ahciModel: resb 41

section .text

; ahciIssue(): starts command slot 0 on the active port and waits for the
; command issue bit to clear. Returns eax = 0 ok, -1 on timeout or error.
ahciIssue:
    push rbx
    push r12
    mov rbx, [rel ahciPortBase]
    mov dword [rbx + PX_IS], 0xFFFFFFFF
    mov dword [rbx + PX_CI], 1
    mov r12, [rel timerTicks]
    add r12, 5000
.wait:
    mov eax, [rbx + PX_CI]
    test eax, 1
    jz .done
    mov rax, [rel timerTicks]
    cmp rax, r12
    jb .wait
    jmp .bad
.done:
    mov eax, [rbx + PX_IS]
    test eax, PX_IS_TFES
    jnz .bad
    mov eax, [rbx + PX_TFD]
    test eax, PX_TFD_ERR
    jnz .bad
    xor eax, eax
    pop r12
    pop rbx
    ret
.bad:
    mov eax, -1
    pop r12
    pop rbx
    ret

; ahciIdentify(): sends IDENTIFY DEVICE (0xEC) and fills the sector count,
; sector size and model globals. Returns eax = 0 ok, -1 fail.
ahciIdentify:
    push rbx
    push r12
    push r13
    mov rdi, [rel ahciCmdTableVA]
    xor eax, eax
    mov ecx, 16
    cld
    rep stosq
    mov rdi, [rel ahciDataVA]
    xor eax, eax
    mov ecx, 64
    rep stosq
    mov r12, [rel ahciCmdTableVA]
    mov byte [r12], 0x27
    mov byte [r12 + 1], 0x80
    mov byte [r12 + 2], 0xEC
    mov rax, [rel ahciDataPhys]
    mov [r12 + 0x80], eax
    shr rax, 32
    mov [r12 + 0x84], eax
    mov dword [r12 + 0x8C], 511 | 0x80000000
    mov r13, [rel ahciCmdListVA]
    xor eax, eax
    mov ecx, 4
    mov rdi, r13
    rep stosq
    mov dword [r13], 5 | (1 << 16)
    mov rax, [rel ahciCmdTablePhys]
    mov [r13 + 8], eax
    shr rax, 32
    mov [r13 + 12], eax
    call ahciIssue
    test eax, eax
    jnz .fail
    mov rbx, [rel ahciDataVA]
    movzx rax, word [rbx + 200]
    movzx rcx, word [rbx + 202]
    shl rcx, 16
    or rax, rcx
    movzx rcx, word [rbx + 204]
    shl rcx, 32
    or rax, rcx
    movzx rcx, word [rbx + 206]
    shl rcx, 48
    or rax, rcx
    test rax, rax
    jnz .lbaOk
    movzx eax, word [rbx + 120]
    movzx rcx, word [rbx + 122]
    shl rcx, 16
    or rax, rcx
.lbaOk:
    mov [rel ahciSectorCount], rax
    movzx eax, word [rbx + 234]
    movzx rcx, word [rbx + 236]
    shl ecx, 16
    or eax, ecx
    test eax, eax
    jnz .sizeOk
    mov eax, 512
.sizeOk:
    mov [rel ahciSectorSize], eax
    lea rsi, [rbx + 54]
    lea rdi, [rel ahciModel]
    mov ecx, 20
.modelLoop:
    mov ax, [rsi]
    xchg al, ah
    mov [rdi], ax
    add rsi, 2
    add rdi, 2
    dec ecx
    jnz .modelLoop
    mov byte [rel ahciModel + 40], 0
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop r13
    pop r12
    pop rbx
    ret

; ahciInit() -> eax = 0 ok, -1 when no controller, port or device is usable.
; The result is cached, so later calls return the first result.
ahciInit:
    push rbx
    push r12
    push r13
    push r14
    push r15
    cmp byte [rel ahciReady], 0
    je .probe
    xor eax, eax
    cmp byte [rel ahciReady], 1
    je .out
    mov eax, -1
    jmp .out
.probe:
    mov byte [rel ahciReady], 2
    xor r12d, r12d
.busLoop:
    cmp r12d, 4
    jae .fail
    xor r13d, r13d
.slotLoop:
    cmp r13d, 32
    jae .nextBus
    xor r14d, r14d
.funcLoop:
    cmp r14d, 8
    jae .nextSlot
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    xor ecx, ecx
    call pciConfigRead32
    cmp eax, 0xFFFFFFFF
    je .nextFunc
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    mov ecx, 0x08
    call pciConfigRead32
    shr eax, 8
    and eax, 0xFFFFFF
    cmp eax, 0x010601
    je .found
.nextFunc:
    inc r14d
    jmp .funcLoop
.nextSlot:
    inc r13d
    jmp .slotLoop
.nextBus:
    inc r12d
    jmp .busLoop
.found:
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    mov ecx, 0x04
    call pciConfigRead32
    and eax, 0xFFFF
    or eax, 0x6
    mov r8d, eax
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    mov ecx, 0x04
    call pciConfigWrite32
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    mov ecx, 0x24
    call pciConfigRead32
    test eax, 1
    jnz .fail
    and eax, 0xFFFFFFF0
    test eax, eax
    jz .fail
    mov [rel ahciBase], rax
    mov rdi, rax
    mov rsi, rax
    mov rdx, AHCI_PTE_FLAGS
    or rdx, [rel pagingNxFlag]
    call pagingMapPage
    test eax, eax
    jnz .fail
    mov rbx, [rel ahciBase]
    mov eax, [rbx + AHCI_GHC]
    or eax, GHC_HR
    mov [rbx + AHCI_GHC], eax
    mov r15, [rel timerTicks]
    add r15, 5000
.waitHr:
    mov eax, [rbx + AHCI_GHC]
    test eax, GHC_HR
    jz .hrDone
    mov rax, [rel timerTicks]
    cmp rax, r15
    jb .waitHr
    jmp .fail
.hrDone:
    mov eax, [rbx + AHCI_GHC]
    or eax, GHC_AE
    mov [rbx + AHCI_GHC], eax
    mov eax, [rbx + AHCI_CAP]
    and eax, 0x1F
    inc eax
    mov r13d, eax
    mov [rel ahciPortCount], r13d
    mov r14d, [rbx + AHCI_PI]
    xor ecx, ecx
.portLoop:
    cmp ecx, r13d
    jae .fail
    bt r14d, ecx
    jnc .nextPort
    mov eax, ecx
    imul eax, eax, PORT_STRIDE
    lea rdx, [rbx + rax + PORT_BASE]
    mov eax, [rdx + PX_SSTS]
    and eax, 0x0F
    cmp eax, 3
    je .portFound
.nextPort:
    inc ecx
    jmp .portLoop
.portFound:
    mov [rel ahciPortBase], rdx
    mov rbx, [rel ahciPortBase]
    mov eax, [rbx + PX_CMD]
    and eax, 0xFFFFFFFE
    mov [rbx + PX_CMD], eax
    mov r15, [rel timerTicks]
    add r15, 5000
.waitCr:
    mov eax, [rbx + PX_CMD]
    test eax, PX_CMD_CR
    jz .crDone
    mov rax, [rel timerTicks]
    cmp rax, r15
    jb .waitCr
    jmp .fail
.crDone:
    mov eax, [rbx + PX_CMD]
    and eax, 0xFFFFFFEF
    mov [rbx + PX_CMD], eax
    mov edi, 2048
    call kmalloc
    test rax, rax
    jz .fail
    add rax, 1023
    and rax, ~1023
    mov [rel ahciCmdListVA], rax
    mov rdi, rax
    call pagingTranslate
    test rax, rax
    jz .fail
    mov [rel ahciCmdListPhys], rax
    mov edi, 512
    call kmalloc
    test rax, rax
    jz .fail
    add rax, 127
    and rax, ~127
    mov [rel ahciCmdTableVA], rax
    mov rdi, rax
    call pagingTranslate
    test rax, rax
    jz .fail
    mov [rel ahciCmdTablePhys], rax
    mov edi, 512
    call kmalloc
    test rax, rax
    jz .fail
    add rax, 255
    and rax, ~255
    mov [rel ahciFisVA], rax
    mov rdi, rax
    call pagingTranslate
    test rax, rax
    jz .fail
    mov [rel ahciFisPhys], rax
    mov edi, 1024
    call kmalloc
    test rax, rax
    jz .fail
    add rax, 511
    and rax, ~511
    mov [rel ahciDataVA], rax
    mov rdi, rax
    call pagingTranslate
    test rax, rax
    jz .fail
    mov [rel ahciDataPhys], rax
    mov rdi, [rel ahciCmdListVA]
    xor eax, eax
    mov ecx, 128
    cld
    rep stosq
    mov rdi, [rel ahciCmdTableVA]
    xor eax, eax
    mov ecx, 16
    rep stosq
    mov rdi, [rel ahciFisVA]
    mov ecx, 32
    rep stosq
    mov rdi, [rel ahciDataVA]
    mov ecx, 64
    rep stosq
    mov rbx, [rel ahciPortBase]
    mov rax, [rel ahciCmdListPhys]
    mov [rbx + PX_CLB], eax
    shr rax, 32
    mov [rbx + PX_CLBU], eax
    mov rax, [rel ahciFisPhys]
    mov [rbx + PX_FB], eax
    shr rax, 32
    mov [rbx + PX_FBU], eax
    mov dword [rbx + PX_SERR], 0xFFFFFFFF
    mov dword [rbx + PX_IS], 0xFFFFFFFF
    mov eax, [rbx + PX_CMD]
    or eax, PX_CMD_FRE | PX_CMD_ST
    mov [rbx + PX_CMD], eax
    mov r15, [rel timerTicks]
    add r15, 5000
.waitOn:
    mov eax, [rbx + PX_CMD]
    test eax, PX_CMD_CR
    jnz .crOn
    mov rax, [rel timerTicks]
    cmp rax, r15
    jb .waitOn
    jmp .fail
.crOn:
    call ahciIdentify
    test eax, eax
    jnz .fail
    mov byte [rel ahciReady], 1
    xor eax, eax
    jmp .out
.fail:
    mov byte [rel ahciReady], 2
    mov eax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; ahciWriteSector(rdi = lba, rsi = kernel buffer of 512 bytes) -> eax = 0 ok,
; -1 for a bad state, an out of range lba or a command error. Copies the
; buffer into the DMA data area and issues WRITE DMA (0xCA, LBA28).
ahciWriteSector:
    push rbx
    push r12
    push r13
    cmp byte [rel ahciReady], 1
    jne .fail
    mov r12, rdi
    mov r13, rsi
    cmp r12, [rel ahciSectorCount]
    jae .fail
    mov rdi, [rel ahciCmdTableVA]
    xor eax, eax
    mov ecx, 16
    cld
    rep stosq
    mov rbx, [rel ahciCmdTableVA]
    mov byte [rbx], 0x27
    mov byte [rbx + 1], 0x80
    mov byte [rbx + 2], 0xCA
    mov rax, r12
    mov [rbx + 4], al
    shr rax, 8
    mov [rbx + 5], al
    shr rax, 8
    mov [rbx + 6], al
    shr rax, 8
    and eax, 0x0F
    or eax, 0x40
    mov [rbx + 7], al
    mov byte [rbx + 12], 1
    mov rax, [rel ahciDataPhys]
    mov [rbx + 0x80], eax
    shr rax, 32
    mov [rbx + 0x84], eax
    mov dword [rbx + 0x8C], 511 | 0x80000000
    mov rdi, [rel ahciDataVA]
    mov rsi, r13
    mov ecx, 64
    rep movsq
    mov rbx, [rel ahciCmdListVA]
    xor eax, eax
    mov ecx, 4
    mov rdi, rbx
    rep stosq
    mov dword [rbx], 5 | (1 << 6) | (1 << 16)
    mov rax, [rel ahciCmdTablePhys]
    mov [rbx + 8], eax
    shr rax, 32
    mov [rbx + 12], eax
    call ahciIssue
    test eax, eax
    jnz .fail
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop r13
    pop r12
    pop rbx
    ret

; ahciFlush() -> eax = 0 ok, -1 for a bad state or a command error. Issues
; FLUSH CACHE (0xE7) to write controller cached data to the device.
ahciFlush:
    push rbx
    cmp byte [rel ahciReady], 1
    jne .fail
    mov rdi, [rel ahciCmdTableVA]
    xor eax, eax
    mov ecx, 16
    cld
    rep stosq
    mov rbx, [rel ahciCmdTableVA]
    mov byte [rbx], 0x27
    mov byte [rbx + 1], 0x80
    mov byte [rbx + 2], 0xE7
    mov rbx, [rel ahciCmdListVA]
    xor eax, eax
    mov ecx, 4
    mov rdi, rbx
    rep stosq
    mov dword [rbx], 5
    mov rax, [rel ahciCmdTablePhys]
    mov [rbx + 8], eax
    shr rax, 32
    mov [rbx + 12], eax
    call ahciIssue
    test eax, eax
    jnz .fail
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop rbx
    ret

; ahciReadSector(rdi = lba, rsi = kernel buffer of 512 bytes) -> eax = 0 ok,
; -1 for a bad state, an out of range lba or a command error.
ahciReadSector:
    push rbx
    push r12
    push r13
    cmp byte [rel ahciReady], 1
    jne .fail
    mov r12, rdi
    mov r13, rsi
    cmp r12, [rel ahciSectorCount]
    jae .fail
    mov rdi, [rel ahciCmdTableVA]
    xor eax, eax
    mov ecx, 16
    cld
    rep stosq
    mov rdi, [rel ahciDataVA]
    xor eax, eax
    mov ecx, 64
    rep stosq
    mov rbx, [rel ahciCmdTableVA]
    mov byte [rbx], 0x27
    mov byte [rbx + 1], 0x80
    mov byte [rbx + 2], 0x20
    mov rax, r12
    mov [rbx + 4], al
    shr rax, 8
    mov [rbx + 5], al
    shr rax, 8
    mov [rbx + 6], al
    shr rax, 8
    and eax, 0x0F
    or eax, 0x40
    mov [rbx + 7], al
    mov byte [rbx + 12], 1
    mov rax, [rel ahciDataPhys]
    mov [rbx + 0x80], eax
    shr rax, 32
    mov [rbx + 0x84], eax
    mov dword [rbx + 0x8C], 511 | 0x80000000
    mov rbx, [rel ahciCmdListVA]
    xor eax, eax
    mov ecx, 4
    mov rdi, rbx
    rep stosq
    mov dword [rbx], 5 | (1 << 16)
    mov rax, [rel ahciCmdTablePhys]
    mov [rbx + 8], eax
    shr rax, 32
    mov [rbx + 12], eax
    call ahciIssue
    test eax, eax
    jnz .fail
    mov rsi, [rel ahciDataVA]
    mov rdi, r13
    mov ecx, 64
    cld
    rep movsq
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop r13
    pop r12
    pop rbx
    ret
