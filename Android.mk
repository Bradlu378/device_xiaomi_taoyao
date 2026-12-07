LOCAL_PATH := $(call my-dir)

ifeq ($(TARGET_DEVICE):$(TARGET_KERNEL_VERSION),taoyao:6.12)
taoyao_nova_source := kernel/xiaomi/taoyao-nova
taoyao_nova_output := $(PRODUCT_OUT)/nova/kernelsu.ko
taoyao_nova_builder := $(LOCAL_PATH)/kernel-6.12/build-nova-lkm.sh

.PHONY: nova_lkm
ifeq ($(words $(wildcard $(taoyao_nova_source)/kernel/Kbuild $(taoyao_nova_source)/uapi)),2)
$(taoyao_nova_output): PRIVATE_NOVA_SOURCE := $(abspath $(taoyao_nova_source))
$(taoyao_nova_output): PRIVATE_KERNEL_OUT := $(abspath $(TARGET_OUT_INTERMEDIATES)/KERNEL_OBJ)
$(taoyao_nova_output): PRIVATE_NOVA_BUILDER := $(taoyao_nova_builder)
$(taoyao_nova_output): $(PRODUCT_OUT)/kernel $(taoyao_nova_builder) \
    $(wildcard $(taoyao_nova_source)/.git/HEAD) \
    $(shell find $(taoyao_nova_source)/kernel $(taoyao_nova_source)/uapi -type f 2>/dev/null)
	@echo "Building taoyao SukiSU Nova LKM"
	$(hide) bash $(PRIVATE_NOVA_BUILDER) "$(PRIVATE_NOVA_SOURCE)" \
	    "$(PRIVATE_KERNEL_OUT)" "$(TARGET_KERNEL_CLANG_PATH)/bin" \
	    "$(KERNEL_MAKE_CMD)" "$(TAOYAO_KERNEL_PAHOLE)" "$(abspath $@)"

nova_lkm: $(taoyao_nova_output)
droidcore bacon: nova_lkm
else
nova_lkm:
	@echo "Missing SukiSU Nova sources. Sync kernel/xiaomi/taoyao-nova as described in the taoyao README." >&2
	@false
endif

taoyao_nova_builtin_source := kernel/xiaomi/taoyao-nova-builtin
taoyao_nova_prebuilts := prebuilts/kernel-taoyao-6.12
taoyao_nova_susfs := $(taoyao_nova_prebuilts)/susfs4ksu
taoyao_nova_template := $(taoyao_nova_prebuilts)/taoyao-anykernel.zip
taoyao_nova_builtin_zip := $(PRODUCT_OUT)/nova/AnyKernel3-taoyao-Nova-SUSFS.zip
taoyao_nova_builtin_boot := $(PRODUCT_OUT)/nova/boot-nova-susfs.img
taoyao_nova_builtin_builder := $(LOCAL_PATH)/kernel-6.12/build-nova-builtin.sh
taoyao_nova_builtin_packager := $(LOCAL_PATH)/kernel-6.12/package-nova-builtin.sh

.PHONY: nova_builtin
ifeq ($(words $(wildcard $(taoyao_nova_builtin_source)/kernel/Makefile $(taoyao_nova_susfs)/50_add_susfs_in_gki-android16-6.12.patch $(taoyao_nova_template))),3)
$(taoyao_nova_builtin_zip): .KATI_IMPLICIT_OUTPUTS := $(taoyao_nova_builtin_boot)
$(taoyao_nova_builtin_zip): PRIVATE_BUILDER := $(taoyao_nova_builtin_builder)
$(taoyao_nova_builtin_zip): PRIVATE_NOVA_SOURCE := $(abspath $(taoyao_nova_builtin_source))
$(taoyao_nova_builtin_zip): PRIVATE_NOVA_PREBUILTS := $(abspath $(taoyao_nova_prebuilts))
$(taoyao_nova_builtin_zip): $(PRODUCT_OUT)/boot.img $(taoyao_nova_builtin_builder) \
    $(taoyao_nova_builtin_packager) $(taoyao_nova_template) \
    $(wildcard $(taoyao_nova_builtin_source)/.git/HEAD) \
    $(shell find $(taoyao_nova_builtin_source)/kernel $(taoyao_nova_susfs)/. -type f 2>/dev/null) \
    $(addprefix $(HOST_OUT_EXECUTABLES)/,depmod mkdtimg mkbootimg unpack_bootimg)
	@echo "Building taoyao Nova builtin + SUSFS AnyKernel"
	$(hide) bash $(PRIVATE_BUILDER) "$(abspath $(TARGET_KERNEL_SOURCE))" \
	    "$(PRIVATE_NOVA_SOURCE)" "$(PRIVATE_NOVA_PREBUILTS)" "$(abspath $(PRODUCT_OUT))" \
	    "$(TARGET_KERNEL_CLANG_PATH)/bin" "$(KERNEL_MAKE_CMD)" "$(TAOYAO_KERNEL_PAHOLE)" \
	    "$(abspath $(HOST_OUT_EXECUTABLES))" "$(abspath prebuilts/kernel-build-tools/linux-x86)"

nova_builtin: $(taoyao_nova_builtin_zip)
droidcore bacon: nova_builtin
else
nova_builtin:
	@echo "Missing Nova builtin, SUSFS or the taoyao AnyKernel template. See the taoyao README." >&2
	@false
endif
endif
