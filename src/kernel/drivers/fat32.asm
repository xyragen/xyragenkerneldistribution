; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Read only FAT32 driver on top of the AHCI block driver. fat32Init reads
; partition entry 1 of the MBR, checks the FAT32 boot sector and BPB and
; records the FAT, data, cluster and root cluster values. Paths are slash
; separated components such as "SUB/INNER.TXT". A component matches an 8.3
; name or a long file name collected from the preceding LFN entries,
; without ASCII case. Reads follow 28 bit FAT entries and 32 bit directory
; entries through a single sector buffer.

global fat32Init
global fat32ReadFile
global fat32Ready

extern ahciReadSector
extern ahciSectorCount
extern ahciReady

section .bss
alignb 8
fat32SectorBuf: resb 512
fat32ShortBuf: resb 16
fat32EntryOut: resb 16
fat32CompPtr: resq 1
fat32CompLen: resd 1
fat32ShortValid: resd 1
fat32LfnActive: resd 1
fat32LfnChecksum: resd 1
fat32LfnLen: resd 1
fat32LfnBuf: resb 261
fat32Spc: resd 1
fat32FatLba: resd 1
fat32DataLba: resd 1
fat32FatSize: resd 1
fat32NumFats: resd 1
fat32ClusterCount: resd 1
fat32RootCluster: resd 1
fat32Ready: resb 1

section .text

; fat32FatNext(edi = cluster) -> eax = next cluster or -1 on read error.
fat32FatNext:
    push rbx
    mov eax, edi
    shl eax, 2
    mov ebx, eax
    shr eax, 9
    add eax, [rel fat32FatLba]
    mov edi, eax
    lea rsi, [rel fat32SectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .bad
    and ebx, 511
    lea rcx, [rel fat32SectorBuf]
    mov eax, [rcx + rbx]
    and eax, 0x0FFFFFFF
    pop rbx
    ret
.bad:
    mov eax, -1
    pop rbx
    ret

; fat32ShortName(rdi = component pointer, esi = length, rdx = 11 byte out)
; -> eax = 0 ok, -1 when the component does not fit an 8.3 name.
fat32ShortName:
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

; fat32ResetLfn(): clears the long file name state collected so far.
fat32ResetLfn:
    mov dword [rel fat32LfnActive], 0
    mov dword [rel fat32LfnChecksum], 0
    mov dword [rel fat32LfnLen], 0
    ret

; fat32NameCmp(rdi = component, esi = length) -> eax = 1 when the
; component equals the collected long name, without ASCII case.
fat32NameCmp:
    cmp esi, [rel fat32LfnLen]
    jne .no
    lea r8, [rel fat32LfnBuf]
    xor ecx, ecx
.loop:
    cmp ecx, esi
    jae .yes
    movzx eax, byte [rdi + rcx]
    movzx edx, byte [r8 + rcx]
    cmp al, 'a'
    jb .upper1
    cmp al, 'z'
    ja .upper1
    sub al, 32
.upper1:
    cmp dl, 'a'
    jb .upper2
    cmp dl, 'z'
    ja .upper2
    sub dl, 32
.upper2:
    cmp al, dl
    jne .no
    inc ecx
    jmp .loop
.yes:
    mov eax, 1
    ret
.no:
    xor eax, eax
    ret

; fat32ScanSector(rdi = out record) -> eax = 0 found, 1 no match in this
; sector, 2 end of directory. The record holds the first cluster dword,
; the file size dword and the attribute dword.
fat32ScanSector:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    lea rbx, [rel fat32SectorBuf]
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
    cmp dword [rel fat32LfnActive], 0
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
    cmp r8d, [rel fat32LfnChecksum]
    jne .shortReset
    mov rdi, [rel fat32CompPtr]
    mov esi, [rel fat32CompLen]
    call fat32NameCmp
    test eax, eax
    jnz .found
.shortReset:
    call fat32ResetLfn
.shortCheck:
    cmp dword [rel fat32ShortValid], 0
    je .next
    lea r8, [rel fat32ShortBuf]
    xor ecx, ecx
.shortCmp:
    mov al, [r8 + rcx]
    cmp al, [rbx + rcx]
    jne .next
    inc ecx
    cmp ecx, 11
    jb .shortCmp
.found:
    movzx eax, word [rbx + 20]
    shl eax, 16
    movzx edx, word [rbx + 26]
    or eax, edx
    and eax, 0x0FFFFFFF
    mov [r12], eax
    mov eax, [rbx + 28]
    mov [r12 + 4], eax
    movzx eax, byte [rbx + 11]
    mov [r12 + 8], eax
    call fat32ResetLfn
    xor eax, eax
    jmp .out
.lfn:
    movzx eax, byte [rbx]
    test eax, 0x40
    jz .lfnCont
    call fat32ResetLfn
    mov dword [rel fat32LfnActive], 1
    movzx ecx, byte [rbx + 13]
    mov [rel fat32LfnChecksum], ecx
    lea rdi, [rel fat32LfnBuf]
    xor eax, eax
    mov ecx, 261
    cld
    rep stosb
.lfnCont:
    cmp dword [rel fat32LfnActive], 0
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
    lea rbp, [rel fat32LfnBuf]
    add rbp, r14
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
    cmp edx, 0x7F
    ja .nonAscii
    mov [rbp + r15], dl
    jmp .charStored
.nonAscii:
    mov byte [rbp + r15], 0xFF
.charStored:
    mov ecx, r14d
    add ecx, r15d
    inc ecx
    cmp ecx, [rel fat32LfnLen]
    jbe .lenOk
    mov [rel fat32LfnLen], ecx
.lenOk:
    inc r15d
    jmp .chars
.deleted:
    call fat32ResetLfn
.next:
    add rbx, 32
    dec r13d
    jnz .entry
    mov eax, 1
    jmp .out
.end:
    call fat32ResetLfn
    mov eax, 2
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; fat32FindEntry(edi = directory cluster, rsi = out record) -> eax = 0
; found, -1 missing or read error.
fat32FindEntry:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r14, rsi
    call fat32ResetLfn
    mov ebx, r12d
.clusterLoop:
    cmp ebx, 2
    jb .fail
    cmp ebx, 0x0FFFFFF8
    jae .fail
    xor r15d, r15d
.sectorLoop:
    cmp r15d, [rel fat32Spc]
    jae .nextCluster
    mov eax, ebx
    sub eax, 2
    mov ecx, [rel fat32Spc]
    imul eax, ecx
    add eax, r15d
    add eax, [rel fat32DataLba]
    mov edi, eax
    lea rsi, [rel fat32SectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .fail
    mov rdi, r14
    call fat32ScanSector
    test eax, eax
    jz .ok
    cmp eax, 2
    je .fail
    inc r15d
    jmp .sectorLoop
.nextCluster:
    mov edi, ebx
    call fat32FatNext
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

; fat32Lookup(rdi = path pointer, esi = path length, rdx = out record)
; -> eax = 0 found, -1 missing or bad.
fat32Lookup:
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
    mov ebx, [rel fat32RootCluster]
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
    mov [rel fat32CompPtr], rdi
    mov [rel fat32CompLen], esi
    mov dword [rel fat32ShortValid], 0
    lea rdx, [rel fat32ShortBuf]
    push rcx
    call fat32ShortName
    pop rcx
    test eax, eax
    jnz .shortDone
    mov dword [rel fat32ShortValid], 1
.shortDone:
    push rcx
    mov edi, ebx
    lea rsi, [rel fat32EntryOut]
    call fat32FindEntry
    pop rcx
    test eax, eax
    jnz .fail
    cmp ecx, r13d
    jae .lastComp
    mov eax, [rel fat32EntryOut + 8]
    test eax, 0x10
    jz .fail
    mov eax, [rel fat32EntryOut]
    cmp eax, 2
    jb .fail
    mov ebx, eax
    mov r15d, ecx
    inc r15d
    cmp r15d, r13d
    jb .nextComp
    jmp .fail
.lastComp:
    mov eax, [rel fat32EntryOut]
    mov [r14], eax
    mov eax, [rel fat32EntryOut + 4]
    mov [r14 + 4], eax
    mov eax, [rel fat32EntryOut + 8]
    mov [r14 + 8], eax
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

; fat32Init() -> eax = 0 ok, -1 when AHCI is not ready, partition 1 is
; missing, the BPB is unsupported or the cluster count is not FAT32.
fat32Init:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov byte [rel fat32Ready], 2
    cmp byte [rel ahciReady], 1
    jne .fail
    xor edi, edi
    lea rsi, [rel fat32SectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .fail
    cmp word [rel fat32SectorBuf + 510], 0xAA55
    jne .fail
    mov r12d, [rel fat32SectorBuf + 470]
    mov r13d, [rel fat32SectorBuf + 474]
    test r12d, r12d
    jz .fail
    test r13d, r13d
    jz .fail
    mov edi, r12d
    lea rsi, [rel fat32SectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .fail
    cmp word [rel fat32SectorBuf + 510], 0xAA55
    jne .fail
    cmp word [rel fat32SectorBuf + 11], 512
    jne .fail
    movzx r14d, byte [rel fat32SectorBuf + 13]
    test r14d, r14d
    jz .fail
    mov eax, r14d
    dec eax
    test r14d, eax
    jnz .fail
    cmp r14d, 128
    ja .fail
    movzx r15d, word [rel fat32SectorBuf + 14]
    test r15d, r15d
    jz .fail
    movzx r10d, byte [rel fat32SectorBuf + 16]
    test r10d, r10d
    jz .fail
    cmp word [rel fat32SectorBuf + 17], 0
    jne .fail
    mov r9d, [rel fat32SectorBuf + 36]
    test r9d, r9d
    jz .fail
    mov r11d, [rel fat32SectorBuf + 32]
    test r11d, r11d
    jz .fail
    mov ebx, [rel fat32SectorBuf + 44]
    cmp ebx, 2
    jb .fail
    mov [rel fat32Spc], r14d
    mov [rel fat32FatSize], r9d
    mov [rel fat32NumFats], r10d
    mov [rel fat32RootCluster], ebx
    mov eax, r12d
    add eax, r15d
    mov [rel fat32FatLba], eax
    mov eax, r10d
    imul eax, r9d
    add eax, [rel fat32FatLba]
    mov [rel fat32DataLba], eax
    mov ecx, r10d
    imul ecx, r9d
    add ecx, r15d
    cmp r11d, ecx
    jbe .fail
    mov eax, r11d
    sub eax, ecx
    xor edx, edx
    div r14d
    cmp eax, 65525
    jb .fail
    cmp eax, 0x0FFFFFF4
    ja .fail
    mov [rel fat32ClusterCount], eax
    mov eax, r12d
    mov ecx, r13d
    add rax, rcx
    cmp rax, [rel ahciSectorCount]
    ja .fail
    mov byte [rel fat32Ready], 1
    xor eax, eax
    jmp .out
.fail:
    mov byte [rel fat32Ready], 2
    mov eax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; fat32ReadFile(rdi = path pointer, esi = path length, rdx = output buffer,
; rcx = maximum bytes) -> rax = bytes copied or -1 on error.
fat32ReadFile:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    mov r14, rdx
    mov r15, rcx
    cmp byte [rel fat32Ready], 1
    jne .fail
    sub rsp, 16
    lea rdx, [rsp]
    call fat32Lookup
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
    cmp ebx, 0x0FFFFFF8
    jae .failPop
    xor r12d, r12d
.readSector:
    cmp r13, r15
    jae .success
    cmp r12d, [rel fat32Spc]
    jae .nextCluster
    mov eax, ebx
    sub eax, 2
    mov ecx, [rel fat32Spc]
    imul eax, ecx
    add eax, r12d
    add eax, [rel fat32DataLba]
    mov edi, eax
    lea rsi, [rel fat32SectorBuf]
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
    lea rsi, [rel fat32SectorBuf]
    lea rdi, [r14 + r13]
    mov rcx, rdx
    cld
    rep movsb
    add r13, rdx
    inc r12d
    jmp .readSector
.nextCluster:
    mov edi, ebx
    call fat32FatNext
    cmp eax, -1
    je .failPop
    mov ebx, eax
    jmp .readCluster
.success:
    mov rax, r13
    add rsp, 16
    jmp .out
.success0:
    xor eax, eax
    add rsp, 16
    jmp .out
.failPop:
    add rsp, 16
.fail:
    mov rax, -1
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
