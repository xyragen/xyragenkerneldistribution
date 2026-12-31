; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Privacy policy engine constants: identifier classes, capabilities,
; rule layout and audit ring layout.

%ifndef PRIVACY_INC
%define PRIVACY_INC

%define PRIV_CLASS_HWID         1
%define PRIV_CLASS_ACPI         2
%define PRIV_CLASS_PCI          3
%define PRIV_CLASS_CPUID        4
%define PRIV_CLASS_MSR          5
%define PRIV_CLASS_SENSOR       6
%define PRIV_CLASS_MAX          6

%define PRIV_CAP_HWID           (1 << 0)
%define PRIV_CAP_ACPI           (1 << 1)
%define PRIV_CAP_PCI            (1 << 2)
%define PRIV_CAP_CPUID          (1 << 3)
%define PRIV_CAP_MSR            (1 << 4)
%define PRIV_CAP_SENSOR         (1 << 5)

%define PRIV_ACTION_ALLOW       0
%define PRIV_ACTION_DENY        1

%define PRIV_MAX_RULES          32
%define PRIV_RULE_SIZE          16
%define PRIV_RULE_CLASS         0
%define PRIV_RULE_SUBJECT       4
%define PRIV_RULE_ACTION        8
%define PRIV_RULE_ACTIVE        12

%define PRIV_AUDIT_SLOTS        32
%define PRIV_AUDIT_ENTRY        16
%define PRIV_AUDIT_CLASS        0
%define PRIV_AUDIT_SUBJECT      4
%define PRIV_AUDIT_DECISION     8
%define PRIV_AUDIT_SEQ          12

%endif
