#!/usr/bin/env bash
set -euo pipefail
src=$1
kout=$2
installed=$3
product=$4
host=$5
template=$6
output="$product/nova"
dts="$kout/arch/arm64/boot/dts/vendor/qcom"
rel=$(cat "$kout/include/config/kernel.release")
mkdir -p "$output"
stage=$(mktemp -d "$output/.builtin-package.XXXXXX")
trap 'rm -r -- "$stage"' EXIT
modlib="$installed/lib/modules/$rel"
flat="$stage/flat/lib/modules/$rel"
selected="$stage/selected/lib/modules/$rel"
mkdir -p "$flat" "$selected"
while IFS= read -r -d '' module; do
    name=${module##*/}
    if [[ -e "$flat/$name" ]]; then
        echo "Duplicate kernel module: $name" >&2
        exit 1
    fi
    cp "$module" "$flat/$name"
done < <(find "$modlib" -name '*.ko' -print0)
cp "$modlib/modules.builtin" "$modlib/modules.builtin.modinfo" "$flat/"
: > "$flat/modules.order"
"$host/depmod" -b "$stage/flat" "$rel"
python3 "$src/scripts/gen_vendor_boot_modules.py" --dir "$flat" --out "$selected" --builtin "$modlib/modules.builtin"
cp "$modlib/modules.builtin" "$modlib/modules.builtin.modinfo" "$selected/"
cp "$selected/modules.load" "$selected/modules.order"
"$host/depmod" -b "$stage/selected" "$rel"
while IFS= read -r -d '' module; do
    version=$(llvm-readelf -p .modinfo "$module" | sed -n 's/^.*vermagic=//p')
    [[ ${version%% *} == "$rel" ]]
done < <(find "$selected" -name '*.ko' -print0)
printf '%s\n' "$rel" > "$selected/kernel.release"
"$host/mkdtimg" create "$stage/dtbo.img" "$dts/taoyao-sm7325-overlay.dtbo"
python3 - "$template" "$stage" "$selected" "$kout/arch/arm64/boot/Image" "$dts/yupik-taoyao.dtb" <<'PY'
from pathlib import Path
import sys
import zipfile

template, stage, modules, kernel, dtb = map(Path, sys.argv[1:])
replacements = {
    'Image': kernel,
    'dtb': dtb,
    'dtbo.img': stage / 'dtbo.img',
    **{f'vmods/{p.name}': p for p in modules.iterdir()
       if p.suffix == '.ko' or p.name in {
           'modules.load', 'modules.load.recovery', 'modules.load.charger',
           'modules.dep', 'modules.alias', 'modules.softdep', 'modules.builtin',
           'modules.builtin.modinfo', 'kernel.release'
       }},
}
with zipfile.ZipFile(template) as src, zipfile.ZipFile(stage / 'AnyKernel3-taoyao-Nova-SUSFS.zip', 'w', compression=zipfile.ZIP_DEFLATED) as out:
    required = {'anykernel.sh', 'tools/ty-lib.sh', 'META-INF/com/google/android/update-binary'}
    if not required.issubset(src.namelist()):
        raise SystemExit('Expected a Meddax taoyao AnyKernel template')
    for info in src.infolist():
        if info.filename not in ('Image', 'dtb', 'dtbo.img', 'version') and not info.filename.startswith('vmods/'):
            out.writestr(info, src.read(info))
    for name, path in replacements.items():
        out.write(path, name)
    out.writestr('version', f"Linux {replacements['vmods/kernel.release'].read_text().strip()}, SukiSU Nova builtin + SUSFS\n")
with zipfile.ZipFile(stage / 'AnyKernel3-taoyao-Nova-SUSFS.zip') as archive:
    assert archive.testzip() is None
PY
"$host/unpack_bootimg" --boot_img "$product/boot.img" --out "$stage/boot" --format mkbootimg > "$stage/boot.args"
python3 - "$host" "$stage" "$kout/arch/arm64/boot/Image" <<'PY'
from pathlib import Path
import shlex
import subprocess
import sys
tools, stage, image = map(Path, sys.argv[1:])
args = shlex.split((stage / 'boot.args').read_text())
args[args.index('--kernel') + 1] = str(image)
subprocess.run([tools / 'mkbootimg', *args, '--output', stage / 'boot-nova-susfs.img'], check=True)
PY
mv "$stage/AnyKernel3-taoyao-Nova-SUSFS.zip" "$stage/boot-nova-susfs.img" "$output/"
