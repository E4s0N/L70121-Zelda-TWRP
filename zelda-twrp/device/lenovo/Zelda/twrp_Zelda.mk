# Copyright (C) 2024 The Android Open Source Project
# Copyright (C) 2024 SebaUbuntu's TWRP device tree generator
# SPDX-License-Identifier: Apache-2.0

$(call inherit-product, $(SRC_TARGET_DIR)/product/core_64_bit.mk)
$(call inherit-product, $(SRC_TARGET_DIR)/product/full_base.mk)
$(call inherit-product, vendor/twrp/config/common.mk)
$(call inherit-product, device/lenovo/Zelda/device.mk)

PRODUCT_DEVICE := Zelda
PRODUCT_NAME := twrp_Zelda
PRODUCT_BRAND := Lenovo
PRODUCT_MODEL := Lenovo L70121
PRODUCT_MANUFACTURER := lenovo
