; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; ext4 self test: mount the ext4 partition, read small, long name, nested,
; non-ASCII and multi-block files, read a fragmented file with holes through
; a depth 1 extent tree, look up entries in a directory that spans two
; blocks, honour the output limit, check stat metadata and reject bad paths.

global runExt4Tests

extern testPass
extern testFail
extern ext4Init
extern ext4ReadFile
extern ext4Stat

section .rodata
tExt4: db "ext4 volume", 0
rExt4: db "ext4 mount, path lookup or file read failed", 0
tExt4Stat: db "ext4 stat and rejects", 0
rExt4Stat: db "ext4 stat, metadata or reject failed", 0
ext4PathHello: db "HELLO.TXT"
ext4PathLong: db "A Long Ext4 File Name.txt"
ext4PathInner: db "SUB/INNER.TXT"
ext4PathDeep: db "SUB/DEEP.TXT"
ext4PathUni: db "Caf", 0xC3, 0xA9, ".txt"
ext4PathBig: db "BIG.BIN"
ext4PathFrag: db "FRAG.BIN"
ext4PathManyFirst: db "MANY/F000.TXT"
ext4PathManyMid: db "MANY/F256.TXT"
ext4PathManyLast: db "MANY/F399.TXT"
ext4PathMissing: db "NOPE.TXT"
ext4PathSub: db "SUB"
ext4PathTrailing: db "HELLO.TXT/"
ext4PathLeading: db "/HELLO.TXT"
ext4PathDouble: db "SUB//INNER.TXT"
ext4PathLower: db "hello.txt"
ext4HelloExpect: db "ext4 hello", 10
ext4LongExpect: db "long ext4 data", 10
ext4UniExpect: db "unicode ext4", 10

section .bss
alignb 8
ext4SmallBuf: resb 64
ext4StatOut: resb 24
ext4BigBuf: resb 20000
ext4FragBuf: resb 65536

section .text
runExt4Tests:
    push rbx
    push r12
    push r13
    push r14
    call ext4Init
    test eax, eax
    jnz .fail
    ; Small file.
    lea rdi, [rel ext4PathHello]
    mov esi, 9
    lea rdx, [rel ext4SmallBuf]
    mov ecx, 64
    call ext4ReadFile
    cmp rax, 11
    jne .fail
    lea rsi, [rel ext4SmallBuf]
    lea rdi, [rel ext4HelloExpect]
    mov ecx, 11
    cld
    repe cmpsb
    jne .fail
    ; Byte limit.
    lea rdi, [rel ext4PathHello]
    mov esi, 9
    lea rdx, [rel ext4SmallBuf]
    mov ecx, 5
    call ext4ReadFile
    cmp rax, 5
    jne .fail
    ; Long name with spaces.
    lea rdi, [rel ext4PathLong]
    mov esi, 25
    lea rdx, [rel ext4SmallBuf]
    mov ecx, 64
    call ext4ReadFile
    cmp rax, 15
    jne .fail
    lea rsi, [rel ext4SmallBuf]
    lea rdi, [rel ext4LongExpect]
    mov ecx, 15
    repe cmpsb
    jne .fail
    ; Files in a subdirectory.
    lea rdi, [rel ext4PathInner]
    mov esi, 13
    lea rdx, [rel ext4SmallBuf]
    mov ecx, 64
    call ext4ReadFile
    cmp rax, 13
    jne .fail
    lea rsi, [rel ext4SmallBuf]
    lea rdi, [rel ext4UniExpect]
    mov ecx, 13
    repe cmpsb
    jne .fail
    lea rdi, [rel ext4PathDeep]
    mov esi, 12
    lea rdx, [rel ext4SmallBuf]
    mov ecx, 64
    call ext4ReadFile
    cmp rax, 11
    jne .fail
    lea rsi, [rel ext4SmallBuf]
    lea rdi, [rel ext4HelloExpect]
    mov ecx, 11
    repe cmpsb
    jne .fail
    ; UTF-8 file name.
    lea rdi, [rel ext4PathUni]
    mov esi, 9
    lea rdx, [rel ext4SmallBuf]
    mov ecx, 64
    call ext4ReadFile
    cmp rax, 13
    jne .fail
    lea rsi, [rel ext4SmallBuf]
    lea rdi, [rel ext4UniExpect]
    mov ecx, 13
    repe cmpsb
    jne .fail
    ; Multi-block file: full read and pattern check.
    lea rdi, [rel ext4PathBig]
    mov esi, 7
    lea rdx, [rel ext4BigBuf]
    mov ecx, 20000
    call ext4ReadFile
    cmp rax, 20000
    jne .fail
    xor ecx, ecx
.bigLoop:
    cmp ecx, 20000
    jae .bigOk
    mov eax, ecx
    imul eax, eax, 7
    add eax, 3
    and eax, 0xFF
    lea rdi, [rel ext4BigBuf]
    cmp al, [rdi + rcx]
    jne .fail
    inc ecx
    jmp .bigLoop
.bigOk:
    ; Byte limit smaller than the file and larger than the file.
    lea rdi, [rel ext4PathBig]
    mov esi, 7
    lea rdx, [rel ext4BigBuf]
    mov ecx, 5000
    call ext4ReadFile
    cmp rax, 5000
    jne .fail
    lea rdi, [rel ext4PathBig]
    mov esi, 7
    lea rdx, [rel ext4BigBuf]
    mov ecx, 30000
    call ext4ReadFile
    cmp rax, 20000
    jne .fail
    lea rdi, [rel ext4PathBig]
    mov esi, 7
    lea rdx, [rel ext4BigBuf]
    xor ecx, ecx
    call ext4ReadFile
    test rax, rax
    jnz .fail
    ; Fragmented file with holes and a depth 1 extent tree.
    lea rdi, [rel ext4PathFrag]
    mov esi, 8
    lea rdx, [rel ext4FragBuf]
    mov ecx, 65536
    call ext4ReadFile
    cmp rax, 65536
    jne .fail
    xor ecx, ecx
.fragLoop:
    cmp ecx, 65536
    jae .fragOk
    mov eax, ecx
    shr eax, 12
    cmp eax, 2
    je .fragHole
    cmp eax, 3
    je .fragHole
    cmp eax, 5
    je .fragHole
    cmp eax, 7
    je .fragHole
    cmp eax, 8
    je .fragHole
    cmp eax, 10
    je .fragHole
    mov eax, ecx
    imul eax, eax, 3
    add eax, 1
    and eax, 0xFF
    jmp .fragCmp
.fragHole:
    xor eax, eax
.fragCmp:
    lea rdi, [rel ext4FragBuf]
    cmp al, [rdi + rcx]
    jne .fail
    inc ecx
    jmp .fragLoop
.fragOk:
    ; A partial read across the first holes.
    lea rdi, [rel ext4PathFrag]
    mov esi, 8
    lea rdx, [rel ext4FragBuf]
    mov ecx, 16384
    call ext4ReadFile
    cmp rax, 16384
    jne .fail
    cmp byte [rel ext4FragBuf + 8192], 0
    jne .fail
    cmp byte [rel ext4FragBuf + 12288], 0
    jne .fail
    ; Directory spanning two blocks: first, middle and last entries.
    lea rdi, [rel ext4PathManyFirst]
    mov esi, 13
    lea rdx, [rel ext4SmallBuf]
    mov ecx, 64
    call ext4ReadFile
    test rax, rax
    jnz .fail
    lea rdi, [rel ext4PathManyMid]
    mov esi, 13
    lea rdx, [rel ext4SmallBuf]
    mov ecx, 64
    call ext4ReadFile
    test rax, rax
    jnz .fail
    lea rdi, [rel ext4PathManyLast]
    mov esi, 13
    lea rdx, [rel ext4SmallBuf]
    mov ecx, 64
    call ext4ReadFile
    test rax, rax
    jnz .fail
    lea rdi, [rel tExt4]
    call testPass
    ; Stat and error checks.
    lea rdi, [rel ext4PathHello]
    mov esi, 9
    lea rdx, [rel ext4StatOut]
    call ext4Stat
    test eax, eax
    jnz .statFail
    cmp dword [rel ext4StatOut], 0
    jne .statFail
    cmp dword [rel ext4StatOut + 4], 11
    jne .statFail
    cmp dword [rel ext4StatOut + 8], 0x1A4
    jne .statFail
    cmp dword [rel ext4StatOut + 12], 0
    jne .statFail
    cmp dword [rel ext4StatOut + 16], 0
    jne .statFail
    lea rdi, [rel ext4PathSub]
    mov esi, 3
    lea rdx, [rel ext4StatOut]
    call ext4Stat
    test eax, eax
    jnz .statFail
    cmp dword [rel ext4StatOut], 1
    jne .statFail
    cmp dword [rel ext4StatOut + 4], 0
    jne .statFail
    cmp dword [rel ext4StatOut + 8], 0x1ED
    jne .statFail
    lea rdi, [rel ext4PathManyLast]
    mov esi, 13
    lea rdx, [rel ext4StatOut]
    call ext4Stat
    test eax, eax
    jnz .statFail
    cmp dword [rel ext4StatOut], 0
    jne .statFail
    cmp dword [rel ext4StatOut + 4], 0
    jne .statFail
    lea rdi, [rel ext4PathUni]
    mov esi, 9
    lea rdx, [rel ext4StatOut]
    call ext4Stat
    test eax, eax
    jnz .statFail
    cmp dword [rel ext4StatOut + 4], 13
    jne .statFail
    ; Missing path, directory read, bad path forms and case mismatch.
    lea rdi, [rel ext4PathMissing]
    mov esi, 8
    lea rdx, [rel ext4StatOut]
    call ext4Stat
    cmp eax, -1
    jne .statFail
    lea rdi, [rel ext4PathMissing]
    mov esi, 8
    lea rdx, [rel ext4SmallBuf]
    mov ecx, 64
    call ext4ReadFile
    cmp rax, -1
    jne .statFail
    lea rdi, [rel ext4PathSub]
    mov esi, 3
    lea rdx, [rel ext4SmallBuf]
    mov ecx, 64
    call ext4ReadFile
    cmp rax, -1
    jne .statFail
    lea rdi, [rel ext4PathTrailing]
    mov esi, 10
    lea rdx, [rel ext4SmallBuf]
    mov ecx, 64
    call ext4ReadFile
    cmp rax, -1
    jne .statFail
    lea rdi, [rel ext4PathLeading]
    mov esi, 10
    lea rdx, [rel ext4SmallBuf]
    mov ecx, 64
    call ext4ReadFile
    cmp rax, -1
    jne .statFail
    lea rdi, [rel ext4PathDouble]
    mov esi, 14
    lea rdx, [rel ext4SmallBuf]
    mov ecx, 64
    call ext4ReadFile
    cmp rax, -1
    jne .statFail
    lea rdi, [rel ext4PathLower]
    mov esi, 9
    lea rdx, [rel ext4SmallBuf]
    mov ecx, 64
    call ext4ReadFile
    cmp rax, -1
    jne .statFail
    lea rdi, [rel ext4PathHello]
    xor esi, esi
    lea rdx, [rel ext4SmallBuf]
    mov ecx, 64
    call ext4ReadFile
    cmp rax, -1
    jne .statFail
    lea rdi, [rel ext4PathHello]
    xor esi, esi
    lea rdx, [rel ext4StatOut]
    call ext4Stat
    cmp eax, -1
    jne .statFail
    lea rdi, [rel tExt4Stat]
    call testPass
    jmp .out
.statFail:
    lea rdi, [rel tExt4Stat]
    lea rsi, [rel rExt4Stat]
    call testFail
    jmp .out
.fail:
    lea rdi, [rel tExt4]
    lea rsi, [rel rExt4]
    call testFail
.out:
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
