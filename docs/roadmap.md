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

Done: ring 3 exception handling that kills the faulting process with status 128 + vector and keeps the kernel running, per process file descriptor table and file system calls, exec that loads an ELF file from the ramfs into a fresh address space and replaces the current process image while keeping the pid, mkdir and unlink calls for directories, per process capabilities, pipes owned by a process and closed on exit, open file table inheritance on fork with shared open file descriptions, and process groups with default pid group ids, join rules, fork inheritance and setpgid and getpgid calls.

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

Done: a read only ext4 driver on partition 2 of the AHCI disk: MBR partition scan with superblock magic 0xEF53, superblock validation for 1024 to 4096 byte blocks, 128 to 1024 byte inodes and 32 byte group descriptors, rejection of journal, 64 bit, htree directory and other unsupported incompatible features, inode lookup through group descriptors, extent trees of depth 0 and up through index nodes, holes and unwritten extents, case sensitive linear directory lookup across multiple blocks, regular file reads with byte limits, and stat output for type, size, mode permission bits, uid and gid. The test image is built by tools/buildImage.py with mke2fs and debugfs and has small, long name, nested, non-ASCII and multi-block files, a fragmented file with holes and a depth 1 extent tree, and a directory spanning two blocks. The tests cover mount, all reads, pattern and hole checks, lookup in both directory blocks, stat fields, missing paths, directory reads, leading, trailing and double slash rejects and case mismatch.

Done: a read only exFAT driver on partition 3 of the AHCI disk: MBR partition scan for the EXFAT boot signature, boot sector validation for the zeroed reserved area, revision 0x0100, 512 byte sectors, a cluster shift up to 3, 1 or 2 FATs with active FAT selection, FAT length covering the cluster count, FAT and cluster heap bounds, volume bounds and a valid root cluster; directory parsing of entry sets with a file entry 0x85, a stream extension 0xC0 and 0xC1 name entries, validation of the set size, secondary count and name entry types, UTF-8 path decoding to UTF-16 code units with ASCII case folding, skipped volume label entries, path traversal from the root cluster, file reads through 32 bit FAT chains or contiguous NoFatChain runs, byte limits, empty files, and stat output with read only mode bits. The exFAT volume is built by tools/buildImage.py with a checksummed boot region, a backup boot region and files covering a short name, a long name, a non-ASCII name, a nested file, a contiguous three cluster file, a fragmented four cluster FAT chain and an empty file. The tests cover mount, all reads, pattern checks, byte limits, stat fields, missing paths, directory reads, bad path forms and zero lengths.

Remaining: drivers for NTFS, Btrfs and XFS, and an ext4 write path, in that order.

## POSIX compatibility (in progress)

Done: POSIX error numbers in src/kernel/include/errno.inc and negative error returns from system calls: unknown calls return -ENOSYS, bad user pointers return -EFAULT, bad descriptors return -EBADF, and file, process, pipe and memory calls return specific error numbers such as ENOENT, EEXIST, EISDIR, ENOTEMPTY, EINVAL, EPERM, ECHILD, EAGAIN, ENOMEM, EMFILE, ENFILE, ENAMETOOLONG, ENOEXEC, EPIPE and E2BIG. The ring 3 demo checks these returns.

Done: standard descriptors 0, 1 and 2 per process: descriptor 0 is a console input end that reads end of file, descriptors 1 and 2 write to the console, the wrong direction fails with EBADF, open allocates the lowest free descriptor and lseek on a special descriptor returns ESPIPE. Descriptor entries hold packed vfs ids or special console and pipe markers, and exec keeps open descriptors.

Done: reference counted POSIX pipes through the pipe2 system call (30), which writes a read descriptor and a write descriptor to a user pair. read and write on pipe descriptors block one tick while the buffer is full or empty with the other end open, return 0 at end of file after every writer closes, return -EPIPE when no reader remains and reject lseek with ESPIPE. Close and process exit drop endpoint references, and fork adds a reference for each inherited pipe end so a parent and child share the pipe.

Done: POSIX wait status encoding: process exit stores the status in bits 8 to 15 and signal termination stores the signal number in bits 0 to 6. Ring 3 page faults, general protection faults, invalid instructions, divide errors and debug exceptions kill the process with SIGSEGV, SIGILL, SIGFPE or SIGTRAP. A caught signal entered through a user handler receives the saved register frame, and sigreturn resumes from the frame the handler leaves. The demo checks the encoded status for normal exits, fork children, exec and signal kills.

Done: uname (31) fills six 65 byte fields for sysname, nodename, release, version, machine and domain name. getppid (32), setsid (33) and getsid (34) manage parent and session ids; fork inherits the session id and a new process starts in its own session.

Done: per process working directory with absolute and relative path resolution. A leading slash selects an absolute path, a relative path is joined with the working directory, chdir (35) requires an existing directory and stores it, getcwd (36) copies a NUL terminated absolute path and returns its length or ERANGE. The path based calls open, exec, mkdir, unlink, readdir, rename and stat all resolve through the same helper.

Done: file permissions and ownership. Nodes store mode, uid and gid, stat reports a 24 byte record with type, size, mode, uid and gid, and creation applies the process umask to default modes 0666 for files and 0777 for directories and sets the caller as owner. chmod (37) changes modes for root or the owner, chown (38) changes owner and group for root, umask (39) returns and sets the mask, and getuid, getgid, setuid and setgid (40 to 43) manage process credentials. open checks read and write permission for non-root callers and returns EACCES.

Done: kill (44) with permission and existence checks, signal 0 probing, a per process pending signal mask, and pending signal delivery when the target returns from a system call. SIGKILL and other fatal signals mark the target a zombie and wait reports the signal number.

Done: execve (45) with argv and envp blocks. A block is a count followed by pointer and length pairs; the kernel builds argc, argv pointers, a terminating NULL, envp pointers, a terminating NULL and the NUL terminated strings on the new user stack and passes the initial stack pointer to the new image. A zero argv block passes the path as the single argument and a zero envp block passes an empty environment. Blocks are limited to 8 entries and 120 bytes per string and return E2BIG when exceeded.

Done: per descriptor access flags, O_APPEND and descriptor duplication. open stores read, write and append flags for each descriptor and rejects wrong direction calls with EBADF. O_APPEND moves the write offset to the current file size before each write. Descriptor entries reference a refcounted open file description that holds the shared file offset. dup (46) returns the lowest free slot that shares the open file description and copies the descriptor flags, dup2 (47) closes the target when open and installs a shared reference to the source, fork shares each inherited open file description through procCopyFds, and close and process exit release the reference and free the description at zero. Duplicate pipe ends also add a pipe reference.

Done: signal dispositions, masks and sigreturn. sigaction (48) stores a handler and restorer pair per signal with SIG_DFL, SIG_IGN and handler values; SIGKILL and invalid numbers return EINVAL. sigmask (49) blocks, unblocks or replaces the signal mask and keeps SIGKILL unblocked. On syscall return the kernel delivers the lowest unblocked pending signal, runs SIG_IGN handlers as no-ops, terminates on default actions and for handlers builds a register frame on the user stack, enters the handler with the signal number and frame pointer, and blocks that signal until sigreturn (50) restores the saved frame and mask. Blocking pipe reads and writes return EINTR when an unblocked pending signal exists.

Done: directory permission checks. Path resolution checks the execute bit of every existing directory prefix for non-root callers; readdir requires read permission on the directory; create, mkdir, unlink and both rename paths check write and search permission on the parent directory. wait and sleep return EINTR when an unblocked pending signal exists, like blocking pipe calls.

Done: a user space C ABI wrapper library in src/user/libxkd.asm with libxkd.inc. Wrappers follow the System V AMD64 calling convention for string and memory helpers strlen, strcmp, strcpy, strncpy, strcat, strchr, memcpy, memset, memcmp and memmove, write, read, open with POSIX flag mapping to kernel flags, close, getpid, getppid, fork, waitpid, _exit, setsid, getsid, setpgid, getpgid, pipe, dup, dup2, kill, sigaction, sigprocmask, unlink, mkdir, chdir, getcwd, stat, umask, lseek, chmod, chown, rename, getuid, getgid, setuid, setgid, uname, time, sched_yield, brk, sbrk and execve. execve builds the kernel argv and envp blocks from NULL terminated arrays. Negative kernel results set the global errno and return -1. The ring 3 demo links the library and exercises the wrappers.

Done: buffered standard I/O and the printf family in src/user/libxkd.asm: sleep in seconds at 1000 ticks per second with signal interruption, malloc, free, calloc and realloc over a first fit free list on the sbrk heap with 16 byte alignment, block splitting and adjacent free block coalescing, overflow and out of memory failure, opendir, readdir and closedir over the readdir system call with directory validation and a dirent layout, and snprintf, sprintf, printf, puts and putchar with one formatter that supports %c, %s, %d, %i, %u, %x, %X, %p and %%, width, zero padding, left alignment and the l, z and h length letters. Variadic wrappers read register and stack arguments only as the format needs them. The ring 3 demo checks sleep timing, allocation and reuse, calloc zeroing, allocation failure, directory stream listing and errors, formatted output, truncation and return values.

Done: user-space package management. The kernel handles storage only: block drivers, the virtual filesystem, filesystem drivers and the file system calls. Package logic lives in a ring 3 program, src/user/pkgmr.asm, linked into the demo. It installs a binary package file into pkg/<name>, lists installed packages from pkgdb, and removes a package together with its files and database record, using only the kernel file system calls. The demo tests install, file read back, listing, duplicate install reject, missing package reject, corrupt package reject, remove and node cleanup.

Remaining: an external POSIX conformance test suite.

## Phase 9: networking (planned)

Ethernet, ARP, IPv4, IPv6, ICMP, UDP, TCP, DHCP, DNS, packet filter and multiqueue receive path.

## Phase 10: drivers and platform (planned)

USB, HID, audio, graphics, ACPI power and thermal management.

## Phase 11: performance and hardening (partly done)

Done: kernel text and rodata write protection, NX for kernel data, heap and user pages, SMEP and SMAP enabled when CPUID reports them, tests for the page permissions and CR4 bits, 5 level paging verification under QEMU with -cpu max.

Remaining: benchmarks for syscall, context switch, packet and storage paths, and guard pages.
