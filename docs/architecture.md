# XKD Architecture

XKD (Xyragen Kernel Distribution) is an independently developed x86_64 monolithic kernel written entirely in NASM syntax assembly. It shares no code with Linux, BSD, or any other kernel. Build tools and test scripts live outside the kernel and may use other languages.

The design targets four things at once: raw throughput, low wakeup and syscall latency, hardware privacy, and bounded real time behavior. The kernel stays monolithic for performance (direct calls, no IPC to reach core services) but keeps every subsystem behind a clean call interface in its own module so drivers and policies can be enabled or disabled at build time.

## Goals and constraints

- All kernel code is x86_64 NASM assembly. No C, C++, or Rust in `src/kernel` or `src/boot`.
- One custom bootloader with a Legacy BIOS path and a UEFI path, both handing the kernel the same boot information block.
- AMD and Intel x86_64 CPUs across generations. New features are detected at runtime with CPUID and used only when present, with older behavior as fallback.
- Correctness first. Each subsystem is checked by kernel self tests that run under QEMU in both firmware modes.
- Nothing is called implemented until it has code and a test that passes.

## Repository structure

```
docs/                       architecture, roadmap, testing and compatibility notes
src/boot/bios/              MBR stage and second stage loader
src/boot/uefi/              UEFI application loader
src/kernel/include/         shared NASM constants and boot structure layout
src/kernel/arch/x86_64/     entry, GDT/TSS, CPUID, MSR, paging helpers, interrupt stubs
src/kernel/core/            console, strings, panic, kernel main, self tests
src/kernel/mm/              E820 handling, physical allocator, paging, heap
src/kernel/interrupts/      IDT, PIC, PIT, APIC
src/kernel/scheduler/       threads, ready queues, context switch, mutexes
src/kernel/time/            clocks and timers
src/kernel/config/          Kconfig files
tools/                      image builder, Kconfig tool, test runner
tests/                      QEMU boot tests
build/                      generated files (ignored)
```

## Boot architecture

Both firmware paths produce the same memory layout and the same `bootInfo` structure.

Memory during boot (physical addresses):

| Address | Use |
|---|---|
| 0x0500 | bootInfo block (128 bytes) |
| 0x1000 | E820 memory map, 24 byte entries, up to 120 entries |
| 0x2000-0x7FFF | early identity page tables (PML4, PDPT, four PDs) |
| 0x8000 | BIOS second stage (up to 8 KiB) |
| 0x10000-0x8FFFF | BIOS kernel staging buffer (512 KiB max) |
| 0x90000 | temporary stack before the kernel takes over |
| 0x100000 | kernel image, linked at 1 MiB |

The bootInfo block:

| Offset | Size | Field |
|---|---|---|
| 0 | 8 | magic `XKD1BOOT` |
| 8 | 4 | version (1) |
| 12 | 4 | E820 entry count |
| 16 | 8 | E820 map physical address |
| 24 | 4 | E820 entry size (24) |
| 28 | 4 | flags |
| 32 | 8 | kernel physical base |
| 40 | 8 | kernel flat binary size |
| 48 | 8 | ACPI RSDP address, zero if not found |
| 56 | 8 | BIOS boot drive |
| 64 | 8 | kernel entry reserved field |
| 72 | 16 | loader name, `bios` or `uefi` |

### Legacy BIOS path

1. The MBR at LBA 0 checks INT 13h LBA extensions, reads 16 sectors from LBA 1 to 0x8000 and far jumps there with the boot drive in DL.
2. Stage two enables A20 (keyboard controller method plus fast A20 port), collects the E820 map with INT 15h E820, writes bootInfo and reads the kernel into the 0x10000 staging buffer in 32 KiB chunks using INT 13h extended reads with an embedded LBA and sector count.
3. Stage two enters flat 32-bit protected mode, copies the kernel to 0x100000, sets EBX to the bootInfo pointer, ESP to 0x90000 and jumps to the kernel entry.
4. The kernel entry stub checks CPUID for long mode, builds 4 GiB of 2 MiB identity pages at 0x2000, enables PAE, EFER.LME/NXE and paging, then far jumps to the 64-bit entry.

### UEFI path

1. The firmware runs `EFI/BOOT/BOOTX64.EFI`, a position independent UEFI application written in NASM.
2. It opens the loaded image protocol to get its device handle, opens the simple file system protocol, reads `EFI/XKD/KERNEL.BIN`, requests the UEFI memory map, converts it to E820 entries and writes them to 0x1000.
3. It calls ExitBootServices, copies the kernel to 0x100000, fills bootInfo, switches to a temporary stack and jumps to the 64-bit entry address stored at kernel offset 8.
4. The 64-bit entry reinstalls early identity page tables over the firmware tables, zeroes BSS, loads the kernel GDT and calls `kernelMain`.

### Disk image layout

The build produces one hybrid image: an MBR with one FAT16 partition (type 0x0E) starting at LBA 2048. The FAT volume holds `EFI/BOOT/BOOTX64.EFI` and `EFI/XKD/KERNEL.BIN`. The BIOS MBR and stage two live in the gap between LBA 0 and LBA 2048. The image builder places KERNEL.BIN in contiguous clusters, computes its absolute LBA and sector count, and writes them into `kernelMeta.inc` before stage two is assembled.

## Kernel architecture

Kernel layout at link time: `.text.entry` first at 0x100000, then text, rodata, data and a 16 KiB aligned BSS that the entry zeroes.

Subsystem dependency graph (an arrow means "initializes before and is used by"):

```
console <-- panic <-- everything
bootInfo <-- e820 <-- pmm <-- paging <-- heap <-- scheduler
                         \                 ^
cpuid --> features ----\  +--> interrupts <-- timer <-- scheduler
                                   ^
                                 cpu (GDT/TSS)
privacy policy <-- hardware access firewall <-- syscall boundary (planned)
vfs <-- filesystem drivers (planned)
net core <-- net drivers (planned)
driver core <-- PCIe, NVMe, AHCI, USB, HID, audio, graphics (planned)
```

Initialization order in `kernelMain`:

1. Console (serial COM1 and VGA text)
2. Boot info copy and validation
3. CPU identification and feature detection
4. Memory map normalization, physical page allocator
5. Kernel page tables, heap
6. GDT/TSS, IDT, PIC, PIT timer
7. Scheduler and threads
8. Self tests
9. Subsystem startup (future: VFS, drivers, network, user entry)

## CPU support strategy

- CPUID leaf 0 gives vendor, leaf 1 and leaf 0x80000001 give base and extended feature bits, leaf 7 gives structured extended features, leaves 0x80000002-0x80000004 give the brand string.
- Long mode is mandatory for x86_64; the boot stub still checks for it and halts with a VGA message if absent.
- Paging starts with 2 MiB pages everywhere so it works on every long mode CPU. 1 GiB pages and PCID are used only if CPUID reports them (planned for the final page table builder).
- Five level paging (LA57) is enabled only when built in and reported by CPUID.
- APIC and x2APIC are selected from CPUID and MSR support. PIC and PIT remain as the fallback for older machines and early boot.
- CPU topology is discovered through CPUID leaf 0x1F/0x0B, extended leaves 0x8000001E/0x8000001A on AMD, and ACPI MADT (planned). Performance and efficiency cores are distinguished with CPUID leaf 0x1A and hybrid flags where present (planned).
- Non supported optional features always take a safe path; no unconditional use of AVX, XSAVE, or newer instructions outside guarded code.

## Memory management design

- **E820**: the kernel copies the boot map into a static table and normalizes overlapping usable ranges.
- **Physical allocator**: bitmap over 4 KiB frames up to the configured limit (default 4 GiB, 128 KiB bitmap). Pages are reserved for low memory, the kernel image including BSS, and allocations are zeroed before hand out. A next fit hint reduces scan cost, and a free counter gives exact usage numbers.
- **Paging**: the kernel builds its own page tables. Early boot uses 2 MiB identity pages for the first 4 GiB. The paging module provides page level walk, map, unmap, translation, large page splitting to 4 KiB when a small mapping falls inside a 2 MiB page, and TLB invalidation. Four level (PML4) is the baseline; five level support is compiled in with `CONFIG_X86_5LEVEL` and activated at runtime when LA57 is present.
- **Heap**: implicit free list with boundary tags, 16 byte aligned blocks, splitting, and coalescing on free. The arena grows from the physical allocator in contiguous chunks. Each block has a header (size with used flag) and footer (size), so freeing can merge with both neighbors.
- **Protection**: page tables set present, writable, user and NX flags per mapping; kernel mappings are never user accessible. The heap and PMM reject invalid and double frees.
- **Reclamation**: deferred freeing, page reclaim under pressure, and per NUMA node allocation come with the NUMA work package (planned).

## Interrupts, timers, locking

- GDT has null, kernel code, kernel data, user code, user data and a 64-bit TSS with RSP0 and IST1 for the double fault handler.
- IDT has 256 vectors. Exceptions 0-31 use stubs that normalize the error code and trap number, save all registers, call a common dispatcher and return with IRETQ. Page faults report CR2 and are handled or panic.
- The 8259 PIC is remapped to vectors 32-47 during early boot; the PIT runs at the configured tick rate (default 1000 Hz) on IRQ0. APIC and x2APIC take over when enabled.
- Dispatcher routes IRQs, calls the registered handler, sends EOI and checks for a reschedule request after the handler returns.
- Spinlocks use a test and test-and-set byte with interrupt save/restore. Scheduler structures are protected by a ticket spinlock with IRQ save.

## Scheduler design

Threads have a state (free, ready, running, blocked, dead), policy (normal, round robin, FIFO, deadline), base and effective priority (0 highest, 31 lowest), a virtual runtime for normal threads, remaining time slice, an absolute deadline in ticks for deadline threads, a CPU affinity mask and a per thread stack allocated from the heap.

Ready threads are kept in 32 priority queues plus a 32 bit non empty bitmap. Picking the next thread scans the highest non empty priority allowed by the current CPU affinity mask. Normal threads use a multilevel feedback style policy: they start at their base priority, drop one level when they use a full slice, and are boosted back after an aging period so long runners never starve. Round robin and FIFO real time threads run at priorities 0-7 and always preempt normal threads; same priority FIFO threads keep the CPU until they block, yield or are preempted by a higher priority thread. Deadline threads are selected earliest deadline first across all ready deadline threads and always outrank normal threads.

Preemption happens on every timer tick when the slice expires, when a thread blocks, yields, or when a higher priority thread becomes ready. Context switch saves callee saved registers and flags on the thread stack and swaps stacks. Priority inversion protection uses a mutex with priority inheritance: a blocked owner inherits the highest effective priority of its waiters and recomputes it on unlock. Affinity is respected in the ready queue scan. Multicore load balancing and NUMA placement are designed to build on the same run queue structure (planned SMP phase).

## Privacy subsystem and threat model

Assets: hardware serial numbers and UUIDs, firmware tables, SMBIOS/DMI data, ACPI method results, PCI configuration identifiers, MSR and CPUID leaves that expose platform identity, sensors, and any vendor agent interface (for example Intel ME or AMD PSP mailboxes that the kernel could choose to expose or restrict).

Adversaries: userspace programs that try to fingerprint the machine, compromised firmware that answers kernel queries with identifying data, and remote observers correlating identifiers over a network. Firmware controlled telemetry cannot be stopped by the kernel while the firmware owns the hardware; the kernel can only avoid exposing interfaces and limit data that leaves the OS.

Design: a privacy policy engine in the kernel tracks which identity classes are readable by which capability. By default, raw hardware identifiers require an explicit `CAP_HWID` capability or an allow rule. Queries to SMBIOS, ACPI and PCI identifiers pass through the policy. Firmware telemetry interfaces detected during PCI/ACPI enumeration are kept unbound (never exposed to userspace) unless an allow rule exists. Audit records are written to a ring buffer that survives for inspection. The subsystem does not claim to disable mechanisms the kernel does not control; the documentation lists what is kernel controlled and what is firmware controlled.

## Hardware access firewall and security

- Per process capability set and device access policy evaluated in the syscall and driver open paths.
- Resource rules: PCI device allow/deny by vendor/device/class, MMIO region rules, port IO ranges, MSR writes, and raw block access.
- Capability checks are deny by default for privileged resources; violations are audited.
- Memory isolation: separate user and kernel page tables with user/supervisor and NX bits, SMEP/SMAP when supported, WP enabled.
- Kernel integrity: read only kernel text and rodata mapping, guard pages around kernel stacks, double fault IST stack, and write protection of kernel page tables.
- Syscall boundary validates every pointer and length against the caller address space (planned with userspace phase).

## Networking, filesystems, and drivers

These subsystems share a common pattern: a core registry, independent drivers, and compile time selection through Kconfig. Their detailed designs and interfaces are added in the docs when their implementation starts. Current status is tracked in `docs/roadmap.md`; unimplemented subsystems are never presented as working.

## Configuration system

`Kconfig` files describe options with type (bool/string/int), prompt, default, depends on expression, and help text. `tools/kconfig.py` resolves dependencies, validates expressions, and generates `build/.config`, `build/config.inc` (NASM defines), and `build/config.mk` (object and compiler switches) so every configuration is reproducible from a defconfig file. Options cover architecture features, scheduler policies, memory limits, serial/VGA console, self tests, and later each driver, filesystem, network feature, privacy and security mechanism.

## Testing strategy

Each subsystem registers self tests with the `testPass`/`testFail` helpers. `kernelMain` runs them and prints a machine readable summary on serial. `tests/runQemu.sh` boots the image in QEMU under Legacy BIOS and UEFI (OVMF), captures serial output, fails on missing summary lines, unexpected panics, or failed tests, and uses the isa-debug-exit device for a clean exit code. Tests for failure paths, such as page faults and double frees, run through real exception and validation code, not stubs.
