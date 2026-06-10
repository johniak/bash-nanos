#!/bin/sh
# build.sh — cross-build this bash fork for NanOS, inside the nanos-build container.
#
# Lives in the BASH repo (the fork owns its own port build); NanOS only copies the produced
# bash.nxe into its image. Mounts: /bash = this fork, /src = the NanOS repo (for the cross
# toolchain artifacts: crt0/nxhdr/libc.ndl.a/nx.ld/mknx + libc-glue headers).
#
# Built from a COPY on the container's case-sensitive fs (/tmp/bash-build) to dodge the
# macOS case-insensitivity trap (our -I paths vs bash's own headers). The linked ELF is
# turned into ./bash.nxe (here, next to this script) by NanOS's mknx; NanOS picks it up.
#
# Usage: build.sh [configure|build]   (default: build = configure + make + mknx)
set -e
STAGE=/tmp/bash-build
PHASE="${1:-build}"
HERE=/bash/nanos

echo "== copying bash fork to $STAGE (case-sensitive fs) =="
rm -rf "$STAGE"
cp -a /bash "$STAGE"
cd "$STAGE"

# The container has no autoconf/autoheader. Back-date ONLY the maintainer SOURCES so the
# shipped generated files (configure, config.h.in) count as up-to-date and autoconf/
# autoheader never run. Do NOT future-date configure: config.status is created by ./configure
# at "now", and if configure were newer than config.status, make would loop forever running
# `config.status --recheck` -> configure. Leaving configure at its clone mtime keeps
# config.status strictly newer, so no reconfigure loop.
touch -d '2000-01-01' configure.ac aclocal.m4 configure.in 2>/dev/null || true

export NANOS=/src
export PICO=/opt/picolibc/i686-elf
export CC="$HERE/nx-gcc"

echo "== configure (cross i686-elf + picolibc, NanOS link) =="
# Use a throwaway COPY of the seed cache so configure's write-backs (incl. the CC value)
# never pollute the committed seed and never trip the "CC has changed" guard across runs.
cp "$HERE/config.cache" "$STAGE/config.cache.work"
./configure --host=i686-elf --build="$(./support/config.guess 2>/dev/null || echo x86_64-pc-linux-gnu)" \
	--without-bash-malloc --disable-nls --disable-rpath --disable-net-redirections \
	--cache-file="$STAGE/config.cache.work" \
	2>&1 | tail -40

[ "$PHASE" = configure ] && { echo "== configure-only done =="; exit 0; }

echo "== make =="
# Serial build during the port so the first real error is clean and ordered (no -j
# interleaving); full output to the caller's log (no tail truncation). Flip to -j$(nproc)
# once it builds clean.
make 2>&1

echo "== mknx -> bash.nxe =="
# bash links to ./bash (an ELF); turn it into a NanOS .nxe importing libc.ndl.
/src/bin/mknx "$STAGE/bash" "$HERE/bash.nxe" --need libc.ndl
ls -l "$HERE/bash.nxe"
