# 用 Galaxy A52 LineageOS 24.0 参考适配 Lenovo Zelda

通过 Windows 系统代理查阅 LineageOS 源码，并通过 ADB 只读核对 Lenovo L70121 的 EEA 固件 `14.0.693_210630`。A52（`a52q`）的 SM7125 公共树和 Zelda 都使用 `atoll`。A52 源码适合作为 Android 17 移植参考，Zelda 的板级配置和专有组件仍需从同版原厂固件重建。 [A52 设备树](https://github.com/LineageOS/android_device_samsung_a52q/tree/lineage-24.0) · [SM7125 公共树](https://github.com/LineageOS/android_device_samsung_sm7125-common/tree/lineage-24.0) · [Android 17 manifest](https://github.com/LineageOS/android/blob/lineage-24.0/default.xml)

## 可复用的源码与方法

| 范围 | 复用判断 |
| --- | --- |
| 内核公共代码 | 可将 Samsung SM7125 的 `4.14.357-openela` 作为候选源码基线，优先核对 ATOLL 公共 DTSI、Kconfig、Binder、eBPF/BTF、KGSL、显示与音频驱动。A52 自身的 `lineage-a52q_defconfig` 可用于差异比较。Zelda 需要独立的 DTS、DTBO 和 defconfig。 [内核树](https://github.com/LineageOS/android_kernel_samsung_sm7125/tree/lineage-24.0) · [A52 BoardConfig](https://github.com/LineageOS/android_device_samsung_a52q/blob/lineage-24.0/BoardConfig.mk) |
| 旧内核与 Android 17 | 参考 A52 分支从高通 SM8150 内核合入的 BPF 回移植，以及配套的 LineageOS 用户空间。其产品配置声明 `ro.bpf.kver_override=5.10.239`，Connectivity 的内核能力判断和平台 BPF loader 都读取该属性。采用前要核对移植后的实际 BPF 能力，再跑对应的网络集成测试。 [内核合并提交](https://github.com/LineageOS/android_kernel_samsung_sm7125/commit/4e4a41ba097ea62b8edc8c98db68d9d78ea39674) · [设备配置提交](https://github.com/LineageOS/android_device_samsung_sm7125-common/commit/e1549c202db5bd2254fbf30c9a0cad0cabc5daba) · [Connectivity 提交](https://github.com/LineageOS/android_packages_modules_Connectivity/commit/ab21b78a18129194859b0f9eff3589388308a5b6) · [BPF loader 提交](https://github.com/LineageOS/android_system_bpf/commit/1787201ef62581ee5532fdb1e5b0cbc3fb137dab) |
| Vendor 集成 | 可复用 `extract-files.py`、`proprietary-files.txt` 的组织方式，参考公共高通 HAL 的构建依赖、init、VINTF、SELinux 结构。以 Zelda 的 blob 为起点，根据 ELF `DT_NEEDED`、架构和符号分析确定兼容库与修补。A52 的修补规则和三星 blob 应按实际需要重新评估。 [提取脚本](https://github.com/LineageOS/android_device_samsung_sm7125-common/blob/lineage-24.0/extract-files.py) · [blob 清单](https://github.com/LineageOS/android_device_samsung_sm7125-common/blob/lineage-24.0/proprietary-files.txt) |
| VNDK 与 VINTF | A52 公共树声明 `PRODUCT_TARGET_VNDK_VERSION := 30`，同时声明 FCM `target-level="7"`。Zelda 原厂 vendor 使用 VNDK 30、FCM 5 和 SELinux vendor policy 30.0。A52 是整机集成参考。Zelda 需要核对目标构建如何满足自己的 v30 依赖、HAL 契约和 SELinux 映射，再用 `checkvintf` 验证实际产物。 [A52 产品配置](https://github.com/LineageOS/android_device_samsung_sm7125-common/blob/lineage-24.0/common.mk) · [A52 VINTF manifest](https://github.com/LineageOS/android_device_samsung_sm7125-common/blob/lineage-24.0/configs/manifest.xml) |

Zelda 实机是 **6 GiB 的 Virtual A/B super**，使用 `qti_dynamic_partitions_a/b`，逻辑分区为 `system`、`system_ext`、`product`、`vendor`。`/odm` 的相关目录指向 `/vendor/odm`。A52 公共树采用另一套非 A/B 分区布局，并配置独立的 `odm` 逻辑分区。Zelda 已公开的 ROW TWRP 树可参考启动布局，其分区参数应与 EEA 固件重新核对。 [A52 分区配置](https://github.com/LineageOS/android_device_samsung_sm7125-common/blob/lineage-24.0/BoardConfigCommon.mk) · [Zelda Recovery 树](https://github.com/twrpdtgen/android_device_lenovo_Zelda)

## Zelda 原厂固件提取清单

优先取得与实机指纹相同的 EEA 固件 `Lenovo/Zelda_eea/Zelda:11/RKQ1.210209.002/14.0.693_210630:user/release-keys`。下表列出要提取或记录的项目。运行中可由 ADB 看到的路径已实机核对，分区原始内容和权限受限的文件从固件包离线读取。

| 优先级 | 原厂文件或镜像 | 用途 |
| --- | --- | --- |
| P0 | `boot.img`、`dtbo.img`、`recovery.img`（实机有对应的 A/B 分区） | 从 boot 提取 kernel、ramdisk、原厂 DTB（按实际镜像结构）、启动参数和镜像头；解析 DTBO 并核对主板、面板、触控、USB、音频和供电节点；对照独立 recovery 的结构。 |
| P0 | `super.img` 或固件已拆出的 `vendor.img`、`system.img`、`system_ext.img`、`product.img` | 离线记录逻辑分区布局，保留分区内文件路径、符号链接及镜像元数据，用于追踪 vendor 对 system、system_ext、product 的跨分区依赖。 |
| P0 | 内核 `.config`、`/vendor/lib/modules/` 的 `.ko`、`modules.load`、`modules.dep`、`modules.alias`、`modules.softdep` | 核对模块依赖、vermagic、符号版本和加载次序。重点包括 `ontim_*.ko`、`nvt_touch_i2c.ko`、`lcd.ko`、`qca_cld3_wlan.ko`、`audio_machine_atoll.ko`、`snd_smartpa_aw87xxx.ko`。实机启用了 `CONFIG_MODVERSIONS` 和 `CONFIG_MODULE_SIG`；移植内核后需验证模块能否重建或与内核 ABI 匹配。 |
| P0 | `/vendor/etc/vintf/`、`/vendor/etc/init/` 含 `hw/`、`fstab.default`、`fstab.emmc`、vendor 属性文件、`/vendor/etc/selinux/`、`/vendor/etc/permissions/`、`/vendor/odm/etc/` | 还原服务注册、HAL 声明、分区挂载策略、权限、文件类型和 VINTF/SELinux 兼容信息。原厂 SELinux 文件用于核对策略接口，目标系统需按新平台构建策略。 |
| P0 | `/vendor/bin/hw/`、`/vendor/lib/hw/`、`/vendor/lib64/hw/`、`/vendor/lib{,64}/egl/`，及这些 ELF 引用的 vendor 库 | 优先覆盖显示 composer/allocator/mapper、Adreno EGL/Vulkan、音频、Wi-Fi/蓝牙、传感器、USB、电源、健康和振动。保留原有 32 位和 64 位库的依赖关系。 |
| P0 | `/system/usr/keylayout/Vendor_17ef_Product_7d6a.kl`、`/system/usr/keylayout/gpio-keys.kl` | ADB 确认 `Gamepad_Zelda` 的 VID:PID 为 `17ef:7d6a`，并使用该键位文件。保留按键与摇杆映射并核对 GPIO 实体键。 |
| P1 | `/vendor/etc/mixer_paths*.xml`、`audio_*.xml`、`acdbdata/`、`media_codecs*.xml`、`media_profiles*.xml`、`sensors/`、`wifi/`、`powerhint.xml`、`thermal-engine.conf`、`irissoft.fw` | 核对扬声器/耳机路由、视频硬解能力、传感器和无线配置、温控、电源提示及 Pixelworks 显示相关依赖。 |
| P1 | 原厂 `modem`、`dsp`、`bluetooth` 固件镜像和 vendor 内嵌 firmware；`/vendor/overlay/`、`/product/overlay/`；`/system/apex/com.android.vndk.current` 对应的原厂 v30 内容 | 实机把前三个固件分区分别挂到 `/vendor/firmware_mnt`、`/vendor/dsp`、`/vendor/bt_firmware`。用本机型同版文件建立固件和显示/输入 overlay 清单。v30 内容用于 ABI 依赖对照。 |

首轮可离线完成的检查是拆解 EEA 镜像、对比 DTB/DTBO 和 defconfig、核对模块的符号及签名元数据、整理 32/64 位 blob 依赖，并对目标产物运行 VINTF 检查。此次调研尚未构建或启动 Zelda ROM，未写入设备分区。
