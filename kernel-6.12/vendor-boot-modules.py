#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only

import subprocess
import sys
import tempfile
from pathlib import Path


def main():
    modules = Path(sys.argv[1]).absolute()
    resolver = Path("kernel/xiaomi/taoyao-6.12/scripts/gen_vendor_boot_modules.py")
    depmod = Path("prebuilts/kernel-build-tools/linux-x86/bin/depmod").resolve()
    builtin = modules / "modules.builtin"

    with tempfile.TemporaryDirectory(prefix="taoyao-modules-", dir=modules.parent) as tmp:
        staging = Path(tmp)
        flat = staging / "input" / "lib" / "modules" / modules.name
        flat.mkdir(parents=True)
        for module in modules.rglob("*.ko"):
            (flat / module.name).symlink_to(module)
        for metadata in ("modules.builtin", "modules.builtin.modinfo", "modules.order"):
            source = modules / metadata
            if source.is_file():
                (flat / metadata).symlink_to(source)
        subprocess.run(
            [depmod, "-b", staging / "input", modules.name], check=True,
        )

        selected = staging / "selected"
        subprocess.run(
            [sys.executable, resolver, "--dir", flat, "--out", selected,
             "--builtin", builtin],
            check=True,
            stdout=sys.stderr,
        )
        load_list = (selected / "modules.load").read_text().splitlines()
        if not load_list:
            raise ValueError("Meddax module resolver returned an empty load list")
        print("\n".join(load_list))


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        print(f"taoyao: cannot resolve vendor_boot modules: {error}", file=sys.stderr)
        # kernel.mk pipes finder output through tr. Force its module lookup to fail
        # even when the pipeline masks the finder's exit status.
        print("taoyao-vendor-boot-module-resolution-failed.ko")
        sys.exit(1)
