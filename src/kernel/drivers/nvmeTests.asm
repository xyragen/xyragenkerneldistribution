; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; NVMe self test: controller setup, Identify Controller and Namespace,
; reading the magic sector of the test disk, out of range rejects, and a
; write, flush, read back compare that restores the original sector.

global runNvmeTests

extern testPass
extern testFail
extern nvmeInit
extern nvmeReadSector
extern nvmeWriteSector
extern nvmeFlush
extern nvmeBlockCount
extern nvmeBlockSize
extern nvmeSerial
extern nvmeModel

section .rodata
tNvme: db "nvme controller", 0
rNvme: db "nvme init, identify or sector read failed", 0
tNvmeIo: db "nvme sector write", 0
rNvmeIo: db "nvme write, flush or reject failed", 0
nvmeExpectSerial: db "XKDNVME", 0
nvmeMagic: db "XKDNVME1"

section .bss
alignb 8
nvmeSectorBuf: resb 512
nvmeSectorCopy: resb 512
nvmeSectorOrig: resb 512

section .text
runNvmeTests:
    push rbx
    push r12
    push r13
    call nvmeInit
    test eax, eax
    jnz .fail
    cmp dword [rel nvmeBlockSize], 512
    jne .fail
    cmp qword [rel nvmeBlockCount], 64
    jb .fail
    lea rdi, [rel nvmeSerial]
    lea rsi, [rel nvmeExpectSerial]
    mov ecx, 8
    cld
    repe cmpsb
    jne .fail
    cmp byte [rel nvmeModel], 0
    je .fail
    xor edi, edi
    lea rsi, [rel nvmeSectorBuf]
    call nvmeReadSector
    test eax, eax
    jnz .fail
    lea rdi, [rel nvmeSectorBuf]
    lea rsi, [rel nvmeMagic]
    mov ecx, 8
    repe cmpsb
    jne .fail
    mov rdi, [rel nvmeBlockCount]
    lea rsi, [rel nvmeSectorBuf]
    call nvmeReadSector
    cmp eax, -1
    jne .fail
    call nvmeInit
    test eax, eax
    jnz .fail
    lea rdi, [rel tNvme]
    call testPass
    jmp .ioTest
.fail:
    lea rdi, [rel tNvme]
    lea rsi, [rel rNvme]
    call testFail
.ioTest:
    mov edi, 20
    lea rsi, [rel nvmeSectorOrig]
    call nvmeReadSector
    test eax, eax
    jnz .ioFail
    xor ecx, ecx
.pattern:
    mov eax, ecx
    imul eax, eax, 13
    add eax, 5
    xor al, cl
    lea rdi, [rel nvmeSectorBuf]
    mov [rdi + rcx], al
    inc ecx
    cmp ecx, 512
    jb .pattern
    mov edi, 20
    lea rsi, [rel nvmeSectorBuf]
    call nvmeWriteSector
    test eax, eax
    jnz .ioFail
    call nvmeFlush
    test eax, eax
    jnz .ioFail
    lea rdi, [rel nvmeSectorCopy]
    xor eax, eax
    mov ecx, 64
    cld
    rep stosq
    mov edi, 20
    lea rsi, [rel nvmeSectorCopy]
    call nvmeReadSector
    test eax, eax
    jnz .ioFail
    lea rsi, [rel nvmeSectorBuf]
    lea rdi, [rel nvmeSectorCopy]
    mov ecx, 64
    repe cmpsq
    jne .ioFail
    mov edi, 20
    lea rsi, [rel nvmeSectorOrig]
    call nvmeWriteSector
    test eax, eax
    jnz .ioFail
    call nvmeFlush
    test eax, eax
    jnz .ioFail
    lea rdi, [rel nvmeSectorCopy]
    xor eax, eax
    mov ecx, 64
    rep stosq
    mov edi, 20
    lea rsi, [rel nvmeSectorCopy]
    call nvmeReadSector
    test eax, eax
    jnz .ioFail
    lea rsi, [rel nvmeSectorOrig]
    lea rdi, [rel nvmeSectorCopy]
    mov ecx, 64
    repe cmpsq
    jne .ioFail
    mov rdi, [rel nvmeBlockCount]
    lea rsi, [rel nvmeSectorBuf]
    call nvmeWriteSector
    cmp eax, -1
    jne .ioFail
    lea rdi, [rel tNvmeIo]
    call testPass
    jmp .out
.ioFail:
    lea rdi, [rel tNvmeIo]
    lea rsi, [rel rNvmeIo]
    call testFail
.out:
    pop r13
    pop r12
    pop rbx
    ret
