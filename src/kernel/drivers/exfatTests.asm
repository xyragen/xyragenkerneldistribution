; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; exFAT self test: mount the exFAT partition, read a short name file, a long
; name, a nested file, a non-ASCII name, a contiguous NoFatChain file and a
; FAT chained fragmented file, honour the output limit, check stat metadata
; and reject directories, missing paths and bad path forms.

global runExfatTests

extern testPass
extern testFail
extern exfatInit
extern exfatReadFile
extern exfatStat

section .rodata
tExfat: db "exfat volume", 0
rExfat: db "exfat mount, path lookup or file read failed", 0
tExfatStat: db "exfat stat and rejects", 0
rExfatStat: db "exfat stat, metadata or reject failed", 0
exfatPathHello: db "HELLO.TXT"
exfatPathLong: db "Long exFAT Name.txt"
exfatPathLongLower: db "long exfat name.txt"
exfatPathUni: db "Caf", 0xC3, 0xA9, ".txt"
exfatPathInner: db "SUB/INNER.TXT"
exfatPathSub: db "SUB"
exfatPathContig: db "CONTIG.BIN"
exfatPathFrag: db "FRAG.BIN"
exfatPathEmpty: db "EMPTY.TXT"
exfatPathMissing: db "NOPE.TXT"
exfatPathTrailing: db "HELLO.TXT/"
exfatPathLeading: db "/HELLO.TXT"
exfatPathDouble: db "SUB//INNER.TXT"
exfatHelloExpect: db "exfat hello", 10
exfatLongExpect: db "long exfat data", 10
exfatUniExpect: db "unicode exfat", 10
exfatInnerExpect: db "inner exfat", 10

section .bss
alignb 8
exfatSmallBuf: resb 64
exfatStatOut: resb 24
exfatBigBuf: resb 4096

section .text
runExfatTests:
    push rbx
    push r12
    push r13
    push r14
    call exfatInit
    test eax, eax
    jnz .fail
    lea rdi, [rel exfatPathHello]
    mov esi, 9
    lea rdx, [rel exfatSmallBuf]
    mov ecx, 64
    call exfatReadFile
    cmp rax, 12
    jne .fail
    lea rsi, [rel exfatSmallBuf]
    lea rdi, [rel exfatHelloExpect]
    mov ecx, 12
    cld
    repe cmpsb
    jne .fail
    ; Byte limit.
    lea rdi, [rel exfatPathHello]
    mov esi, 9
    lea rdx, [rel exfatSmallBuf]
    mov ecx, 5
    call exfatReadFile
    cmp rax, 5
    jne .fail
    ; Long name with spaces, exact case and lower case.
    lea rdi, [rel exfatPathLong]
    mov esi, 19
    lea rdx, [rel exfatSmallBuf]
    mov ecx, 64
    call exfatReadFile
    cmp rax, 16
    jne .fail
    lea rsi, [rel exfatSmallBuf]
    lea rdi, [rel exfatLongExpect]
    mov ecx, 16
    repe cmpsb
    jne .fail
    lea rdi, [rel exfatPathLongLower]
    mov esi, 19
    lea rdx, [rel exfatSmallBuf]
    mov ecx, 64
    call exfatReadFile
    cmp rax, 16
    jne .fail
    lea rsi, [rel exfatSmallBuf]
    lea rdi, [rel exfatLongExpect]
    mov ecx, 16
    repe cmpsb
    jne .fail
    ; UTF-8 file name.
    lea rdi, [rel exfatPathUni]
    mov esi, 9
    lea rdx, [rel exfatSmallBuf]
    mov ecx, 64
    call exfatReadFile
    cmp rax, 14
    jne .fail
    lea rsi, [rel exfatSmallBuf]
    lea rdi, [rel exfatUniExpect]
    mov ecx, 14
    repe cmpsb
    jne .fail
    ; File in a subdirectory.
    lea rdi, [rel exfatPathInner]
    mov esi, 13
    lea rdx, [rel exfatSmallBuf]
    mov ecx, 64
    call exfatReadFile
    cmp rax, 12
    jne .fail
    lea rsi, [rel exfatSmallBuf]
    lea rdi, [rel exfatInnerExpect]
    mov ecx, 12
    repe cmpsb
    jne .fail
    ; Contiguous file without FAT chain, spanning three clusters.
    lea rdi, [rel exfatPathContig]
    mov esi, 10
    lea rdx, [rel exfatBigBuf]
    mov ecx, 4096
    call exfatReadFile
    cmp rax, 3000
    jne .fail
    xor ecx, ecx
.contigLoop:
    cmp ecx, 3000
    jae .contigOk
    mov eax, ecx
    imul eax, eax, 7
    add eax, 3
    and eax, 0xFF
    lea rdi, [rel exfatBigBuf]
    cmp al, [rdi + rcx]
    jne .fail
    inc ecx
    jmp .contigLoop
.contigOk:
    lea rdi, [rel exfatPathContig]
    mov esi, 10
    lea rdx, [rel exfatBigBuf]
    mov ecx, 1200
    call exfatReadFile
    cmp rax, 1200
    jne .fail
    ; Fragmented file through a non-contiguous FAT chain across four clusters.
    lea rdi, [rel exfatPathFrag]
    mov esi, 8
    lea rdx, [rel exfatBigBuf]
    mov ecx, 4096
    call exfatReadFile
    cmp rax, 4096
    jne .fail
    xor ecx, ecx
.fragLoop:
    cmp ecx, 4096
    jae .fragOk
    mov eax, ecx
    imul eax, eax, 5
    add eax, 7
    and eax, 0xFF
    lea rdi, [rel exfatBigBuf]
    cmp al, [rdi + rcx]
    jne .fail
    inc ecx
    jmp .fragLoop
.fragOk:
    ; Zero size file has no cluster.
    lea rdi, [rel exfatPathEmpty]
    mov esi, 9
    lea rdx, [rel exfatSmallBuf]
    mov ecx, 64
    call exfatReadFile
    test rax, rax
    jnz .fail
    lea rdi, [rel tExfat]
    call testPass
    ; Stat and error checks.
    lea rdi, [rel exfatPathHello]
    mov esi, 9
    lea rdx, [rel exfatStatOut]
    call exfatStat
    test eax, eax
    jnz .statFail
    cmp dword [rel exfatStatOut], 0
    jne .statFail
    cmp dword [rel exfatStatOut + 4], 12
    jne .statFail
    cmp dword [rel exfatStatOut + 8], 0x124
    jne .statFail
    cmp dword [rel exfatStatOut + 12], 0
    jne .statFail
    cmp dword [rel exfatStatOut + 16], 0
    jne .statFail
    lea rdi, [rel exfatPathSub]
    mov esi, 3
    lea rdx, [rel exfatStatOut]
    call exfatStat
    test eax, eax
    jnz .statFail
    cmp dword [rel exfatStatOut], 1
    jne .statFail
    cmp dword [rel exfatStatOut + 4], 0
    jne .statFail
    cmp dword [rel exfatStatOut + 8], 0x16D
    jne .statFail
    lea rdi, [rel exfatPathEmpty]
    mov esi, 9
    lea rdx, [rel exfatStatOut]
    call exfatStat
    test eax, eax
    jnz .statFail
    cmp dword [rel exfatStatOut], 0
    jne .statFail
    cmp dword [rel exfatStatOut + 4], 0
    jne .statFail
    lea rdi, [rel exfatPathFrag]
    mov esi, 8
    lea rdx, [rel exfatStatOut]
    call exfatStat
    test eax, eax
    jnz .statFail
    cmp dword [rel exfatStatOut + 4], 4096
    jne .statFail
    ; Missing path, directory read, bad path forms and zero lengths.
    lea rdi, [rel exfatPathMissing]
    mov esi, 8
    lea rdx, [rel exfatStatOut]
    call exfatStat
    cmp eax, -1
    jne .statFail
    lea rdi, [rel exfatPathMissing]
    mov esi, 8
    lea rdx, [rel exfatSmallBuf]
    mov ecx, 64
    call exfatReadFile
    cmp rax, -1
    jne .statFail
    lea rdi, [rel exfatPathSub]
    mov esi, 3
    lea rdx, [rel exfatSmallBuf]
    mov ecx, 64
    call exfatReadFile
    cmp rax, -1
    jne .statFail
    lea rdi, [rel exfatPathTrailing]
    mov esi, 10
    lea rdx, [rel exfatSmallBuf]
    mov ecx, 64
    call exfatReadFile
    cmp rax, -1
    jne .statFail
    lea rdi, [rel exfatPathLeading]
    mov esi, 10
    lea rdx, [rel exfatSmallBuf]
    mov ecx, 64
    call exfatReadFile
    cmp rax, -1
    jne .statFail
    lea rdi, [rel exfatPathDouble]
    mov esi, 14
    lea rdx, [rel exfatSmallBuf]
    mov ecx, 64
    call exfatReadFile
    cmp rax, -1
    jne .statFail
    lea rdi, [rel exfatPathHello]
    xor esi, esi
    lea rdx, [rel exfatSmallBuf]
    mov ecx, 64
    call exfatReadFile
    cmp rax, -1
    jne .statFail
    lea rdi, [rel exfatPathHello]
    xor esi, esi
    lea rdx, [rel exfatStatOut]
    call exfatStat
    cmp eax, -1
    jne .statFail
    ; Zero maximum returns zero bytes without touching the buffer.
    lea rdi, [rel exfatPathHello]
    mov esi, 9
    lea rdx, [rel exfatSmallBuf]
    xor ecx, ecx
    call exfatReadFile
    test rax, rax
    jnz .statFail
    lea rdi, [rel tExfatStat]
    call testPass
    jmp .out
.statFail:
    lea rdi, [rel tExfatStat]
    lea rsi, [rel rExfatStat]
    call testFail
    jmp .out
.fail:
    lea rdi, [rel tExfat]
    lea rsi, [rel rExfat]
    call testFail
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
