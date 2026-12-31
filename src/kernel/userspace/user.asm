; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; User address spaces, ELF64 loading and ring 3 entry. A process root keeps
; the kernel mappings reachable and gets its own user region at USER_BASE.
; Ring 3 code runs on a dedicated thread; syscalls and interrupts from ring 3
; use the TSS RSP0 set by the scheduler.

%include "userspace.inc"
%include "scheduler.inc"

global userSpaceCreate
global userSpaceDestroy
global userLoadElf
global userPrepare
global userRunDemo
global userTranslate
global userCopyFromUser
global userCopyToUser
global userThreadEntry
global userRoot
global userBase
global userDemoElf
global userDemoEntry
global userDemoStack
global userTestStatus
global userTestPid

extern pmmAllocPage
extern pmmFreePage
extern pagingRoot
extern pagingLevel
extern pagingNxFlag
extern threadCreate
extern threadSleep
extern currentThread
extern pipeInit

section .bss
alignb 8
userRoot: resq 1
userBase: resq 1
userDemoEntry: resq 1
userDemoStack: resq 1
userTestStatus: resd 1
userTestPid: resd 1

section .rodata
align 16
userDemoElf:
    incbin "userDemo.elf"
userDemoElfEnd:
strDemo: db "user-demo", 0

section .text

; userSpaceCreate() -> rax = new page root physical address, 0 on failure.
userSpaceCreate:
    push rbx
    push r12
    push r13
    movzx r12d, byte [rel pagingLevel]
    cmp r12d, 5
    je .five

    ; Four level: copy the kernel PML4 so kernel mappings stay shared.
    call pmmAllocPage
    test rax, rax
    jz .fail
    mov r13, rax
    mov r8, [rel pagingRoot]
    xor ecx, ecx
.copy4:
    mov rdx, [r8 + rcx * 8]
    mov [r13 + rcx * 8], rdx
    inc ecx
    cmp ecx, 512
    jb .copy4
    jmp .ready

.five:
    ; Five level: private PML5 and PML4, sharing the kernel PDPT chain.
    call pmmAllocPage
    test rax, rax
    jz .fail
    mov r13, rax
    call pmmAllocPage
    test rax, rax
    jz .fail
    mov rbx, rax
    mov r8, [rel pagingRoot]
    mov r8, [r8]
    mov r9, 0x000FFFFFFFFFF000
    and r8, r9
    xor ecx, ecx
.copy5:
    mov rdx, [r8 + rcx * 8]
    mov [rbx + rcx * 8], rdx
    inc ecx
    cmp ecx, 512
    jb .copy5
    mov rax, rbx
    or rax, 0x7
    mov [r13], rax

.ready:
    mov rax, USER_BASE
    mov [rel userBase], rax
    mov [rel userRoot], r13
    mov rax, r13
    jmp .out
.fail:
    xor eax, eax
.out:
    pop r13
    pop r12
    pop rbx
    ret

; userMapPage(rdi = root, esi = root level, rdx = va, rcx = phys, r8 = flags)
; Maps one 4 KiB page with user access. Allocates missing tables.
; Returns eax = 0 on success, -1 on failure.
userMapPage:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12d, esi
    mov r13, rdx
    mov r14, rcx
    mov r15, r8
.walk:
    cmp r12d, 1
    je .leaf
    lea ecx, [r12 - 1]
    imul ecx, ecx, 9
    add ecx, 12
    mov rax, r13
    shr rax, cl
    and eax, 511
    lea r9, [rbx + rax * 8]
    mov r10, [r9]
    test r10b, 1
    jnz .follow
    push r9
    call pmmAllocPage
    pop r9
    test rax, rax
    jz .fail
    mov r10, rax
    or r10, 0x7
    mov [r9], r10
    mov rbx, rax
    jmp .next
.follow:
    mov r11, 0x000FFFFFFFFFF000
    mov rbx, r10
    and rbx, r11
.next:
    dec r12d
    jmp .walk
.leaf:
    mov rax, r13
    shr rax, 12
    and eax, 511
    mov r10, r14
    or r10, r15
    or r10, 0x5
    mov [rbx + rax * 8], r10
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

; userLoadElf(rdi = root, esi = level, rdx = ELF image) -> rax = entry or 0.
; Loads every PT_LOAD segment into fresh user pages with rights from p_flags.
userLoadElf:
    push rbx
    push rbp
    push r12
    push r13
    push r14
    push r15
    sub rsp, 120
    mov [rsp + 0], rdi
    mov [rsp + 8], rsi
    mov [rsp + 16], rdx
    cmp dword [rdx], 0x464C457F
    jne .fail
    cmp byte [rdx + 4], 2
    jne .fail
    mov rax, [rdx + 24]
    mov [rsp + 112], rax
    mov r12, [rdx + 32]
    add r12, rdx
    movzx eax, word [rdx + 54]
    mov [rsp + 40], rax
    movzx eax, word [rdx + 56]
    mov [rsp + 32], rax
    test rax, rax
    jz .fail
.phLoop:
    cmp qword [rsp + 32], 0
    je .loaded
    mov r13, r12
    cmp dword [r13], 1
    jne .nextPh
    mov rax, [r13 + 16]
    mov [rsp + 48], rax
    mov rax, [r13 + 32]
    mov [rsp + 56], rax
    mov rax, [r13 + 40]
    mov [rsp + 64], rax
    test rax, rax
    jz .nextPh
    mov rax, [r13 + 8]
    mov [rsp + 72], rax
    mov rax, [r13 + 4]
    mov [rsp + 80], rax
    mov rax, [rsp + 48]
    mov rcx, 0xFFF
    not rcx
    and rax, rcx
    mov [rsp + 88], rax
    mov rax, [rsp + 48]
    add rax, [rsp + 64]
    add rax, 0xFFF
    mov rcx, 0xFFF
    not rcx
    and rax, rcx
    mov [rsp + 96], rax
.pageLoop:
    mov rax, [rsp + 88]
    cmp rax, [rsp + 96]
    jae .nextPh
    call pmmAllocPage
    test rax, rax
    jz .fail
    mov [rsp + 104], rax
    mov r14, [rsp + 88]
    mov r15, [rsp + 48]
    cmp r15, r14
    jae .startOk
    mov r15, r14
.startOk:
    mov rbx, r14
    add rbx, 0x1000
    mov rcx, [rsp + 48]
    add rcx, [rsp + 56]
    cmp rbx, rcx
    jbe .endOk
    mov rbx, rcx
.endOk:
    cmp rbx, r15
    jbe .zeroSkip
    mov rcx, rbx
    sub rcx, r15
    mov rsi, r15
    sub rsi, [rsp + 48]
    add rsi, [rsp + 72]
    add rsi, [rsp + 16]
    mov rdi, r15
    sub rdi, r14
    add rdi, [rsp + 104]
    cld
    rep movsb
.zeroSkip:
    mov r8, [rsp + 80]
    xor r9d, r9d
    test r8, 2
    jz .noWrite
    mov r9d, 2
.noWrite:
    test r8, 1
    jnz .exec
    or r9, [rel pagingNxFlag]
.exec:
    mov rdi, [rsp + 0]
    mov esi, [rsp + 8]
    mov rdx, [rsp + 88]
    mov rcx, [rsp + 104]
    mov r8, r9
    call userMapPage
    test eax, eax
    jnz .fail
    add qword [rsp + 88], 0x1000
    jmp .pageLoop
.nextPh:
    add r12, [rsp + 40]
    dec qword [rsp + 32]
    jmp .phLoop
.loaded:
    mov rax, [rsp + 112]
    jmp .out
.fail:
    xor eax, eax
.out:
    add rsp, 120
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbp
    pop rbx
    ret

; userPrepare() -> eax = 0 ok, -1 fail. Builds the demo address space, loads
; the ELF program and maps the user stack page.
userPrepare:
    push rbx
    push r12
    push r13
    call pipeInit
    call userSpaceCreate
    test rax, rax
    jz .fail
    mov r12, rax
    mov rdi, r12
    movzx esi, byte [rel pagingLevel]
    lea rdx, [rel userDemoElf]
    call userLoadElf
    test rax, rax
    jz .fail
    mov [rel userDemoEntry], rax

    call pmmAllocPage
    test rax, rax
    jz .fail
    mov r13, rax
    mov rdi, r12
    movzx esi, byte [rel pagingLevel]
    mov rdx, USER_BASE + USER_STACK_OFFSET
    mov rcx, r13
    mov r8d, 2
    or r8, [rel pagingNxFlag]
    call userMapPage
    test eax, eax
    jnz .fail

    mov rax, USER_BASE + USER_STACK_OFFSET + USER_STACK_SIZE
    mov [rel userDemoStack], rax
    xor eax, eax
    jmp .out
.fail:
    mov eax, -1
.out:
    pop r13
    pop r12
    pop rbx
    ret

; userFreeTree(rdi = table physical page, esi = level) frees the page table
; tree at this level and the table page itself. Level 1 is a page table,
; level 2 a page directory, level 3 a PDPT and level 4 a PML4.
userFreeTree:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13d, esi
    xor r14d, r14d
    mov r15, 0x000FFFFFFFFFF000
.entryLoop:
    cmp r14d, 512
    jae .freeTable
    mov rax, [r12 + r14 * 8]
    test al, 1
    jz .next
    mov rbx, rax
    and rbx, r15
    cmp r13d, 1
    je .freePage
    mov rdi, rbx
    lea esi, [r13d - 1]
    call userFreeTree
    jmp .next
.freePage:
    mov rdi, rbx
    call pmmFreePage
.next:
    inc r14d
    jmp .entryLoop
.freeTable:
    mov rdi, r12
    call pmmFreePage
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; userSpaceDestroy(rdi = root, esi = root level): frees the user page tables,
; every mapped user page and the root page. Kernel mappings stay untouched.
userSpaceDestroy:
    push rbx
    push r12
    push r13
    mov r12, rdi
    mov r13d, esi
    cmp r13d, 5
    jne .four
    mov rax, [r12]
    test al, 1
    jz .freeRoot
    mov rcx, 0x000FFFFFFFFFF000
    mov rbx, rax
    and rbx, rcx
    mov rax, [rbx + 8]
    test al, 1
    jz .freePml4
    mov rdi, rax
    and rdi, rcx
    mov esi, 3
    call userFreeTree
.freePml4:
    mov rdi, rbx
    call pmmFreePage
    mov qword [r12], 0
    jmp .freeRoot
.four:
    mov rax, [r12 + 8]
    test al, 1
    jz .freeRoot
    mov rcx, 0x000FFFFFFFFFF000
    mov rdi, rax
    and rdi, rcx
    mov esi, 3
    call userFreeTree
    mov qword [r12 + 8], 0
.freeRoot:
    mov rdi, r12
    call pmmFreePage
    pop r13
    pop r12
    pop rbx
    ret

; userValidateRange(rdi = user address, rsi = length) -> eax = 1 when the
; range is inside the user region.
userValidateRange:
    mov rax, USER_BASE
    cmp rdi, rax
    jb .bad
    mov rcx, rdi
    add rcx, rsi
    jc .bad
    lea rdx, [rax + USER_REGION_SIZE]
    cmp rcx, rdx
    ja .bad
    mov eax, 1
    ret
.bad:
    xor eax, eax
    ret

; userCopyFromUser(rdi = kernel destination, rsi = user source, rdx = length)
; -> eax = 0 ok, -1 on a bad range or an unmapped user page. Copies through
; the page tables page by page, so an unmapped page never faults the kernel.
userCopyFromUser:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r12, rdi
    mov r13, rsi
    mov r14, rdx
    mov rdi, r13
    mov rsi, r14
    call userValidateRange
    test eax, eax
    jz .fail
.copyLoop:
    test r14, r14
    jz .ok
    mov rdi, [rel userRoot]
    movzx esi, byte [rel pagingLevel]
    mov rdx, r13
    call userTranslate
    test rax, rax
    jz .fail
    mov r15, rax
    mov rax, r13
    and eax, 0xFFF
    mov rcx, 0x1000
    sub rcx, rax
    cmp rcx, r14
    jbe .chunkOk
    mov rcx, r14
.chunkOk:
    mov rbx, rcx
    mov rdi, r12
    mov rsi, r15
    mov rcx, rbx
    cld
    rep movsb
    add r12, rbx
    add r13, rbx
    sub r14, rbx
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

; userCopyToUser(rdi = user destination, rsi = kernel source, rdx = length)
; -> eax = 0 ok, -1 on a bad range or an unmapped user page.
userCopyToUser:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov r13, rdi
    mov r12, rsi
    mov r14, rdx
    mov rdi, r13
    mov rsi, r14
    call userValidateRange
    test eax, eax
    jz .fail
.copyLoop:
    test r14, r14
    jz .ok
    mov rdi, [rel userRoot]
    movzx esi, byte [rel pagingLevel]
    mov rdx, r13
    call userTranslate
    test rax, rax
    jz .fail
    mov r15, rax
    mov rax, r13
    and eax, 0xFFF
    mov rcx, 0x1000
    sub rcx, rax
    cmp rcx, r14
    jbe .chunkOk
    mov rcx, r14
.chunkOk:
    mov rbx, rcx
    mov rdi, r15
    mov rsi, r12
    mov rcx, rbx
    cld
    rep movsb
    add r12, rbx
    add r13, rbx
    sub r14, rbx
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

; userTranslate(rdi = root, esi = root level, rdx = va) -> rax = phys or 0.
userTranslate:
    mov r8, rdi
    mov r9d, esi
.loop:
    lea ecx, [r9 - 1]
    imul ecx, ecx, 9
    add ecx, 12
    mov rax, rdx
    shr rax, cl
    and eax, 511
    mov r10, [r8 + rax * 8]
    test r10b, 1
    jz .none
    cmp r9d, 1
    je .leaf
    cmp r9d, 2
    jne .down
    test r10, 0x80
    jz .down
    mov r11, 0x000FFFFFFFE00000
    mov rax, r10
    and rax, r11
    mov rcx, rdx
    and ecx, 0x1FFFFF
    add rax, rcx
    ret
.leaf:
    mov r11, 0x000FFFFFFFFFF000
    mov rax, r10
    and rax, r11
    mov rcx, rdx
    and ecx, 0xFFF
    add rax, rcx
    ret
.down:
    mov r11, 0x000FFFFFFFFFF000
    mov r8, r10
    and r8, r11
    dec r9d
    jmp .loop
.none:
    xor eax, eax
    ret

; userRunDemo() -> eax = exit status of the demo, or -1 if the thread
; could not be created. Blocks the calling thread until the demo exits.
userRunDemo:
    push rbx
    mov dword [rel userTestStatus], -1
    lea rdi, [rel strDemo]
    lea rsi, [rel userThreadEntry]
    xor edx, edx
    mov ecx, THREAD_POLICY_NORMAL
    mov r8d, NORMAL_PRIORITY_DEFAULT
    xor r9d, r9d
    call threadCreate
    test eax, eax
    js .fail
.wait:
    cmp dword [rel userTestStatus], -1
    jne .done
    mov edi, 1
    call threadSleep
    jmp .wait
.done:
    mov eax, [rel userTestStatus]
    pop rbx
    ret
.fail:
    mov eax, -1
    pop rbx
    ret

; First code of the demo thread. Switches to the user page root and drops to
; ring 3 with a fresh iret frame. Old kernel frames above the TSS RSP0 are
; overwritten by the first system call or interrupt.
userThreadEntry:
    cli
    mov rax, [rel currentThread]
    mov rcx, [rel userRoot]
    mov [rax + THREAD_CR3], rcx
    mov cr3, rcx
    mov eax, [rax + THREAD_TID]
    mov [rel userTestPid], eax
    push qword 0x23
    push qword [rel userDemoStack]
    push qword 0x202
    push qword 0x1B
    push qword [rel userDemoEntry]
    iretq
