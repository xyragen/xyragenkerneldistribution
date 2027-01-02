# Copyright (C) 2026 Xyragen
# SPDX-License-Identifier: GPL-3.0-or-later

NASM ?= nasm
LD ?= ld
OBJCOPY ?= objcopy
QEMU ?= qemu-system-x86_64
QEMU_ACCEL ?= auto
QEMU_ACCEL_FLAGS := $(shell if [ "$(QEMU_ACCEL)" = kvm ] || { [ "$(QEMU_ACCEL)" = auto ] && [ -r /dev/kvm ] && [ -w /dev/kvm ] && $(QEMU) -accel help 2>/dev/null | grep -qx kvm; }; then echo -accel kvm -cpu host; fi)
PYTHON ?= python3
LLD_LINK ?= lld-link
OVMF_CODE ?= $(firstword $(wildcard /usr/share/edk2/OvmfX64/OVMF_CODE.fd /usr/share/OVMF/OVMF_CODE.fd /usr/share/ovmf/OVMF_CODE.fd /usr/share/edk2-ovmf/x64/OVMF_CODE.fd /usr/share/edk2/x64/OVMF_CODE.fd))
OVMF_VARS ?= $(firstword $(wildcard /usr/share/edk2/OvmfX64/OVMF_VARS.fd /usr/share/OVMF/OVMF_VARS.fd /usr/share/ovmf/OVMF_VARS.fd /usr/share/edk2-ovmf/x64/OVMF_VARS.fd /usr/share/edk2/x64/OVMF_VARS.fd))
DEVICE ?=

BUILD := build
INCLUDES := -I$(BUILD) -I src/kernel/include

-include $(BUILD)/config.mk

KERNEL_SRC := $(shell find src/kernel -name '*.asm')
ifeq ($(CONFIG_SELFTEST),y)
else
KERNEL_SRC := $(filter-out %Tests.asm,$(KERNEL_SRC))
endif
ifeq ($(CONFIG_PRIVACY),y)
else
KERNEL_SRC := $(filter-out src/kernel/privacy/%,$(KERNEL_SRC))
endif
ifeq ($(CONFIG_USERSPACE),y)
else
KERNEL_SRC := $(filter-out src/kernel/userspace/%,$(KERNEL_SRC))
endif
ifeq ($(CONFIG_PCI),y)
else
KERNEL_SRC := $(filter-out src/kernel/drivers/%,$(KERNEL_SRC))
endif
KERNEL_OBJ := $(patsubst src/kernel/%.asm,$(BUILD)/kernel/%.o,$(KERNEL_SRC))
HEADER_DEPS := $(wildcard src/kernel/include/*.inc)
KERNEL_BIN := $(BUILD)/kernel.bin
EFI_BIN := $(BUILD)/bootx64.efi
FAT_IMG := $(BUILD)/fat.img
NVME_IMG := $(BUILD)/nvme.img
EXT4_IMG := $(BUILD)/ext4.img
EXFAT_IMG := $(BUILD)/exfat.img
XKD_IMG := $(BUILD)/xkd.img
QEMU_NVME := -drive file=$(NVME_IMG),format=raw,if=none,id=xkdnvme -device nvme,drive=xkdnvme,serial=XKDNVME

all: $(XKD_IMG)

$(BUILD):
	mkdir -p $(BUILD)

KCONFIG_FILES := Kconfig $(shell find src -name Kconfig) configs/x86_64_defconfig

$(BUILD)/config.inc $(BUILD)/config.mk &: $(KCONFIG_FILES) tools/kconfig.py | $(BUILD)
	$(PYTHON) tools/kconfig.py defconfig configs/x86_64_defconfig

defconfig:
	$(PYTHON) tools/kconfig.py defconfig configs/x86_64_defconfig

olddefconfig:
	$(PYTHON) tools/kconfig.py olddefconfig

menuconfig:
	$(PYTHON) tools/kconfig.py menuconfig

$(BUILD)/userDemo.o: src/user/demo.asm src/user/libxkd.inc $(HEADER_DEPS) | $(BUILD)
	$(NASM) -f elf64 -I src/kernel/include -I src/user -o $@ $<

$(BUILD)/libxkd.o: src/user/libxkd.asm src/user/libxkd.inc $(HEADER_DEPS) | $(BUILD)
	$(NASM) -f elf64 -I src/kernel/include -I src/user -o $@ $<

$(BUILD)/userPkg.o: src/user/pkgmr.asm src/user/libxkd.inc $(HEADER_DEPS) | $(BUILD)
	$(NASM) -f elf64 -I src/kernel/include -I src/user -o $@ $<

$(BUILD)/userDemo.elf: $(BUILD)/userDemo.o $(BUILD)/userPkg.o $(BUILD)/libxkd.o src/user/user.ld
	$(LD) -m elf_x86_64 -T src/user/user.ld -o $@ $(BUILD)/userDemo.o $(BUILD)/userPkg.o $(BUILD)/libxkd.o

$(BUILD)/userExec.o: src/user/execDemo.asm $(HEADER_DEPS) | $(BUILD)
	$(NASM) -f elf64 -I src/kernel/include -o $@ $<

$(BUILD)/userExec.elf: $(BUILD)/userExec.o src/user/user.ld
	$(LD) -m elf_x86_64 -T src/user/user.ld -o $@ $(BUILD)/userExec.o

$(BUILD)/kernel/userspace/user.o: $(BUILD)/userDemo.elf $(BUILD)/userExec.elf

$(BUILD)/kernel/%.o: src/kernel/%.asm $(HEADER_DEPS) $(BUILD)/config.inc
	@mkdir -p $(dir $@)
	$(NASM) -f elf64 $(INCLUDES) -o $@ $<

$(BUILD)/kernel.elf: $(KERNEL_OBJ) src/kernel/linker.ld
	$(LD) -m elf_x86_64 -z max-page-size=0x1000 -T src/kernel/linker.ld -o $@ $(KERNEL_OBJ)

$(KERNEL_BIN): $(BUILD)/kernel.elf
	$(OBJCOPY) -O binary $< $@

$(BUILD)/efiLoader.obj: src/boot/uefi/efiLoader.asm | $(BUILD)
	$(NASM) -f win64 -o $@ $<

$(EFI_BIN): $(BUILD)/efiLoader.obj
	$(LLD_LINK) -subsystem:efi_application -entry:efiMain -nodefaultlib -out:$@ $<

$(FAT_IMG) $(BUILD)/kernelMeta.inc &: $(KERNEL_BIN) $(EFI_BIN) tools/buildImage.py
	$(PYTHON) tools/buildImage.py pack --kernel $(KERNEL_BIN) --efi $(EFI_BIN) --out $(FAT_IMG) --inc $(BUILD)/kernelMeta.inc

$(BUILD)/stage2.bin: src/boot/bios/stage2.asm src/kernel/include/bootInfo.inc $(BUILD)/kernelMeta.inc
	$(NASM) -f bin $(INCLUDES) -o $@ $<

$(BUILD)/mbr.bin: src/boot/bios/mbr.asm | $(BUILD)
	$(NASM) -f bin -DSTAGE2_SECTORS=16 -o $@ $<

$(EXT4_IMG): tools/buildImage.py | $(BUILD)
	$(PYTHON) tools/buildImage.py ext4 --out $@

$(EXFAT_IMG): tools/buildImage.py | $(BUILD)
	$(PYTHON) tools/buildImage.py exfat --out $@

$(XKD_IMG): $(FAT_IMG) $(BUILD)/mbr.bin $(BUILD)/stage2.bin $(EXT4_IMG) $(EXFAT_IMG) tools/buildImage.py
	$(PYTHON) tools/buildImage.py assemble --fat $(FAT_IMG) --mbr $(BUILD)/mbr.bin --stage2 $(BUILD)/stage2.bin --ext4 $(EXT4_IMG) --exfat $(EXFAT_IMG) --out $@

$(NVME_IMG): tools/buildImage.py | $(BUILD)
	$(PYTHON) tools/buildImage.py nvme --out $@

run: $(XKD_IMG) $(NVME_IMG)
	$(QEMU) -machine q35 -m 256M $(QEMU_ACCEL_FLAGS) -drive format=raw,file=$(XKD_IMG) $(QEMU_NVME) -serial stdio -display none -no-reboot

run-uefi: $(XKD_IMG) $(NVME_IMG)
	@if [ -z "$(OVMF_CODE)" ] || [ -z "$(OVMF_VARS)" ]; then echo "run-uefi: OVMF firmware not found; set OVMF_CODE and OVMF_VARS" >&2; exit 1; fi
	cp "$(OVMF_VARS)" $(BUILD)/OVMF_VARS.fd
	$(QEMU) -machine q35 -m 256M $(QEMU_ACCEL_FLAGS) \
		-drive if=pflash,format=raw,readonly=on,file=$(OVMF_CODE) \
		-drive if=pflash,format=raw,file=$(BUILD)/OVMF_VARS.fd \
		-drive format=raw,file=$(XKD_IMG) $(QEMU_NVME) -serial stdio -display none -no-reboot

deps:
	bash tools/setup.sh --check

install: $(XKD_IMG)
	@if [ -z "$(DEVICE)" ]; then echo "usage: make install DEVICE=/dev/sdX" >&2; exit 1; fi
	@if [ ! -b "$(DEVICE)" ]; then echo "install: $(DEVICE) is not a block device" >&2; exit 1; fi
	@if command -v lsblk >/dev/null 2>&1 && lsblk -nr -o MOUNTPOINT "$(DEVICE)" | grep -q .; then echo "install: $(DEVICE) has a mounted partition" >&2; exit 1; fi
	dd if=$(XKD_IMG) of=$(DEVICE) bs=4M conv=fsync status=progress
	sync

test: $(XKD_IMG) $(NVME_IMG)
	bash tests/runQemu.sh bios
	bash tests/runQemu.sh uefi

clean:
	rm -rf $(BUILD)

.PHONY: all run run-uefi test clean defconfig olddefconfig menuconfig deps install
