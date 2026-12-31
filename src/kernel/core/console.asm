; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Early console: COM1 serial and VGA text mode.

global consoleInit
global consolePutChar
global kprint
global kprintHex
global kprintDec

%include "config.inc"

%define COM1 0x3F8
%define VGA_MEM 0xB8000
%define VGA_COLS 80
%define VGA_ROWS 25

section .bss
%if CONFIG_VGA_TEXT
vgaCursor: resd 1
%endif

section .rodata
hexDigits: db "0123456789ABCDEF"

section .text

consoleInit:
%if CONFIG_SERIAL_16550
    ; 115200 8N1, FIFO enabled, no interrupts.
    mov dx, COM1 + 1
    xor al, al
    out dx, al
    mov dx, COM1 + 3
    mov al, 0x80
    out dx, al
    mov dx, COM1 + 0
    mov al, 1
    out dx, al
    mov dx, COM1 + 1
    xor al, al
    out dx, al
    mov dx, COM1 + 3
    mov al, 0x03
    out dx, al
    mov dx, COM1 + 2
    mov al, 0xC7
    out dx, al
    mov dx, COM1 + 4
    mov al, 0x0B
    out dx, al
%endif
%if CONFIG_VGA_TEXT
    mov dword [rel vgaCursor], 0
%endif
    ret

; consolePutChar(dil = character). Sends to serial and VGA text.
consolePutChar:
%if CONFIG_SERIAL_16550 || CONFIG_VGA_TEXT
    push rbx
    mov bl, dil
%if CONFIG_SERIAL_16550
    cmp bl, 10
    jne .serialSend
    mov al, 13
    call serialRaw
.serialSend:
    mov al, bl
    call serialRaw
%endif
%if CONFIG_VGA_TEXT
    mov al, bl
    call vgaPut
%endif
    pop rbx
%endif
    ret

%if CONFIG_SERIAL_16550
serialRaw:
    push rax
    push rdx
    mov dx, COM1 + 5
.wait:
    in al, dx
    test al, 0x20
    jz .wait
    pop rdx
    pop rax
    mov dx, COM1
    out dx, al
    ret
%endif

%if CONFIG_VGA_TEXT
; vgaPut(al = character), handles newline, carriage return and scrolling.
vgaPut:
    push rbx
    push rcx
    push rdx
    push rsi
    push rdi
    movzx ebx, al
    mov ecx, [rel vgaCursor]
    cmp bl, 10
    je .newline
    cmp bl, 13
    je .cr
    cmp ecx, VGA_COLS * VGA_ROWS
    jb .store
    call vgaScroll
    mov ecx, VGA_COLS * (VGA_ROWS - 1)
.store:
    mov edi, ecx
    shl edi, 1
    add edi, VGA_MEM
    mov eax, 0x07
    shl eax, 8
    or eax, ebx
    mov [edi], ax
    inc ecx
    mov [rel vgaCursor], ecx
    jmp .done
.newline:
    mov eax, ecx
    xor edx, edx
    mov esi, VGA_COLS
    div esi
    inc eax
    imul eax, eax, VGA_COLS
    cmp eax, VGA_COLS * VGA_ROWS
    jb .setCursor
    mov dword [rel vgaCursor], VGA_COLS * (VGA_ROWS - 1)
    call vgaScroll
    jmp .done
.cr:
    mov eax, ecx
    xor edx, edx
    mov esi, VGA_COLS
    div esi
    imul eax, eax, VGA_COLS
.setCursor:
    mov [rel vgaCursor], eax
.done:
    pop rdi
    pop rsi
    pop rdx
    pop rcx
    pop rbx
    ret

vgaScroll:
    push rdi
    push rsi
    push rcx
    push rax
    cld
    mov esi, VGA_MEM + VGA_COLS * 2
    mov edi, VGA_MEM
    mov ecx, VGA_COLS * (VGA_ROWS - 1) / 2
    rep movsd
    mov edi, VGA_MEM + VGA_COLS * (VGA_ROWS - 1) * 2
    mov ecx, VGA_COLS / 2
    mov eax, 0x0720
    rep stosd
    pop rax
    pop rcx
    pop rsi
    pop rdi
    ret
%endif

; kprint(rdi = zero terminated string)
kprint:
    push rbx
    mov rbx, rdi
.loop:
    movzx edi, byte [rbx]
    test dil, dil
    jz .done
    call consolePutChar
    inc rbx
    jmp .loop
.done:
    pop rbx
    ret

; kprintHex(rdi = value), prints 0x and 16 hex digits.
kprintHex:
    push rbx
    push rcx
    mov rbx, rdi
    mov edi, '0'
    call consolePutChar
    mov edi, 'x'
    call consolePutChar
    mov ecx, 16
.digit:
    rol rbx, 4
    mov eax, ebx
    and eax, 0x0F
    lea rdi, [rel hexDigits]
    mov dil, [rdi + rax]
    call consolePutChar
    dec ecx
    jnz .digit
    pop rcx
    pop rbx
    ret

; kprintDec(rdi = unsigned value)
kprintDec:
    sub rsp, 40
    mov rax, rdi
    lea rsi, [rsp + 32]
    mov byte [rsi], 0
    mov ecx, 10
    test rax, rax
    jnz .loop
    dec rsi
    mov byte [rsi], '0'
    jmp .print
.loop:
    xor edx, edx
    div rcx
    add dl, '0'
    dec rsi
    mov [rsi], dl
    test rax, rax
    jnz .loop
.print:
    mov rdi, rsi
    call kprint
    add rsp, 40
    ret
