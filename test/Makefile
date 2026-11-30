# test/Makefile - Freestanding ELF, SRM boot image, & QEMU targets
# Copyright 2026, Janne Ramstedt
# SPDX-License-Identifier: CC-BY-4.0

CROSS   ?= alpha-linux-gnu-
CC      := $(CROSS)gcc
LD      := $(CROSS)ld
OBJCOPY := $(CROSS)objcopy
QEMU    := qemu-system-alpha
PYTHON  := python3

CFLAGS  ?= -mcpu=ev56 -ffreestanding -fno-builtin -O2 -Wall -Wextra
ASFLAGS ?= -mcpu=ev56
LDFLAGS ?= -T linker.ld -nostdlib
TOP_DIR ?= ..

CPUS    := ev56 ev67
OBJS    := crt0.o test_divrem.o

# Output artifacts for all CPU (ev56, ev67) and mode (fpu, int) combinations
TARGETS_FPU := $(foreach cpu,$(CPUS),test_divrem_$(cpu)_fpu)
TARGETS_INT := $(foreach cpu,$(CPUS),test_divrem_$(cpu)_int)
TARGETS     := $(TARGETS_FPU) $(TARGETS_INT)

ELFS    := $(addsuffix .elf,$(TARGETS))
QEMU_ELFS := $(addsuffix .qemu.elf,$(TARGETS))
BINS    := $(addsuffix .bin,$(TARGETS))
IMGS    := $(addsuffix .img,$(TARGETS))
ECOFFS  := $(addsuffix .ecoff,$(TARGETS))

# Network & Alpha configuration variables
BOOT_MODE   ?= proxy
IFACE       ?= eth0
SUBNET_IP   ?= 192.168.1.0
ALPHA_MAC   ?= 08:00:2b:xx:xx:xx
ALPHA_IP    ?= 192.168.1.250
ALPHA_NIC   ?= ewa0
TARGET      ?= test_divrem_ev56_fpu.bin

# Common dnsmasq arguments shared by both modes
DNSMASQ_COMMON = \
	--no-daemon \
	--conf-file=/dev/null \
	--interface=$(IFACE) \
	--bind-interfaces \
	--port=0 \
	--dhcp-ignore=tag:!known \
	--dhcp-boot=$(TARGET) \
	--enable-tftp \
	--tftp-root=$(CURDIR) \
	--log-dhcp

# Mode-specific dnsmasq arguments
ifeq ($(BOOT_MODE),proxy)
	DNSMASQ_MODE_ARGS = \
		--dhcp-range=$(SUBNET_IP),proxy \
		--dhcp-no-override \
		--dhcp-host=$(ALPHA_MAC),set:known
else ifeq ($(BOOT_MODE),static)
	DNSMASQ_MODE_ARGS = \
		--dhcp-range=$(SUBNET_IP),static \
		--bootp-dynamic \
		--dhcp-host=$(ALPHA_MAC),$(ALPHA_IP),set:known
else
	$(error Invalid BOOT_MODE '$(BOOT_MODE)'. Use 'proxy' or 'static')
endif

.PHONY: all fpu int ecoff test run run-fpu run-int netboot clean

# Default target builds both QEMU binaries and native SRM boot images
all: $(BINS) $(IMGS)

fpu: $(addsuffix .bin,$(TARGETS_FPU)) $(addsuffix .img,$(TARGETS_FPU))
int: $(addsuffix .bin,$(TARGETS_INT)) $(addsuffix .img,$(TARGETS_INT))
ecoff: $(ECOFFS)

$(TOP_DIR)/libdivision_%_fpu.a:
	$(MAKE) -C $(TOP_DIR) libdivision_$*_fpu.a

$(TOP_DIR)/libdivision_%_int.a:
	$(MAKE) -C $(TOP_DIR) libdivision_$*_int.a

%.o: %.S
	$(CC) $(ASFLAGS) -c $< -o $@

%.o: %.c
	$(CC) $(CFLAGS) -c $< -o $@

# Link native SRM ELF binaries for any CPU (ev56, ev67) and mode (fpu, int)
test_divrem_%_fpu.elf: $(OBJS) $(TOP_DIR)/libdivision_%_fpu.a linker.ld
	$(LD) $(LDFLAGS) $(OBJS) $(TOP_DIR)/libdivision_$*_fpu.a -o $@

test_divrem_%_int.elf: $(OBJS) $(TOP_DIR)/libdivision_%_int.a linker.ld
	$(LD) $(LDFLAGS) $(LDFLAGS_EXTRA) $(OBJS) $(TOP_DIR)/libdivision_$*_int.a -o $@

# Link QEMU ELF binaries (HWRPB at physical 0x0 -> KSEG_BASE=0xfffffc0000000000)
test_divrem_%_fpu.qemu.elf: $(OBJS) $(TOP_DIR)/libdivision_%_fpu.a linker.ld
	$(LD) $(LDFLAGS) --defsym KSEG_BASE=0xfffffc0000000000 $(OBJS) $(TOP_DIR)/libdivision_$*_fpu.a -o $@

test_divrem_%_int.qemu.elf: $(OBJS) $(TOP_DIR)/libdivision_%_int.a linker.ld
	$(LD) $(LDFLAGS) --defsym KSEG_BASE=0xfffffc0000000000 $(OBJS) $(TOP_DIR)/libdivision_$*_int.a -o $@

# Extract raw binary images for SRM BOOTP/TFTP netboot
%.bin: %.elf
	$(OBJCOPY) -O binary $< $@

# Wrap each .bin with a 512-byte checksummed SRM LBA 0 boot block
%.img: %.bin
	$(PYTHON) -c 'import struct; \
	p = open("$<", "rb").read(); \
	s = (len(p) + 511) // 512; \
	p = p.ljust(s * 512, b"\x00"); \
	b = bytearray(512); \
	struct.pack_into("<QQQ", b, 480, s, 1, 0); \
	struct.pack_into("<Q", b, 504, sum(struct.unpack("<63Q", b[:504])) & 0xFFFFFFFFFFFFFFFF); \
	open("$@", "wb").write(b + p)'

# Convert ELF to ECOFF for debug monitor
%.ecoff: %.elf
	$(OBJCOPY) -O ecoff-littlealpha $< $@ 2>/dev/null || elf2ecoff $< $@

# Run both test suites in QEMU system emulation (Clipper EV56)
test run: run-fpu run-int

run-fpu: $(addsuffix .qemu.elf,$(TARGETS_FPU))
	@for cpu in $(CPUS); do \
		echo "=== QEMU -cpu $${cpu}: test_divrem_$${cpu}_fpu.qemu.elf ==="; \
		$(QEMU) -M clipper -cpu $${cpu} -nographic -nic none -kernel test_divrem_$${cpu}_fpu.qemu.elf || exit 1; \
	done

run-int: $(addsuffix .qemu.elf,$(TARGETS_INT))
	@for cpu in $(CPUS); do \
		echo "=== QEMU -cpu $${cpu}: test_divrem_$${cpu}_int.qemu.elf ==="; \
		$(QEMU) -M clipper -cpu $${cpu} -nographic -nic none -kernel test_divrem_$${cpu}_int.qemu.elf || exit 1; \
	done

netboot: $(TARGET)
	@echo "========================================================"
	@echo "  Alpha SRM Console Commands (NIC: $(ALPHA_NIC))"
	@echo "========================================================"
	@echo "  >>> set $(ALPHA_NIC)_protocols bootp"
	@echo "  >>> init"
	@echo "  >>> boot $(ALPHA_NIC)"
	@echo ""
	@echo "  (Or boot directly without saving to NVRAM:)"
	@echo "  >>> boot $(ALPHA_NIC) -proto bootp"
	@echo "========================================================"
	@echo "Starting $(BOOT_MODE) BOOTP/TFTP for $(TARGET) on $(IFACE)..."
	sudo dnsmasq $(DNSMASQ_COMMON) $(DNSMASQ_MODE_ARGS)

clean:
	rm -f $(OBJS) $(ELFS) $(QEMU_ELFS) $(BINS) $(IMGS) $(ECOFFS)
