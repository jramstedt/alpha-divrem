# Makefile for alpha-divrem
# Copyright 2026, Janne Ramstedt
# SPDX-License-Identifier: CC-BY-4.0

CROSS   ?= alpha-linux-gnu-
CC      := $(CROSS)gcc
LD      := $(CROSS)ld
AR      := $(CROSS)ar

CFLAGS  := -mcpu=ev56 -ffreestanding -fno-builtin -O2 -Wall -Wextra
ASFLAGS := -mcpu=ev56
LDFLAGS := -T linker.ld -nostdlib

#export CROSS CFLAGS ASFLAGS LDFLAGS

.PHONY: all fpu int lib test clean

all: lib fpu int

lib: libdivision.a libdivision_int.a

libdivision.a: division.S
	$(CC) -c $(ASFLAGS) -DUSE_FPU division.S -o division_fpu.o
	$(AR) rcs $@ division_fpu.o

libdivision_int.a: division.S
	$(CC) -c $(ASFLAGS) division.S -o division_int.o
	$(AR) rcs $@ division_int.o

fpu: libdivision.a
	$(MAKE) -C test fpu

int: libdivision_int.a
	$(MAKE) -C test int

test: fpu int
	$(MAKE) -C test test

clean:
	rm -f *.o *.a
	$(MAKE) -C test clean
