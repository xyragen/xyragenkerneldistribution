; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; NVMe block driver. Finds the NVMe controller through the PCI registry,
; enables memory space and bus mastering, maps the 64 bit BAR uncached and
; NX, resets the controller, sets up an admin queue pair, runs Identify
; Controller and Identify Namespace, creates one I/O queue pair and issues
; polled NVM Read, NVM Write and Flush commands. Queues and data buffers are
; single physical pages from the page allocator, which stay identity mapped
; so the physical address is used directly for DMA.

%include "pci.inc"

global nvmeInit
global nvmeReadSector
global nvmeWriteSector
global nvmeFlush
global nvmeReady
global nvmeBlockCount
global nvmeBlockSize
global nvmeSerial
global nvmeModel

extern pciFindClass
extern pciConfigRead32
extern pciConfigWrite32
extern pciDevices
extern pagingMapPage
extern pagingNxFlag
extern pmmAllocPages
extern pmmFreePages
extern timerTicks

%define NVME_CLASS            0x010802
%define NVME_REG_CAP          0x00
%define NVME_REG_INTMS        0x0C
%define NVME_REG_CC           0x14
%define NVME_REG_CSTS         0x1C
%define NVME_REG_AQA          0x24
%define NVME_REG_ASQ          0x28
%define NVME_REG_ACQ          0x30
%define NVME_CC_EN            0x00000001
%define NVME_CC_VALUE         0x00460001
%define NVME_CSTS_RDY         0x00000001
%define NVME_CSTS_CFS         0x00000002
%define NVME_ADMIN_Q          16
%define NVME_IO_Q             16
%define NVME_MMIO_FLAGS       0x13
; Kernel MMIO window in the low top level slot, clear of the user region at
; 0x8000000000. Mapping the BAR here keeps the user PML4 slot free.
%define NVME_MMIO_VA          0x0000000050000000

%define NVME_OP_FLUSH         0x00
%define NVME_OP_WRITE         0x01
%define NVME_OP_READ          0x02
%define NVME_OP_CREATE_SQ     0x01
%define NVME_OP_CREATE_CQ     0x05
%define NVME_OP_IDENTIFY      0x06

; Queue descriptor used by the submit helper.
%define NVQ_SQ_PHYS 0
%define NVQ_CQ_PHYS 8
%define NVQ_SQ_DB   16
%define NVQ_CQ_DB   24
%define NVQ_QSIZE   32
%define NVQ_SQTAIL  36
%define NVQ_CQHEAD  40
%define NVQ_PHASE   44
%define NVQ_STRIDE  48

section .bss
alignb 16
nvmeAdminQ: resb NVQ_STRIDE
nvmeIoQ: resb NVQ_STRIDE
nvmeCmd: resb 64
alignb 8
nvmeMmio: resq 1
nvmeAdminSqPhys: resq 1
nvmeAdminCqPhys: resq 1
nvmeAdminDataPhys: resq 1
nvmeIoSqPhys: resq 1
nvmeIoCqPhys: resq 1
nvmeIoDataPhys: resq 1
nvmeBlockCount: resq 1
alignb 4
nvmeBlockSize: resd 1
nvmeDoorbellStride: resd 1
nvmeReady: resb 1
nvmeSerial: resb 21
nvmeModel: resb 41

section .data
align 8
nvmePageSlots:
    dq nvmeAdminSqPhys, nvmeAdminCqPhys, nvmeAdminDataPhys
    dq nvmeIoSqPhys, nvmeIoCqPhys, nvmeIoDataPhys
    dq 0

section .text

; nvmeZeroCmd(): clears the shared 64 byte command block.
nvmeZeroCmd:
    push rdi
    push rcx
    push rax
    lea rdi, [rel nvmeCmd]
    xor eax, eax
    mov ecx, 8
    cld
    rep stosq
    pop rax
    pop rcx
    pop rdi
    ret

; nvmeCopyField(rsi = source, rdi = destination, ecx = length): copies an
; Identify string, trims trailing spaces and appends a NUL byte.
nvmeCopyField:
    mov rdx, rcx
    cld
    rep movsb
.trim:
    test rdx, rdx
    jz .done
    cmp byte [rdi - 1], ' '
    jne .done
    dec rdi
    dec rdx
    jmp .trim
.done:
    mov byte [rdi], 0
    ret

; nvmeSubmit(rdi = queue descriptor) -> eax = 0 ok, -1 timeout or a nonzero
; completion status code. Copies nvmeCmd into the next submission entry,
; rings the submission doorbell and polls the completion queue.
nvmeSubmit:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov eax, [r12 + NVQ_SQTAIL]
    shl rax, 6
    mov rdi, [r12 + NVQ_SQ_PHYS]
    add rdi, rax
    lea rsi, [rel nvmeCmd]
    mov ecx, 8
    cld
    rep movsq
    mov eax, [r12 + NVQ_SQTAIL]
    inc eax
    mov ecx, [r12 + NVQ_QSIZE]
    dec ecx
    and eax, ecx
    mov [r12 + NVQ_SQTAIL], eax
    mov rbx, [r12 + NVQ_SQ_DB]
    mov [rbx], eax
    mov r14, [rel timerTicks]
    add r14, 5000
.poll:
    mov eax, [r12 + NVQ_CQHEAD]
    shl eax, 4
    mov r15, [r12 + NVQ_CQ_PHYS]
    add r15, rax
    movzx eax, word [r15 + 14]
    mov edx, eax
    and edx, 1
    cmp edx, [r12 + NVQ_PHASE]
    je .complete
    mov rax, [rel timerTicks]
    cmp rax, r14
    jb .poll
    mov eax, -1
    jmp .out
.complete:
    mov ecx, [r12 + NVQ_CQHEAD]
    inc ecx
    cmp ecx, [r12 + NVQ_QSIZE]
    jb .noWrap
    xor ecx, ecx
    xor dword [r12 + NVQ_PHASE], 1
.noWrap:
    mov [r12 + NVQ_CQHEAD], ecx
    mov rbx, [r12 + NVQ_CQ_DB]
    mov [rbx], ecx
    shr eax, 1
    and eax, 0x7FF
    test eax, eax
    jnz .out
    xor eax, eax
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; nvmeIdentifyController(): admin Identify CNS 1, copies serial and model.
; Returns eax = 0 ok, -1 on a command error.
nvmeIdentifyController:
    push rbx
    call nvmeZeroCmd
    mov rdi, [rel nvmeAdminDataPhys]
    xor eax, eax
    mov ecx, 512
    cld
    rep stosq
    lea rbx, [rel nvmeCmd]
    mov dword [rbx], 0x00010006
    mov rax, [rel nvmeAdminDataPhys]
    mov [rbx + 0x18], rax
    mov dword [rbx + 0x28], 1
    lea rdi, [rel nvmeAdminQ]
    call nvmeSubmit
    test eax, eax
    jnz .fail
    mov rbx, [rel nvmeAdminDataPhys]
    lea rsi, [rbx + 4]
    lea rdi, [rel nvmeSerial]
    mov ecx, 20
    call nvmeCopyField
    lea rsi, [rbx + 24]
    lea rdi, [rel nvmeModel]
    mov ecx, 40
    call nvmeCopyField
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop rbx
    ret

; nvmeIdentifyNamespace(): admin Identify CNS 0 for NSID 1, records the
; block count and requires 512 byte logical blocks.
nvmeIdentifyNamespace:
    push rbx
    call nvmeZeroCmd
    mov rdi, [rel nvmeAdminDataPhys]
    xor eax, eax
    mov ecx, 512
    cld
    rep stosq
    lea rbx, [rel nvmeCmd]
    mov dword [rbx], 0x00010006
    mov dword [rbx + 4], 1
    mov rax, [rel nvmeAdminDataPhys]
    mov [rbx + 0x18], rax
    lea rdi, [rel nvmeAdminQ]
    call nvmeSubmit
    test eax, eax
    jnz .fail
    mov rbx, [rel nvmeAdminDataPhys]
    mov rax, [rbx]
    test rax, rax
    jz .fail
    mov [rel nvmeBlockCount], rax
    movzx ecx, byte [rbx + 26]
    and ecx, 0x0F
    shl ecx, 2
    movzx edx, byte [rbx + 128 + rcx + 2]
    cmp edx, 9
    jne .fail
    mov dword [rel nvmeBlockSize], 512
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop rbx
    ret

; nvmeCreateIoQueues(): admin Create I/O Completion Queue and Create I/O
; Submission Queue for queue id 1. Returns eax = 0 ok, -1 on failure.
nvmeCreateIoQueues:
    push rbx
    call nvmeZeroCmd
    lea rbx, [rel nvmeCmd]
    mov dword [rbx], 0x00010005
    mov rax, [rel nvmeIoCqPhys]
    mov [rbx + 0x18], rax
    mov eax, NVME_IO_Q - 1
    shl eax, 16
    or eax, 1
    mov [rbx + 0x28], eax
    mov dword [rbx + 0x2C], 1
    lea rdi, [rel nvmeAdminQ]
    call nvmeSubmit
    test eax, eax
    jnz .fail
    call nvmeZeroCmd
    lea rbx, [rel nvmeCmd]
    mov dword [rbx], 0x00010001
    mov rax, [rel nvmeIoSqPhys]
    mov [rbx + 0x18], rax
    mov eax, NVME_IO_Q - 1
    shl eax, 16
    or eax, 1
    mov [rbx + 0x28], eax
    mov dword [rbx + 0x2C], (1 << 16) | 1
    lea rdi, [rel nvmeAdminQ]
    call nvmeSubmit
    test eax, eax
    jnz .fail
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop rbx
    ret

; nvmeInit() -> eax = 0 ok, -1 when no controller or namespace is usable.
; The result is cached, so later calls return the first result.
nvmeInit:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    cmp byte [rel nvmeReady], 0
    je .probe
    xor eax, eax
    cmp byte [rel nvmeReady], 1
    je .out
    mov eax, -1
    jmp .out
.probe:
    mov byte [rel nvmeReady], 2
    mov edi, NVME_CLASS
    mov esi, 0xFFFFFF
    call pciFindClass
    cmp eax, -1
    je .fail
    shl eax, 5
    lea rbx, [rel pciDevices]
    add rbx, rax
    mov r12d, [rbx + PCI_DEV_BUS]
    mov r13d, [rbx + PCI_DEV_SLOT]
    mov r14d, [rbx + PCI_DEV_FUNC]
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    mov ecx, 0x04
    call pciConfigRead32
    and eax, 0xFFFF
    or eax, 6
    mov r8d, eax
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    mov ecx, 0x04
    call pciConfigWrite32
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    mov ecx, 0x10
    call pciConfigRead32
    mov r15d, eax
    mov edi, r12d
    mov esi, r13d
    mov edx, r14d
    mov ecx, 0x14
    call pciConfigRead32
    mov ebp, eax
    test r15d, 1
    jnz .fail
    mov eax, r15d
    and eax, 0xFFFFFFF0
    mov ecx, r15d
    shr ecx, 1
    and ecx, 3
    cmp ecx, 2
    jne .barOk
    mov ecx, ebp
    shl rcx, 32
    or rax, rcx
.barOk:
    test rax, rax
    jz .fail
    mov rbp, rax
    mov qword [rel nvmeMmio], NVME_MMIO_VA
    xor r15d, r15d
.mapLoop:
    cmp r15d, 4
    jae .mapped
    mov ecx, r15d
    shl rcx, 12
    mov rdi, NVME_MMIO_VA
    add rdi, rcx
    mov rsi, rbp
    add rsi, rcx
    mov rdx, NVME_MMIO_FLAGS
    or rdx, [rel pagingNxFlag]
    call pagingMapPage
    test eax, eax
    jnz .fail
    inc r15d
    jmp .mapLoop
.mapped:
    mov rbx, [rel nvmeMmio]
    mov rax, [rbx + NVME_REG_CAP]
    mov rcx, rax
    shr rcx, 32
    and ecx, 0x0F
    mov edx, 4
    shl edx, cl
    mov [rel nvmeDoorbellStride], edx
    mov rcx, rax
    shr rcx, 48
    and ecx, 0x0F
    test ecx, ecx
    jnz .fail
    mov dword [rbx + NVME_REG_INTMS], 0xFFFFFFFF
    mov eax, [rbx + NVME_REG_CC]
    and eax, 0xFFFFFFFE
    mov [rbx + NVME_REG_CC], eax
    mov r15, [rel timerTicks]
    add r15, 5000
.waitOff:
    mov eax, [rbx + NVME_REG_CSTS]
    test eax, NVME_CSTS_RDY
    jz .offDone
    mov rax, [rel timerTicks]
    cmp rax, r15
    jb .waitOff
    jmp .fail
.offDone:
    mov edi, 1
    call pmmAllocPages
    test rax, rax
    jz .fail
    mov [rel nvmeAdminSqPhys], rax
    mov edi, 1
    call pmmAllocPages
    test rax, rax
    jz .fail
    mov [rel nvmeAdminCqPhys], rax
    mov edi, 1
    call pmmAllocPages
    test rax, rax
    jz .fail
    mov [rel nvmeAdminDataPhys], rax
    mov edi, 1
    call pmmAllocPages
    test rax, rax
    jz .fail
    mov [rel nvmeIoSqPhys], rax
    mov edi, 1
    call pmmAllocPages
    test rax, rax
    jz .fail
    mov [rel nvmeIoCqPhys], rax
    mov edi, 1
    call pmmAllocPages
    test rax, rax
    jz .fail
    mov [rel nvmeIoDataPhys], rax
    mov eax, NVME_ADMIN_Q - 1
    mov ecx, eax
    shl ecx, 16
    or eax, ecx
    mov [rbx + NVME_REG_AQA], eax
    mov rax, [rel nvmeAdminSqPhys]
    mov [rbx + NVME_REG_ASQ], eax
    shr rax, 32
    mov [rbx + NVME_REG_ASQ + 4], eax
    mov rax, [rel nvmeAdminCqPhys]
    mov [rbx + NVME_REG_ACQ], eax
    shr rax, 32
    mov [rbx + NVME_REG_ACQ + 4], eax
    mov dword [rbx + NVME_REG_CC], NVME_CC_VALUE
    mov r15, [rel timerTicks]
    add r15, 5000
.waitOn:
    mov eax, [rbx + NVME_REG_CSTS]
    test eax, NVME_CSTS_RDY
    jnz .onDone
    mov rax, [rel timerTicks]
    cmp rax, r15
    jb .waitOn
    jmp .fail
.onDone:
    test eax, NVME_CSTS_CFS
    jnz .fail
    lea rdi, [rel nvmeAdminQ]
    xor eax, eax
    mov ecx, (2 * NVQ_STRIDE) / 8
    cld
    rep stosq
    mov rax, [rel nvmeAdminSqPhys]
    mov [rel nvmeAdminQ + NVQ_SQ_PHYS], rax
    mov rax, [rel nvmeAdminCqPhys]
    mov [rel nvmeAdminQ + NVQ_CQ_PHYS], rax
    mov rbx, [rel nvmeMmio]
    lea rax, [rbx + 0x1000]
    mov [rel nvmeAdminQ + NVQ_SQ_DB], rax
    mov edx, [rel nvmeDoorbellStride]
    add rax, rdx
    mov [rel nvmeAdminQ + NVQ_CQ_DB], rax
    mov dword [rel nvmeAdminQ + NVQ_QSIZE], NVME_ADMIN_Q
    mov dword [rel nvmeAdminQ + NVQ_PHASE], 1
    mov rax, [rel nvmeIoSqPhys]
    mov [rel nvmeIoQ + NVQ_SQ_PHYS], rax
    mov rax, [rel nvmeIoCqPhys]
    mov [rel nvmeIoQ + NVQ_CQ_PHYS], rax
    lea rax, [rbx + 0x1000]
    add rax, rdx
    add rax, rdx
    mov [rel nvmeIoQ + NVQ_SQ_DB], rax
    add rax, rdx
    mov [rel nvmeIoQ + NVQ_CQ_DB], rax
    mov dword [rel nvmeIoQ + NVQ_QSIZE], NVME_IO_Q
    mov dword [rel nvmeIoQ + NVQ_PHASE], 1
    call nvmeIdentifyController
    test eax, eax
    jnz .fail
    call nvmeIdentifyNamespace
    test eax, eax
    jnz .fail
    call nvmeCreateIoQueues
    test eax, eax
    jnz .fail
    mov byte [rel nvmeReady], 1
    xor eax, eax
    jmp .out
.fail:
    lea rbx, [rel nvmePageSlots]
.freeLoop:
    mov r12, [rbx]
    test r12, r12
    jz .freeDone
    mov rdi, [r12]
    test rdi, rdi
    jz .freeNext
    mov esi, 1
    call pmmFreePages
    mov qword [r12], 0
.freeNext:
    add rbx, 8
    jmp .freeLoop
.freeDone:
    mov byte [rel nvmeReady], 2
    mov eax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; nvmeReadSector(rdi = lba, rsi = kernel buffer of 512 bytes) -> eax = 0 ok,
; -1 for a bad state, an out of range lba or a command error.
nvmeReadSector:
    push rbx
    push r12
    push r13
    cmp byte [rel nvmeReady], 1
    jne .fail
    mov r12, rdi
    mov r13, rsi
    cmp r12, [rel nvmeBlockCount]
    jae .fail
    call nvmeZeroCmd
    lea rbx, [rel nvmeCmd]
    mov dword [rbx], 0x00010002
    mov dword [rbx + 4], 1
    mov rax, [rel nvmeIoDataPhys]
    mov [rbx + 0x18], rax
    mov rax, r12
    mov [rbx + 0x28], eax
    shr rax, 32
    mov [rbx + 0x2C], eax
    lea rdi, [rel nvmeIoQ]
    call nvmeSubmit
    test eax, eax
    jnz .fail
    mov rsi, [rel nvmeIoDataPhys]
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

; nvmeWriteSector(rdi = lba, rsi = kernel buffer of 512 bytes) -> eax = 0 ok,
; -1 for a bad state, an out of range lba or a command error.
nvmeWriteSector:
    push rbx
    push r12
    push r13
    cmp byte [rel nvmeReady], 1
    jne .fail
    mov r12, rdi
    mov r13, rsi
    cmp r12, [rel nvmeBlockCount]
    jae .fail
    mov rdi, [rel nvmeIoDataPhys]
    mov rsi, r13
    mov ecx, 64
    cld
    rep movsq
    call nvmeZeroCmd
    lea rbx, [rel nvmeCmd]
    mov dword [rbx], 0x00010001
    mov dword [rbx + 4], 1
    mov rax, [rel nvmeIoDataPhys]
    mov [rbx + 0x18], rax
    mov rax, r12
    mov [rbx + 0x28], eax
    shr rax, 32
    mov [rbx + 0x2C], eax
    lea rdi, [rel nvmeIoQ]
    call nvmeSubmit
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

; nvmeFlush() -> eax = 0 ok, -1 for a bad state or a command error.
nvmeFlush:
    push rbx
    cmp byte [rel nvmeReady], 1
    jne .fail
    call nvmeZeroCmd
    lea rbx, [rel nvmeCmd]
    mov dword [rbx], 0x00010000
    mov dword [rbx + 4], 1
    lea rdi, [rel nvmeIoQ]
    call nvmeSubmit
    test eax, eax
    jnz .fail
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop rbx
    ret
