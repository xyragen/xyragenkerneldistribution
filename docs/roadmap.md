# XKD development roadmap

The kernel grows in phases. Each phase ends with a QEMU boot test that passes under Legacy BIOS and UEFI before moving on. Status reflects real, tested code only.

## Phase 1: boot foundation
- [x] Architecture and design documents
- [x] Hybrid disk image builder with FAT16 volume and BIOS MBR/stage two
- [x] Legacy BIOS bootloader into the kernel entry
- [x] UEFI application loader using boot services (file read, memory map, exit boot services)
- [x] Kernel entry into long mode, BSS clear, stack, kernelMain
- [x] Serial and VGA text console, panic output

## Phase 2: CPU and diagnostics
- [ ] CPUID vendor, brand, feature detection and reporting
- [ ] MSR and control register helpers
- [ ] Panic register dump and exception decoding
- [ ] Self test framework and QEMU boot test runner (BIOS + UEFI)

## Phase 3: memory management
- [ ] E820 copy, validation and normalization
- [ ] Bitmap physical page allocator with reservation and zeroing
- [ ] Kernel page tables: map, unmap, translate, large page split, TLB flush
- [ ] Kernel heap with split and coalesce
- [ ] Page fault handling tests

## Phase 4: interrupts and timers
- [ ] GDT/TSS, IDT with exception stubs
- [ ] PIC remap, PIT timer, IRQ dispatch
- [ ] APIC/x2APIC, TSC deadline timer, HPET/ACPI timer fallback
- [ ] Spinlocks with IRQ save/restore

## Phase 5: scheduler and threading
- [ ] Thread create/exit/yield/sleep, context switch
- [ ] Priority queues, normal multilevel feedback, FIFO/RR real time, deadline EDF
- [ ] Priority inheritance mutex
- [ ] Preemption on tick and reschedule checks
- [ ] Affinity mask handling

## Phase 6: configuration and privacy core
- [ ] Kconfig parser and defconfig flow
- [ ] Privacy policy engine and identifier access classes
- [ ] Hardware access firewall core and audit ring
- [ ] Per process capability model foundations (with userspace)

## Phase 7: userspace and system calls
- [ ] Ring 3 transition, user page tables, process model
- [ ] System call interface and validation
- [ ] ELF64 loader, init process, IPC primitives

## Phase 8: storage and filesystems
- [ ] PCIe enumeration, AHCI, NVMe
- [ ] Virtual filesystem interface
- [ ] ext4, FAT32, exFAT, NTFS, Btrfs, XFS drivers in that priority order

## Phase 9: networking
- [ ] Ethernet, ARP, IPv4/IPv6, ICMP, UDP, TCP
- [ ] DHCP, DNS, packet filter, multiqueue receive path

## Phase 10: drivers and platform
- [ ] USB, HID, audio, graphics
- [ ] SMP bringup, APIC per CPU, CPU topology, hotplug
- [ ] NUMA awareness, performance/efficiency core placement
- [ ] ACPI power and thermal management

## Phase 11: performance and hardening
- [ ] Benchmarks for syscall, context switch, packet and storage paths
- [ ] Kernel text/rodata write protection, SMEP/SMAP enforcement
- [ ] 5 level paging in the final page table builder
