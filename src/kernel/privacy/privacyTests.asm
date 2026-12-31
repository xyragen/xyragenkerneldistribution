; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Self tests for the privacy policy engine.

%include "privacy.inc"

global runPrivacyTests

extern privacyInit
extern privacyCheck
extern privacyAddRule
extern privacyRemoveRule
extern privacyAuditLog
extern privacyAuditIndex
extern privacyAuditTotal
extern privacyAllowedCount
extern privacyDeniedCount
extern testPass
extern testFail

section .rodata
tDefault: db "privacy default deny", 0
tRules: db "privacy rule priority", 0
tLimit: db "privacy rule table", 0
tAudit: db "privacy audit ring", 0
rDefault: db "policy decision mismatch", 0
rRules: db "rule add or remove mismatch", 0
rLimit: db "rule table limit mismatch", 0
rAudit: db "audit record mismatch", 0

section .text

runPrivacyTests:
    push rbx
    push r12
    call privacyInit

    ; Default deny for a normal subject, capability allow, kernel allow.
    mov edi, PRIV_CLASS_HWID
    mov esi, 7
    xor edx, edx
    call privacyCheck
    test eax, eax
    jnz .defaultFail
    mov edi, PRIV_CLASS_HWID
    mov esi, 7
    mov edx, PRIV_CAP_HWID
    call privacyCheck
    test eax, eax
    jz .defaultFail
    mov edi, PRIV_CLASS_SENSOR
    xor esi, esi
    xor edx, edx
    call privacyCheck
    test eax, eax
    jz .defaultFail
    lea rdi, [rel tDefault]
    call testPass
    jmp .ruleTest
.defaultFail:
    lea rdi, [rel tDefault]
    lea rsi, [rel rDefault]
    call testFail

.ruleTest:
    call privacyInit
    mov edi, PRIV_CLASS_HWID
    mov esi, 7
    mov edx, PRIV_ACTION_ALLOW
    call privacyAddRule
    test eax, eax
    jnz .ruleFail
    mov edi, PRIV_CLASS_HWID
    mov esi, 7
    xor edx, edx
    call privacyCheck
    test eax, eax
    jz .ruleFail
    mov edi, PRIV_CLASS_HWID
    mov esi, 8
    xor edx, edx
    call privacyCheck
    test eax, eax
    jnz .ruleFail
    mov edi, PRIV_CLASS_HWID
    mov esi, 7
    mov edx, PRIV_ACTION_DENY
    call privacyAddRule
    test eax, eax
    jnz .ruleFail
    mov edi, PRIV_CLASS_HWID
    mov esi, 7
    mov edx, PRIV_CAP_HWID
    call privacyCheck
    test eax, eax
    jnz .ruleFail
    mov edi, PRIV_CLASS_HWID
    mov esi, 7
    call privacyRemoveRule
    test eax, eax
    jnz .ruleFail
    mov edi, PRIV_CLASS_HWID
    mov esi, 7
    mov edx, PRIV_CAP_HWID
    call privacyCheck
    test eax, eax
    jz .ruleFail
    mov edi, PRIV_CLASS_HWID
    mov esi, 7
    call privacyRemoveRule
    cmp eax, -1
    jne .ruleFail
    lea rdi, [rel tRules]
    call testPass
    jmp .limitTest
.ruleFail:
    lea rdi, [rel tRules]
    lea rsi, [rel rRules]
    call testFail

.limitTest:
    call privacyInit
    xor ebx, ebx
.limitLoop:
    cmp ebx, PRIV_MAX_RULES
    jae .limitFull
    mov edi, PRIV_CLASS_PCI
    mov esi, ebx
    mov edx, PRIV_ACTION_ALLOW
    call privacyAddRule
    test eax, eax
    jnz .limitFail
    inc ebx
    jmp .limitLoop
.limitFull:
    mov edi, PRIV_CLASS_PCI
    mov esi, PRIV_MAX_RULES
    mov edx, PRIV_ACTION_ALLOW
    call privacyAddRule
    cmp eax, -1
    jne .limitFail
    xor edi, edi
    mov esi, 1
    mov edx, PRIV_ACTION_ALLOW
    call privacyAddRule
    cmp eax, -1
    jne .limitFail
    mov edi, PRIV_CLASS_PCI
    mov esi, 1
    mov edx, 7
    call privacyAddRule
    cmp eax, -1
    jne .limitFail
    lea rdi, [rel tLimit]
    call testPass
    jmp .auditTest
.limitFail:
    lea rdi, [rel tLimit]
    lea rsi, [rel rLimit]
    call testFail

.auditTest:
    call privacyInit
    mov edi, PRIV_CLASS_HWID
    mov esi, 9
    xor edx, edx
    call privacyCheck
    mov edi, PRIV_CLASS_HWID
    mov esi, 9
    mov edx, PRIV_CAP_HWID
    call privacyCheck
    mov edi, PRIV_CLASS_ACPI
    xor esi, esi
    xor edx, edx
    call privacyCheck
    cmp dword [rel privacyAuditTotal], 3
    jne .auditFail
    cmp qword [rel privacyDeniedCount], 1
    jne .auditFail
    cmp qword [rel privacyAllowedCount], 2
    jne .auditFail
    lea r8, [rel privacyAuditLog]
    cmp dword [r8 + PRIV_AUDIT_CLASS], PRIV_CLASS_HWID
    jne .auditFail
    cmp dword [r8 + PRIV_AUDIT_SUBJECT], 9
    jne .auditFail
    cmp dword [r8 + PRIV_AUDIT_DECISION], 0
    jne .auditFail
    cmp dword [r8 + PRIV_AUDIT_SEQ], 0
    jne .auditFail
    cmp dword [r8 + 2 * PRIV_AUDIT_ENTRY + PRIV_AUDIT_CLASS], PRIV_CLASS_ACPI
    jne .auditFail
    cmp dword [r8 + 2 * PRIV_AUDIT_ENTRY + PRIV_AUDIT_SUBJECT], 0
    jne .auditFail
    cmp dword [r8 + 2 * PRIV_AUDIT_ENTRY + PRIV_AUDIT_DECISION], 1
    jne .auditFail
    cmp dword [r8 + 2 * PRIV_AUDIT_ENTRY + PRIV_AUDIT_SEQ], 2
    jne .auditFail
    mov ebx, PRIV_AUDIT_SLOTS
.wrapLoop:
    mov edi, PRIV_CLASS_MSR
    xor esi, esi
    xor edx, edx
    call privacyCheck
    dec ebx
    jnz .wrapLoop
    cmp dword [rel privacyAuditTotal], 3 + PRIV_AUDIT_SLOTS
    jne .auditFail
    cmp dword [rel privacyAuditIndex], 3
    jne .auditFail
    lea rdi, [rel tAudit]
    call testPass
    jmp .done
.auditFail:
    lea rdi, [rel tAudit]
    lea rsi, [rel rAudit]
    call testFail

.done:
    pop r12
    pop rbx
    ret
