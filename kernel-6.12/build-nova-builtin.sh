#!/usr/bin/env bash
set -euo pipefail

kernel_source=$1
nova_source=$2
prebuilts=$3
product=$4
clang_bin=$5
make_bin=$6
pahole=$7
host_bin=$8
kernel_host_tools=$9
jobs=${NOVA_BUILTIN_JOBS:-12}

kernel_out="$product/obj/KERNEL_OBJ"
susfs="$prebuilts/susfs4ksu"
template="$prebuilts/taoyao-anykernel.zip"
output="$product/nova"

mkdir -p "$output"
stage=$(mktemp -d "$output/.builtin-build.XXXXXX")
trap 'rm -r -- "$stage"' EXIT
source="$stage/source"
build="$stage/build"
mkdir -p "$source" "$build"
git -C "$kernel_source" archive HEAD | tar -xf - -C "$source"
git -C "$source" init -q

# The upstream patch assumes newuname has no Qualcomm compatibility block.
# Adjust its context for taoyao while retaining both implementations.
python3 - "$susfs/50_add_susfs_in_gki-android16-6.12.patch" "$stage/susfs.patch" <<'PY'
from pathlib import Path
import sys

original, output = map(Path, sys.argv[1:])
patch = original.read_text()
old = '@@ -1326,12 +1345,21 @@ static int override_release(char __user *release, size_t len)\n \treturn ret;\n }\n \n'
assert patch.count(old) == 1
patch = patch.replace(old, "@@ -1329,9 +1348,18 @@\n", 1)
old = " \tstruct new_utsname tmp;\n \n \tdown_read(&uts_sem);"
new = (" \tstruct new_utsname tmp;\n #ifdef CONFIG_UTS_QGKI_NETMGRD_COMPAT\n"
       " \tkuid_t euid = current_euid();\n \tchar comm[TASK_COMM_LEN];\n"
       " #endif\n \n \tdown_read(&uts_sem);")
assert patch.count(old) == 1
patch = patch.replace(old, new, 1)
old = " \tup_read(&uts_sem);\n \tif (copy_to_user(name, &tmp, sizeof(tmp)))\n \t\treturn -EFAULT;"
assert patch.count(old) == 1
patch = patch.replace(old, " \tup_read(&uts_sem);\n \n #ifdef CONFIG_UTS_QGKI_NETMGRD_COMPAT", 1)
patch = patch.replace("@@ -1329,9 +1348,18 @@", "@@ -1329,13 +1348,22 @@", 1)
output.write_text(patch)
PY
git -C "$source" apply "$stage/susfs.patch"
cp "$susfs/fs/susfs.c" "$source/fs/"
cp "$susfs"/include/linux/susfs*.h "$source/include/linux/"
mkdir -p "$stage/nova"
cp -R "$nova_source/kernel" "$nova_source/uapi" "$stage/nova/"
ln -s "$stage/nova/kernel" "$source/drivers/kernelsu"
python3 - "$source" "$stage/nova/kernel" <<'PY'
from pathlib import Path
import sys

source, nova = map(Path, sys.argv[1:])
hook = nova / "hook/lsm_hook.c"
text = hook.read_text()
call = '    security_add_hooks(ksu_hooks, ARRAY_SIZE(ksu_hooks), "ksu");'
if call in text:
    assert text.count(call) == 1
    hook.write_text(text.replace(
        call,
        '    static const struct lsm_id ksu_lsm_id = { .name = "ksu", .id = LSM_ID_UNDEF };\n'
        '    security_add_hooks(ksu_hooks, ARRAY_SIZE(ksu_hooks), &ksu_lsm_id);',
    ))

count = source / "include/linux/lsm_count.h"
text = count.read_text()
marker = "#define MAX_LSM_COUNT"
assert text.count(marker) == 2
text = text.replace(marker, "#if IS_ENABLED(CONFIG_KSU)\n#define KSU_LSM_ENABLED 1,\n"
                    "#else\n#define KSU_LSM_ENABLED\n#endif\n\n" + marker, 1)
assert text.count("IPE_ENABLED)") == 1
count.write_text(text.replace("IPE_ENABLED)", "IPE_ENABLED \\\n\t\tKSU_LSM_ENABLED)"))
PY
printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> "$source/drivers/Makefile"
sed -i '/^endmenu/i source "drivers/kernelsu/Kconfig"' "$source/drivers/Kconfig"

cp "$kernel_out/.config" "$build/.config"
"$source/scripts/config" --file "$build/.config" -e KSU -e KSU_SUSFS -d KPM
if [[ -f "$kernel_out/certs/signing_key.pem" ]]; then
    "$source/scripts/config" --file "$build/.config" \
        --set-str MODULE_SIG_KEY "$kernel_out/certs/signing_key.pem"
fi
build_tools=$(dirname "$(dirname "$make_bin")")
export PATH="$clang_bin:$build_tools/bin:$host_bin:$PATH"
export BISON_PKGDATADIR="$build_tools/../common/bison"
export LIBCLANG_PATH="$clang_bin/../lib"
nova_commit=$(git -C "$nova_source" rev-parse --short=8 HEAD)
args=(
    -C "$source" O="$build" ARCH=arm64 LLVM=1 PAHOLE="$pahole"
    LEX="$build_tools/bin/flex" YACC="$build_tools/bin/bison" M4="$build_tools/bin/m4"
    RUSTC="$prebuilts/linux-x86/bin/rustc"
    BINDGEN="$prebuilts/linux-x86/bin/bindgen"
    "HOSTCFLAGS=-I$kernel_host_tools/include"
    "HOSTLDFLAGS=-Wl,-rpath,$kernel_host_tools/lib64 -L$kernel_host_tools/lib64"
    KSU_KERNEL_DIR="$stage/nova/kernel"
    KSU_VERSION=35100 "KSU_VERSION_FULL=v3.0.0-$nova_commit@builtin" CURL_BIN=false
)
"$make_bin" "${args[@]}" olddefconfig
grep -qx 'CONFIG_KSU=y' "$build/.config"
grep -qx 'CONFIG_KSU_SUSFS=y' "$build/.config"
"$make_bin" "${args[@]}" -j"$jobs" Image modules dtbs
"$make_bin" "${args[@]}" -j"$jobs" INSTALL_MOD_PATH="$stage/installed" INSTALL_MOD_STRIP=1 modules_install
bash "$(dirname "$0")/package-nova-builtin.sh" "$source" "$build" "$stage/installed" "$product" "$host_bin" "$template"
