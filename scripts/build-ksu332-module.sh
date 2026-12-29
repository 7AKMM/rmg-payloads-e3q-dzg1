#!/usr/bin/env bash
# Build the KernelSU v3.3.2 Samsung KDP/RKP/DEFEX kernel module in the DDK
# android14-6.1 image and stamp it with the Samsung S928BXXS6DZG1 release
# string so it can be late-loaded on that exact kernel.
#
# Usage (inside ghcr.io/ylarod/ddk-min:android14-6.1-20260828):
#   bash scripts/build-ksu332-module.sh /path/to/patched/KernelSU
set -euo pipefail

SRC="${1:?usage: build-ksu332-module.sh <patched KernelSU source dir>}"
REL="${KERNEL_RELEASE:-6.1.145-android14-11-33419968-abS928BXXS6DZG1}"
cd "$SRC/kernel"

echo "KDIR=$KDIR"
old=$(sed -n 's/^#define UTS_RELEASE "\(.*\)"$/\1/p' "$KDIR/include/generated/utsrelease.h")
test -n "$old"
echo "DDK release: $old -> $REL"
sed -i "s|$old|$REL|g" "$KDIR/include/generated/utsrelease.h" "$KDIR/include/config/kernel.release"
grep UTS_RELEASE "$KDIR/include/generated/utsrelease.h"

# The DDK image usually has no git, so Kbuild uses the fallback version baked
# into the patch (32767 for v3.3.2).  If git is available, the full v3.3.2
# history gives 30000 + 2767 = 32767 as well.
make clean >/dev/null 2>&1 || true
CONFIG_KSU=m \
CONFIG_KSU_SAMSUNG_KDP=y \
CONFIG_KSU_SAMSUNG_RKP=y \
CONFIG_KSU_SAMSUNG_DEFEX=y \
CONFIG_KSU_SAMSUNG_NO_PATCH_TEXT=y \
CC=clang make -j"$(nproc)" 2>&1 | tee build-module.log

if ! grep -Eq 'KernelSU (version|fallback version): 32767' build-module.log; then
  echo "ERROR: module was not built as KernelSU v3.3.2 (expected version code 32767)" >&2
  exit 1
fi

test -s kernelsu.ko
llvm-strip -d kernelsu.ko -o kernelsu-stripped.ko
modinfo kernelsu-stripped.ko | grep -E '^(name|version|vermagic):'

# v3.3.2 added the inode_setxattr hide point. On Samsung RKP it must have a
# kprobe route too, otherwise ksu_lsm_hook() fails and the whole feature rolls
# back. Fail the build if that fallback is missing.
grep -a -q 'selinux_hide: inode_setxattr: kprobe route active' kernelsu-stripped.ko || {
  echo "ERROR: inode_setxattr kprobe fallback missing from module" >&2
  exit 1
}

# ksud embeds this exact path name and picks it for the android14-6.1 KMI.
cp kernelsu-stripped.ko "$SRC/userspace/ksud/bin/aarch64/android14-6.1_kernelsu.ko"
echo "module size: $(stat -c%s kernelsu-stripped.ko)"
sha256sum kernelsu-stripped.ko
