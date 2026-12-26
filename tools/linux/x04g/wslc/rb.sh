#!/bin/bash
# Rebuilds rb.b64 from rb.c, in the build container with this folder at /w. Only needed if rb.c changes.
set -e
cd /tmp
arm-linux-gnueabi-gcc -marm -march=armv7-a -Os -nostdlib -static -ffreestanding -fno-stack-protector \
	-Wl,--build-id=none -Wl,-z,max-page-size=4096 -Wl,-n -s -o rb /w/rb.c
gzip -9nc rb | base64 -w0 > /w/rb.b64
