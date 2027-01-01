# XKD architecture

XKD is an independently developed x86_64 monolithic kernel written entirely in NASM assembly. It shares no code with Linux, BSD, or any other kernel. Build tools and tests live outside the kernel and may use other languages.

The current tree boots under Legacy BIOS and UEFI, brings up CPU detection, memory management, interrupts, a timer, a scheduler, the privacy policy engine ring 3 userspace with an ELF64 loader, system calls, pipes and demand paging, and PCI configuration space access with a privacy gate, and runs 59 self tests under QEMU. Build options come from a Kconfig style configuration tool. Work that is not in the tree yet is marked planned.

## Goals and constraints

The kernel targets throughput, low wakeup and syscall latency, hardware privacy and bounded real time behavior. It stays monolithic for direct calls but keeps each subsystem in its own module with a small call interface.

All kernel and boot code is x86_64 NASM assembly. No C, C++, or Rust is allowed in src/kernel or src/boot. One bootloader has a Legacy BIOS path and a UEFI path that hand the kernel the same boot information block. New CPU features are detected at runtime with CPUID and used only when present. A feature counts as implemented only when code and a passing test exist.

## Repository layout

docs: architecture, roadmap and testing notes
src/boot/bios: MBR stage and second stage loader
src/boot/uefi: UEFI application loader
src/kernel/include: shared NASM constants and structure layouts
src/kernel/arch/x86_64: entry, GDT and TSS, CPUID and register helpers, CPU tests
src/kernel/core: console, panic, boot info, self test helpers, kernel main
src/kernel/mm: E820, physical allocator, paging, heap and their tests
src/kernel/interrupts: IDT, PIC, interrupt tests
src/kernel/time: PIT and local APIC timers
src/kernel/scheduler: scheduler, mutex, context switch, scheduler tests
src/kernel/privacy: privacy policy engine and tests
src/kernel/userspace: user address spaces, ELF64 loader, ring 3 entry, system calls, pipes and tests
src/kernel/sync: spinlocks and interrupt flag helpers
src/kernel/fs: in-memory file system (ramfs) and tests
src/kernel/drivers: PCI configuration space access and tests
src/user: ring 3 ELF demo program and linker script
Kconfig, src/kernel/*/Kconfig: configuration symbols
configs: default configurations
tools: image builder and configuration tool
tests: QEMU boot test runner
build: generated files (ignored)

## Boot architecture

Both firmware paths produce the same memory layout and the same bootInfo block.

Boot memory map:

0x0500: bootInfo block, 128 bytes
0x1000: E820 map, 24 byte entries, up to 120 entries
0x2000 to 0x7FFF: early identity page tables for 4 level paging
0x2000 to 0x8FFF: early identity page tables when 5 level paging is used
0x8000: BIOS second stage, up to 8 KiB
0x10000 to 0x8FFFF: BIOS kernel staging buffer, 512 KiB limit
0x90000: temporary stack used during entry
0x100000: kernel flat binary and BSS

bootInfo fields:

0: magic XKD1BOOT, 8 bytes
8: version, 4 bytes (1)
12: E820 entry count, 4 bytes
16: E820 map physical address, 8 bytes
24: E820 entry size, 4 bytes (24)
28: flags, 4 bytes
32: kernel physical base, 8 bytes
40: kernel flat binary size, 8 bytes
48: ACPI RSDP address, 8 bytes (0 until ACPI support exists)
56: BIOS boot drive, 8 bytes
64: kernel entry field, 8 bytes
72: loader name, 16 bytes, "bios" or "uefi"

Legacy BIOS path:

1. The MBR at LBA 0 checks INT 13h LBA extensions, reads 16 sectors from LBA 1 to 0x8000 and jumps there with the boot drive in DL.
2. Stage two enables A20 with the keyboard controller and port 0x92, collects the E820 map with INT 15h E820, fills bootInfo and reads the kernel into the 0x10000 buffer in 32 KiB chunks.
3. Stage two enters flat 32 bit protected mode, copies the kernel to 0x100000, sets EBX to the bootInfo pointer, ESP to 0x90000 and jumps to 0x100000.
4. The kernel entry checks CPUID for long mode, builds 4 GiB of 2 MiB identity pages at 0x2000 (or 5 level tables when built for LA57 and the CPU reports it), enables PAE, EFER.LME, EFER.NXE when supported and paging, then far jumps to the 64 bit entry.

UEFI path:

1. The firmware runs EFI/BOOT/BOOTX64.EFI, a position independent UEFI application written in NASM.
2. It opens the loaded image protocol, gets the simple file system protocol, reads EFI/XKD/KERNEL.BIN, allocates a memory map buffer, converts the UEFI memory map to E820 entries, merges adjacent entries of the same type, and calls ExitBootServices with retries when the map key changes.
3. After exit it writes the E820 map to 0x1000 and bootInfo to 0x500, copies the kernel to 0x100000, sets RBX to bootInfo, RSP to 0x90000 and jumps to the 64 bit entry address stored at kernel offset 8.
4. The 64 bit entry reinstalls early identity page tables over the firmware tables when the loader is uefi, zeroes BSS, loads the kernel GDT and calls kernelMain.

Disk image layout:

The build makes one hybrid image. The MBR holds one FAT16 partition of type 0x0E starting at LBA 2048. The FAT volume holds EFI/BOOT/BOOTX64.EFI and EFI/XKD/KERNEL.BIN. The BIOS MBR and stage two sit between LBA 0 and LBA 2048. The image builder places KERNEL.BIN in contiguous clusters, computes its absolute LBA and sector count, and writes them into build/kernelMeta.inc before stage two is assembled.

## Kernel startup order

kernelMain runs these steps in order: console, boot info copy and validation, GDT and TSS load, CPU detection, E820 cleanup, physical page allocator, kernel page tables, heap, interrupts and PIC setup, timer setup (PIT plus local APIC timer when available), scheduler, then the self tests. The test summary goes to serial and the kernel exits QEMU through isa-debug-exit when that device is present.

Subsystem dependencies, from low to high: console feeds panic and everything else. bootInfo feeds E820, which feeds the physical allocator, which feeds paging, which feeds the heap, which feeds the scheduler. CPU detection feeds paging flags and later feature based code. Interrupts feed the timer, which drives the scheduler. Networking, filesystems, drivers, privacy policy and the access firewall are planned.

## CPU support strategy

CPUID leaf 0 gives vendor and the maximum basic leaf. Leaf 1 gives base feature words. Leaf 7 gives structured extended features. Leaves 0x80000000 and 0x80000001 give extended features, and leaves 0x80000002 to 0x80000004 give the brand string.

Long mode is mandatory and checked in the boot stub. Paging starts with 2 MiB pages so every long mode CPU works. NX is used only when CPUID reports it. LA57 is followed when firmware already enabled 5 level paging. When built with CONFIG_CPU_LA57 the Legacy BIOS path enables 5 level paging if CPUID reports LA57; this booted and passed all tests under QEMU with -cpu max. 1 GiB pages and PCID are detected but not used yet. The local APIC timer is used in xAPIC MMIO mode when the CPU reports an APIC and the APIC is not in x2APIC mode; otherwise the kernel keeps the PIT. x2APIC and TSC deadline timer are detected but not used yet. SMP, CPU topology, performance and efficiency core placement and CPU hotplug are planned.

After paging init the kernel sets CR4.SMEP and CR4.SMAP when CPUID reports them. Kernel memory copies move user data through physical addresses in the identity map, so SMAP does not block them.

## Memory management

E820 handling copies the boot map into static storage, drops empty or overflowing entries, normalizes unknown types to reserved, sorts by base address, merges adjacent entries of the same type and records usable bytes plus the highest usable and overall addresses.

The physical allocator uses one bit per 4 KiB frame for up to 4 GiB by default (PMM_MAX_MB). It frees frames from usable entries, re-reserves frames touched by reserved entries, then reserves the first 1 MiB and the kernel image including BSS. Allocations are zeroed. The allocator has single page and contiguous allocation, double free detection and a scan hint.

Paging builds its own tables at boot and switches CR3. The level is 4 or 5 depending on CR4.LA57. It identity maps physical memory up to the highest usable address rounded to 2 MiB, capped at 4 GiB, with 2 MiB pages. The module provides virtual to physical translation, 4 KiB mapping, 2 MiB mapping, unmapping and splitting a 2 MiB page into 512 4 KiB entries when a small mapping lands inside it. TLB entries are invalidated with INVLPG.

pagingProtectKernel runs at the end of paging init and rewrites the kernel image mappings at 4 KiB granularity: text pages are read only and executable, rodata pages are read only with NX, and data plus bss pages are writable with NX. The linker script page aligns .text, .rodata, .data and .bss and exports their boundaries.

The heap is a virtually contiguous region at 0x4000000000 that grows in 2 MiB chunks mapped from the physical allocator with NX set. It uses an implicit free list with boundary tags, 16 byte aligned blocks, splitting on allocation and coalescing on free. Invalid and double frees return an error. Deferred reclamation, per NUMA node allocation and reclaim under pressure are planned.

## Interrupts and timers

The GDT holds null, kernel code, kernel data, user code, user data and a 64 bit TSS with RSP0 and IST1 on a dedicated 16 KiB fault stack. The IDT has 256 gates. Exception stubs normalize the error code, the common stub saves all registers, calls the dispatcher and returns with IRETQ. Vector 8 uses IST1.

The 8259 PIC is remapped to vectors 32 to 47. IRQ dispatch sends EOI before running the handler so a thread switch inside the timer handler cannot lose interrupts. timerInit programs PIT channel 0 at the rate passed in (1000 Hz in kernelMain), then calls apicTimerInit. In xAPIC mode that driver maps the LAPIC register page uncached and NX, masks the local interrupt sources, enables the APIC, calibrates the timer over about 10 ms with PIT channel 2, and starts the timer in periodic mode on vector 32 at the same rate. The timer handler sends the local APIC EOI, advances the tick counter and calls the scheduler. On success the PIC IRQ0 line is masked, so ticks come from the APIC timer; on any failure the PIT path stays active. Exceptions taken in ring 0 print the vector name, error code, RIP, CS, RFLAGS, general registers and CR2 for page faults, then halt. Exceptions taken in ring 3 go to userFault: the current process is marked dead with status 128 + vector and the thread exits through the scheduler, so one bad user program cannot panic the kernel.

Spinlocks use test and set with pause, and irqSave and irqRestore save and restore RFLAGS around critical sections. src/kernel/time/rtc.asm reads the CMOS real time clock through ports 0x70 and 0x71 with NMI disabled. rtcReadTime waits for the update in progress flag to clear, reads seconds, minutes, hours, day, month, year and the century register, retries up to four times when the seconds field changes during the read, converts BCD fields to binary and handles the 12 hour mode. It stores the fields and returns 0. rtcUnixTime converts the fields to seconds since 1970-01-01 as a 64 bit value. The time system call (23) returns that value.

x2APIC mode, the TSC deadline timer and HPET and ACPI timers are planned.

## Scheduler

Threads have a state (free, ready, running, blocked, dead), policy, priority (0 highest, 31 lowest), base priority, time slice, virtual runtime, absolute deadline, CPU affinity mask and a heap allocated 16 KiB stack. The thread table holds 64 threads. Context switch saves callee saved registers and swaps stacks.

Policies:

Normal threads use priorities 8 to 23 and weighted virtual runtime. Each tick adds 32 minus priority to vruntime. The runnable normal thread with the smallest vruntime runs next. New threads start at the current minimum vruntime. The slice is 3 ticks.

FIFO and RR threads are real time threads at priorities 0 to 7 in per priority queues. FIFO keeps the CPU until it blocks, yields, exits or a higher priority real time thread is ready. RR also requeues when its 4 tick slice expires.

Deadline threads use earliest deadline first with a 1 tick slice. A deadline of 0 means no deadline and is treated as the largest value. Deadline threads outrank normal threads.

Idle is a dedicated thread that runs only when nothing else is ready.

Selection order is real time queues from priority 0 up, then deadline threads by earliest deadline, then normal threads by smallest vruntime, then idle. Preemption happens on every timer tick when the slice expires or when a thread that outranks the current thread is ready, and at yield, sleep, block and exit. A sleeping thread is woken by the tick when its wake time is reached.

Mutexes block waiters in a FIFO list, hand ownership directly to the first waiter on unlock, and use priority inheritance: the owner is boosted to the priority of a higher ranked waiter and returns to its base priority on unlock.

Each thread stores its page root (CR3). On every switch the scheduler writes the next thread kernel stack top into TSS.RSP0 and loads the next CR3 when it differs, so interrupts and system calls from ring 3 land on the kernel stack of the running thread. The main thread uses the static kernel stack, the idle thread a static 8 KiB stack and created threads a 16 KiB heap stack.

Limits: there is one CPU. The affinity mask is stored and checked for CPU 0 only. SMP bringup, load balancing, NUMA placement, performance and efficiency core placement, and a multi CPU ready queue design are planned.

## Privacy and security

A privacy policy engine is in the tree. The hardware access firewall and device query hooks are planned. The threat model: assets are hardware identifiers (serial numbers, UUIDs, SMBIOS and DMI data, ACPI method results, PCI identifiers, identifying CPUID leaves and MSR values), sensors, and vendor agent interfaces such as management engine mailboxes. Adversaries are userspace programs that fingerprint the machine, compromised firmware that answers kernel queries with identifying data, and remote observers that correlate identifiers.

The policy engine classifies identifiers into six classes: HWID, ACPI, PCI, CPUID, MSR and SENSOR. The SYS_HWID system call checks the HWID class with the calling thread id as subject and the calling process capability mask, so a plain user program starts with no capabilities, gets -1 and the denial is recorded in the audit ring. The PCI driver exposes pciReadIds, which checks the PCI class for a subject and capability mask before returning the vendor and device dword; a denied caller gets 0xFFFFFFFF as if no device existed. Each class has one capability bit. privacyCheck(class, subject, capabilityMask) returns allow or deny. Explicit deny rules win over allow rules and capabilities. Without a rule, subject 0 (the kernel) is allowed and other subjects are allowed only with the matching capability; all other requests are denied. Rules are stored in a 32 entry table keyed by class and subject and can be added, updated or removed. Every decision is written to a 32 entry audit ring with class, subject, decision and sequence number, and allowed and denied totals are counted. The planned firewall uses the same policy engine at kernel query points for SMBIOS, ACPI, PCI, CPUID and MSR identity data and at device binding so that detected interfaces stay unbound unless allowed. The kernel can only control what the OS exposes; firmware controlled telemetry cannot be stopped while firmware owns the hardware.

Done security work: user pointer validation and page by page copy helpers at the syscall boundary, kernel text and rodata write protection, NX for kernel data, heap and user data, SMEP and SMAP when the CPU reports them, ring 3 fault isolation, and per process capability sets that fork inherits and a process can only drop. Planned security work: device and MMIO access rules and guard pages.

## Userspace and system calls

The GDT already carries user code at selector 0x1B and user data at selector 0x23. A user page root comes from userSpaceCreate. With 4 level paging it is a new PML4 that copies the kernel PML4 entries, keeping kernel text, data and heap shared. With 5 level paging it is a private PML5 and PML4 that share the kernel PDPT chain. In both modes the user region starts at 0x8000000000 (one free top level slot in 4 level, and slot 1 of the private PML4 through PML5 slot 0 in 5 level) and is 128 KiB. Missing intermediate tables are allocated on demand.

The ELF64 loader userLoadElf checks the magic and class, walks the program headers and loads each PT_LOAD segment page by page into fresh zeroed physical pages. Read, write and execute rights come from p_flags: writable segments get the write bit, segments without execute permission get NX when the CPU supports it. Bytes from the file are copied to p_vaddr and the rest of the segment stays zero (BSS). The demo ELF is linked at 0x8000000000 by src/user/user.ld with a read and execute text segment and a read and write data segment. The user stack is one page at 0x8000010000..0x8000011000, mapped read and write with NX.

A user thread starts in userThreadEntry: it stores the user root in its thread CR3, loads CR3, then pushes an iret frame with SS 0x23, the user stack top, RFLAGS 0x202, CS 0x1B and the ELF entry point and runs iretq. Interrupts stay enabled in ring 3, so the timer can preempt a user thread and syscalls can sleep and yield.

System calls use int 0x80 through a DPL 3 interrupt gate. RAX holds the number, RDI, RSI and RDX hold arguments and RAX returns the result. Implemented calls: write (1, prints a user buffer after checking the pointer and length stay inside the user region and the length is at most 4096 bytes), exit (2, records the exit status for the current process and ends the thread through the scheduler), getpid (3, returns the process id), yield (4), sleep (6), hwid (5, goes through the privacy policy check with the calling process capability mask and returns -1 when denied), pipe (7), pipe write (8), pipe read (9), getticks (10), pipe close (11), fork (12), wait (13), open (14), close (15), read (16), write on an open file (17), exec (18), mkdir (19), unlink (20), caps (21), brk (22), time (23), readdir (24), rename (25), setpgid (26), getpgid (27), stat (28) and seek (29).

User memory moves through userCopyFromUser and userCopyToUser. They first check that the range lies inside the user region, then translate each page through the user page tables and copy page by page. A missing page returns an error instead of a kernel fault. The write, pipe write and pipe read calls use these helpers with a small kernel stack buffer, so an unmapped user buffer gets -1.

Pipes live in src/kernel/userspace/pipe.asm: eight fixed pipes, each with a 512 byte ring buffer and an owner process id, created on demand with ids 1 to 8. Each pipe system call passes the calling process id and the pipe functions reject a pipe with another owner, so a process can only use its own pipes. pipeWrite and pipeRead take kernel pointers and return the number of bytes transferred or -1 for a bad id or owner. pipeReadBlocking sleeps one tick while the caller pipe is empty and returns 0 after the pipe is closed. pipeClose releases a pipe slot for its owner, and procExit closes every pipe owned by the exiting process. The pipe system calls check the user buffer and length (maximum 512 bytes) before copying.

userSpaceDestroy frees a user address space: every mapped user page, every page table below the user slot and the root page. Kernel mappings stay untouched. The self test loads an ELF into a fresh space, destroys it and checks that the physical page count returns to its old value.

A process table in src/kernel/userspace/process.asm holds 32 entries with pid, parent pid, state, exit status, user root, root level, an owned root flag, a 64 bit capability mask, the heap break and a process group id. A new process starts with no capabilities. procSetCaps is the kernel interface to grant capabilities, procGetCaps reads the mask and procDropCaps removes every bit outside a keep mask. fork copies the parent mask and heap break to the child and copies the open file table through procCopyFds so the child has a private copy of the descriptor ids and offsets, exec keeps the mask, resets the break and clears the file table, and the caps system call (21) takes a keep mask in RDI, drops every capability outside it and returns the remaining mask; a mask of -1 just reports the current mask, so a process can never gain a capability. Each thread stores its process id. A process with parent 0 reports its exit status to the test harness and frees its slot. fork clones the caller address space with userSpaceClone, which copies every mapped user page with its read, write and NX rights, allocates a 192 byte frame holding the caller saved registers, the child pid and the child root, creates a process entry that owns the new root and starts a child thread through userForkEntry. That entry sets the thread process id and CR3 and returns to ring 3 with RAX set to 0. The parent gets the child pid. wait looks up a child by pid, sleeps one tick while the child is alive, then returns the exit status, frees the child root and releases the slot. A forked child that exits becomes a zombie until its parent waits for it.

exec looks up a name in the ramfs, reads the ELF image up to 16384 bytes into a heap buffer, allocates a fresh user root, loads the ELF with userLoadElf and maps a new stack with userStackMap. It then switches the process root, the thread CR3 and the current CR3 to the new root, clears the process file table, frees the old root when the process owned it, resets the saved user registers, and returns to ring 3 at the new entry point with a zero RAX. A missing or bad name leaves the caller address space unchanged and returns -1. The pid stays the same across exec. A new process gets its own pid as the default process group id. procSetPgid changes the group of a process; a zero group id selects the process own pid and any other group id must already be used by a live process. procGetPgid returns the group id. Fork copies the parent group id through procCopyPgid and exec keeps it. The setpgid system call (26) lets a process change only its own group, with pid 0 meaning the caller; another pid returns -1, as does an unknown group. The getpgid system call (27) returns the group id of the caller for pid 0, the group id of the named live pid, or -1.

The demo program in src/user/demo.asm is an ELF64 executable. It prints two lines, checks getpid, checks that getticks is nonzero, checks that the time call returns a value between 2023 and 2100, checks that raw hardware ids are denied, checks that its capability mask is zero, that asking for capabilities does not raise the mask, that hwid is still denied and that a forked child inherits the empty mask, creates a pipe, writes a string, clears a buffer, reads the string back and compares it byte by byte, closes the pipe, checks that writes fail and reads return 0 after close, checks that a forked child cannot write, read or close the parent pipe while the parent still can, checks that an unmapped buffer is rejected, checks brk query, set, out of range reject and unchanged break after a reject, reads and writes heap pages that fault in on demand across a page boundary, forks a child that faults a private page and checks that the parent page stays zero, forks a child that faults above the break and checks status 142, writes the first stack growth page and the page below the initial stack page and reads both back, forks a child that touches the guard page and checks status 142, creates and truncates a ramfs file, writes a string, closes and reopens it, reads it back and compares it, stats the file and checks the type and size, stats a missing name and checks the reject, opens the file, seeks to offset 6, reads five bytes and compares them with ramfs, checks that a seek past the file limit fails, closes the file, creates a directory, opens a directory to check that it is rejected, creates and writes a file inside the directory, checks that a file under a missing directory cannot be created, checks that a non-empty directory cannot be unlinked, unlinks the file and then the directory, creates a directory with two files, lists it with readdir, checks that readdir returns the two names and then the end of the directory, checks that rename onto an existing path fails, renames the directory and checks that its children follow, renames a file inside it, unlinks the results, opens a file, forks a child that reads four bytes from the inherited descriptor and exits with status 42, checks the child status and reads the same four bytes from offset zero in the parent, closes the descriptor, forks a child that checks the inherited process group id and that joining a missing group fails, checks its own group id and that setpgid to its own group succeeds, checks that exec of a missing file fails, forks a child that execs exec.elf and checks that its wait status is 33, yields, sleeps, runs a long computation loop while checking that ticks advance, forks a child that exits with status 7, waits for that child and checks the status, forks a child that touches an unmapped page and checks status 142, forks a child that runs a privileged instruction and checks status 141, prints a second line and exits with status 0.

Demand paging uses a per process heap break stored in the process entry. It starts at USER_HEAP_BASE (USER_BASE + 0x2000) and stays at or below USER_HEAP_MAX (USER_BASE + 0x8000), between the ELF image and the stack. The page at USER_BASE + 0x8000 is a guard page. Stack growth covers USER_STACK_GROW_MIN (USER_BASE + 0x9000) up to USER_STACK_BASE (USER_BASE + 0x10000), which is the first page of the initial user stack. The brk system call takes a requested break in RDI and returns the new break, or the current break when RDI is 0, and returns -1 for a value outside the heap range. It changes no page tables. A ring 3 access to an unmapped page inside the heap range causes a page fault; the handler reads CR2, accepts only a not present user fault whose address is at or above USER_HEAP_BASE and below the break, or at or above USER_STACK_GROW_MIN and below USER_STACK_BASE, allocates a zeroed page, maps it read and write with NX in the process root, and returns so the instruction retries. All other ring 3 faults, including a fault above the break outside the stack growth range, a guard page fault or a protection fault, still kill the process with status 128 + vector. Shrinking the break keeps already mapped pages. Each demo run gets its own user root, ELF image, heap and stack through userSpaceAlloc, userLoadElf and userStackMap, and userRunDemo destroys that root after the run exits.

A self test also checks timer preemption of ring 3 code: an RT thread sleeps 20 ticks while the demo runs a 50 million iteration ring 3 loop with no system calls, then records whether the demo had not exited yet when the RT thread was scheduled.

Limits: stack growth is limited to the seven pages between USER_STACK_GROW_MIN and the initial stack page, there is no page reclaim yet, page faults only allocate zeroed pages and never swap or copy on write, and fork copies every mapped page eagerly. Page reclaim is planned.

## Filesystems

src/kernel/fs/ramfs.asm is an in-memory file system with 16 fixed nodes, paths up to 48 bytes and files up to 8192 bytes. A node is a file or a directory; the root directory is implicit and paths are slash separated relative names such as "dir/file". Paths must not be empty or start with a slash, and a trailing slash is rejected. vfsCreate and vfsMkdir take a byte string path and length and require the parent directory to exist, vfsFind looks up an exact path, and vfsUnlink removes a file or an empty directory. New nodes have zeroed data, so bytes in a write gap read as zero and old contents of a reused slot never leak. vfsRead and vfsWrite take a byte offset; writes extend the file up to the limit and vfsTruncate resets the size. Directory nodes reject read, write and truncate. vfsType reports whether an id is a file or a directory. vfsStat takes a path and length and fills a record with the node type and size, or returns -1 for a missing path. vfsReaddir takes a directory path and length, an index, an output buffer and a capacity; it copies the name of the direct child at that index without a trailing zero and returns the name length, returns 0 past the last child, and returns -1 for a missing path, a file, or a name that does not fit the capacity. A zero path length lists the implicit root, which returns only nodes without a slash in their name; the readdir system call accepts a zero path length for the same purpose. vfsRename takes an old and a new path and returns 0 or -1. It rejects a missing source, a target that already exists, a missing new parent, a directory moved inside itself, and any case where a child path would exceed 48 bytes. Renaming a directory rewrites the path of every child. The rename system call copies both names through the user copy helpers. At startup userPrepare installs the exec demo ELF as the file exec.elf. A process has 8 open file slots (fd 0 to 7), each holding a file id and a byte offset; open rejects a directory node. Fork copies the open file table into the child through procCopyFds; the two tables hold equal ids and offsets, and a later change in the parent does not touch the child copy. The open, close, read, write, mkdir, unlink, readdir and rename system calls copy names and data through the user copy helpers; read and write transfer at most 1024 bytes per call. The stat system call copies the path in and a 16 byte record out: a dword type (0 file, 1 directory), a dword size and eight zero bytes. The seek system call sets the offset of an open file descriptor and returns the new offset, or -1 for a bad descriptor, a negative offset or an offset above 8192 bytes. The self tests cover create, duplicate reject, lookup, write, read, offset reads, truncate, size, the node limit, mkdir, parent checks, type checks, directory write reject, unlink of a non-empty directory reject, nested directories, readdir order and end of listing, bad readdir paths and small buffers, rename rejects, directory rename with child path rewrite, subdirectory rename, file rename and missing source; stat type and size, missing and empty path reject; the demo exercises the same paths from ring 3, including stat and seek.

Limits: ramfs only, no hard or symbolic links, no mount points, no storage backing yet. Fork copies the open file table into the child through procCopyFds, so each process has a private copy of the descriptor ids and offsets. The virtual filesystem layer, a POSIX-like path interface, and independent drivers for ext4, FAT32, exFAT, NTFS, Btrfs and XFS are planned.

## Drivers, networking and filesystems

PCI configuration space is read through ports 0xCF8 and 0xCFC. pciConfigRead32 checks bus, slot, function, alignment and offset bounds. pciConfigWrite32 uses the same checks and writes a configuration dword. pciScanBus counts functions on a bus, following multifunction header flags. pciReadIds wraps the vendor and device read in the privacy policy for the PCI class.

src/kernel/drivers/ahci.asm is an AHCI SATA block driver and ahciInit runs at boot when PCI support is enabled. It scans PCI bus 0 to 3 for class 0x010601, enables memory space and bus mastering with pciConfigWrite32, maps BAR5 uncached and NX, resets the HBA through GHC.HR, sets GHC.AE, then chooses the first implemented port whose PxSSTS device detection field is 3. It stops the port command engine, allocates kernel DMA memory for a command list, a command table, a FIS receive area and a 512 byte data buffer through kmalloc, aligns each block to 1024, 128, 256 and 512 bytes, translates each virtual address to a physical address with pagingTranslate, writes PxCLB and PxFB, and starts the port with PxCMD.FRE and PxCMD.ST. ahciIdentify sends IDENTIFY DEVICE (0xEC) and records the 48 bit LBA count (with the 28 bit words as fallback), the logical sector size and the model string. ahciReadSector takes an LBA and a 512 byte kernel buffer, rejects a bad driver state or an LBA at or above the sector count, builds a H2D register FIS for READ DMA (0x20): LBA bits 7:0, 15:8 and 23:16 go to FIS offsets 4, 5 and 6, FIS offset 7 holds the device byte with the LBA mode bit and LBA bits 27:24, and offsets 12 and 13 hold the sector count 1. It issues command slot 0 by writing PxCI and polls for completion, checks PxIS.TFES and PxTFD.ERR, then copies the DMA buffer to the caller. The driver polls and installs no IRQ handler.

src/kernel/drivers/fat16.asm is a read only FAT16 driver on top of the AHCI block driver and fat16Init runs at boot after ahciInit when PCI support is enabled. fat16Init reads sector 0, checks the MBR signature, takes the LBA start and sector count of partition entry 0, reads the boot sector, checks its signature, and validates the BPB: 512 bytes per sector, a power of two sectors per cluster up to 128, a reserved sector count, a FAT count, root entries, a 16 bit FAT size and 16 or 32 bit total sectors. It computes the FAT, root and data sector bases, divides the data sectors by the cluster size and accepts only a cluster count from 4085 to 65524, then checks that the partition fits the AHCI sector count. Path lookup walks slash separated components: fat16ShortName uppercases letters and builds an 11 byte 8.3 name with a base of up to 8 and an extension of up to 3 characters. fat16FindEntry scans the fixed root area or a directory cluster chain, fat16ScanSector skips deleted entries (0xE5) and long file name entries (attribute low nibble 0x0F), stops at an entry whose first byte is zero, and returns the first cluster, size and attribute of a matching entry. fat16FatNext reads one FAT16 entry for the cluster chain (values at or above 0xFFF8 end the chain). fat16ReadFile copies a file sector by sector into the caller buffer up to the byte limit, rejects directories and missing paths, and returns the bytes copied or -1. There is no write path and long file names are not resolved. The self test mounts the boot image volume, reads the first 512 bytes of EFI/XKD/KERNEL.BIN and compares them with the kernel image at __kernel_start, reads the MZ header of EFI/BOOT/BOOTX64.EFI, checks the byte limit and rejects a directory and a missing path.

The rest is planned: a networking stack from scratch (Ethernet, IPv4, IPv6, TCP, UDP, ICMP, DHCP, DNS, packet filtering, multiqueue receive), storage write support, long file name support, FAT32 and other file systems (ext4, exFAT, NTFS, Btrfs, XFS), and drivers for NVMe, USB, HID, Ethernet, audio and graphics.

## Configuration

The configuration system is tools/kconfig.py. Kconfig files under src/kernel declare symbols with bool, int or string type, prompt, default, range, help, depends on and select. Expressions support &&, ||, !, =, !=, parentheses, y, n and numbers. The tool resolves dependencies and selects, clamps integers to ranges, and writes build/.config, build/config.inc for NASM and build/config.mk for make. Files are only rewritten when their content changes, so unchanged configurations do not trigger a rebuild. make defconfig loads configs/x86_64_defconfig, make menuconfig prompts for each visible symbol and make olddefconfig keeps existing values and fills in new symbols. Wired options are ARCH_X86_64, CPU_LA57, SERIAL_16550, VGA_TEXT, SELFTEST, PRIVACY, USERSPACE, PCI, MM_PMM_MAX_MB, TIMER_HZ, SCHED_NORMAL_SLICE, SCHED_RR_SLICE and SCHED_DEADLINE_SLICE. With SELFTEST disabled the test modules are left out of the link and the kernel halts in its idle loop after startup. With PRIVACY disabled the privacy module is left out. With both consoles disabled the kernel is silent.

## Testing

The kernel registers self tests with testPass and testFail, runs them at the end of kernelMain and prints a summary line on serial. tests/runQemu.sh boots build/xkd.img under Legacy BIOS and under UEFI with OVMF, checks for the summary with zero failures, checks for no PANIC or loader error, and uses isa-debug-exit for the exit status. Current tests cover boot info, E820, CPU vendor, features and RDTSC, physical allocator, paging (identity map, 4 KiB map, large page split, unmap), heap (alloc, reuse, coalescing, invalid free, growth), IDT, software interrupt gate, timer ticks, the local APIC timer, the RTC clock (field ranges, epoch range and monotonic reads), the scheduler (real time priority order, deadline order, normal fairness, sleep and wake, priority inheritance mutex) the privacy engine (default deny, rule priority, rule table limit, audit ring) spinlocks (acquire and release, IRQ flag save and restore), PCI (bus scan, config read, privacy gate decisions and audit count), AHCI (controller probe, IDENTIFY, sector zero MBR marker and boot signature, sector 2048 boot sector signature, out of range LBA reject and repeated read), FAT16 (mount, KERNEL.BIN first sector equals kernel memory, BOOTX64.EFI MZ header, directory and missing path reject, byte limit), ramfs (create, duplicate reject, lookup, write, read, offset reads, truncate, size and node limit, plus mkdir, parent checks, unlink and nested directories, plus readdir order, root listing, end of listing, bad path and small buffer reject, leading slash reject, zeroed write gaps, rename conflicts, rename into itself reject, directory rename with child rewrite, subdirectory rename and file rename, stat type, size, missing path and empty path reject), paging permissions (kernel w^x) and userspace (user address space creation and mapping, an ELF64 ring 3 program that exercises write, getpid, getticks, the time call, hwid denial, pipe create, pipe write, pipe read, pipe close, file open, write, close, reopen and read, mkdir, opening a directory reject, a file inside a directory, unlink of a non-empty directory reject, unlink of a file and a directory, readdir of a directory with two files, rename onto an existing path reject, directory rename with child path follow and file rename, exec of a missing file and exec of exec.elf in a forked child, yield, sleep, fork and wait, fault isolation and exit, user memory copy helpers, user address space teardown, the process table, per process capability masks with privacy allow and drop checks, process file inheritance (fork copies descriptor ids and offsets, parent changes stay private, bad pids reject), process groups (default own pid, join an existing group, unknown group reject, zero group id selection, fork copy, bad pid reject), per process pipe owners with close on exit, brk bounds and demand paging checks in the ring 3 program, and timer preemption of a ring 3 loop). CPU tests also check that CR4.SMEP and CR4.SMAP are set when CPUID reports them. The 5 level paging build also passed all 59 tests under QEMU with -cpu max.
