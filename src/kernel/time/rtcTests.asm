; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; RTC self test: field ranges, a sane epoch time and monotonic reads.

global runRtcTests

extern testPass
extern testFail
extern rtcReadTime
extern rtcUnixTime
extern rtcSecond
extern rtcMinute
extern rtcHour
extern rtcDay
extern rtcMonth
extern rtcYear

section .rodata
nameRtc: db "rtc clock", 0
reasonRtc: db "rtc read failed, fields out of range or time not monotonic", 0

section .text
runRtcTests:
    push rbx
    push r12
    push r13
    call rtcReadTime
    test eax, eax
    jnz .fail
    mov eax, [rel rtcYear]
    cmp eax, 2020
    jb .fail
    cmp eax, 2100
    ja .fail
    mov eax, [rel rtcMonth]
    cmp eax, 1
    jb .fail
    cmp eax, 12
    ja .fail
    mov eax, [rel rtcDay]
    cmp eax, 1
    jb .fail
    cmp eax, 31
    ja .fail
    mov eax, [rel rtcHour]
    cmp eax, 23
    ja .fail
    mov eax, [rel rtcMinute]
    cmp eax, 59
    ja .fail
    mov eax, [rel rtcSecond]
    cmp eax, 59
    ja .fail
    call rtcUnixTime
    mov rbx, rax
    mov rcx, 1700000000
    cmp rbx, rcx
    jb .fail
    mov rcx, 4102444800
    cmp rbx, rcx
    jae .fail
    call rtcUnixTime
    mov r12, rax
    cmp r12, rbx
    jb .fail
    sub r12, rbx
    cmp r12, 5
    ja .fail
    lea rdi, [rel nameRtc]
    call testPass
    jmp .out
.fail:
    lea rdi, [rel nameRtc]
    lea rsi, [rel reasonRtc]
    call testFail
.out:
    pop r13
    pop r12
    pop rbx
    ret
