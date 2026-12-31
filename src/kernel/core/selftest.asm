; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Self test reporting. Tests call testPass(name) or testFail(name, reason).
; testFinish prints the summary and exits QEMU through isa-debug-exit when present.

global testPass
global testFail
global testSummary
global testFinish
global testsPassed
global testsFailed

extern kprint
extern kprintDec
extern consolePutChar

section .bss
testsPassed: resd 1
testsFailed: resd 1

section .rodata
strPass: db "[PASS] ", 0
strFail: db "[FAIL] ", 0
strColon: db ": ", 0
strSummary: db "selftest: ", 0
strPassed: db " passed, ", 0
strFailed: db " failed", 10, 0

section .text

; testPass(rdi = test name)
testPass:
    push rbx
    mov rbx, rdi
    inc dword [rel testsPassed]
    lea rdi, [rel strPass]
    call kprint
    mov rdi, rbx
    call kprint
    mov edi, 10
    call consolePutChar
    pop rbx
    ret

; testFail(rdi = test name, rsi = reason)
testFail:
    push rbx
    push r12
    mov rbx, rdi
    mov r12, rsi
    inc dword [rel testsFailed]
    lea rdi, [rel strFail]
    call kprint
    mov rdi, rbx
    call kprint
    lea rdi, [rel strColon]
    call kprint
    mov rdi, r12
    call kprint
    mov edi, 10
    call consolePutChar
    pop r12
    pop rbx
    ret

; testSummary() returns eax = number of failed tests.
testSummary:
    lea rdi, [rel strSummary]
    call kprint
    mov edi, [rel testsPassed]
    call kprintDec
    lea rdi, [rel strPassed]
    call kprint
    mov edi, [rel testsFailed]
    call kprintDec
    lea rdi, [rel strFailed]
    call kprint
    mov eax, [rel testsFailed]
    ret

; testFinish(): prints the summary and exits QEMU if isa-debug-exit exists.
; Exit status for the test runner: guest 0 -> QEMU exit 1, guest 1 -> exit 3.
testFinish:
    cli
    call testSummary
    test eax, eax
    setnz al
    movzx eax, al
    mov dx, 0x501
    out dx, al
    cli
.halt:
    hlt
    jmp .halt
