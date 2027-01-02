; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Read only exFAT driver on top of the AHCI block driver. exfatInit finds an
; exFAT partition in the MBR partition table, validates the boot sector and
; geometry, and records the FAT, cluster heap and root directory values.
; Paths are slash separated UTF-8 components such as "SUB/INNER.TXT".
; Directories hold entry sets of a file entry, a stream extension and file
; name entries with UTF-16 code units. ASCII letters compare without case
; and other code points compare exactly. Files read through 32 bit FAT
; chains or contiguous NoFatChain runs. The driver is read only.

global exfatInit
global exfatReadFile
global exfatStat
global exfatReady

extern ahciReadSector
extern ahciReady
extern ahciSectorCount

%define EXFAT_NAME_QWORD 0x2020205441465845

section .bss
alignb 16
exfatMbrBuf: resb 512
exfatSectorBuf: resb 512
exfatClusterBuf: resb 4096
alignb 8
exfatEntryOut: resb 24
exfatEntryBuf: resb 24
exfatPartLba: resq 1
exfatFatLba: resq 1
exfatHeapLba: resq 1
alignb 4
exfatClusterCount: resd 1
exfatRootCluster: resd 1
exfatClusterShift: resd 1
exfatClusterSize: resd 1
exfatReady: resb 1

section .text

; exfatInit() -> eax = 0 ok, -1 when no usable exFAT partition exists.
; The result is cached, so later calls return the first result.
exfatInit:
    cmp byte [rel exfatReady], 0
    je .probe
    xor eax, eax
    cmp byte [rel exfatReady], 1
    je .ret
    mov eax, -1
.ret:
    ret
.probe:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov byte [rel exfatReady], 2
    cmp byte [rel ahciReady], 1
    jne .fail
    xor edi, edi
    lea rsi, [rel exfatMbrBuf]
    call ahciReadSector
    test eax, eax
    jnz .fail
    cmp word [rel exfatMbrBuf + 510], 0xAA55
    jne .fail
    xor ebx, ebx
.partLoop:
    cmp ebx, 4
    jae .fail
    lea r10, [rel exfatMbrBuf]
    mov eax, ebx
    shl eax, 4
    add r10, rax
    mov r12d, [r10 + 446 + 8]
    mov r13d, [r10 + 446 + 12]
    test r12d, r12d
    jz .nextPart
    test r13d, r13d
    jz .nextPart
    mov edi, r12d
    lea rsi, [rel exfatSectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .nextPart
    cmp word [rel exfatSectorBuf], 0x76EB
    jne .nextPart
    cmp byte [rel exfatSectorBuf + 2], 0x90
    jne .nextPart
    mov rax, EXFAT_NAME_QWORD
    cmp [rel exfatSectorBuf + 3], rax
    jne .nextPart
    cmp word [rel exfatSectorBuf + 510], 0xAA55
    jne .nextPart
    lea r10, [rel exfatSectorBuf]
    mov ecx, 11
.zeroLoop:
    cmp ecx, 64
    jae .zeroOk
    cmp byte [r10 + rcx], 0
    jne .nextPart
    inc ecx
    jmp .zeroLoop
.zeroOk:
    cmp word [rel exfatSectorBuf + 104], 0x0100
    jne .nextPart
    cmp byte [rel exfatSectorBuf + 108], 9
    jne .nextPart
    movzx ebp, byte [rel exfatSectorBuf + 109]
    cmp ebp, 3
    ja .nextPart
    mov rax, [rel exfatSectorBuf + 72]
    test rax, rax
    jz .nextPart
    cmp rax, r13
    ja .nextPart
    mov rcx, r12
    add rcx, rax
    cmp rcx, [rel ahciSectorCount]
    ja .nextPart
    mov r14d, [rel exfatSectorBuf + 80]
    cmp r14d, 24
    jb .nextPart
    mov r15d, [rel exfatSectorBuf + 84]
    test r15d, r15d
    jz .nextPart
    mov r8d, [rel exfatSectorBuf + 88]
    mov r9d, [rel exfatSectorBuf + 92]
    test r9d, r9d
    jz .nextPart
    cmp r9d, 0xFFFFFFF5
    ja .nextPart
    mov r10d, [rel exfatSectorBuf + 96]
    cmp r10d, 2
    jb .nextPart
    mov eax, r9d
    add eax, 2
    cmp r10d, eax
    jae .nextPart
    mov rax, r9
    add rax, 2
    shl rax, 2
    mov rcx, r15
    shl rcx, 9
    cmp rax, rcx
    ja .nextPart
    movzx ecx, byte [rel exfatSectorBuf + 110]
    cmp ecx, 1
    jb .nextPart
    cmp ecx, 2
    ja .nextPart
    cmp ecx, 2
    jne .noActive
    test word [rel exfatSectorBuf + 106], 1
    jz .noActive
    add r14, r15
.noActive:
    mov rax, r15
    imul rax, rcx
    add rax, r14
    cmp rax, r8
    ja .nextPart
    mov rax, r9
    mov ecx, ebp
    shl rax, cl
    add rax, r8
    mov rcx, [rel exfatSectorBuf + 72]
    cmp rax, rcx
    ja .nextPart
    mov [rel exfatPartLba], r12
    mov rax, r12
    add rax, r14
    mov [rel exfatFatLba], rax
    mov rax, r12
    add rax, r8
    mov [rel exfatHeapLba], rax
    mov [rel exfatClusterCount], r9d
    mov [rel exfatRootCluster], r10d
    mov [rel exfatClusterShift], ebp
    mov eax, 512
    mov ecx, ebp
    shl eax, cl
    mov [rel exfatClusterSize], eax
    mov byte [rel exfatReady], 1
    xor eax, eax
    jmp .out
.nextPart:
    inc ebx
    jmp .partLoop
.fail:
    mov byte [rel exfatReady], 2
    mov eax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; exfatFatNext(edi = cluster) -> eax = FAT entry or -1 on error.
exfatFatNext:
    push rbx
    mov eax, edi
    cmp eax, 2
    jb .bad
    mov ecx, [rel exfatClusterCount]
    add ecx, 2
    cmp eax, ecx
    jae .bad
    mov ebx, eax
    shl rbx, 2
    mov rdi, rbx
    shr rdi, 9
    add rdi, [rel exfatFatLba]
    lea rsi, [rel exfatSectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .bad
    and ebx, 511
    lea rcx, [rel exfatSectorBuf]
    mov eax, [rcx + rbx]
    pop rbx
    ret
.bad:
    mov eax, -1
    pop rbx
    ret

; exfatReadCluster(edi = cluster, rsi = buffer) -> eax = 0 ok, -1 on error.
exfatReadCluster:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov eax, edi
    cmp eax, 2
    jb .fail
    mov ecx, [rel exfatClusterCount]
    add ecx, 2
    cmp eax, ecx
    jae .fail
    mov r12d, eax
    mov r13, rsi
    mov ecx, [rel exfatClusterShift]
    mov eax, r12d
    sub eax, 2
    mov r14, rax
    shl r14, cl
    add r14, [rel exfatHeapLba]
    mov r15d, 1
    shl r15d, cl
    xor ebx, ebx
.loop:
    cmp ebx, r15d
    jae .ok
    mov rdi, r14
    add rdi, rbx
    mov eax, ebx
    shl rax, 9
    lea rsi, [r13 + rax]
    call ahciReadSector
    test eax, eax
    jnz .fail
    inc ebx
    jmp .loop
.ok:
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; exfatUtf8Next(rdi = pointer, esi = remaining bytes) -> eax = code point,
; or -1 for invalid UTF-8, ecx = bytes consumed.
exfatUtf8Next:
    test esi, esi
    jz .bad
    movzx eax, byte [rdi]
    test eax, eax
    jz .bad
    cmp eax, 0x80
    jb .one
    cmp eax, 0xC2
    jb .bad
    cmp eax, 0xE0
    jb .two
    cmp eax, 0xF0
    jb .three
    cmp eax, 0xF5
    jb .four
    jmp .bad
.one:
    mov ecx, 1
    ret
.two:
    cmp esi, 2
    jb .bad
    movzx edx, byte [rdi + 1]
    mov r8d, edx
    and r8d, 0xC0
    cmp r8d, 0x80
    jne .bad
    and eax, 0x1F
    shl eax, 6
    and edx, 0x3F
    or eax, edx
    mov ecx, 2
    ret
.three:
    cmp esi, 3
    jb .bad
    movzx edx, byte [rdi + 1]
    mov r8d, edx
    and r8d, 0xC0
    cmp r8d, 0x80
    jne .bad
    movzx r9d, byte [rdi + 2]
    mov r8d, r9d
    and r8d, 0xC0
    cmp r8d, 0x80
    jne .bad
    and eax, 0x0F
    shl eax, 12
    mov r8d, edx
    and r8d, 0x3F
    shl r8d, 6
    or eax, r8d
    and r9d, 0x3F
    or eax, r9d
    cmp eax, 0x800
    jb .bad
    cmp eax, 0xD800
    jb .ok3
    cmp eax, 0xDFFF
    jbe .bad
.ok3:
    mov ecx, 3
    ret
.four:
    cmp esi, 4
    jb .bad
    movzx edx, byte [rdi + 1]
    mov r8d, edx
    and r8d, 0xC0
    cmp r8d, 0x80
    jne .bad
    movzx r9d, byte [rdi + 2]
    mov r8d, r9d
    and r8d, 0xC0
    cmp r8d, 0x80
    jne .bad
    movzx r10d, byte [rdi + 3]
    mov r8d, r10d
    and r8d, 0xC0
    cmp r8d, 0x80
    jne .bad
    and eax, 0x07
    shl eax, 18
    mov r8d, edx
    and r8d, 0x3F
    shl r8d, 12
    or eax, r8d
    mov r8d, r9d
    and r8d, 0x3F
    shl r8d, 6
    or eax, r8d
    and r10d, 0x3F
    or eax, r10d
    cmp eax, 0x10000
    jb .bad
    cmp eax, 0x10FFFF
    ja .bad
    mov ecx, 4
    ret
.bad:
    mov eax, -1
    mov ecx, 1
    ret

; exfatNameCmp(rdi = file entry, esi = UTF-16 name length, rdx = UTF-8
; component, ecx = component byte length) -> eax = 1 when equal, 0 otherwise.
exfatNameCmp:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    mov r14, rdx
    mov r15d, ecx
    xor ebx, ebx
    xor ebp, ebp
.loop:
    cmp ebx, r15d
    jae .endBytes
    lea rdi, [r14 + rbx]
    mov esi, r15d
    sub esi, ebx
    call exfatUtf8Next
    cmp eax, -1
    je .no
    add ebx, ecx
    cmp eax, 0xFFFF
    ja .no
    cmp ebp, r13d
    jae .no
    mov r11d, eax
    mov eax, ebp
    xor edx, edx
    mov ecx, 15
    div ecx
    mov r8d, edx
    shl eax, 5
    lea r9, [r12 + rax + 64]
    movzx r10d, word [r9 + r8*2 + 2]
    cmp r11d, 0x80
    jae .raw
    cmp r10d, 0x80
    jae .raw
    cmp r11d, 'a'
    jb .foldUnit
    cmp r11d, 'z'
    ja .foldUnit
    sub r11d, 32
.foldUnit:
    cmp r10d, 'a'
    jb .raw
    cmp r10d, 'z'
    ja .raw
    sub r10d, 32
.raw:
    cmp r11d, r10d
    jne .no
    inc ebp
    jmp .loop
.endBytes:
    cmp ebp, r13d
    jne .no
    mov eax, 1
    jmp .out
.no:
    xor eax, eax
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; exfatLookupInDir(rdi = directory cluster, rsi = name, edx = name length)
; -> eax = 0 found with exfatEntryOut filled, -1 missing or malformed.
; The record holds the first cluster at 0, attributes at 4, stream flags at
; 8 and the 64 bit data length at 16.
exfatLookupInDir:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r13, rsi
    mov r14d, edx
    test r14d, r14d
    jz .fail
    cmp r14d, 255
    ja .fail
    mov r15d, [rel exfatClusterSize]
.clusterLoop:
    mov edi, r12d
    lea rsi, [rel exfatClusterBuf]
    call exfatReadCluster
    test eax, eax
    jnz .fail
    xor ebx, ebx
.entryLoop:
    cmp ebx, r15d
    jae .nextCluster
    lea rbp, [rel exfatClusterBuf]
    add rbp, rbx
    movzx eax, byte [rbp]
    test eax, eax
    jz .fail
    test eax, 0x80
    jz .skipOne
    cmp eax, 0x85
    je .fileSet
    movzx eax, byte [rbp + 1]
    jmp .skipSet
.skipOne:
    add rbx, 32
    jmp .entryLoop
.skipSet:
    inc eax
    shl rax, 5
    add rbx, rax
    cmp rbx, r15
    ja .fail
    jmp .entryLoop
.fileSet:
    movzx ecx, byte [rbp + 1]
    cmp ecx, 2
    jb .fail
    lea eax, [rcx + 1]
    shl rax, 5
    lea rdx, [rbx + rax]
    cmp rdx, r15
    ja .fail
    lea r8, [rbp + 32]
    cmp byte [r8], 0xC0
    jne .fail
    movzx r9d, byte [r8 + 3]
    test r9d, r9d
    jz .fail
    cmp r9d, 255
    ja .fail
    lea eax, [r9d + 14]
    xor edx, edx
    mov ecx, 15
    div ecx
    movzx r10d, byte [rbp + 1]
    inc eax
    cmp r10d, eax
    jne .fail
    mov r11d, 2
.nameTypeLoop:
    cmp r11d, r10d
    ja .nameTypesOk
    mov eax, r11d
    shl eax, 5
    lea rcx, [rbp + rax]
    cmp byte [rcx], 0xC1
    jne .fail
    inc r11d
    jmp .nameTypeLoop
.nameTypesOk:
    mov rdi, rbp
    mov esi, r9d
    mov rdx, r13
    mov ecx, r14d
    call exfatNameCmp
    test eax, eax
    jz .skipFileSet
    lea r8, [rbp + 32]
    mov eax, [r8 + 20]
    mov [rel exfatEntryOut], eax
    mov eax, [rbp + 4]
    mov [rel exfatEntryOut + 4], eax
    movzx eax, byte [r8 + 1]
    mov [rel exfatEntryOut + 8], eax
    mov rax, [r8 + 24]
    mov [rel exfatEntryOut + 16], rax
    xor eax, eax
    jmp .out
.skipFileSet:
    movzx eax, byte [rbp + 1]
    jmp .skipSet
.nextCluster:
    mov edi, r12d
    call exfatFatNext
    test eax, eax
    js .fail
    cmp eax, 0xFFFFFFF8
    jae .fail
    cmp eax, 2
    jb .fail
    mov ecx, [rel exfatClusterCount]
    add ecx, 2
    cmp eax, ecx
    jae .fail
    mov r12d, eax
    jmp .clusterLoop
.fail:
    mov eax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; exfatLookup(rdi = path, esi = length, rdx = 24 byte out record) -> eax = 0
; found, -1 on error. Paths use single slashes with no leading or trailing
; slash and components up to 255 bytes.
exfatLookup:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    mov r14, rdx
    test r13d, r13d
    jz .fail
    cmp r13d, 4096
    ja .fail
    cmp byte [r12], '/'
    je .fail
    mov r15d, [rel exfatRootCluster]
.compLoop:
    test r13d, r13d
    jz .fail
    xor ebx, ebx
.findEnd:
    cmp ebx, r13d
    jae .lastComp
    cmp byte [r12 + rbx], '/'
    je .slash
    inc ebx
    jmp .findEnd
.slash:
    test ebx, ebx
    jz .fail
    cmp ebx, 255
    ja .fail
    lea eax, [ebx + 1]
    cmp eax, r13d
    jae .fail
    mov edi, r15d
    mov rsi, r12
    mov edx, ebx
    call exfatLookupInDir
    test eax, eax
    jnz .fail
    test dword [rel exfatEntryOut + 4], 0x10
    jz .fail
    mov eax, [rel exfatEntryOut]
    cmp eax, 2
    jb .fail
    mov ecx, [rel exfatClusterCount]
    add ecx, 2
    cmp eax, ecx
    jae .fail
    mov r15d, eax
    lea r12, [r12 + rbx + 1]
    lea eax, [ebx + 1]
    sub r13d, eax
    jmp .compLoop
.lastComp:
    cmp r13d, 255
    ja .fail
    mov edi, r15d
    mov rsi, r12
    mov edx, r13d
    call exfatLookupInDir
    test eax, eax
    jnz .fail
    mov rax, [rel exfatEntryOut]
    mov [r14], rax
    mov rax, [rel exfatEntryOut + 8]
    mov [r14 + 8], rax
    mov rax, [rel exfatEntryOut + 16]
    mov [r14 + 16], rax
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; exfatReadFile(rdi = path, esi = length, rdx = buffer, rcx = maximum bytes)
; -> rax = bytes copied or -1 on error. Directories, missing paths and bad
; chains are rejected; files with NoFatChain read contiguous clusters.
exfatReadFile:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rdx
    mov r13, rcx
    cmp byte [rel exfatReady], 1
    jne .fail
    lea rdx, [rel exfatEntryBuf]
    call exfatLookup
    test eax, eax
    jnz .fail
    test dword [rel exfatEntryBuf + 4], 0x10
    jnz .fail
    mov r14, [rel exfatEntryBuf + 16]
    cmp r14, r13
    jbe .sizeOk
    mov r14, r13
.sizeOk:
    mov r13, r12
    test r14, r14
    jz .success
    mov r15d, [rel exfatEntryBuf]
    cmp r15d, 2
    jb .fail
    mov ecx, [rel exfatClusterCount]
    add ecx, 2
    cmp r15d, ecx
    jae .fail
    mov ebp, [rel exfatEntryBuf + 8]
    cld
.readLoop:
    mov edi, r15d
    lea rsi, [rel exfatClusterBuf]
    call exfatReadCluster
    test eax, eax
    jnz .fail
    mov eax, [rel exfatClusterSize]
    mov rcx, r14
    cmp rcx, rax
    jbe .chunkOk
    mov rcx, rax
.chunkOk:
    mov rbx, rcx
    lea rsi, [rel exfatClusterBuf]
    mov rdi, r13
    rep movsb
    add r13, rbx
    sub r14, rbx
    jz .success
    test ebp, 2
    jz .fatNext
    inc r15d
    mov ecx, [rel exfatClusterCount]
    add ecx, 2
    cmp r15d, ecx
    jae .fail
    jmp .readLoop
.fatNext:
    mov edi, r15d
    call exfatFatNext
    test eax, eax
    js .fail
    cmp eax, 0xFFFFFFF8
    jae .fail
    cmp eax, 2
    jb .fail
    mov ecx, [rel exfatClusterCount]
    add ecx, 2
    cmp eax, ecx
    jae .fail
    mov r15d, eax
    jmp .readLoop
.success:
    mov rax, r13
    sub rax, r12
    jmp .out
.fail:
    mov rax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; exfatStat(rdi = path, esi = length, rdx = 24 byte record) -> eax = 0 ok,
; -1 on error. Writes type, size, read only mode bits, uid and gid.
; Directories report size 0 and mode 0555; files report mode 0444.
exfatStat:
    push rbx
    push r12
    mov r12, rdx
    cmp byte [rel exfatReady], 1
    jne .fail
    lea rdx, [rel exfatEntryBuf]
    call exfatLookup
    test eax, eax
    jnz .fail
    mov eax, [rel exfatEntryBuf + 4]
    and eax, 0x10
    xor ecx, ecx
    test eax, eax
    jz .typeOk
    mov ecx, 1
.typeOk:
    mov [r12], ecx
    xor eax, eax
    test ecx, ecx
    jnz .sizeOk
    mov eax, [rel exfatEntryBuf + 16]
.sizeOk:
    mov [r12 + 4], eax
    mov eax, 0x124
    test ecx, ecx
    jz .modeOk
    mov eax, 0x16D
.modeOk:
    mov [r12 + 8], eax
    mov dword [r12 + 12], 0
    mov dword [r12 + 16], 0
    mov dword [r12 + 20], 0
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop r12
    pop rbx
    ret
