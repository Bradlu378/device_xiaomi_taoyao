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
endif
