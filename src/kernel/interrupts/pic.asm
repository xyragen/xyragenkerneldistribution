; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; 8259 PIC driver: remap to vectors 32..47, mask control and EOI.

global picRemap
global picMask
global picUnmask
global picSendEoi

section .text

picRemap:
    ; ICW1: edge triggered, cascade, ICW4 needed.
    mov al, 0x11
    out 0x20, al
    out 0xA0, al
    ; ICW2: vector offsets 32 and 40.
    mov al, 0x20
    out 0x21, al
    mov al, 0x28
    out 0xA1, al
    ; ICW3: slave on IRQ2, slave identity 2.
    mov al, 0x04
    out 0x21, al
    mov al, 0x02
    out 0xA1, al
    ; ICW4: 8086 mode.
    mov al, 0x01
    out 0x21, al
    out 0xA1, al
    ; Mask everything.
    mov al, 0xFF
    out 0x21, al
    out 0xA1, al
    ret

; picMask(edi = irq 0..15)
picMask:
    mov ecx, edi
    cmp ecx, 8
    jb .master
    sub ecx, 8
    in al, 0xA1
    mov edx, 1
    shl edx, cl
    or eax, edx
    out 0xA1, al
    ret
.master:
    in al, 0x21
    mov edx, 1
    shl edx, cl
    or eax, edx
    out 0x21, al
    ret

; picUnmask(edi = irq 0..15)
picUnmask:
    mov ecx, edi
    cmp ecx, 8
    jb .master
    sub ecx, 8
    in al, 0xA1
    mov edx, 1
    shl edx, cl
    not edx
    and eax, edx
    out 0xA1, al
    ; Unmask the cascade line on the master.
    in al, 0x21
    and al, 0xFB
    out 0x21, al
    ret
.master:
    in al, 0x21
    mov edx, 1
    shl edx, cl
    not edx
    and eax, edx
    out 0x21, al
    ret

; picSendEoi(edi = irq 0..15)
picSendEoi:
    cmp edi, 8
    jb .master
    mov al, 0x20
    out 0xA0, al
.master:
    mov al, 0x20
    out 0x20, al
    ret
