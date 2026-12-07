#!/usr/bin/env bash
set -euo pipefail

nova_source=$1
kernel_out=$2
clang_bin=$3
kernel_make=$4
pahole=$5
output=$6

if [[ ! -f "$nova_source/kernel/Kbuild" || ! -d "$nova_source/uapi" ]]; then
    echo "Missing SukiSU Nova sources. Sync kernel/xiaomi/taoyao-nova as described in the taoyao README." >&2
    exit 1
fi
nova_commit=$(git -C "$nova_source" rev-parse --short=8 HEAD)

mkdir -p "$(dirname "$output")"
stage=$(mktemp -d "$(dirname "$output")/.nova-build.XXXXXX")
cleanup() {
    rm -r -- "$stage"
}
trap cleanup EXIT
cp -R "$nova_source/kernel" "$nova_source/uapi" "$stage/"

export PATH="$clang_bin:$PATH"
if [[ ! -f "$kernel_out/usr/include/linux/unistd.h" ]]; then
    "$kernel_make" -C "$kernel_out" ARCH=arm64 LLVM=1 headers
fi

# Nova resolves internal kernel symbols in its early userspace loader.
# Keep modpost diagnostics visible and require all strong symbols in vmlinux.
"$kernel_make" -C "$kernel_out" ARCH=arm64 LLVM=1 M="$stage/kernel" PAHOLE="$pahole" \
    CONFIG_KSU=m CONFIG_KPM=n KBUILD_MODPOST_WARN=1 \
    KSU_VERSION=35138 KSU_VERSION_FULL=taoyao-${nova_commit}@main CURL_BIN=false \
    -j6 modules
export LC_ALL=C
llvm-nm --undefined-only "$stage/kernel/kernelsu.ko" |
    awk '$1 == "U" {print $2}' | sort -u > "$stage/needed-symbols"
llvm-nm --defined-only "$kernel_out/vmlinux" |
    awk 'NF >= 3 {print $NF}' | sort -u > "$stage/kernel-symbols"
comm -23 "$stage/needed-symbols" "$stage/kernel-symbols" > "$stage/missing-symbols"
if [[ -s "$stage/missing-symbols" ]]; then
    echo "Nova references symbols absent from the target vmlinux:" >&2
    cat "$stage/missing-symbols" >&2
    exit 1
fi
mv "$stage/kernel/kernelsu.ko" "$output"
