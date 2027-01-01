; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; FAT32 driver on top of the AHCI block driver. fat32Init reads
; partition entry 1 of the MBR, checks the FAT32 boot sector and BPB and
; records the FAT, data, cluster and root cluster values. Paths are slash
; separated UTF-8 components such as "SUB/INNER.TXT". A component matches
; an 8.3 name or a long file name collected from the preceding LFN
; entries as UTF-16 code units. ASCII letters compare without case and
; other code points compare exactly. Reads, writes and deletes follow 28
; bit FAT entries and 32 bit directory entries through a single sector
; buffer. Writes support 8.3 replacement and long name creation from
; UTF-8 with checksummed LFN entries, generated 8.3 aliases and directory
; growth.

global fat32Init
global fat32ReadFile
global fat32WriteFile
global fat32DeleteFile
global fat32Ready

extern ahciReadSector
extern ahciWriteSector
extern ahciSectorCount
extern ahciReady

section .bss
alignb 8
fat32SectorBuf: resb 512
fat32ShortBuf: resb 16
fat32EntryOut: resb 32
fat32EntryBuf: resb 32
fat32ScanLba: resd 1
fat32CompPtr: resq 1
fat32CompLen: resd 1
fat32ShortValid: resd 1
fat32LfnActive: resd 1
fat32LfnChecksum: resd 1
fat32LfnLen: resd 1
fat32LfnBuf: resb 522
fat32WideBuf: resb 522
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

; fat32Utf8Next(rdi = pointer, esi = remaining bytes) -> eax = code point,
; or -1 for invalid UTF-8, ecx = bytes consumed.
fat32Utf8Next:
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

; fat32Utf8ToUtf16(rdi = UTF-8 pointer, esi = length, rdx = UTF-16 out) ->
; eax = number of UTF-16 code units or -1 for invalid UTF-8.
fat32Utf8ToUtf16:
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
    call fat32Utf8Next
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

; fat32NameCmp(rdi = component pointer, esi = length) -> eax = 1 when the
; UTF-8 component equals the collected UTF-16 long name. ASCII letters
; compare without case; other code points compare exactly.
fat32NameCmp:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    lea r15, [rel fat32LfnBuf]
    xor ebx, ebx
    xor r14d, r14d
.loop:
    cmp ebx, r13d
    jae .endBytes
    lea rdi, [r12 + rbx]
    mov esi, r13d
    sub esi, ebx
    call fat32Utf8Next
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
    cmp r14d, [rel fat32LfnLen]
    jae .no
    movzx eax, word [r15 + r14*2]
    cmp eax, ecx
    jne .no
    inc r14d
    cmp r14d, [rel fat32LfnLen]
    jae .no
    movzx eax, word [r15 + r14*2]
    cmp eax, edx
    jne .no
    inc r14d
    jmp .loop
.bmp:
    cmp r14d, [rel fat32LfnLen]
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
    cmp r14d, [rel fat32LfnLen]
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
    mov eax, [rel fat32ScanLba]
    mov [r12 + 12], eax
    mov rax, rbx
    lea rcx, [rel fat32SectorBuf]
    sub rax, rcx
    mov [r12 + 16], eax
    movzx eax, byte [rbx]
    mov [r12 + 20], eax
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
    mov ecx, 522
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
    mov [rel fat32ScanLba], eax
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
    mov eax, [rel fat32EntryOut + 12]
    mov [r14 + 12], eax
    mov eax, [rel fat32EntryOut + 16]
    mov [r14 + 16], eax
    mov eax, [rel fat32EntryOut + 20]
    mov [r14 + 20], eax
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
    sub rsp, 32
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

; fat32FatSet(edi = cluster, esi = value) -> eax = 0 ok, -1 on error.
; Writes the 28 bit entry to every FAT copy and keeps the top four bits.
fat32FatSet:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12d, edi
    mov r13d, esi
    xor r14d, r14d
.copyLoop:
    cmp r14d, [rel fat32NumFats]
    jae .ok
    mov eax, r12d
    shl eax, 2
    mov ebx, eax
    shr eax, 9
    mov ecx, [rel fat32FatSize]
    imul ecx, r14d
    add eax, ecx
    add eax, [rel fat32FatLba]
    mov r15d, eax
    mov edi, eax
    lea rsi, [rel fat32SectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .fail
    and ebx, 511
    lea rcx, [rel fat32SectorBuf]
    mov eax, [rcx + rbx]
    and eax, 0xF0000000
    mov edx, r13d
    and edx, 0x0FFFFFFF
    or eax, edx
    mov [rcx + rbx], eax
    mov edi, r15d
    lea rsi, [rel fat32SectorBuf]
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

; fat32AllocCluster() -> eax = new cluster marked end of chain, or -1 when
; no free cluster exists or a FAT read or write fails.
fat32AllocCluster:
    push r12
    mov r12d, 2
.loop:
    mov eax, [rel fat32ClusterCount]
    add eax, 2
    cmp r12d, eax
    jae .none
    mov edi, r12d
    call fat32FatNext
    cmp eax, -1
    je .none
    test eax, eax
    jnz .next
    mov edi, r12d
    mov esi, 0x0FFFFFFF
    call fat32FatSet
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
    ret

; fat32FreeChain(edi = first cluster) -> eax = 0 ok, -1 on error. Clears
; every FAT entry in the chain and zeroes the data sectors of each cluster.
fat32FreeChain:
    push rbx
    push r12
    push r13
    push r14
    mov r12d, edi
.loop:
    cmp r12d, 2
    jb .ok
    cmp r12d, 0x0FFFFFF8
    jae .ok
    mov edi, r12d
    call fat32FatNext
    cmp eax, -1
    je .fail
    mov r13d, eax
    xor ebx, ebx
.secLoop:
    cmp ebx, [rel fat32Spc]
    jae .entries
    mov eax, r12d
    sub eax, 2
    mov ecx, [rel fat32Spc]
    imul eax, ecx
    add eax, ebx
    add eax, [rel fat32DataLba]
    mov r14d, eax
    lea rdi, [rel fat32SectorBuf]
    xor eax, eax
    mov ecx, 64
    cld
    rep stosq
    mov edi, r14d
    lea rsi, [rel fat32SectorBuf]
    call ahciWriteSector
    test eax, eax
    jnz .fail
    inc ebx
    jmp .secLoop
.entries:
    mov edi, r12d
    xor esi, esi
    call fat32FatSet
    test eax, eax
    jnz .fail
    mov eax, r13d
    cmp eax, 0x0FFFFFF8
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

; fat32ScanFreeRun(edi = sector lba, esi = entries needed, rdx = out record)
; -> eax = 0 when a run of free slots exists in the sector, 1 otherwise,
; -1 on read error. A slot is free when its first byte is 0x00 or 0xE5.
fat32ScanFreeRun:
    push rbx
    push r12
    push r13
    mov rbx, rdx
    mov r12d, esi
    mov r13d, edi
    lea rsi, [rel fat32SectorBuf]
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
    lea rdi, [rel fat32SectorBuf]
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
    mov [rbx + 12], r13d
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
    pop r13
    pop r12
    pop rbx
    ret

; fat32FindFreeRun(edi = directory cluster, esi = entries needed, rdx = out
; record) -> eax = 0 found, -1 full or read error. Scans the directory
; cluster chain and grows it by one zeroed cluster when no run is free.
fat32FindFreeRun:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r13d, esi
    mov r14, rdx
    cmp r13d, 16
    ja .fail
    cmp edi, 2
    jb .fail
    mov ebx, edi
    mov r15d, edi
.clusterLoop:
    cmp ebx, 2
    jb .fail
    cmp ebx, 0x0FFFFFF8
    jae .fail
    xor r12d, r12d
.sectorLoop:
    cmp r12d, [rel fat32Spc]
    jae .nextCluster
    mov eax, ebx
    sub eax, 2
    mov ecx, [rel fat32Spc]
    imul eax, ecx
    add eax, r12d
    add eax, [rel fat32DataLba]
    mov edi, eax
    mov esi, r13d
    mov rdx, r14
    call fat32ScanFreeRun
    test eax, eax
    jz .ok
    js .fail
    inc r12d
    jmp .sectorLoop
.nextCluster:
    mov r15d, ebx
    mov edi, ebx
    call fat32FatNext
    cmp eax, -1
    je .fail
    cmp eax, 0x0FFFFFF8
    jae .grow
    cmp eax, 2
    jb .grow
    mov ebx, eax
    jmp .clusterLoop
.grow:
    call fat32AllocCluster
    cmp eax, -1
    je .fail
    mov ebp, eax
    mov edi, r15d
    mov esi, ebp
    call fat32FatSet
    test eax, eax
    jnz .fail
    xor ebx, ebx
.zeroSector:
    cmp ebx, [rel fat32Spc]
    jae .grown
    lea rdi, [rel fat32SectorBuf]
    xor eax, eax
    mov ecx, 64
    cld
    rep stosq
    mov eax, ebp
    sub eax, 2
    mov ecx, [rel fat32Spc]
    imul eax, ecx
    add eax, ebx
    add eax, [rel fat32DataLba]
    mov edi, eax
    lea rsi, [rel fat32SectorBuf]
    call ahciWriteSector
    test eax, eax
    jnz .fail
    inc ebx
    jmp .zeroSector
.grown:
    mov eax, ebp
    sub eax, 2
    mov ecx, [rel fat32Spc]
    imul eax, ecx
    add eax, [rel fat32DataLba]
    mov [r14 + 12], eax
    mov dword [r14 + 16], 0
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
    pop rbp
    ret

; fat32ShortChar(edi = character code) -> eax = 1 when the code is valid in
; a plain 8.3 name, 0 otherwise. Letters must already be uppercase.
fat32ShortChar:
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

; fat32UpperEax(): uppercases the ASCII letter in eax when it is lowercase.
fat32UpperEax:
    cmp eax, 'a'
    jb .done
    cmp eax, 'z'
    ja .done
    sub eax, 32
.done:
    ret

; fat32LeafNeedsLfn(rdi = leaf pointer, esi = length) -> eax = 1 when the
; leaf needs a long file name entry, 0 when it is a plain uppercase 8.3
; name.
fat32LeafNeedsLfn:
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
    call fat32UpperEax
    mov edi, eax
    call fat32ShortChar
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

; fat32AliasName(rdi = leaf pointer, esi = length, rdx = 11 byte out,
; ecx = suffix number 1 to 9) -> eax = 0. Builds a generated 8.3 alias
; such as LONGWR~1.TXT from the leaf name, dropping characters that are
; not valid in a short name and taking up to 6 base and 3 extension
; characters.
fat32AliasName:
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
    call fat32UpperEax
    mov r9d, eax
    mov edi, eax
    call fat32ShortChar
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
    call fat32UpperEax
    mov r9d, eax
    mov edi, eax
    call fat32ShortChar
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

; fat32BuildShortEntry(rdi = 32 byte out, esi = cluster, edx = size):
; fills a plain 8.3 archive directory entry using the name in fat32ShortBuf.
fat32BuildShortEntry:
    mov r8d, esi
    mov r9d, edx
    push rdi
    xor eax, eax
    mov ecx, 4
    cld
    rep stosq
    pop rdi
    push rdi
    lea rsi, [rel fat32ShortBuf]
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

; fat32StoreEntry(rdi = record with cluster 0, size 4, lba 12, offset 16)
; -> eax = 0 ok, -1 on error. Writes a plain 8.3 archive entry with the
; name from fat32ShortBuf into the recorded directory slot.
fat32StoreEntry:
    push rbx
    push r12
    mov r12, rdi
    lea rdi, [rel fat32EntryBuf]
    mov esi, [r12]
    mov edx, [r12 + 4]
    call fat32BuildShortEntry
    mov edi, [r12 + 12]
    lea rsi, [rel fat32SectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .fail
    mov eax, [r12 + 16]
    lea rdi, [rel fat32SectorBuf]
    add rdi, rax
    lea rsi, [rel fat32EntryBuf]
    mov ecx, 4
    cld
    rep movsq
    mov edi, [r12 + 12]
    lea rsi, [rel fat32SectorBuf]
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

; fat32StoreLfn(rdi = record with cluster 0, size 4, lba 12, offset 16,
; esi = LFN entry count, rdx = UTF-16 leaf pointer, ecx = code unit count)
; -> eax = 0 ok, -1 on error. Writes the LFN entries in reverse sequence
; order with UTF-16 code units and the short name checksum, then the short
; entry, all into the same directory sector.
fat32StoreLfn:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    mov r14, rdx
    mov r15d, ecx
    lea rdi, [rel fat32EntryBuf]
    mov esi, [r12]
    mov edx, [r12 + 4]
    call fat32BuildShortEntry
    lea rsi, [rel fat32ShortBuf]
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
    lea rsi, [rel fat32SectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .fail
    mov eax, [r12 + 16]
    lea rdi, [rel fat32SectorBuf]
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
    lea rsi, [rel fat32EntryBuf]
    mov ecx, 4
    cld
    rep movsq
    mov edi, [r12 + 12]
    lea rsi, [rel fat32SectorBuf]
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
    pop rbx
    pop rbp
    ret

; fat32UpdateEntry(rdi = record with lba 12, offset 16, esi = cluster,
; edx = size) -> eax = 0 ok, -1 on error. Updates the first cluster and
; size of an existing entry in place and keeps its name and attributes.
fat32UpdateEntry:
    push rbx
    push r12
    mov r12, rdi
    mov r8d, esi
    mov r9d, edx
    mov edi, [r12 + 12]
    lea rsi, [rel fat32SectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .fail
    mov eax, [r12 + 16]
    lea rdi, [rel fat32SectorBuf]
    add rdi, rax
    mov [rdi + 26], r8w
    mov eax, r8d
    shr eax, 16
    mov [rdi + 20], ax
    mov [rdi + 28], r9d
    mov edi, [r12 + 12]
    lea rsi, [rel fat32SectorBuf]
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

; fat32ClearSlots(rdi = record with lba 12, offset 16, esi = count) ->
; eax = 0 ok, -1 on error. Zeroes count consecutive directory slots.
fat32ClearSlots:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13d, esi
    mov edi, [r12 + 12]
    lea rsi, [rel fat32SectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .fail
    mov eax, [r12 + 16]
    lea rdi, [rel fat32SectorBuf]
    add rdi, rax
    mov ecx, r13d
    shl ecx, 5
    xor eax, eax
    cld
    rep stosb
    mov edi, [r12 + 12]
    lea rsi, [rel fat32SectorBuf]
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

; fat32ClusterIsZero(edi = cluster) -> eax = 1 when every data sector of
; the cluster is zero, 0 when not, -1 on read error.
fat32ClusterIsZero:
    push rbx
    push r12
    mov r12d, edi
    xor ebx, ebx
.secLoop:
    cmp ebx, [rel fat32Spc]
    jae .zero
    mov eax, r12d
    sub eax, 2
    mov ecx, [rel fat32Spc]
    imul eax, ecx
    add eax, ebx
    add eax, [rel fat32DataLba]
    mov edi, eax
    lea rsi, [rel fat32SectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .err
    lea rdi, [rel fat32SectorBuf]
    xor ecx, ecx
.chk:
    cmp ecx, 64
    jae .nextSec
    cmp qword [rdi + rcx*8], 0
    jne .nonzero
    inc ecx
    jmp .chk
.nextSec:
    inc ebx
    jmp .secLoop
.zero:
    mov eax, 1
    jmp .out
.nonzero:
    xor eax, eax
    jmp .out
.err:
    mov eax, -1
.out:
    pop r12
    pop rbx
    ret

; fat32TrimDir(edi = directory first cluster) -> eax = 0 ok, -1 on error.
; Frees trailing directory clusters while they stay one cluster and their
; data sectors are all zero, so a directory that grew can shrink again.
fat32TrimDir:
    push rbx
    push r12
    push r13
    mov r12d, edi
.loop:
    mov ebx, r12d
    mov r13d, r12d
.walk:
    mov edi, r13d
    call fat32FatNext
    cmp eax, -1
    je .fail
    cmp eax, 0x0FFFFFF8
    jae .lastFound
    cmp eax, 2
    jb .ok
    mov ebx, r13d
    mov r13d, eax
    jmp .walk
.lastFound:
    cmp r13d, r12d
    je .ok
    mov edi, r13d
    call fat32ClusterIsZero
    cmp eax, 1
    jne .ok
    mov edi, ebx
    mov esi, 0x0FFFFFFF
    call fat32FatSet
    test eax, eax
    jnz .fail
    mov edi, r13d
    call fat32FreeChain
    test eax, eax
    jnz .fail
    jmp .loop
.ok:
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop r13
    pop r12
    pop rbx
    ret

; fat32WriteFile(rdi = path pointer, esi = path length, rdx = data pointer,
; rcx = data length) -> rax = bytes written or -1 on error. Replaces an
; existing file or creates a new one in an existing directory, truncating
; old clusters, allocating a fresh chain in every FAT copy and zeroing the
; tail of the last sector. Plain uppercase 8.3 names get one short entry.
; Other names get LFN entries with UTF-16 names decoded from UTF-8 and a
; generated alias such as NAME~1.TXT, with a suffix retry when the alias
; already exists. A full directory grows by one cluster.
fat32WriteFile:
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
    mov eax, [rel fat32RootCluster]
    mov [rsp + 36], eax
    cmp ebx, -1
    je .parentOk
    test ebx, ebx
    jz .failPop
    mov rdi, r12
    mov esi, ebx
    lea rdx, [rsp]
    call fat32Lookup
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
    call fat32LeafNeedsLfn
    mov [rsp + 44], eax
    test eax, eax
    jz .plainSetup
    mov rdi, [rsp + 24]
    mov esi, [rsp + 32]
    lea rdx, [rel fat32WideBuf]
    call fat32Utf8ToUtf16
    cmp eax, -1
    je .failPop
    mov [rsp + 88], eax
    jmp .lfnSetup
.plainSetup:
    mov rdi, [rsp + 24]
    mov esi, [rsp + 32]
    lea rdx, [rel fat32ShortBuf]
    call fat32ShortName
    test eax, eax
    jnz .failPop
    mov dword [rel fat32ShortValid], 1
    mov rax, [rsp + 24]
    mov [rel fat32CompPtr], rax
    mov eax, [rsp + 32]
    mov [rel fat32CompLen], eax
    jmp .lookup
.lfnSetup:
    mov dword [rel fat32ShortValid], 0
    mov rax, [rsp + 24]
    mov [rel fat32CompPtr], rax
    mov eax, [rsp + 32]
    mov [rel fat32CompLen], eax
.lookup:
    mov edi, [rsp + 36]
    lea rsi, [rsp]
    call fat32FindEntry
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
    lea rdx, [rel fat32ShortBuf]
    mov ecx, ebx
    call fat32AliasName
    mov dword [rel fat32ShortValid], 1
    mov dword [rel fat32CompLen], 0
    lea rax, [rel fat32ShortBuf]
    mov [rel fat32CompPtr], rax
    mov edi, [rsp + 36]
    lea rsi, [rsp + 96]
    call fat32FindEntry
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
    call fat32FindFreeRun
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
    call fat32FreeChain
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
    call fat32AllocCluster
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
    call fat32FatSet
    test eax, eax
    jnz .writeFail
.linked:
    xor ebx, ebx
.writeSectorLoop:
    cmp ebx, [rel fat32Spc]
    jae .clusterWritten
    mov eax, [rsp + 72]
    sub eax, 2
    mov ecx, [rel fat32Spc]
    imul eax, ecx
    add eax, ebx
    add eax, [rel fat32DataLba]
    mov [rsp + 76], eax
    lea rdi, [rel fat32SectorBuf]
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
    lea rdi, [rel fat32SectorBuf]
    mov rcx, rdx
    rep movsb
    add [rsp + 64], rdx
    sub [rsp + 56], rdx
.sectorReady:
    mov edi, [rsp + 76]
    lea rsi, [rel fat32SectorBuf]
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
    mov esi, 0x0FFFFFFF
    call fat32FatSet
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
    lea rdx, [rel fat32WideBuf]
    mov ecx, [rsp + 88]
    call fat32StoreLfn
    test eax, eax
    jnz .writeFail
    jmp .entryStored
.newPlain:
    lea rdi, [rsp]
    call fat32StoreEntry
    test eax, eax
    jnz .writeFail
    jmp .entryStored
.updateExisting:
    lea rdi, [rsp]
    mov esi, [rsp + 48]
    mov edx, r15d
    call fat32UpdateEntry
    test eax, eax
    jnz .writeFail
.entryStored:
    mov rax, r15
    add rsp, 128
    jmp .out
.writeFail:
    mov edi, [rsp + 48]
    call fat32FreeChain
    cmp dword [rsp + 40], 0
    je .failExisting
    lea rdi, [rsp]
    mov esi, [rsp + 84]
    call fat32ClearSlots
    jmp .failDone
.failExisting:
    lea rdi, [rsp]
    xor esi, esi
    xor edx, edx
    call fat32UpdateEntry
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

; fat32DeleteFile(rdi = path pointer, esi = path length) -> eax = 0 ok,
; -1 on error. Frees the cluster chain, removes the LFN entries that
; precede the short entry when their checksum matches, and marks the
; entries deleted. When the run is the last used region in its sector,
; the slots are zeroed so the end marker moves back, and empty trailing
; directory clusters are freed.
fat32DeleteFile:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    cmp byte [rel fat32Ready], 1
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
    mov eax, [rel fat32RootCluster]
    mov [rsp + 24], eax
    cmp ebx, -1
    je .parentOk
    test ebx, ebx
    jz .failPop
    mov rdi, r12
    mov esi, ebx
    lea rdx, [rsp]
    call fat32Lookup
    test eax, eax
    jnz .failPop
    test dword [rsp + 8], 0x10
    jz .failPop
    mov eax, [rsp]
    cmp eax, 2
    jb .failPop
    mov [rsp + 24], eax
.parentOk:
    mov rdi, r14
    mov esi, r15d
    call fat32LeafNeedsLfn
    test eax, eax
    jz .plainName
    mov dword [rel fat32ShortValid], 0
    mov [rel fat32CompPtr], r14
    mov [rel fat32CompLen], r15d
    jmp .find
.plainName:
    mov rdi, r14
    mov esi, r15d
    lea rdx, [rel fat32ShortBuf]
    call fat32ShortName
    test eax, eax
    jnz .failPop
    mov dword [rel fat32ShortValid], 1
    mov [rel fat32CompPtr], r14
    mov [rel fat32CompLen], r15d
.find:
    mov edi, [rsp + 24]
    lea rsi, [rsp]
    call fat32FindEntry
    test eax, eax
    jnz .failPop
    test dword [rsp + 8], 0x10
    jnz .failPop
    mov edi, [rsp]
    call fat32FreeChain
    test eax, eax
    jnz .failPop
    mov edi, [rsp + 12]
    lea rsi, [rel fat32SectorBuf]
    call ahciReadSector
    test eax, eax
    jnz .failPop
    mov eax, [rsp + 16]
    lea rsi, [rel fat32SectorBuf]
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
    lea rsi, [rel fat32SectorBuf]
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
    lea rsi, [rel fat32SectorBuf]
    cmp byte [rsi + rdx], 0
    jne .markDeleted
    inc rdx
    jmp .checkZero
.trim:
    lea rdi, [rel fat32SectorBuf]
    add rdi, r9
    mov ecx, [rsp + 16]
    add ecx, 32
    sub ecx, r9d
    xor eax, eax
    cld
    rep stosb
    jmp .writeBack
.markDeleted:
    lea rsi, [rel fat32SectorBuf]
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
    lea rsi, [rel fat32SectorBuf]
    call ahciWriteSector
    test eax, eax
    jnz .failPop
    mov edi, [rsp + 24]
    call fat32TrimDir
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
