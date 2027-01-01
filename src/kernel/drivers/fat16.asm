; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Read and write FAT16 driver on top of the AHCI block driver. fat16Init reads
; the MBR partition entry and the boot sector, checks the BPB geometry and
; the FAT16 cluster count range, and records the FAT, root and data
; sector bases. Paths are slash separated UTF-8 names such as
; "EFI/XKD/KERNEL.BIN". A component matches an 8.3 name or a long file name
; collected from the preceding LFN entries as UTF-16 code units. ASCII
; letters compare without case and other code points compare exactly.
; Reads follow the cluster chain one sector at a time through a single
; sector buffer. fat16WriteFile creates or replaces a file, allocates and
; frees clusters in every FAT copy and writes the directory entry with
; 8.3 names, LFN entries decoded from UTF-8 and generated aliases;
; fat16DeleteFile frees the chain and removes the entry.

global fat16Init
global fat16ReadFile
global fat16WriteFile
global fat16DeleteFile
global fat16Ready

extern ahciReadSector
extern ahciWriteSector
extern ahciSectorCount
extern ahciReady

section .bss
alignb 8
fatSectorBuf: resb 512
fatShortBuf: resb 16
fatEntryOut: resb 24
fatEntryBuf: resb 32
fatCompPtr: resq 1
fatCompLen: resd 1
fatShortValid: resd 1
fatLfnActive: resd 1
fatLfnChecksum: resd 1
fatLfnLen: resd 1
fatLfnBuf: resb 522
fatWideBuf: resb 522
fatSpc: resd 1
fatRootEntries: resd 1
fatRootSectors: resd 1
fatFatLba: resd 1
fatRootLba: resd 1
fatDataLba: resd 1
fatFatSize: resd 1
fatNumFats: resd 1
fatClusterCount: resd 1
fatCurLba: resd 1
fat16Ready: resb 1

section .text

; fat16FatNext(edi = cluster) -> eax = next cluster or -1 on read error.
fat16FatNext:
    push rbx
    mov eax, edi
    shl eax, 1
    mov ebx, eax
    shr eax, 9
    add eax, [rel fatFatLba]
    mov edi, eax
    lea rsi, [rel fatSectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .bad
    and ebx, 511
    lea rcx, [rel fatSectorBuf]
    movzx eax, word [rcx + rbx]
    pop rbx
    ret
.bad:
    mov eax, -1
    pop rbx
    ret

; fat16ShortName(rdi = component pointer, esi = length, rdx = 11 byte out)
; -> eax = 0 ok, -1 when the component is empty, has two dots or does not
; fit an 8.3 name. Lowercase letters become uppercase.
fat16ShortName:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13d, esi
    mov rbx, rdx
    mov ecx, 11
    mov rdi, rbx
    mov al, ' '
    cld
    rep stosb
    test r13d, r13d
    jz .bad
    cmp r13d, 12
    ja .bad
    xor ecx, ecx
    xor r8d, r8d
    xor r9d, r9d
    xor r10d, r10d
.copy:
    cmp ecx, r13d
    jae .done
    movzx eax, byte [r12 + rcx]
    cmp al, '.'
    je .dot
    cmp al, 'a'
    jb .noLower
    cmp al, 'z'
    ja .noLower
    sub al, 32
.noLower:
    test r8d, r8d
    jnz .ext
    cmp r9d, 8
    jae .bad
    mov [rbx + r9], al
    inc r9d
    inc ecx
    jmp .copy
.ext:
    cmp r10d, 3
    jae .bad
    mov [rbx + r10 + 8], al
    inc r10d
    inc ecx
    jmp .copy
.dot:
    test r8d, r8d
    jnz .bad
    mov r8d, 1
    inc ecx
    jmp .copy
.done:
    test r9d, r9d
    jz .bad
    xor eax, eax
    jmp .out
.bad:
    mov eax, -1
.out:
    pop r13
    pop r12
    pop rbx
    ret

; fat16ResetLfn(): clears the long file name state collected so far.
fat16ResetLfn:
    mov dword [rel fatLfnActive], 0
    mov dword [rel fatLfnChecksum], 0
    mov dword [rel fatLfnLen], 0
    ret

; fat16Utf8Next(rdi = pointer, esi = remaining bytes) -> eax = code point,
; or -1 for invalid UTF-8, ecx = bytes consumed.
fat16Utf8Next:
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

; fat16Utf8ToUtf16(rdi = UTF-8 pointer, esi = length, rdx = UTF-16 out) ->
; eax = number of UTF-16 code units or -1 for invalid UTF-8.
fat16Utf8ToUtf16:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    mov r14, rdx
    xor ebx, ebx
    xor r15d, r15d
.loop:
    cmp ebx, r13d
    jae .done
    lea rdi, [r12 + rbx]
    mov esi, r13d
    sub esi, ebx
    call fat16Utf8Next
    cmp eax, -1
    je .fail
    add ebx, ecx
    cmp eax, 0xFFFF
    jbe .bmp
    sub eax, 0x10000
    mov edx, eax
    shr eax, 10
    add eax, 0xD800
    mov [r14 + r15*2], ax
    inc r15d
    and edx, 0x3FF
    add edx, 0xDC00
    mov [r14 + r15*2], dx
    inc r15d
    jmp .loop
.bmp:
    mov [r14 + r15*2], ax
    inc r15d
    jmp .loop
.done:
    mov eax, r15d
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

; fat16NameCmp(rdi = component pointer, esi = length) -> eax = 1 when the
; UTF-8 component equals the collected UTF-16 long name. ASCII letters
; compare without case; other code points compare exactly.
fat16NameCmp:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    lea r15, [rel fatLfnBuf]
    xor ebx, ebx
    xor r14d, r14d
.loop:
    cmp ebx, r13d
    jae .endBytes
    lea rdi, [r12 + rbx]
    mov esi, r13d
    sub esi, ebx
    call fat16Utf8Next
    cmp eax, -1
    je .no
    add ebx, ecx
    cmp eax, 0xFFFF
    jbe .bmp
    sub eax, 0x10000
    mov edx, eax
    shr eax, 10
    add eax, 0xD800
    mov ecx, eax
    and edx, 0x3FF
    add edx, 0xDC00
    cmp r14d, [rel fatLfnLen]
    jae .no
    movzx eax, word [r15 + r14*2]
    cmp eax, ecx
    jne .no
    inc r14d
    cmp r14d, [rel fatLfnLen]
    jae .no
    movzx eax, word [r15 + r14*2]
    cmp eax, edx
    jne .no
    inc r14d
    jmp .loop
.bmp:
    cmp r14d, [rel fatLfnLen]
    jae .no
    movzx edx, word [r15 + r14*2]
    cmp eax, 0x80
    jae .raw
    cmp edx, 0x80
    jae .raw
    cmp eax, 'a'
    jb .foldD
    cmp eax, 'z'
    ja .foldD
    sub eax, 32
.foldD:
    cmp edx, 'a'
    jb .raw
    cmp edx, 'z'
    ja .raw
    sub edx, 32
.raw:
    cmp eax, edx
    jne .no
    inc r14d
    jmp .loop
.endBytes:
    cmp r14d, [rel fatLfnLen]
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
    pop rbx
    ret

; fat16ScanSector(rdi = out record) -> eax = 0 found, 1 no match in this
; sector, 2 end of directory. Global component pointer and length select
; the name to find. The record holds the first cluster dword, the file
; size dword and the attribute dword.
fat16ScanSector:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    lea rbx, [rel fatSectorBuf]
    mov r13d, 16
.entry:
    movzx eax, byte [rbx]
    test eax, eax
    jz .end
    cmp eax, 0xE5
    je .deleted
    movzx eax, byte [rbx + 11]
    mov edx, eax
    and edx, 0x0F
    cmp edx, 0x0F
    je .lfn
    cmp dword [rel fatLfnActive], 0
    je .shortCheck
    xor r8d, r8d
    xor r9d, r9d
.sum:
    movzx eax, byte [rbx + r9]
    mov edx, r8d
    shr edx, 1
    and r8d, 1
    shl r8d, 7
    add r8d, edx
    add r8d, eax
    and r8d, 0xFF
    inc r9d
    cmp r9d, 11
    jb .sum
    cmp r8d, [rel fatLfnChecksum]
    jne .shortReset
    mov rdi, [rel fatCompPtr]
    mov esi, [rel fatCompLen]
    call fat16NameCmp
    test eax, eax
    jnz .found
.shortReset:
    call fat16ResetLfn
.shortCheck:
    cmp dword [rel fatShortValid], 0
    je .next
    lea r8, [rel fatShortBuf]
    xor ecx, ecx
.shortCmp:
    mov al, [r8 + rcx]
    cmp al, [rbx + rcx]
    jne .next
    inc ecx
    cmp ecx, 11
    jb .shortCmp
.found:
    movzx eax, word [rbx + 26]
    movzx edx, word [rbx + 20]
    shl edx, 16
    or eax, edx
    mov [r12], eax
    mov eax, [rbx + 28]
    mov [r12 + 4], eax
    movzx eax, byte [rbx + 11]
    mov [r12 + 8], eax
    mov eax, [rel fatCurLba]
    mov [r12 + 12], eax
    lea rax, [rbx]
    lea rcx, [rel fatSectorBuf]
    sub rax, rcx
    mov [r12 + 16], eax
    call fat16ResetLfn
    xor eax, eax
    jmp .out
.lfn:
    movzx eax, byte [rbx]
    test eax, 0x40
    jz .lfnCont
    call fat16ResetLfn
    mov dword [rel fatLfnActive], 1
    movzx ecx, byte [rbx + 13]
    mov [rel fatLfnChecksum], ecx
    lea rdi, [rel fatLfnBuf]
    xor eax, eax
    mov ecx, 522
    cld
    rep stosb
.lfnCont:
    cmp dword [rel fatLfnActive], 0
    je .next
    movzx eax, byte [rbx]
    and eax, 0x1F
    test eax, eax
    jz .next
    cmp eax, 20
    ja .next
    dec eax
    imul eax, eax, 13
    mov r14d, eax
    lea rbp, [rel fatLfnBuf]
    lea rbp, [rbp + r14*2]
    xor r15d, r15d
.chars:
    cmp r15d, 13
    jae .next
    cmp r15d, 5
    jb .first5
    cmp r15d, 11
    jb .next6
    mov eax, r15d
    sub eax, 11
    shl eax, 1
    add eax, 28
    jmp .charLoad
.first5:
    mov eax, r15d
    shl eax, 1
    inc eax
    jmp .charLoad
.next6:
    mov eax, r15d
    sub eax, 5
    shl eax, 1
    add eax, 14
.charLoad:
    movzx edx, word [rbx + rax]
    test edx, edx
    jz .next
    cmp edx, 0xFFFF
    je .next
    mov [rbp + r15*2], dx
    mov ecx, r14d
    add ecx, r15d
    inc ecx
    cmp ecx, [rel fatLfnLen]
    jbe .lenOk
    mov [rel fatLfnLen], ecx
.lenOk:
    inc r15d
    jmp .chars
.deleted:
    call fat16ResetLfn
.next:
    add rbx, 32
    dec r13d
    jnz .entry
    mov eax, 1
    jmp .out
.end:
    call fat16ResetLfn
    mov eax, 2
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; fat16FindEntry(edi = directory cluster, 0 for root, rsi = out record)
; -> eax = 0 found, -1 missing or read error.
fat16FindEntry:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r14, rsi
    call fat16ResetLfn
    test r12d, r12d
    jnz .clusterDir
    xor r15d, r15d
.rootLoop:
    cmp r15d, [rel fatRootSectors]
    jae .fail
    mov edi, [rel fatRootLba]
    add edi, r15d
    mov [rel fatCurLba], edi
    lea rsi, [rel fatSectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .fail
    mov rdi, r14
    call fat16ScanSector
    test eax, eax
    jz .ok
    cmp eax, 2
    je .fail
    inc r15d
    jmp .rootLoop
.clusterDir:
    mov ebx, r12d
.clusterLoop:
    cmp ebx, 2
    jb .fail
    cmp ebx, 0xFFF8
    jae .fail
    xor r15d, r15d
.sectorLoop:
    cmp r15d, [rel fatSpc]
    jae .nextCluster
    mov eax, ebx
    sub eax, 2
    mov ecx, [rel fatSpc]
    imul eax, ecx
    add eax, r15d
    add eax, [rel fatDataLba]
    mov edi, eax
    mov [rel fatCurLba], edi
    lea rsi, [rel fatSectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .fail
    mov rdi, r14
    call fat16ScanSector
    test eax, eax
    jz .ok
    cmp eax, 2
    je .fail
    inc r15d
    jmp .sectorLoop
.nextCluster:
    mov edi, ebx
    call fat16FatNext
    cmp eax, -1
    je .fail
    cmp eax, 0xFFF8
    jae .fail
    cmp eax, 2
    jb .fail
    mov ebx, eax
    jmp .clusterLoop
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

; fat16Lookup(rdi = path pointer, esi = path length, rdx = out record)
; -> eax = 0 found, -1 missing or bad. The record holds the first cluster
; dword, the size dword and the attribute dword.
fat16Lookup:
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
    cmp r13d, 64
    ja .fail
    xor ebx, ebx
    xor r15d, r15d
.nextComp:
    cmp r15d, r13d
    jae .fail
    mov ecx, r15d
.slash:
    cmp ecx, r13d
    jae .foundComp
    cmp byte [r12 + rcx], '/'
    je .foundComp
    inc ecx
    jmp .slash
.foundComp:
    mov eax, ecx
    sub eax, r15d
    test eax, eax
    jz .fail
    lea rdi, [r12 + r15]
    mov esi, eax
    mov [rel fatCompPtr], rdi
    mov [rel fatCompLen], esi
    mov dword [rel fatShortValid], 0
    lea rdx, [rel fatShortBuf]
    push rcx
    call fat16ShortName
    pop rcx
    test eax, eax
    jnz .shortDone
    mov dword [rel fatShortValid], 1
.shortDone:
    push rcx
    mov edi, ebx
    lea rsi, [rel fatEntryOut]
    call fat16FindEntry
    pop rcx
    test eax, eax
    jnz .fail
    cmp ecx, r13d
    jae .lastComp
    mov eax, [rel fatEntryOut + 8]
    test eax, 0x10
    jz .fail
    mov eax, [rel fatEntryOut]
    cmp eax, 2
    jb .fail
    mov ebx, eax
    mov r15d, ecx
    inc r15d
    cmp r15d, r13d
    jb .nextComp
    jmp .fail
.lastComp:
    mov eax, [rel fatEntryOut]
    mov [r14], eax
    mov eax, [rel fatEntryOut + 4]
    mov [r14 + 4], eax
    mov eax, [rel fatEntryOut + 8]
    mov [r14 + 8], eax
    mov eax, [rel fatEntryOut + 12]
    mov [r14 + 12], eax
    mov eax, [rel fatEntryOut + 16]
    mov [r14 + 16], eax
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

; fat16Init() -> eax = 0 ok, -1 when AHCI is not ready, the MBR or boot
; sector is missing, the BPB is unsupported or the cluster count is not
; in the FAT16 range.
fat16Init:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov byte [rel fat16Ready], 2
    cmp byte [rel ahciReady], 1
    jne .fail
    xor edi, edi
    lea rsi, [rel fatSectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .fail
    cmp word [rel fatSectorBuf + 510], 0xAA55
    jne .fail
    mov r12d, [rel fatSectorBuf + 446 + 8]
    mov r13d, [rel fatSectorBuf + 446 + 12]
    test r12d, r12d
    jz .fail
    test r13d, r13d
    jz .fail
    mov edi, r12d
    lea rsi, [rel fatSectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .fail
    cmp word [rel fatSectorBuf + 510], 0xAA55
    jne .fail
    cmp word [rel fatSectorBuf + 11], 512
    jne .fail
    movzx r14d, byte [rel fatSectorBuf + 13]
    test r14d, r14d
    jz .fail
    mov eax, r14d
    dec eax
    test r14d, eax
    jnz .fail
    cmp r14d, 128
    ja .fail
    movzx r15d, word [rel fatSectorBuf + 14]
    test r15d, r15d
    jz .fail
    movzx r10d, byte [rel fatSectorBuf + 16]
    test r10d, r10d
    jz .fail
    movzx r9d, word [rel fatSectorBuf + 22]
    test r9d, r9d
    jz .fail
    movzx eax, word [rel fatSectorBuf + 19]
    test eax, eax
    jnz .totalOk
    mov eax, [rel fatSectorBuf + 32]
.totalOk:
    test eax, eax
    jz .fail
    mov r11d, eax
    movzx ebx, word [rel fatSectorBuf + 17]
    test ebx, ebx
    jz .fail
    mov [rel fatSpc], r14d
    mov [rel fatRootEntries], ebx
    mov [rel fatFatSize], r9d
    mov [rel fatNumFats], r10d
    mov eax, ebx
    add eax, 15
    shr eax, 4
    mov [rel fatRootSectors], eax
    mov eax, r12d
    add eax, r15d
    mov [rel fatFatLba], eax
    mov eax, r10d
    imul eax, r9d
    add eax, [rel fatFatLba]
    mov [rel fatRootLba], eax
    add eax, [rel fatRootSectors]
    mov [rel fatDataLba], eax
    mov ecx, r10d
    imul ecx, r9d
    add ecx, r15d
    add ecx, [rel fatRootSectors]
    cmp r11d, ecx
    jbe .fail
    mov eax, r11d
    sub eax, ecx
    xor edx, edx
    div r14d
    cmp eax, 4085
    jb .fail
    cmp eax, 65524
    ja .fail
    mov [rel fatClusterCount], eax
    mov eax, r12d
    mov ecx, r11d
    add rax, rcx
    cmp rax, [rel ahciSectorCount]
    ja .fail
    mov byte [rel fat16Ready], 1
    xor eax, eax
    jmp .out
.fail:
    mov byte [rel fat16Ready], 2
    mov eax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; fat16ReadFile(rdi = path pointer, esi = path length, rdx = output buffer,
; rcx = maximum bytes) -> rax = bytes copied or -1 on error. Copies at
; most the maximum bytes from the start of the file.
fat16ReadFile:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    mov r14, rdx
    mov r15, rcx
    cmp byte [rel fat16Ready], 1
    jne .fail
    sub rsp, 32
    lea rdx, [rsp]
    call fat16Lookup
    test eax, eax
    jnz .failPop
    mov eax, [rsp + 8]
    test eax, 0x10
    jnz .failPop
    mov ebx, [rsp]
    mov r13d, [rsp + 4]
    mov eax, r13d
    cmp rax, r15
    jbe .lenOk
    mov rax, r15
.lenOk:
    mov r15, rax
    test r15, r15
    jz .success0
    cmp ebx, 2
    jb .failPop
    xor r13, r13
.readCluster:
    cmp ebx, 2
    jb .failPop
    cmp ebx, 0xFFF8
    jae .failPop
    xor r12d, r12d
.readSector:
    cmp r13, r15
    jae .success
    cmp r12d, [rel fatSpc]
    jae .nextCluster
    mov eax, ebx
    sub eax, 2
    mov ecx, [rel fatSpc]
    imul eax, ecx
    add eax, r12d
    add eax, [rel fatDataLba]
    mov edi, eax
    lea rsi, [rel fatSectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .failPop
    mov rax, r15
    sub rax, r13
    mov rcx, 512
    cmp rax, rcx
    jbe .chunkOk
    mov rax, rcx
.chunkOk:
    mov rdx, rax
    lea rsi, [rel fatSectorBuf]
    lea rdi, [r14 + r13]
    mov rcx, rdx
    cld
    rep movsb
    add r13, rdx
    inc r12d
    jmp .readSector
.nextCluster:
    mov edi, ebx
    call fat16FatNext
    cmp eax, -1
    je .failPop
    mov ebx, eax
    jmp .readCluster
.success:
    mov rax, r13
    add rsp, 32
    jmp .out
.success0:
    xor eax, eax
    add rsp, 32
    jmp .out
.failPop:
    add rsp, 32
.fail:
    mov rax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; fat16FatSet(edi = cluster, esi = value) -> eax = 0 ok, -1 on error.
; Writes the 16 bit entry to every FAT copy.
fat16FatSet:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r13d, esi
    xor r14d, r14d
.copyLoop:
    cmp r14d, [rel fatNumFats]
    jae .ok
    mov eax, r12d
    shl eax, 1
    mov ebx, eax
    shr eax, 9
    mov ecx, [rel fatFatSize]
    imul ecx, r14d
    add eax, ecx
    add eax, [rel fatFatLba]
    mov r15d, eax
    mov edi, eax
    lea rsi, [rel fatSectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .fail
    and ebx, 511
    lea rcx, [rel fatSectorBuf]
    mov [rcx + rbx], r13w
    mov edi, r15d
    lea rsi, [rel fatSectorBuf]
    call ahciWriteSector
    test eax, eax
    jnz .fail
    inc r14d
    jmp .copyLoop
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

; fat16AllocCluster() -> eax = new cluster marked end of chain, or -1 when
; no free cluster exists or a FAT read or write fails.
fat16AllocCluster:
    push rbx
    push r12
    mov r12d, 2
.loop:
    mov eax, [rel fatClusterCount]
    add eax, 2
    cmp r12d, eax
    jae .none
    mov edi, r12d
    call fat16FatNext
    cmp eax, -1
    je .none
    test eax, eax
    jnz .next
    mov edi, r12d
    mov esi, 0xFFFF
    call fat16FatSet
    test eax, eax
    jnz .none
    mov eax, r12d
    jmp .out
.next:
    inc r12d
    jmp .loop
.none:
    mov eax, -1
.out:
    pop r12
    pop rbx
    ret

; fat16FreeChain(edi = first cluster) -> eax = 0 ok, -1 on error. Clears
; every FAT entry in the chain and zeroes the data sectors of each cluster.
fat16FreeChain:
    push rbx
    push r12
    push r13
    push r14
    mov r12d, edi
.loop:
    cmp r12d, 2
    jb .ok
    cmp r12d, 0xFFF8
    jae .ok
    mov edi, r12d
    call fat16FatNext
    cmp eax, -1
    je .fail
    mov r13d, eax
    xor ebx, ebx
.secLoop:
    cmp ebx, [rel fatSpc]
    jae .entries
    mov eax, r12d
    sub eax, 2
    mov ecx, [rel fatSpc]
    imul eax, ecx
    add eax, ebx
    add eax, [rel fatDataLba]
    mov r14d, eax
    lea rdi, [rel fatSectorBuf]
    xor eax, eax
    mov ecx, 64
    cld
    rep stosq
    mov edi, r14d
    lea rsi, [rel fatSectorBuf]
    call ahciWriteSector
    test eax, eax
    jnz .fail
    inc ebx
    jmp .secLoop
.entries:
    mov edi, r12d
    xor esi, esi
    call fat16FatSet
    test eax, eax
    jnz .fail
    mov eax, r13d
    cmp eax, 0xFFF8
    jae .ok
    cmp eax, 2
    jb .ok
    mov r12d, eax
    jmp .loop
.ok:
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; fat16ScanFree(edi = sector lba, rsi = out record) -> eax = 0 free entry
; found, 1 none in this sector, -1 on read error. A slot is free when its
; first byte is 0x00 (end marker) or 0xE5 (deleted). Records the sector,
; byte offset and original first byte.
fat16ScanFree:
    push rbx
    push r12
    mov r12d, edi
    mov rbx, rsi
    lea rsi, [rel fatSectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .bad
    xor ecx, ecx
.loop:
    cmp ecx, 16
    jae .none
    mov eax, ecx
    shl eax, 5
    lea rdx, [rel fatSectorBuf]
    add rdx, rax
    movzx eax, byte [rdx]
    test eax, eax
    jz .found
    cmp eax, 0xE5
    je .found
    inc ecx
    jmp .loop
.found:
    mov [rbx + 12], r12d
    mov eax, ecx
    shl eax, 5
    mov [rbx + 16], eax
    lea rdx, [rel fatSectorBuf]
    add rdx, rax
    movzx eax, byte [rdx]
    mov [rbx + 20], eax
    xor eax, eax
    jmp .out
.none:
    mov eax, 1
    jmp .out
.bad:
    mov eax, -1
.out:
    pop r12
    pop rbx
    ret

; fat16FindFreeSlot(edi = directory cluster, 0 for root, rsi = out record)
; -> eax = 0 found, -1 full or read error.
fat16FindFreeSlot:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r14, rsi
    test r12d, r12d
    jnz .cluster
    xor r15d, r15d
.rootLoop:
    cmp r15d, [rel fatRootSectors]
    jae .fail
    mov edi, [rel fatRootLba]
    add edi, r15d
    mov rsi, r14
    call fat16ScanFree
    test eax, eax
    jz .ok
    js .fail
    inc r15d
    jmp .rootLoop
.cluster:
    mov ebx, r12d
.clusterLoop:
    cmp ebx, 2
    jb .fail
    cmp ebx, 0xFFF8
    jae .fail
    xor r15d, r15d
.sectorLoop:
    cmp r15d, [rel fatSpc]
    jae .nextCluster
    mov eax, ebx
    sub eax, 2
    mov ecx, [rel fatSpc]
    imul eax, ecx
    add eax, r15d
    add eax, [rel fatDataLba]
    mov edi, eax
    mov rsi, r14
    call fat16ScanFree
    test eax, eax
    jz .ok
    js .fail
    inc r15d
    jmp .sectorLoop
.nextCluster:
    mov edi, ebx
    call fat16FatNext
    cmp eax, -1
    je .fail
    mov ebx, eax
    jmp .clusterLoop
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

; fat16StoreEntry(rdi = record with cluster at 0, size at 4, lba at 12 and
; offset at 16) -> eax = 0 ok, -1 on error. Writes a plain 8.3 archive
; entry with the name from fatShortBuf into the recorded directory slot.
fat16StoreEntry:
    push rbx
    push r12
    mov r12, rdi
    lea rdi, [rel fatEntryBuf]
    xor eax, eax
    mov ecx, 4
    cld
    rep stosq
    lea rsi, [rel fatShortBuf]
    lea rdi, [rel fatEntryBuf]
    mov ecx, 11
    rep movsb
    mov byte [rel fatEntryBuf + 11], 0x20
    mov eax, [r12]
    mov [rel fatEntryBuf + 26], ax
    shr eax, 16
    mov [rel fatEntryBuf + 20], ax
    mov eax, [r12 + 4]
    mov [rel fatEntryBuf + 28], eax
    mov edi, [r12 + 12]
    lea rsi, [rel fatSectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .fail
    mov eax, [r12 + 16]
    lea rdi, [rel fatSectorBuf]
    add rdi, rax
    lea rsi, [rel fatEntryBuf]
    mov ecx, 4
    cld
    rep movsq
    mov edi, [r12 + 12]
    lea rsi, [rel fatSectorBuf]
    call ahciWriteSector
    test eax, eax
    jnz .fail
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop r12
    pop rbx
    ret

; fat16ShortChar(edi = character code) -> eax = 1 when the code is valid in
; a plain 8.3 name, 0 otherwise. Letters must already be uppercase.
fat16ShortChar:
    cmp edi, 'A'
    jb .digit
    cmp edi, 'Z'
    jbe .yes
.digit:
    cmp edi, '0'
    jb .sym
    cmp edi, '9'
    jbe .yes
.sym:
    cmp edi, '!'
    je .yes
    cmp edi, '#'
    je .yes
    cmp edi, '$'
    je .yes
    cmp edi, '%'
    je .yes
    cmp edi, '&'
    je .yes
    cmp edi, 0x27
    je .yes
    cmp edi, '('
    je .yes
    cmp edi, ')'
    je .yes
    cmp edi, '-'
    je .yes
    cmp edi, '@'
    je .yes
    cmp edi, '^'
    je .yes
    cmp edi, '_'
    je .yes
    cmp edi, '`'
    je .yes
    cmp edi, '{'
    je .yes
    cmp edi, '}'
    je .yes
    cmp edi, '~'
    je .yes
    xor eax, eax
    ret
.yes:
    mov eax, 1
    ret

; fat16UpperEax(): uppercases the ASCII letter in eax when it is lowercase.
fat16UpperEax:
    cmp eax, 'a'
    jb .done
    cmp eax, 'z'
    ja .done
    sub eax, 32
.done:
    ret

; fat16LeafNeedsLfn(rdi = leaf pointer, esi = length) -> eax = 1 when the
; leaf needs a long file name entry (lowercase, spaces, a long base or
; extension, multiple dots or short name symbols), 0 when it is already a
; plain uppercase 8.3 name.
fat16LeafNeedsLfn:
    push r11
    mov r11, rdi
    test esi, esi
    jz .need
    xor ecx, ecx
    xor r8d, r8d
    xor r9d, r9d
    xor r10d, r10d
.loop:
    cmp ecx, esi
    jae .done
    movzx eax, byte [r11 + rcx]
    cmp al, '.'
    je .dot
    cmp al, 'a'
    jb .noLower
    cmp al, 'z'
    jbe .need
.noLower:
    call fat16UpperEax
    mov edi, eax
    call fat16ShortChar
    test eax, eax
    jz .need
    test r10d, r10d
    jnz .extCount
    inc r8d
    cmp r8d, 8
    ja .need
    inc ecx
    jmp .loop
.extCount:
    inc r9d
    cmp r9d, 3
    ja .need
    inc ecx
    jmp .loop
.dot:
    test r10d, r10d
    jnz .need
    mov r10d, 1
    inc ecx
    jmp .loop
.done:
    test r8d, r8d
    jz .need
    test r10d, r10d
    jz .plain
    test r9d, r9d
    jz .need
.plain:
    xor eax, eax
    pop r11
    ret
.need:
    mov eax, 1
    pop r11
    ret

; fat16AliasName(rdi = leaf pointer, esi = length, rdx = 11 byte out,
; ecx = suffix number 1 to 9) -> eax = 0. Builds a generated 8.3 alias
; such as LONGWR~1.TXT from the leaf name, dropping characters that are
; not valid in a short name and taking up to 6 base and 3 extension
; characters.
fat16AliasName:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r11, rdi
    mov r12d, esi
    mov r13, rdx
    mov r14d, ecx
    mov rdi, r13
    mov al, ' '
    mov ecx, 11
    cld
    rep stosb
    mov r15d, -1
    xor ecx, ecx
.dotScan:
    cmp ecx, r12d
    jae .dotDone
    cmp byte [r11 + rcx], '.'
    jne .dotNext
    mov r15d, ecx
.dotNext:
    inc ecx
    jmp .dotScan
.dotDone:
    mov r10d, r12d
    test r15d, r15d
    js .baseStart
    mov r10d, r15d
.baseStart:
    xor ebx, ebx
    xor ecx, ecx
.baseLoop:
    cmp ecx, r10d
    jae .baseDone
    movzx eax, byte [r11 + rcx]
    call fat16UpperEax
    mov r9d, eax
    mov edi, eax
    call fat16ShortChar
    test eax, eax
    jz .baseNext
    cmp ebx, 6
    jae .baseNext
    mov [r13 + rbx], r9b
    inc ebx
.baseNext:
    inc ecx
    jmp .baseLoop
.baseDone:
    test ebx, ebx
    jnz .haveBase
    mov byte [r13], '_'
    mov ebx, 1
.haveBase:
    cmp ebx, 6
    jbe .baseFit
    mov ebx, 6
.baseFit:
    mov byte [r13 + rbx], '~'
    inc ebx
    mov eax, r14d
    add eax, '0'
    mov [r13 + rbx], al
    xor ebx, ebx
    test r15d, r15d
    js .aliasOut
    mov ecx, r15d
    inc ecx
.extLoop:
    cmp ecx, r12d
    jae .aliasOut
    movzx eax, byte [r11 + rcx]
    call fat16UpperEax
    mov r9d, eax
    mov edi, eax
    call fat16ShortChar
    test eax, eax
    jz .extNext
    cmp ebx, 3
    jae .extNext
    mov [r13 + rbx + 8], r9b
    inc ebx
.extNext:
    inc ecx
    jmp .extLoop
.aliasOut:
    xor eax, eax
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; fat16ScanFreeRun(edi = sector lba, esi = entries needed, rdx = out record)
; -> eax = 0 when a run of free slots exists in the sector, 1 otherwise,
; -1 on read error. A slot is free when its first byte is 0x00 or 0xE5.
fat16ScanFreeRun:
    push rbx
    push r12
    mov rbx, rdx
    mov r12d, esi
    mov r11d, edi
    lea rsi, [rel fatSectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .bad
    xor ecx, ecx
.slotLoop:
    mov eax, 16
    sub eax, r12d
    cmp ecx, eax
    ja .none
    mov r9d, ecx
    mov r10d, r12d
.checkLoop:
    mov eax, r9d
    shl eax, 5
    lea rdi, [rel fatSectorBuf]
    add rdi, rax
    movzx eax, byte [rdi]
    test eax, eax
    jz .freeOne
    cmp eax, 0xE5
    jne .nextSlot
.freeOne:
    inc r9d
    dec r10d
    jnz .checkLoop
    mov [rbx + 12], r11d
    mov eax, ecx
    shl eax, 5
    mov [rbx + 16], eax
    xor eax, eax
    jmp .out
.nextSlot:
    inc ecx
    jmp .slotLoop
.none:
    mov eax, 1
    jmp .out
.bad:
    mov eax, -1
.out:
    pop r12
    pop rbx
    ret

; fat16FindFreeRun(edi = directory cluster, 0 for root, esi = entries
; needed, rdx = out record) -> eax = 0 found, -1 full or read error.
fat16FindFreeRun:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r13d, esi
    mov r14, rdx
    cmp r13d, 16
    ja .fail
    test r12d, r12d
    jnz .cluster
    xor r15d, r15d
.rootLoop:
    cmp r15d, [rel fatRootSectors]
    jae .fail
    mov edi, [rel fatRootLba]
    add edi, r15d
    mov esi, r13d
    mov rdx, r14
    call fat16ScanFreeRun
    test eax, eax
    jz .ok
    js .fail
    inc r15d
    jmp .rootLoop
.cluster:
    mov ebx, r12d
.clusterLoop:
    cmp ebx, 2
    jb .fail
    cmp ebx, 0xFFF8
    jae .fail
    xor r15d, r15d
.sectorLoop:
    cmp r15d, [rel fatSpc]
    jae .nextCluster
    mov eax, ebx
    sub eax, 2
    mov ecx, [rel fatSpc]
    imul eax, ecx
    add eax, r15d
    add eax, [rel fatDataLba]
    mov edi, eax
    mov esi, r13d
    mov rdx, r14
    call fat16ScanFreeRun
    test eax, eax
    jz .ok
    js .fail
    inc r15d
    jmp .sectorLoop
.nextCluster:
    mov edi, ebx
    call fat16FatNext
    cmp eax, -1
    je .fail
    mov ebx, eax
    jmp .clusterLoop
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

; fat16BuildShortEntry(rdi = 32 byte out, esi = cluster, edx = size):
; fills a plain 8.3 archive directory entry using the name in fatShortBuf.
fat16BuildShortEntry:
    mov r8d, esi
    mov r9d, edx
    push rdi
    xor eax, eax
    mov ecx, 4
    cld
    rep stosq
    pop rdi
    push rdi
    lea rsi, [rel fatShortBuf]
    mov ecx, 11
    rep movsb
    pop rdi
    mov byte [rdi + 11], 0x20
    mov [rdi + 26], r8w
    mov eax, r8d
    shr eax, 16
    mov [rdi + 20], ax
    mov [rdi + 28], r9d
    ret

; fat16StoreLfn(rdi = record with cluster 0, size 4, lba 12, offset 16,
; esi = LFN entry count, rdx = UTF-16 leaf pointer, ecx = code unit count)
; -> eax = 0 ok, -1 on error. Writes the LFN entries in reverse sequence
; order with UTF-16 code units and the short name checksum, then the short
; entry, all into the same directory sector.
fat16StoreLfn:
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
    lea rdi, [rel fatEntryBuf]
    mov esi, [r12]
    mov edx, [r12 + 4]
    call fat16BuildShortEntry
    lea rsi, [rel fatShortBuf]
    xor r8d, r8d
    xor r9d, r9d
.sum:
    movzx eax, byte [rsi + r9]
    mov edx, r8d
    shr edx, 1
    and r8d, 1
    shl r8d, 7
    add r8d, edx
    add r8d, eax
    and r8d, 0xFF
    inc r9d
    cmp r9d, 11
    jb .sum
    mov edi, [r12 + 12]
    lea rsi, [rel fatSectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .fail
    mov eax, [r12 + 16]
    lea rdi, [rel fatSectorBuf]
    add rdi, rax
    mov ebx, r13d
.lfnLoop:
    test ebx, ebx
    jz .shortEntry
    push rdi
    xor eax, eax
    mov ecx, 4
    cld
    rep stosq
    pop rdi
    mov eax, ebx
    cmp ebx, r13d
    jne .noStart
    or eax, 0x40
.noStart:
    mov [rdi], al
    mov byte [rdi + 11], 0x0F
    mov byte [rdi + 12], 0
    mov [rdi + 13], r8b
    mov eax, ebx
    dec eax
    imul eax, eax, 13
    xor ecx, ecx
.charLoop:
    cmp ecx, 13
    jae .lfnNext
    mov edx, eax
    add edx, ecx
    cmp edx, r15d
    jb .fromName
    cmp edx, r15d
    je .zeroTerm
    mov edx, 0xFFFF
    jmp .place
.zeroTerm:
    xor edx, edx
    jmp .place
.fromName:
    movzx edx, word [r14 + rdx*2]
.place:
    cmp ecx, 5
    jb .first5
    cmp ecx, 11
    jb .mid6
    mov r9d, ecx
    sub r9d, 11
    shl r9d, 1
    add r9d, 28
    jmp .store
.first5:
    mov r9d, ecx
    shl r9d, 1
    inc r9d
    jmp .store
.mid6:
    mov r9d, ecx
    sub r9d, 5
    shl r9d, 1
    add r9d, 14
.store:
    mov [rdi + r9], dx
    inc ecx
    jmp .charLoop
.lfnNext:
    add rdi, 32
    dec ebx
    jmp .lfnLoop
.shortEntry:
    lea rsi, [rel fatEntryBuf]
    mov ecx, 4
    cld
    rep movsq
    mov edi, [r12 + 12]
    lea rsi, [rel fatSectorBuf]
    call ahciWriteSector
    test eax, eax
    jnz .fail
    xor eax, eax
    jmp .out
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

; fat16UpdateEntry(rdi = record with lba 12, offset 16, esi = cluster,
; edx = size) -> eax = 0 ok, -1 on error. Updates the first cluster and
; size of an existing entry in place and keeps its name and attributes.
fat16UpdateEntry:
    push rbx
    push r12
    mov r12, rdi
    mov r8d, esi
    mov r9d, edx
    mov edi, [r12 + 12]
    lea rsi, [rel fatSectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .fail
    mov eax, [r12 + 16]
    lea rdi, [rel fatSectorBuf]
    add rdi, rax
    mov [rdi + 26], r8w
    mov eax, r8d
    shr eax, 16
    mov [rdi + 20], ax
    mov [rdi + 28], r9d
    mov edi, [r12 + 12]
    lea rsi, [rel fatSectorBuf]
    call ahciWriteSector
    test eax, eax
    jnz .fail
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop r12
    pop rbx
    ret

; fat16ClearSlots(rdi = record with lba 12, offset 16, esi = count) ->
; eax = 0 ok, -1 on error. Zeroes count consecutive directory slots.
fat16ClearSlots:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13d, esi
    mov edi, [r12 + 12]
    lea rsi, [rel fatSectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .fail
    mov eax, [r12 + 16]
    lea rdi, [rel fatSectorBuf]
    add rdi, rax
    mov ecx, r13d
    shl ecx, 5
    xor eax, eax
    cld
    rep stosb
    mov edi, [r12 + 12]
    lea rsi, [rel fatSectorBuf]
    call ahciWriteSector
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

; fat16WriteFile(rdi = path pointer, esi = path length, rdx = data pointer,
; rcx = data length) -> rax = bytes written or -1 on error. Replaces an
; existing file or creates a new one in an existing parent directory,
; truncating old clusters, allocating a fresh chain in every FAT copy and
; zeroing the tail of the last sector. Plain uppercase 8.3 names get one
; short entry. Other names get LFN entries with UTF-16 names decoded from
; UTF-8 and a generated alias such as NAME~1.TXT, with a suffix retry
; when the alias already exists.
fat16WriteFile:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    mov r14, rdx
    mov r15, rcx
    cmp byte [rel fat16Ready], 1
    jne .fail
    test r13d, r13d
    jz .fail
    cmp r13d, 64
    ja .fail
    cmp r15, 1048576
    ja .fail
    sub rsp, 128
    mov ebx, -1
    xor ecx, ecx
.scanSlash:
    cmp ecx, r13d
    jae .slashDone
    cmp byte [r12 + rcx], '/'
    jne .nextChar
    mov ebx, ecx
.nextChar:
    inc ecx
    jmp .scanSlash
.slashDone:
    mov eax, ebx
    inc eax
    lea rax, [r12 + rax]
    mov [rsp + 24], rax
    mov eax, r13d
    sub eax, ebx
    dec eax
    mov [rsp + 32], eax
    test eax, eax
    jz .failPop
    mov dword [rsp + 36], 0
    cmp ebx, -1
    je .parentOk
    test ebx, ebx
    jz .failPop
    mov rdi, r12
    mov esi, ebx
    lea rdx, [rsp]
    call fat16Lookup
    test eax, eax
    jnz .failPop
    test dword [rsp + 8], 0x10
    jz .failPop
    mov eax, [rsp]
    cmp eax, 2
    jb .failPop
    mov [rsp + 36], eax
.parentOk:
    mov rdi, [rsp + 24]
    mov esi, [rsp + 32]
    call fat16LeafNeedsLfn
    mov [rsp + 44], eax
    test eax, eax
    jz .plainSetup
    mov rdi, [rsp + 24]
    mov esi, [rsp + 32]
    lea rdx, [rel fatWideBuf]
    call fat16Utf8ToUtf16
    cmp eax, -1
    je .failPop
    mov [rsp + 88], eax
    jmp .lfnSetup
.plainSetup:
    mov rdi, [rsp + 24]
    mov esi, [rsp + 32]
    lea rdx, [rel fatShortBuf]
    call fat16ShortName
    test eax, eax
    jnz .failPop
    mov dword [rel fatShortValid], 1
    mov rax, [rsp + 24]
    mov [rel fatCompPtr], rax
    mov eax, [rsp + 32]
    mov [rel fatCompLen], eax
    jmp .lookup
.lfnSetup:
    mov dword [rel fatShortValid], 0
    mov rax, [rsp + 24]
    mov [rel fatCompPtr], rax
    mov eax, [rsp + 32]
    mov [rel fatCompLen], eax
.lookup:
    mov edi, [rsp + 36]
    lea rsi, [rsp]
    call fat16FindEntry
    test eax, eax
    jz .existing
    mov eax, [rsp + 44]
    test eax, eax
    jz .slotFindPlain
    mov ebx, 1
.aliasTry:
    cmp ebx, 9
    ja .failPop
    mov rdi, [rsp + 24]
    mov esi, [rsp + 32]
    lea rdx, [rel fatShortBuf]
    mov ecx, ebx
    call fat16AliasName
    mov dword [rel fatShortValid], 1
    mov dword [rel fatCompLen], 0
    lea rax, [rel fatShortBuf]
    mov [rel fatCompPtr], rax
    mov edi, [rsp + 36]
    lea rsi, [rsp + 96]
    call fat16FindEntry
    test eax, eax
    jnz .aliasChosen
    inc ebx
    jmp .aliasTry
.aliasChosen:
    mov eax, [rsp + 88]
    add eax, 13
    xor edx, edx
    mov ecx, 13
    div ecx
    mov [rsp + 80], eax
    inc eax
    mov [rsp + 84], eax
    jmp .slotFindCount
.slotFindPlain:
    mov dword [rsp + 80], 0
    mov dword [rsp + 84], 1
.slotFindCount:
    mov edi, [rsp + 36]
    mov esi, [rsp + 84]
    lea rdx, [rsp]
    call fat16FindFreeRun
    test eax, eax
    jnz .failPop
    mov dword [rsp + 40], 1
    jmp .slotReady
.existing:
    test dword [rsp + 8], 0x10
    jnz .failPop
    mov dword [rsp + 40], 0
    mov eax, [rsp + 44]
    test eax, eax
    jz .existingPlain
    mov eax, [rsp + 88]
    add eax, 13
    xor edx, edx
    mov ecx, 13
    div ecx
    mov [rsp + 80], eax
    inc eax
    mov [rsp + 84], eax
    jmp .slotReady
.existingPlain:
    mov dword [rsp + 80], 0
    mov dword [rsp + 84], 1
.slotReady:
    cmp dword [rsp + 40], 0
    jne .writeData
    mov edi, [rsp]
    call fat16FreeChain
    test eax, eax
    jnz .failPop
.writeData:
    mov dword [rsp + 48], 0
    mov dword [rsp + 52], 0
    mov [rsp + 56], r15
    mov [rsp + 64], r14
    test r15, r15
    jz .entryWrite
.allocLoop:
    cmp qword [rsp + 56], 0
    je .chainDone
    call fat16AllocCluster
    cmp eax, -1
    je .writeFail
    mov [rsp + 72], eax
    cmp dword [rsp + 48], 0
    jne .link
    mov [rsp + 48], eax
    jmp .linked
.link:
    mov edi, [rsp + 52]
    mov esi, [rsp + 72]
    call fat16FatSet
    test eax, eax
    jnz .writeFail
.linked:
    xor ebx, ebx
.writeSectorLoop:
    cmp ebx, [rel fatSpc]
    jae .clusterWritten
    mov eax, [rsp + 72]
    sub eax, 2
    mov ecx, [rel fatSpc]
    imul eax, ecx
    add eax, ebx
    add eax, [rel fatDataLba]
    mov [rsp + 76], eax
    lea rdi, [rel fatSectorBuf]
    xor eax, eax
    mov ecx, 64
    cld
    rep stosq
    mov rax, [rsp + 56]
    test rax, rax
    jz .sectorReady
    mov rcx, 512
    cmp rax, rcx
    jbe .chunk
    mov rax, rcx
.chunk:
    mov rdx, rax
    mov rsi, [rsp + 64]
    lea rdi, [rel fatSectorBuf]
    mov rcx, rdx
    rep movsb
    add [rsp + 64], rdx
    sub [rsp + 56], rdx
.sectorReady:
    mov edi, [rsp + 76]
    lea rsi, [rel fatSectorBuf]
    call ahciWriteSector
    test eax, eax
    jnz .writeFail
    inc ebx
    jmp .writeSectorLoop
.clusterWritten:
    mov eax, [rsp + 72]
    mov [rsp + 52], eax
    jmp .allocLoop
.chainDone:
    mov edi, [rsp + 52]
    mov esi, 0xFFFF
    call fat16FatSet
    test eax, eax
    jnz .writeFail
.entryWrite:
    mov eax, [rsp + 48]
    mov [rsp], eax
    mov eax, r15d
    mov [rsp + 4], eax
    cmp dword [rsp + 40], 0
    je .updateExisting
    cmp dword [rsp + 44], 0
    je .newPlain
    lea rdi, [rsp]
    mov esi, [rsp + 80]
    lea rdx, [rel fatWideBuf]
    mov ecx, [rsp + 88]
    call fat16StoreLfn
    test eax, eax
    jnz .writeFail
    jmp .entryStored
.newPlain:
    lea rdi, [rsp]
    call fat16StoreEntry
    test eax, eax
    jnz .writeFail
    jmp .entryStored
.updateExisting:
    lea rdi, [rsp]
    mov esi, [rsp + 48]
    mov edx, r15d
    call fat16UpdateEntry
    test eax, eax
    jnz .writeFail
.entryStored:
    mov rax, r15
    add rsp, 128
    jmp .out
.writeFail:
    mov edi, [rsp + 48]
    call fat16FreeChain
    cmp dword [rsp + 40], 0
    je .failExisting
    lea rdi, [rsp]
    mov esi, [rsp + 84]
    call fat16ClearSlots
    jmp .failDone
.failExisting:
    lea rdi, [rsp]
    xor esi, esi
    xor edx, edx
    call fat16UpdateEntry
.failDone:
    mov rax, -1
    add rsp, 128
    jmp .out
.failPop:
    add rsp, 128
.fail:
    mov rax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; fat16DeleteFile(rdi = path pointer, esi = path length) -> eax = 0 ok,
; -1 on error. Frees the cluster chain, removes the LFN entries that
; precede the short entry when their checksum matches, and marks the
; entries deleted. When the run is the last used region in its sector,
; the slots are zeroed so the end marker moves back.
fat16DeleteFile:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    cmp byte [rel fat16Ready], 1
    jne .fail
    test r13d, r13d
    jz .fail
    cmp r13d, 64
    ja .fail
    sub rsp, 32
    mov ebx, -1
    xor ecx, ecx
.scanSlash:
    cmp ecx, r13d
    jae .slashDone
    cmp byte [r12 + rcx], '/'
    jne .nextChar
    mov ebx, ecx
.nextChar:
    inc ecx
    jmp .scanSlash
.slashDone:
    mov eax, ebx
    inc eax
    lea r14, [r12 + rax]
    mov r15d, r13d
    sub r15d, eax
    test r15d, r15d
    jz .failPop
    mov dword [rsp + 20], 0
    cmp ebx, -1
    je .parentOk
    test ebx, ebx
    jz .failPop
    mov rdi, r12
    mov esi, ebx
    lea rdx, [rsp]
    call fat16Lookup
    test eax, eax
    jnz .failPop
    test dword [rsp + 8], 0x10
    jz .failPop
    mov eax, [rsp]
    cmp eax, 2
    jb .failPop
    mov [rsp + 20], eax
.parentOk:
    mov rdi, r14
    mov esi, r15d
    call fat16LeafNeedsLfn
    test eax, eax
    jz .plainName
    mov dword [rel fatShortValid], 0
    mov [rel fatCompPtr], r14
    mov [rel fatCompLen], r15d
    jmp .find
.plainName:
    mov rdi, r14
    mov esi, r15d
    lea rdx, [rel fatShortBuf]
    call fat16ShortName
    test eax, eax
    jnz .failPop
    mov dword [rel fatShortValid], 1
    mov [rel fatCompPtr], r14
    mov [rel fatCompLen], r15d
.find:
    mov edi, [rsp + 20]
    lea rsi, [rsp]
    call fat16FindEntry
    test eax, eax
    jnz .failPop
    test dword [rsp + 8], 0x10
    jnz .failPop
    mov edi, [rsp]
    call fat16FreeChain
    test eax, eax
    jnz .failPop
    mov edi, [rsp + 12]
    lea rsi, [rel fatSectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .failPop
    mov eax, [rsp + 16]
    lea rsi, [rel fatSectorBuf]
    add rsi, rax
    xor r8d, r8d
    xor r9d, r9d
.sumLoop:
    movzx eax, byte [rsi + r9]
    mov edx, r8d
    shr edx, 1
    and r8d, 1
    shl r8d, 7
    add r8d, edx
    add r8d, eax
    and r8d, 0xFF
    inc r9d
    cmp r9d, 11
    jb .sumLoop
    mov r9d, [rsp + 16]
.backLoop:
    cmp r9d, 32
    jb .backDone
    mov eax, r9d
    sub eax, 32
    lea rsi, [rel fatSectorBuf]
    add rsi, rax
    movzx edx, byte [rsi + 11]
    and edx, 0x0F
    cmp edx, 0x0F
    jne .backDone
    movzx edx, byte [rsi + 13]
    cmp edx, r8d
    jne .backDone
    sub r9d, 32
    jmp .backLoop
.backDone:
    mov eax, [rsp + 16]
    mov rdx, rax
    add rdx, 32
.checkZero:
    cmp rdx, 512
    jae .trim
    lea rsi, [rel fatSectorBuf]
    cmp byte [rsi + rdx], 0
    jne .markDeleted
    inc rdx
    jmp .checkZero
.trim:
    lea rdi, [rel fatSectorBuf]
    add rdi, r9
    mov ecx, [rsp + 16]
    add ecx, 32
    sub ecx, r9d
    xor eax, eax
    cld
    rep stosb
    jmp .writeBack
.markDeleted:
    lea rsi, [rel fatSectorBuf]
.markLoop:
    cmp r9d, [rsp + 16]
    jae .markLast
    mov byte [rsi + r9], 0xE5
    add r9d, 32
    jmp .markLoop
.markLast:
    mov eax, [rsp + 16]
    mov byte [rsi + rax], 0xE5
.writeBack:
    mov edi, [rsp + 12]
    lea rsi, [rel fatSectorBuf]
    call ahciWriteSector
    test eax, eax
    jnz .failPop
    xor eax, eax
    add rsp, 32
    jmp .out
.failPop:
    add rsp, 32
.fail:
    mov eax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
