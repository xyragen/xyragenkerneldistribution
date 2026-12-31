; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Thread, scheduler and mutex structure layouts.

%ifndef SCHEDULER_INC
%define SCHEDULER_INC

%include "config.inc"

%define MAX_THREADS             64
%define THREAD_STACK_SIZE       16384
%define NORMAL_PRIORITY_MIN     8
%define NORMAL_PRIORITY_MAX     23
%define NORMAL_PRIORITY_DEFAULT 15
%define IDLE_PRIORITY           31

%define THREAD_POLICY_NORMAL    0
%define THREAD_POLICY_FIFO      1
%define THREAD_POLICY_RR        2
%define THREAD_POLICY_DEADLINE  3
%define THREAD_POLICY_IDLE      4

%define THREAD_STATE_FREE       0
%define THREAD_STATE_READY      1
%define THREAD_STATE_RUNNING    2
%define THREAD_STATE_BLOCKED    3
%define THREAD_STATE_DEAD       4

%define SLICE_NORMAL            CONFIG_SCHED_NORMAL_SLICE
%define SLICE_RR                CONFIG_SCHED_RR_SLICE
%define SLICE_DEADLINE          CONFIG_SCHED_DEADLINE_SLICE
%define SLICE_FIFO              0x7FFFFFFF

%define THREAD_RSP              0
%define THREAD_STACKBASE        8
%define THREAD_STACKSIZE        16
%define THREAD_ENTRY            24
%define THREAD_ARG              32
%define THREAD_NAME             40
%define THREAD_TID              56
%define THREAD_STATE            60
%define THREAD_POLICY           64
%define THREAD_PRIORITY         68
%define THREAD_BASEPRIORITY     72
%define THREAD_SLICE            76
%define THREAD_CPU              80
%define THREAD_VRUNTIME         88
%define THREAD_DEADLINE         96
%define THREAD_AFFINITY         104
%define THREAD_WAKE             112
%define THREAD_NEXT             120
%define THREAD_PREV             128
%define THREAD_WAITMUTEX        136
%define THREAD_WAITNEXT         144
%define THREAD_CR3              152
%define THREAD_PROC             160
%define THREAD_STRUCT_SIZE      168

%define MUTEX_OWNER             0
%define MUTEX_WAITHEAD          8
%define MUTEX_WAITTAIL          16
%define MUTEX_STRUCT_SIZE       24

%endif
