; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Physical page allocator. One bit per 4 KiB frame, bit set means used.
; The managed range is capped at PMM_MAX_MB (default 4 GiB, also the range
; covered by the early identity map).

%include "bootInfo.inc"
%include "config.inc"

%ifndef PMM_MAX_MB
%define PMM_MAX_MB CONFIG_MM_PMM_MAX_MB
%endif

global pmmInit
global pmmAllocPage
global pmmAllocPages
global pmmFreePage
global pmmFreePages
global pmmIsUsed
global pmmTotalPages
global pmmUsedPages

extern e820Entries
extern e820Count
extern memHighestUsable
extern __kernel_start
extern __kernel_end

%define E820_SIZE 24
%define BITMAP_BYTES (PMM_MAX_MB * 32)

section .bss
alignb 64
pmmBitmap: resb BITMAP_BYTES
pmmTotalPages: resq 1
pmmUsedPages: resq 1
pmmNextHint: resq 1

section .text

; pmmInit(): builds the bitmap from the sanitized E820 map.
pmmInit:
    push rbx
    push r12
    push r13
    push r14
    push r15

    ; Start with every frame marked used.
    lea rdi, [rel pmmBitmap]
    mov ecx, BITMAP_BYTES / 8
    mov rax, -1
    rep stosq

    ; Managed pages = min(round_up(highest address), PMM_MAX_MB).
    mov rax, [rel memHighestUsable]
    add rax, 0xFFF
    shr rax, 12
    shl rax, 12
    mov rcx, PMM_MAX_MB * 1024 * 1024
    cmp rax, rcx
    jbe .limitOk
    mov rax, rcx
.limitOk:
    test rax, rax
    jnz .limitSet
    mov eax, 0x100000
.limitSet:
    shr rax, 12
    mov [rel pmmTotalPages], rax
    mov r14, rax                ; total pages

    ; Free frames covered by usable E820 entries.
    lea rbx, [rel e820Entries]
    mov r13d, [rel e820Count]
    xor r15d, r15d
.freeLoop:
    cmp r15d, r13d
    jae .freeDone
    mov eax, r15d
    imul rax, rax, E820_SIZE
    cmp dword [rbx + rax + 16], E820_TYPE_USABLE
    jne .freeNext
    mov r8, [rbx + rax]         ; base
    mov r9, [rbx + rax + 8]     ; length
    add r9, r8                  ; end
    add r8, 0xFFF
    shr r8, 12                  ; first full page
    shr r9, 12                  ; last full page exclusive
    cmp r8, r14
    jae .freeNext
    cmp r9, r14
    jbe .freeClampOk
    mov r9, r14
.freeClampOk:
    cmp r8, r9
    jae .freeNext
    mov rdi, r8
    mov rsi, r9
    call pmmClearRange
.freeNext:
    inc r15d
    jmp .freeLoop
.freeDone:

    ; Re-reserve any frame touched by a non usable entry so overlaps resolve
    ; in favor of reserved memory.
    xor r15d, r15d
.resLoop:
    cmp r15d, r13d
    jae .resDone
    mov eax, r15d
    imul rax, rax, E820_SIZE
    cmp dword [rbx + rax + 16], E820_TYPE_USABLE
    je .resNext
    mov r8, [rbx + rax]
    mov r9, [rbx + rax + 8]
    add r9, r8
    shr r8, 12
    add r9, 0xFFF
    shr r9, 12
    cmp r8, r14
    jae .resNext
    cmp r9, r14
    jbe .resClampOk
    mov r9, r14
.resClampOk:
    cmp r8, r9
    jae .resNext
    mov rdi, r8
    mov rsi, r9
    call pmmSetUsedRange
.resNext:
    inc r15d
    jmp .resLoop
.resDone:

    ; Reserve low memory, including bootInfo, the E820 copy and boot tables.
    xor edi, edi
    mov esi, 256
    call pmmSetUsedRange

    ; Reserve the kernel image and BSS.
    lea rdi, [rel __kernel_start]
    shr rdi, 12
    lea rsi, [rel __kernel_end]
    add rsi, 0xFFF
    shr rsi, 12
    cmp rsi, r14
    jbe .kernClampOk
    mov rsi, r14
.kernClampOk:
    call pmmSetUsedRange

    ; Count used frames and find the first free frame for the hint.
    xor r8d, r8d                ; used
    xor r9d, r9d                ; first free (0 = none found yet)
    xor ecx, ecx
.countLoop:
    cmp rcx, r14
    jae .countDone
    mov rax, rcx
    shr rax, 6
    lea rsi, [rel pmmBitmap]
    mov rax, [rsi + rax * 8]
    mov rdx, rcx
    and edx, 63
    bt rax, rdx
    jc .countUsed
    test r9d, r9d
    jnz .countNext
    cmp r9, 0
    jne .countNext
    mov r9, rcx
    jmp .countNext
.countUsed:
    inc r8
.countNext:
    inc rcx
    jmp .countLoop
.countDone:
    mov [rel pmmUsedPages], r8
    mov [rel pmmNextHint], r9

    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; pmmClearRange(rdi = first page, rsi = end page exclusive)
pmmClearRange:
    test rdi, rdi
    jz .start
.start:
    cmp rdi, rsi
    jae .done
    mov rcx, rdi
    shr rcx, 6
    mov rdx, rdi
    and edx, 63
    lea r8, [rel pmmBitmap]
    btr qword [r8 + rcx * 8], rdx
    inc rdi
    jmp .start
.done:
    ret

; pmmSetUsedRange(rdi = first page, rsi = end page exclusive)
pmmSetUsedRange:
    cmp rdi, rsi
    jae .done
    mov rcx, rdi
    shr rcx, 6
    mov rdx, rdi
    and edx, 63
    lea r8, [rel pmmBitmap]
    bts qword [r8 + rcx * 8], rdx
    inc rdi
    jmp pmmSetUsedRange
.done:
    ret

; pmmFindFree(rdi = search start) -> rax = free page index or -1
pmmFindFree:
    push rbx
    mov r8, [rel pmmTotalPages]
    test r8, r8
    jz .none
    mov rbx, rdi
    cmp rbx, r8
    jb .inRange
    xor ebx, ebx
.inRange:
    xor ecx, ecx                ; pages examined
    lea r11, [rel pmmBitmap]
.loop:
    cmp rcx, r8
    jae .none
    cmp rbx, r8
    jb .check
    xor ebx, ebx
.check:
    mov r10, rbx
    shr r10, 6
    mov rax, [r11 + r10 * 8]
    mov rdx, rbx
    and edx, 63
    bt rax, rdx
    jnc .found
    inc rbx
    inc rcx
    jmp .loop
.found:
    mov rax, rbx
    pop rbx
    ret
.none:
    mov rax, -1
    pop rbx
    ret

; pmmAllocPage() -> rax = physical address of a zeroed page, or 0.
pmmAllocPage:
    push rbx
    mov rdi, [rel pmmNextHint]
    call pmmFindFree
    cmp rax, -1
    je .fail
    mov rbx, rax
    mov rcx, rbx
    shr rcx, 6
    mov rdx, rbx
    and edx, 63
    lea r8, [rel pmmBitmap]
    bts qword [r8 + rcx * 8], rdx
    inc qword [rel pmmUsedPages]
    lea rax, [rbx + 1]
    cmp rax, [rel pmmTotalPages]
    jb .hintOk
    xor eax, eax
.hintOk:
    mov [rel pmmNextHint], rax
    mov rdi, rbx
    shl rdi, 12
    xor eax, eax
    mov ecx, 512
    cld
    rep stosq
    mov rax, rbx
    shl rax, 12
    pop rbx
    ret
.fail:
    xor eax, eax
    pop rbx
    ret

; pmmFreePage(rdi = physical page) -> eax = 0 ok, -1 unaligned, out of range or double free
pmmFreePage:
    test rdi, 0xFFF
    jnz .invalid
    shr rdi, 12
    cmp rdi, [rel pmmTotalPages]
    jae .invalid
    mov rcx, rdi
    shr rcx, 6
    mov rdx, rdi
    and edx, 63
    lea r8, [rel pmmBitmap]
    mov rax, [r8 + rcx * 8]
    bt rax, rdx
    jnc .invalid
    btr qword [r8 + rcx * 8], rdx
    dec qword [rel pmmUsedPages]
    cmp rdi, [rel pmmNextHint]
    jae .ok
    mov [rel pmmNextHint], rdi
.ok:
    xor eax, eax
    ret
.invalid:
    mov eax, -1
    ret

; pmmAllocPages(rdi = count) -> rax = physical base of count contiguous zeroed pages or 0.
pmmAllocPages:
    push rbx
    push r12
    push r13
    push r14
    push r15
    test rdi, rdi
    jz .fail
    mov r12, rdi                ; count
    xor r13, r13                ; run start page
    xor r14, r14                ; run length
    xor r15, r15                ; last page
    mov rbx, [rel pmmTotalPages]
    test rbx, rbx
    jz .fail
.loop:
    call pmmAllocPage
    test rax, rax
    jz .cleanup
    shr rax, 12                 ; page index (page 0 is always reserved)
    test r14, r14
    jz .startRun
    lea rcx, [r15 + 1]
    cmp rax, rcx
    je .extendRun
    ; Not contiguous: release the partial run and start over at this page.
    push rax
    mov rdi, r13
    shl rdi, 12
    mov rsi, r14
    call pmmFreePages
    pop rax
    ; Continue forward so the freed partial run is not allocated again.
    lea rcx, [rax + 1]
    mov [rel pmmNextHint], rcx
    mov r14, 0
.startRun:
    mov r13, rax
    mov r15, rax
    mov r14, 1
    jmp .check
.extendRun:
    inc r14
    mov r15, rax
.check:
    cmp r14, r12
    jae .found
    dec rbx
    jnz .loop
    jmp .cleanup
.found:
    mov rax, r13
    shl rax, 12
    jmp .out
.cleanup:
    test r14, r14
    jz .fail
    mov rdi, r13
    shl rdi, 12
    mov rsi, r14
    call pmmFreePages
.fail:
    xor eax, eax
.out:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; pmmFreePages(rdi = physical base, rsi = count) -> eax = 0 ok, -1 on any invalid page
pmmFreePages:
    push r12
    push r13
    push r14
    mov r12, rdi
    mov r13, rsi
    xor r14d, r14d
.loop:
    test r13, r13
    jz .done
    mov rdi, r12
    call pmmFreePage
    test eax, eax
    jz .next
    mov r14d, -1
.next:
    add r12, 0x1000
    dec r13
    jmp .loop
.done:
    mov eax, r14d
    pop r14
    pop r13
    pop r12
    ret

; pmmIsUsed(rdi = physical address) -> eax = 1 used, 0 free, -1 out of range/unaligned
pmmIsUsed:
    test rdi, 0xFFF
    jnz .bad
    shr rdi, 12
    cmp rdi, [rel pmmTotalPages]
    jae .bad
    mov rcx, rdi
    shr rcx, 6
    mov rdx, rdi
    and edx, 63
    lea r8, [rel pmmBitmap]
    mov rax, [r8 + rcx * 8]
    bt rax, rdx
    setc al
    movzx eax, al
    ret
.bad:
    mov eax, -1
    ret
