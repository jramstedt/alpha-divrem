# Makefile for alpha-divrem
# Copyright 2026, Janne Ramstedt
# SPDX-License-Identifier: CC-BY-4.0

CROSS   ?= alpha-linux-gnu-
CC      := $(CROSS)gcc
LD      := $(CROSS)ld
AR      := $(CROSS)ar

CPUS	:= ev56 ev67
CFLAGS  := -ffreestanding -fno-builtin -O2 -Wall -Wextra
ASFLAGS :=
LDFLAGS := -T linker.ld -nostdlib

#export CROSS CFLAGS ASFLAGS LDFLAGS

.PHONY: all fpu int lib test clean

all: lib fpu int

lib: $(foreach cpu,$(CPUS),libdivision_$(cpu)_fpu.a libdivision_$(cpu)_int.a)

division.o: division.S
	$(CC) -c $(ASFLAGS) -mcpu=ev56 $< -o $@

libdivision_%_int.a: division.o division_%.S
	$(CC) $(ASFLAGS) -mcpu=$* -c division_$*.S -o division_$*_int.o
	$(AR) rcs $@ division.o division_$*_int.o

libdivision_%_fpu.a: division.o division_%.S
	$(CC) $(ASFLAGS) -mcpu=$* -DUSE_FPU -c division_$*.S -o division_$*_fpu.o
	$(AR) rcs $@ division.o division_$*_fpu.o

fpu: $(foreach cpu,$(CPUS),libdivision_$(cpu)_fpu.a)
	$(MAKE) -C test fpu

int: $(foreach cpu,$(CPUS),libdivision_$(cpu)_int.a)
	$(MAKE) -C test int

test: fpu int
	$(MAKE) -C test test

clean:
	rm -f *.o *.a
	$(MAKE) -C test clean
