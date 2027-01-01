# XKD roadmap

The kernel grows in phases. Each phase ends with the QEMU boot tests passing under Legacy BIOS and UEFI. Status reflects tested code only.

## Phase 1: boot foundation (done)

Architecture and design notes are written. The hybrid disk image builder, FAT16 volume, BIOS MBR and stage two, UEFI loader, kernel entry into long mode, serial and VGA console and panic output are in place and tested.

## Phase 2: CPU and diagnostics (done)

CPU vendor, brand, feature detection and reporting, MSR and control register helpers, panic register dump, exception decoding and the QEMU boot test runner are in place. CPU tests cover vendor, basic features and RDTSC.

## Phase 3: memory management (mostly done)

Done: E820 copy, validation, sorting and merging; bitmap physical page allocator with reservations and zeroing; kernel page tables with map, unmap, translate, large page split and TLB flush; 4 level paging tested; 5 level paging activation on the BIOS path behind CONFIG_CPU_LA57, tested under QEMU with -cpu max; kernel page permissions at 4 KiB granularity with text read only, rodata read only and NX, data and bss writable and NX; heap with split, coalesce, invalid free detection and growth; tests for all of these.

Remaining: page fault handling tests, per NUMA node allocation and reclaim.

## Phase 4: interrupts and timers (partly done)

Done: GDT and TSS with IST1, IDT with 256 exception and IRQ stubs, PIC remap, PIT timer at 1000 Hz, local APIC timer in xAPIC MMIO mode calibrated against PIT channel 2 with PIT fallback, IRQ registration, panic on unhandled exceptions, spinlocks with IRQ save and restore, tests for IDTR, software interrupt gate, timer ticks, APIC timer, spinlock state and interrupt flag restore; a CMOS RTC wall clock with update flag wait, rollover retry, BCD and 12 hour conversion, epoch seconds and a time system call.

Remaining: x2APIC mode, TSC deadline timer, HPET and ACPI timer fallback.

## Phase 5: scheduler and threading (single CPU core done)

Done: thread create, exit, yield and sleep; context switch; per priority real time FIFO and RR queues; deadline threads with earliest deadline first; normal threads with weighted virtual runtime; idle thread; preemption on tick, yield, sleep, block and exit; priority inheritance mutex with direct handoff; tests for real time order, deadline order, normal fairness, sleep and wake, and mutex inheritance.

Remaining: SMP bringup and per CPU queues, load balancing, NUMA placement, performance and efficiency core placement, CPU affinity beyond the stored mask, CPU hotplug.

## Phase 6: configuration and privacy core (partly done)

Done: Kconfig style configuration tool with defconfig, menuconfig, olddefconfig, depends on, select, ranges and generated NASM and make files; wired options for LA57, serial, VGA text, self tests, privacy, physical memory limit, timer rate and scheduler slices; privacy policy engine with six identifier classes, capability bits per class, allow and deny rules, default deny for non kernel subjects, a 32 entry audit ring and counters; self tests for the engine.

Done: per process capability model, with a capability mask in each process entry, inheritance on fork, a caps system call that can only drop bits, and the hwid system call passing the calling process mask to the privacy engine.

Done: device binding is privacy gated: pciBindDrivers takes a subject and capability mask and checks the PCI class before it binds any device, so a denied subject leaves every device unbound. Remaining: hardware access firewall and query hooks in the SMBIOS, ACPI, CPUID and MSR paths.

## Phase 7: userspace and system calls (core done)

Done: user page tables for 4 and 5 level paging that share kernel mappings, per thread CR3 and TSS RSP0 switching in the scheduler, ring 3 entry through iretq, an int 0x80 system call gate at DPL 3, an ELF64 loader for PT_LOAD segments with page level read, write and NX rights, calls for write, exit, getpid, yield, sleep, hwid (goes through the privacy engine), getticks, pipe create, write, read and close, fork and wait, eight kernel pipes of 512 bytes each, blocking pipe reads, page by page user copy helpers that reject unmapped pages, user address space teardown, a process table with exit status and child root cleanup, address space cloning for fork, an ELF64 ring 3 demo program that exercises all of these, a timer preemption test on a long ring 3 loop, and self tests under BIOS, UEFI and 5 level paging.

Done: ring 3 exception handling that kills the faulting process with status 128 + vector and keeps the kernel running, per process file descriptor table and file system calls, exec that loads an ELF file from the ramfs into a fresh address space and replaces the current process image while keeping the pid, mkdir and unlink calls for directories, per process capabilities, pipes owned by a process and closed on exit, open file table inheritance on fork with private descriptor and offset copies, and process groups with default pid group ids, join rules, fork inheritance and setpgid and getpgid calls.

Done: demand paging with a brk system call that sets the process heap break, a page fault handler that maps zeroed pages on demand for ring 3 accesses inside the break range or in the stack growth range below the initial stack page, a guard page below the stack growth range, break inheritance on fork, break reset and fresh address space on exec, and a fresh address space with its own heap per demo run.

Remaining: page reclaim.

## Phase 8: drivers, storage and filesystems (partly done)

Done: PCI configuration space reads through ports 0xCF8 and 0xCFC with bounds checks, bus scan with multifunction handling, and a privacy gated vendor and device read for PCI identifiers; a ramfs in-memory file system with paths up to 48 bytes, files and directories, create, mkdir, lookup, unlink, write, read, truncate and size (files up to 8192 bytes), 8 open file slots per process and open, close, read, write, mkdir and unlink file system calls, with kernel and ring 3 tests under BIOS, UEFI and 5 level paging. Directories require an existing parent, an open of a directory is rejected, and a non-empty directory cannot be unlinked.

Done: readdir and rename, at the kernel layer and as system calls, plus stat and seek calls for file type, size and descriptor offset, an AHCI SATA block driver with controller and port setup, IDENTIFY and polled READ DMA sector reads through pciConfigWrite32, and a read only FAT16 driver with 8.3 path lookup, cluster chains and partial file reads. readdir lists direct children by index and returns the name length, 0 at the end or -1, and a zero path length lists the implicit root. Paths reject a leading slash and a trailing slash, new nodes have zeroed data so write gaps read as zero, open descriptors carry a 16 bit node generation tag so unlink and slot reuse cannot alias an open file, read and write descriptor calls clamp transfers to their 1024 byte buffer, rename rejects a missing source, an existing target, a missing new parent and a directory moved inside itself, and rewrites child paths when a directory is renamed.

Done: a PCI device registry of up to 64 functions with bus, slot, function, ids, class code, BAR0, IRQ line and driver id, a scan of all buses and the multifunction bit, class lookup and driver binding rules that bind the AHCI controller.

Done: an AHCI write path with WRITE DMA (0xCA, LBA28) and FLUSH CACHE (0xE7), tested by rewriting sector 2048 with its own bytes, flushing, reading back and comparing. The FAT16 driver reads long file names from LFN entries with checksum validation, UTF-8 path decoding to UTF-16 code units, case-insensitive ASCII matching, exact non-ASCII matching and 8.3 alias fallback, and the image contains a long name test file. FAT16 has a write path: fat16WriteFile creates or replaces a file, truncates the old chain, allocates clusters in every FAT copy, zero pads the last sector and writes the directory entry. Long names get LFN entries decoded from UTF-8 (including surrogate pairs) with a checksum and a generated 8.3 alias such as NAME~1.TXT, with a suffix retry on alias conflict; invalid UTF-8 is rejected. fat16DeleteFile frees the chain and removes the matching LFN run and the short entry. The write test covers write, read back, shorten, truncate, create, replace, delete, long name aliases, a non-ASCII UTF-8 name and rejects, and restores the image contents.

Done: a FAT32 driver on partition 1: FAT32 BPB validation, 28 bit cluster chains, 32 bit directory entries, long file name lookup with UTF-8 to UTF-16 matching, checksum and 8.3 alias fallback, subdirectory lookup and reads up to the byte limit. FAT32 has a write path: fat32WriteFile replaces or creates files, frees old chains, allocates clusters in every FAT copy, zeroes the tail sector and handles LFN creation from UTF-8 with generated aliases and a suffix retry, and rejects invalid UTF-8. fat32DeleteFile frees the chain and removes the matching LFN run. Directories grow by a zeroed cluster when full and shrink again when empty trailing clusters remain. The image has a FAT32 partition with a short name file, a two cluster long name file, a subdirectory file, a zero size TMP.TXT and a non-ASCII UTF-16 long name file. The tests cover mount, non-ASCII name reads, a cluster boundary read, rejects, write, read back, shorten, truncate, create, delete, long name aliases, a four byte UTF-8 name, directory growth and shrink, and image restore.

Done: an NVMe block driver through the PCI registry: enables memory space and bus mastering, reads the 64 bit BAR, maps four MMIO pages uncached and NX, disables and resets the controller, sets up an admin queue pair and one I/O queue pair with 16 entries each in single DMA pages, runs Identify Controller and Identify Namespace, and issues polled NVM Read, NVM Write and Flush commands. Under UEFI the 64 bit BAR sits above 512 GiB, so the driver maps it in a kernel MMIO window at 0x5000000000 in the low top level slot and keeps the top level slot of the user region empty. The tests check controller init, block size and count, serial and model strings, a sector read marker, an out of range read reject, cached init, sector write with flush, read back compare, restore and an out of range write reject.

Done: a virtual filesystem layer with an ops table dispatch and mount points: four mount slots with longest prefix routing on component boundaries, a fresh ramfs instance per mount, mount validation on an existing empty directory, nested mounts, unmount that rejects a mount with a mount below it, exact mount path stat as a directory and readdir of the mounted root, cross mount rename reject, composite node ids that carry the mount slot and packed descriptors that add the mount slot beside the raw id and generation, with tests under BIOS and UEFI.

Remaining: drivers for ext4, exFAT, NTFS, Btrfs and XFS in that order.

## POSIX compatibility (in progress)

Done: POSIX error numbers in src/kernel/include/errno.inc and negative error returns from system calls: unknown calls return -ENOSYS, bad user pointers return -EFAULT, bad descriptors return -EBADF, and file, process, pipe and memory calls return specific error numbers such as ENOENT, EEXIST, EISDIR, ENOTEMPTY, EINVAL, EPERM, ECHILD, EAGAIN, ENOMEM, EMFILE, ENFILE, ENAMETOOLONG, ENOEXEC and E2BIG. The ring 3 demo checks these returns.

Remaining: standard file descriptors 0, 1 and 2, unified pipe descriptors, wait status encoding, argv and envp on execve, signals, file permissions and ownership, chdir and getcwd, a C library ABI and a POSIX conformance test suite.

## Phase 9: networking (planned)

Ethernet, ARP, IPv4, IPv6, ICMP, UDP, TCP, DHCP, DNS, packet filter and multiqueue receive path.

## Phase 10: drivers and platform (planned)

USB, HID, audio, graphics, ACPI power and thermal management.

## Phase 11: performance and hardening (partly done)

Done: kernel text and rodata write protection, NX for kernel data, heap and user pages, SMEP and SMAP enabled when CPUID reports them, tests for the page permissions and CR4 bits, 5 level paging verification under QEMU with -cpu max.

Remaining: benchmarks for syscall, context switch, packet and storage paths, and guard pages.
