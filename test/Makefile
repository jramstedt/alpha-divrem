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

LIB_FPU := $(TOP_DIR)/libdivision.a
LIB_INT := $(TOP_DIR)/libdivision_int.a
OBJS    := crt0.o test_divrem.o

# Output artifacts for both FPU and integer-only builds
TARGETS := test_divrem test_divrem_int
ELFS    := $(addsuffix .elf,$(TARGETS))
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
TARGET      ?= test_divrem.bin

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

fpu: test_divrem.bin test_divrem.img
int: test_divrem_int.bin test_divrem_int.img
ecoff: $(ECOFFS)

$(LIB_FPU):
	$(MAKE) -C $(TOP_DIR) libdivision.a

$(LIB_INT):
	$(MAKE) -C $(TOP_DIR) libdivision_int.a

%.o: %.S
	$(CC) $(ASFLAGS) -c $< -o $@

%.o: %.c
	$(CC) $(CFLAGS) -c $< -o $@

# Link FPU and integer-only ELF binaries
test_divrem.elf: $(OBJS) $(LIB_FPU) linker.ld
	$(LD) $(LDFLAGS) $(OBJS) $(LIB_FPU) -o $@

test_divrem_int.elf: $(OBJS) $(LIB_INT) linker.ld
	$(LD) $(LDFLAGS) $(OBJS) $(LIB_INT) -o $@

test_divrem.qemu.elf: $(OBJS) $(LIB_FPU) linker.ld
	$(LD) $(LDFLAGS) --defsym KSEG_BASE=0xfffffc0000000000 $(OBJS) $(LIB_FPU) -o $@

test_divrem_int.qemu.elf: $(OBJS) $(LIB_INT) linker.ld
	$(LD) $(LDFLAGS) --defsym KSEG_BASE=0xfffffc0000000000 $(OBJS) $(LIB_INT) -o $@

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

run-fpu: test_divrem.qemu.elf
	$(QEMU) -M clipper -cpu ev56 -nographic -nic none -kernel $<

run-int: test_divrem_int.qemu.elf
	$(QEMU) -M clipper -cpu ev56 -nographic -nic none -kernel $<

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
	rm -f $(OBJS) $(ELFS) $(BINS) $(IMGS) $(ECOFFS)
