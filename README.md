# Device configuration for Xiaomi 12 lite (taoyao)

The Xiaomi 12 lite (codenamed _"taoyao"_) is a high-end smartphone from Xiaomi. It was released in July 2022.

## Device specifications

| Feature                 | Specification                                                                                                                       |
|:------------------------|:------------------------------------------------------------------------------------------------------------------------------------|
| Chipset                 | Qualcomm SM7325 Snapdragon 778G (6nm)                                                                                               |
| CPU                     | Octa-core (4x2.4 GHz Kryo 670 & 4x1.8 GHz Kryo 670)                                                                                 |
| GPU                     | Adreno 642L                                                                                                                         |
| Memory                  | 6/8 GB (LPDDR4X)                                                                                                                    |
| Storage                 | 128/256 GB UFS 2.2                                                                                                                  |
| Shipped Android Version | Android 12, MIUI 13                                                                                                                 |
| Battery                 | Li-Po 4300 mAh, non-removable                                                                                   |
| Display                 | 6.55 inch, 2400x1080 (20:9 ratio), 120hz, AMOLED, 68B colors, 120Hz, Dolby Vision, HDR10+, 950 nits (peak), (~402 ppi density) |
| Rear Camera 1           | 108 MP, f/1.9, 26mm (wide), 1/1.52", 0.7µm, PDAF                                                                                     |
| Rear Camera 2           | 8 MP, f/2.2, 120˚ (ultrawide), 1/4.0", 1.12µm                                                                                       |
| Rear Camera 3           | 2 MP, f/2.4, (macro)                                                                             |
| Front Camera            | 32 MP, f/2.5, (wide), 1/2.8", 0.8µm, AF                                                                                            |
| Fingerprint             | Under display, Optical                                                                                                                         |


## Device picture

![Xiaomi 12 lite](https://fdn2.gsmarena.com/vv/pics/xiaomi/xiaomi-12-lite-05.jpg)

Copyright (C) 2025 LineageOS

## Building crDroid with the Meddax 6.12 kernel

This branch uses the Meddax v0.32 source. SukiSU Nova is built as a separate
LKM for optional root. In your existing local manifest, point the taoyao
device project at this branch and add the 6.12 kernel under `<manifest>`.
Add the Nova project if you want to produce the optional LKM. Keep the 5.4
kernel project at `kernel/xiaomi/taoyao` for the vendor userspace UAPI headers.

```xml
<remote name="taoyao-612" fetch="ssh://git@github.com/" />
<project path="kernel/xiaomi/taoyao-6.12" name="Bradlu378/taoyao-kernel-6.12"
         remote="taoyao-612" revision="cnb-6.12" />
<project path="kernel/xiaomi/taoyao-nova" name="SukiSU-Nova/SukiSU-Nova"
         remote="taoyao-612" revision="1439545f12bffe0263690ba862139b70ee5f20cf"
         clone-depth="1" />
```

Set the device project's revision to `cnb-6.12` in your local manifest.

The kernel build needs Rust 1.82.0 with its standard library
sources, bindgen 0.69.5, and host pahole 1.26 or newer. From the Android
source root, install the kernel-specific Rust tools:

```sh
rustup toolchain install 1.82.0 --profile minimal --component rust-src
tools="$PWD/prebuilts/kernel-taoyao-6.12/linux-x86"
cargo install --locked --root "$tools" bindgen-cli --version 0.69.5
ln -s "$(rustup run 1.82.0 rustc --print sysroot)/bin/rustc" "$tools/bin/rustc"
```

Set `TAOYAO_KERNEL_TOOLS` or `TAOYAO_KERNEL_PAHOLE` before the build to
use different installation paths. Use a fresh `OUT_DIR` when switching
from 5.4 so its staged modules cannot leak into the new images.

```sh
repo sync -c device/xiaomi/taoyao kernel/xiaomi/taoyao kernel/xiaomi/taoyao-6.12
git -C vendor/lineage apply ../../device/xiaomi/taoyao/kernel-6.12/patches/vendor-lineage-kernel-headers-source.patch
export OUT_DIR=out-taoyao-612
source build/envsetup.sh
lunch lineage_taoyao-cp2a-userdebug
m bootimage vendorbootimage dtboimage
```

Install matching boot, vendor_boot and dtbo images together. The 6.12
kernel uses the port's own DTB, DTBO and early modules. This branch sets the
IPA ABI to native AOSP and keeps the stock yupikidp audio FE numbering
used by the taoyao vendor.

A full build also produces `nova/kernelsu.ko` under the taoyao product
output directory when the optional Nova project is present. Sync it with
`repo sync -c kernel/xiaomi/taoyao-nova`. Use `m nova_lkm` to build just the
artifact for optional boot image patching.
