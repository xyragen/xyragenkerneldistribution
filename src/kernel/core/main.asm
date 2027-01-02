; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Kernel entry point after the architecture setup. Brings up the core
; subsystems in dependency order and runs the self tests.

%include "bootInfo.inc"
%include "config.inc"

global kernelMain
global kernelStack
global kernelStackTop

extern consoleInit
extern consolePutChar
extern kprint
extern kprintHex
extern kprintDec
extern bootInfoInit
extern bootInfoCopy
extern e820Entries
extern e820Count
extern cpuDetect
extern cpuEnableHardening
extern cpuVendor
extern cpuBrand
extern e820Sanitize
extern memUsableBytes
extern memHighestAddr
extern pmmInit
extern pmmTotalPages
extern pmmUsedPages
extern pagingInit
extern pagingLevel
extern heapInit
extern gdtInit
extern readCr3
extern interruptsInit
extern timerInit
extern timerHz
extern schedulerInit
extern privacyInit
extern vfsInit
extern runFsTests
extern runFsDirTests
extern runFsListTests
extern runFsStatTests
extern runFsGenTests
extern runVfsTests
extern runRtcTests
extern runPrivacyTests
extern runUserTests
extern testPass
extern testFail
extern testFinish
extern runCpuTests
extern runE820Tests
extern runPmmTests
extern runPagingTests
extern runHeapTests
extern runInterruptTests
extern runSpinlockTests
extern pciScanBus
extern pciRegistryInit
extern pciRegistryScan
extern pciBindDrivers
extern ahciInit
extern fat16Init
extern fat32Init
extern ext4Init
extern exfatInit
extern nvmeInit
extern runPciTests
extern runAhciTests
extern runFat16Tests
extern runFat32Tests
extern runExt4Tests
extern runExfatTests
extern runNvmeTests
extern runSchedulerTests

section .bss
alignb 16
kernelStack: resb 32768
kernelStackTop:

section .rodata
banner: db "XKD kernel booting", 10, 0
msgLoader: db "boot loader: ", 0
msgMemmap: db "e820 entries: ", 0
msgCpu: db "cpu: ", 0
msgSpace: db " ", 0
msgMemory: db "memory: usable ", 0
msgMiB: db " MiB, highest ", 0
msgPmm: db "pmm: ", 0
msgPagesTotal: db " pages, ", 0
msgPagesUsed: db " used", 10, 0
msgPaging: db "paging: ", 0
msgLevel: db " level, cr3 ", 0
msgBadBootInfo: db "invalid boot info", 10, 0
msgPagingFail: db "paging init failed", 10, 0
msgInterrupts: db "interrupts: on, timer: ", 0
msgHz: db " Hz", 10, 0
msgScheduler: db "scheduler: ready", 10, 0
msgReady: db "kernel ready", 10, 0
msgPrivacy: db "privacy: policy engine ready", 10, 0
msgUserspace: db "userspace: ring 3 ready", 10, 0
msgPci: db "pci: bus 0 devices: ", 0
msgNoUsable: db "no usable memory", 10, 0
testBootInfo: db "bootInfo", 0
testE820: db "e820 map", 0
testPagingInit: db "paging init", 0
reasonMagic: db "bad magic or empty map", 0
reasonNoUsable: db "no usable memory", 0
reasonAlloc: db "page table allocation failed", 0

section .text

kernelMain:
    push rbx
    mov rbx, rdi
    call consoleInit

    lea rdi, [rel banner]
    call kprint

    mov rdi, rbx
    call bootInfoInit
    test eax, eax
    jnz .badBootInfo

    lea rdi, [rel msgLoader]
    call kprint
    lea rdi, [rel bootInfoCopy + BOOTINFO_OFF_LOADERNAME]
    call kprint
    mov edi, 10
    call consolePutChar

    lea rdi, [rel msgMemmap]
    call kprint
    mov edi, [rel e820Count]
    call kprintDec
    mov edi, 10
    call consolePutChar

%if CONFIG_SELFTEST
    lea rdi, [rel testBootInfo]
    call testPass
%endif

    lea rdi, [rel kernelStackTop]
    call gdtInit

    call cpuDetect
    lea rdi, [rel msgCpu]
    call kprint
    lea rdi, [rel cpuVendor]
    call kprint
    lea rdi, [rel msgSpace]
    call kprint
    lea rdi, [rel cpuBrand]
    call kprint
    mov edi, 10
    call consolePutChar

    call e820Sanitize

    ; Count usable E820 entries for the boot map sanity test.
    lea rsi, [rel e820Entries]
    mov ecx, [rel e820Count]
    xor edx, edx
.scan:
    test ecx, ecx
    jz .scanDone
    cmp dword [rsi + 16], E820_TYPE_USABLE
    jne .next
    inc edx
.next:
    add rsi, E820_ENTRY_SIZE
    dec ecx
    jmp .scan
.scanDone:
%if CONFIG_SELFTEST
    lea rdi, [rel testE820]
    test edx, edx
    jz .e820Fail
    call testPass
    jmp .memInit
.e820Fail:
    lea rsi, [rel reasonNoUsable]
    call testFail
%else
    test edx, edx
    jz .noUsableFail
%endif

.memInit:
    call pmmInit
    lea rdi, [rel msgMemory]
    call kprint
    mov rdi, [rel memUsableBytes]
    shr rdi, 20
    call kprintDec
    lea rdi, [rel msgMiB]
    call kprint
    mov rdi, [rel memHighestAddr]
    call kprintHex
    mov edi, 10
    call consolePutChar

    lea rdi, [rel msgPmm]
    call kprint
    mov rdi, [rel pmmTotalPages]
    call kprintDec
    lea rdi, [rel msgPagesTotal]
    call kprint
    mov rdi, [rel pmmUsedPages]
    call kprintDec
    lea rdi, [rel msgPagesUsed]
    call kprint

    call pagingInit
    test eax, eax
    jnz .pagingFail

    lea rdi, [rel msgPaging]
    call kprint
    movzx edi, byte [rel pagingLevel]
    call kprintDec
    lea rdi, [rel msgLevel]
    call kprint
    call readCr3
    mov rdi, rax
    call kprintHex
    mov edi, 10
    call consolePutChar

    call cpuEnableHardening
    call heapInit
    call vfsInit

%if CONFIG_PRIVACY
    call privacyInit
%endif

    call interruptsInit
    mov edi, CONFIG_TIMER_HZ
    call timerInit
    call schedulerInit
    sti

    lea rdi, [rel msgInterrupts]
    call kprint
    mov edi, [rel timerHz]
    call kprintDec
    lea rdi, [rel msgHz]
    call kprint
    lea rdi, [rel msgScheduler]
    call kprint
%if CONFIG_PRIVACY
    lea rdi, [rel msgPrivacy]
    call kprint
%endif
%if CONFIG_USERSPACE
    lea rdi, [rel msgUserspace]
    call kprint
%endif
%if CONFIG_PCI
    lea rdi, [rel msgPci]
    call kprint
    xor edi, edi
    call pciScanBus
    mov edi, eax
    call kprintDec
    mov edi, 10
    call consolePutChar
    call pciRegistryInit
    call pciRegistryScan
    xor edi, edi
    xor esi, esi
    call pciBindDrivers
    call ahciInit
    call fat16Init
    call fat32Init
    call ext4Init
    call exfatInit
    call nvmeInit
%endif

%if CONFIG_SELFTEST
    call runFsTests
    call runFsDirTests
    call runFsListTests
    call runFsStatTests
    call runFsGenTests
    call runVfsTests
    call runCpuTests
    call runE820Tests
    call runPmmTests
    call runPagingTests
    call runHeapTests
    call runInterruptTests
    call runRtcTests
    call runSpinlockTests
    call runSchedulerTests
%if CONFIG_PCI
    call runPciTests
    call runAhciTests
    call runFat16Tests
    call runFat32Tests
    call runExt4Tests
    call runExfatTests
    call runNvmeTests
%endif
%if CONFIG_PRIVACY
    call runPrivacyTests
%endif
%if CONFIG_USERSPACE
    call runUserTests
%endif
    call testFinish
%else
    lea rdi, [rel msgReady]
    call kprint
.idle:
    hlt
    jmp .idle
%endif

.badBootInfo:
%if CONFIG_SELFTEST
    lea rdi, [rel msgBadBootInfo]
    call kprint
    lea rdi, [rel testBootInfo]
    lea rsi, [rel reasonMagic]
    call testFail
    call testFinish
%else
    lea rdi, [rel msgBadBootInfo]
    call kprint
    jmp .haltForever
%endif

.pagingFail:
%if CONFIG_SELFTEST
    lea rdi, [rel msgPagingFail]
    call kprint
    lea rdi, [rel testPagingInit]
    lea rsi, [rel reasonAlloc]
    call testFail
    call testFinish
%else
    lea rdi, [rel msgPagingFail]
    call kprint
    jmp .haltForever
%endif

%if CONFIG_SELFTEST == 0
.noUsableFail:
    lea rdi, [rel msgNoUsable]
    call kprint
    jmp .haltForever
%endif

.haltForever:
    cli
.haltLoop:
    hlt
    jmp .haltLoop
