# Copyright (C) 2024 The Android Open Source Project
# Copyright (C) 2024 SebaUbuntu's TWRP device tree generator
# SPDX-License-Identifier: Apache-2.0

PRODUCT_USE_DYNAMIC_PARTITIONS := true
PRODUCT_VIRTUAL_AB_OTA := true
AB_OTA_UPDATER := true
AB_OTA_PARTITIONS := boot dtbo recovery vbmeta vbmeta_system system system_ext product vendor

PRODUCT_SHIPPING_API_LEVEL := 30
