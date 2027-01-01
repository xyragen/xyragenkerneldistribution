; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Read and write FAT16 driver on top of the AHCI block driver. fat16Init reads
; the MBR partition entry and the boot sector, checks the BPB geometry and
; the FAT16 cluster count range, and records the FAT, root and data
; sector bases. Paths are slash separated names such as
; "EFI/XKD/KERNEL.BIN". A component matches an 8.3 name or a long file name
; collected from the preceding LFN entries, without ASCII case. Reads
; follow the cluster chain one sector at a time through a single sector
; buffer. fat16WriteFile creates or replaces an 8.3 file, allocates and
; frees clusters in every FAT copy and writes the directory entry;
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
fatLfnBuf: resb 261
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

; fat16NameCmp(rdi = component, esi = length) -> eax = 1 when the component
; equals the collected long name, without ASCII case.
fat16NameCmp:
    cmp esi, [rel fatLfnLen]
    jne .no
    lea r8, [rel fatLfnBuf]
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
    mov ecx, 261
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
    cmp r12d, [rel fatSpc]
    jae .nextCluster
    cmp r13, r15
    jae .success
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

; fat16WriteFile(rdi = path pointer, esi = path length, rdx = data pointer,
; rcx = data length) -> rax = bytes written or -1 on error. Replaces an
; existing 8.3 file or creates a new one in an existing parent directory,
; truncating old clusters, allocating a fresh chain in every FAT copy and
; zeroing the tail of the last sector.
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
    sub rsp, 96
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
    mov [rsp + 24], rax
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
    lea rdx, [rel fatShortBuf]
    call fat16ShortName
    test eax, eax
    jnz .failPop
    mov dword [rel fatShortValid], 1
    mov rax, [rsp + 24]
    mov [rel fatCompPtr], rax
    mov eax, [rsp + 32]
    mov [rel fatCompLen], eax
    mov edi, [rsp + 36]
    lea rsi, [rsp]
    call fat16FindEntry
    test eax, eax
    jz .existing
    mov edi, [rsp + 36]
    lea rsi, [rsp]
    call fat16FindFreeSlot
    test eax, eax
    jnz .failPop
    mov dword [rsp + 40], 1
    jmp .slotReady
.existing:
    test dword [rsp + 8], 0x10
    jnz .failPop
    mov dword [rsp + 40], 0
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
    lea rdi, [rsp]
    call fat16StoreEntry
    test eax, eax
    jnz .writeFail
    mov rax, r15
    add rsp, 96
    jmp .out
.writeFail:
    mov edi, [rsp + 48]
    call fat16FreeChain
    mov dword [rsp], 0
    mov dword [rsp + 4], 0
    lea rdi, [rsp]
    call fat16StoreEntry
    mov rax, -1
    add rsp, 96
    jmp .out
.failPop:
    add rsp, 96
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
; -1 on error. Frees the cluster chain and marks the entry deleted. When
; the entry is the last used slot in its sector, the slot is zeroed so
; the end marker moves back.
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
    lea rdx, [rel fatShortBuf]
    call fat16ShortName
    test eax, eax
    jnz .failPop
    mov dword [rel fatShortValid], 1
    mov [rel fatCompPtr], r14
    mov [rel fatCompLen], r15d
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
    mov rdx, rax
    add rdx, 32
.zeroCheck:
    cmp rdx, 512
    jae .trim
    lea rcx, [rel fatSectorBuf]
    cmp byte [rcx + rdx], 0
    jne .markDeleted
    inc rdx
    jmp .zeroCheck
.trim:
    lea rdi, [rel fatSectorBuf]
    add rdi, rax
    xor eax, eax
    mov ecx, 32
    cld
    rep stosb
    jmp .writeBack
.markDeleted:
    lea rcx, [rel fatSectorBuf]
    mov byte [rcx + rax], 0xE5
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
