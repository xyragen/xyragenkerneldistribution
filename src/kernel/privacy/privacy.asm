; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Hardware privacy policy engine. Every query for an identifier class is
; checked against subject rules, per class capability bits and a default
; deny policy for non kernel subjects. Every decision is recorded in a
; fixed size audit ring.

%include "privacy.inc"

global privacyInit
global privacyCheck
global privacyAddRule
global privacyRemoveRule
global privacyRules
global privacyAuditLog
global privacyAuditIndex
global privacyAuditTotal
global privacyAllowedCount
global privacyDeniedCount

section .bss
alignb 16
privacyRules: resb PRIV_MAX_RULES * PRIV_RULE_SIZE
privacyAuditLog: resb PRIV_AUDIT_SLOTS * PRIV_AUDIT_ENTRY
privacyAuditIndex: resd 1
privacyAuditTotal: resd 1
privacyAllowedCount: resq 1
privacyDeniedCount: resq 1

section .text

; privacyInit(): clears rules, audit ring and counters.
privacyInit:
    push rdi
    push rcx
    push rax
    lea rdi, [rel privacyRules]
    xor eax, eax
    mov ecx, (PRIV_MAX_RULES * PRIV_RULE_SIZE) / 8
    rep stosq
    lea rdi, [rel privacyAuditLog]
    mov ecx, (PRIV_AUDIT_SLOTS * PRIV_AUDIT_ENTRY) / 8
    rep stosq
    mov dword [rel privacyAuditIndex], 0
    mov dword [rel privacyAuditTotal], 0
    mov qword [rel privacyAllowedCount], 0
    mov qword [rel privacyDeniedCount], 0
    pop rax
    pop rcx
    pop rdi
    ret

; privacyCheck(edi = class, esi = subject, edx = capability mask)
; Returns eax = 1 when allowed, 0 when denied. Subject 0 is the kernel and
; is allowed for every valid class. Explicit deny rules win over allow rules
; and capabilities. A valid class otherwise needs its capability bit.
privacyCheck:
    push rbx
    push r12
    push r13
    mov ebx, edi
    mov r12d, esi
    mov r13d, edx
    xor r9d, r9d
    cmp ebx, 1
    jb .deny
    cmp ebx, PRIV_CLASS_MAX
    ja .deny
    lea r8, [rel privacyRules]
    xor ecx, ecx
.ruleLoop:
    cmp ecx, PRIV_MAX_RULES
    jae .rulesDone
    cmp dword [r8 + PRIV_RULE_ACTIVE], 0
    je .nextRule
    cmp dword [r8 + PRIV_RULE_CLASS], ebx
    jne .nextRule
    cmp dword [r8 + PRIV_RULE_SUBJECT], r12d
    jne .nextRule
    cmp dword [r8 + PRIV_RULE_ACTION], PRIV_ACTION_DENY
    je .deny
    mov r9d, 1
.nextRule:
    add r8, PRIV_RULE_SIZE
    inc ecx
    jmp .ruleLoop
.rulesDone:
    test r9d, r9d
    jnz .allow
    test r12d, r12d
    jz .allow
    mov ecx, ebx
    dec ecx
    mov eax, 1
    shl eax, cl
    test r13d, eax
    jnz .allow
.deny:
    xor eax, eax
    jmp .record
.allow:
    mov eax, 1
.record:
    call recordAudit
    pop r13
    pop r12
    pop rbx
    ret

; recordAudit(ebx = class, r12d = subject, eax = decision). Keeps eax.
recordAudit:
    push rcx
    push rdx
    push rdi
    mov ecx, [rel privacyAuditIndex]
    mov edx, ecx
    shl rdx, 4
    lea rdi, [rel privacyAuditLog]
    add rdi, rdx
    mov [rdi + PRIV_AUDIT_CLASS], ebx
    mov [rdi + PRIV_AUDIT_SUBJECT], r12d
    mov [rdi + PRIV_AUDIT_DECISION], eax
    mov edx, [rel privacyAuditTotal]
    mov [rdi + PRIV_AUDIT_SEQ], edx
    inc dword [rel privacyAuditTotal]
    inc ecx
    and ecx, PRIV_AUDIT_SLOTS - 1
    mov [rel privacyAuditIndex], ecx
    test eax, eax
    jz .denyStat
    inc qword [rel privacyAllowedCount]
    jmp .done
.denyStat:
    inc qword [rel privacyDeniedCount]
.done:
    pop rdi
    pop rdx
    pop rcx
    ret

; privacyAddRule(edi = class, esi = subject, edx = action)
; Adds a rule or updates an existing rule for the same class and subject.
; Returns 0 on success, -1 for a bad class/action or a full table.
privacyAddRule:
    cmp edi, 1
    jb .bad
    cmp edi, PRIV_CLASS_MAX
    ja .bad
    cmp edx, PRIV_ACTION_ALLOW
    je .valid
    cmp edx, PRIV_ACTION_DENY
    jne .bad
.valid:
    lea r8, [rel privacyRules]
    xor r10d, r10d
    xor ecx, ecx
.scan:
    cmp ecx, PRIV_MAX_RULES
    jae .noMatch
    cmp dword [r8 + PRIV_RULE_ACTIVE], 0
    jne .active
    test r10d, r10d
    jnz .next
    mov r10, r8
    jmp .next
.active:
    cmp dword [r8 + PRIV_RULE_CLASS], edi
    jne .next
    cmp dword [r8 + PRIV_RULE_SUBJECT], esi
    jne .next
    mov [r8 + PRIV_RULE_ACTION], edx
    xor eax, eax
    ret
.next:
    add r8, PRIV_RULE_SIZE
    inc ecx
    jmp .scan
.noMatch:
    test r10d, r10d
    jz .bad
    mov [r10 + PRIV_RULE_CLASS], edi
    mov [r10 + PRIV_RULE_SUBJECT], esi
    mov [r10 + PRIV_RULE_ACTION], edx
    mov dword [r10 + PRIV_RULE_ACTIVE], 1
    xor eax, eax
    ret
.bad:
    mov eax, -1
    ret

; privacyRemoveRule(edi = class, esi = subject). Returns 0 if removed, -1 if not found.
privacyRemoveRule:
    lea r8, [rel privacyRules]
    xor ecx, ecx
.scan:
    cmp ecx, PRIV_MAX_RULES
    jae .missing
    cmp dword [r8 + PRIV_RULE_ACTIVE], 0
    je .next
    cmp dword [r8 + PRIV_RULE_CLASS], edi
    jne .next
    cmp dword [r8 + PRIV_RULE_SUBJECT], esi
    jne .next
    mov dword [r8 + PRIV_RULE_ACTIVE], 0
    mov dword [r8 + PRIV_RULE_ACTION], PRIV_ACTION_ALLOW
    xor eax, eax
    ret
.next:
    add r8, PRIV_RULE_SIZE
    inc ecx
    jmp .scan
.missing:
    mov eax, -1
    ret
