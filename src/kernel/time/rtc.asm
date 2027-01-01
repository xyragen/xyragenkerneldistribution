; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; CMOS real time clock. rtcReadTime waits for the update in progress flag
; to clear, reads seconds, minutes, hours, day, month, year and century
; through ports 0x70 and 0x71 with NMI disabled, retries when the seconds
; field changes during the read, converts BCD fields to binary and handles
; the 12 hour mode. rtcUnixTime returns seconds since 1970-01-01.

global rtcReadTime
global rtcUnixTime
global rtcSecond
global rtcMinute
global rtcHour
global rtcDay
global rtcMonth
global rtcYear

section .bss
alignb 4
rtcSecond: resd 1
rtcMinute: resd 1
rtcHour: resd 1
rtcDay: resd 1
rtcMonth: resd 1
rtcYear: resd 1

section .rodata
rtcMonthDays: db 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31

section .text

; cmosRead(edi = register) -> eax = byte value. NMI stays disabled.
cmosRead:
    mov ecx, edi
    or ecx, 0x80
    mov al, cl
    out 0x70, al
    in al, 0x71
    movzx eax, al
    ret

; bcdToBin(edi = packed BCD) -> eax = binary value.
bcdToBin:
    mov eax, edi
    mov ecx, eax
    and eax, 0x0F
    shr ecx, 4
    imul ecx, ecx, 10
    add eax, ecx
    ret

; rtcReadTime() -> eax = 0. Fills rtcSecond, rtcMinute, rtcHour, rtcDay,
; rtcMonth and rtcYear from the CMOS clock.
rtcReadTime:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 32
    mov r12d, 4
.attempt:
    mov ecx, 200000
.wait:
    mov edi, 0x0A
    call cmosRead
    test al, 0x80
    jz .read
    dec ecx
    jnz .wait
.read:
    mov edi, 0x00
    call cmosRead
    mov r13d, eax
    mov edi, 0x02
    call cmosRead
    mov r14d, eax
    mov edi, 0x04
    call cmosRead
    mov r15d, eax
    mov edi, 0x07
    call cmosRead
    mov [rsp], eax
    mov edi, 0x08
    call cmosRead
    mov [rsp + 4], eax
    mov edi, 0x09
    call cmosRead
    mov [rsp + 8], eax
    mov edi, 0x32
    call cmosRead
    mov [rsp + 12], eax
    mov edi, 0x0B
    call cmosRead
    mov [rsp + 16], eax
    mov edi, 0x00
    call cmosRead
    cmp eax, r13d
    je .stable
    dec r12d
    jnz .attempt
.stable:
    xor r12d, r12d
    test r15d, 0x80
    jz .noPm
    mov r12d, 1
    and r15d, 0x7F
.noPm:
    test byte [rsp + 16], 0x04
    jnz .binMode
    mov edi, r13d
    call bcdToBin
    mov r13d, eax
    mov edi, r14d
    call bcdToBin
    mov r14d, eax
    mov edi, r15d
    call bcdToBin
    mov r15d, eax
    mov edi, [rsp]
    call bcdToBin
    mov [rsp], eax
    mov edi, [rsp + 4]
    call bcdToBin
    mov [rsp + 4], eax
    mov edi, [rsp + 8]
    call bcdToBin
    mov [rsp + 8], eax
    mov edi, [rsp + 12]
    call bcdToBin
    mov [rsp + 12], eax
.binMode:
    test byte [rsp + 16], 0x02
    jnz .h24
    test r12d, r12d
    jz .am
    cmp r15d, 12
    je .h24
    add r15d, 12
    jmp .h24
.am:
    cmp r15d, 12
    jne .h24
    xor r15d, r15d
.h24:
    mov eax, [rsp + 12]
    cmp eax, 19
    jb .centDefault
    cmp eax, 30
    jbe .centOk
.centDefault:
    mov eax, 20
.centOk:
    imul eax, eax, 100
    add eax, [rsp + 8]
    mov [rel rtcYear], eax
    mov [rel rtcSecond], r13d
    mov [rel rtcMinute], r14d
    mov [rel rtcHour], r15d
    mov eax, [rsp]
    mov [rel rtcDay], eax
    mov eax, [rsp + 4]
    mov [rel rtcMonth], eax
    xor eax, eax
    add rsp, 32
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; rtcUnixTime() -> rax = seconds since 1970-01-01 00:00:00 UTC.
rtcUnixTime:
    push r12
    push r13
    sub rsp, 8
    call rtcReadTime
    mov r8d, [rel rtcYear]
    xor r12d, r12d
    test r8d, 3
    jnz .curLeapDone
    mov r12d, 1
    mov eax, r8d
    xor edx, edx
    mov ecx, 100
    div ecx
    test edx, edx
    jnz .curLeapDone
    mov eax, r8d
    xor edx, edx
    mov ecx, 400
    div ecx
    test edx, edx
    jz .curLeapDone
    xor r12d, r12d
.curLeapDone:
    xor r13, r13
    mov ecx, 1970
.yearLoop:
    cmp ecx, r8d
    jae .yearsDone
    mov eax, 365
    test ecx, 3
    jnz .notLeap
    mov eax, ecx
    xor edx, edx
    mov esi, 100
    div esi
    test edx, edx
    jnz .leap
    mov eax, ecx
    xor edx, edx
    mov esi, 400
    div esi
    test edx, edx
    jnz .notLeap
.leap:
    mov eax, 366
.notLeap:
    add r13, rax
    inc ecx
    jmp .yearLoop
.yearsDone:
    mov r9d, [rel rtcMonth]
    mov ecx, 1
.monthLoop:
    cmp ecx, r9d
    jae .monthsDone
    lea rsi, [rel rtcMonthDays]
    movzx eax, byte [rsi + rcx - 1]
    cmp ecx, 2
    jne .monthAdd
    add eax, r12d
.monthAdd:
    add r13, rax
    inc ecx
    jmp .monthLoop
.monthsDone:
    mov eax, [rel rtcDay]
    dec eax
    add r13, rax
    mov rax, r13
    mov rcx, 86400
    imul rax, rcx
    mov ecx, [rel rtcHour]
    imul ecx, ecx, 3600
    add rax, rcx
    mov ecx, [rel rtcMinute]
    imul ecx, ecx, 60
    add rax, rcx
    mov ecx, [rel rtcSecond]
    add rax, rcx
    add rsp, 8
    pop r13
    pop r12
    ret
