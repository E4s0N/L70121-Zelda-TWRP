# Lenovo L70121（Zelda）Android 17 设备树调研

通过 Windows 系统代理查询了 GitHub、GitLab 和 AOSP。检索词包括 `L70121`、`Zelda_eea`、`Lenovo Legion Play`、`android_device_lenovo_zelda` 和对应的 kernel、vendor 仓库名。

## Zelda 专用仓库

找到一份公开的 [twrpdtgen/android_device_lenovo_Zelda](https://github.com/twrpdtgen/android_device_lenovo_Zelda)。仓库只有一个公开分支，取自 Android 11 的 ROW 固件 `14.0.413_210324`。初始提交将它标为 TWRP 设备树，产品入口是 `omni_Zelda`，并附带 `recovery.fstab`、预编译 kernel、DTB 和 DTBO。它可以作为同机型的 Recovery、启动镜像参数和设备树二进制参考。此次检索未找到面向 Zelda 的公开 Android 17 整机 ROM 设备树，也未找到与之配套的 Zelda 内核源码或独立 vendor 仓库。 [初始提交](https://github.com/twrpdtgen/android_device_lenovo_Zelda/commit/95897e2dcf2dadf90101afd9f0b897b24cf3ad82)

## 当前设备与 Recovery 树的差异

以下实机数据由 ADB 读取，现有系统是 EEA 固件 `14.0.693_210630`。Recovery 仓库中 `BOARD_SUPER_PARTITION_SIZE` 旁边也标有待修正注释。 [Recovery 树的 BoardConfig.mk](https://github.com/twrpdtgen/android_device_lenovo_Zelda/blob/95897e2dcf2dadf90101afd9f0b897b24cf3ad82/BoardConfig.mk)

| 项目 | 当前 EEA 实机 | 公开 ROW Recovery 树 |
| --- | --- | --- |
| `super` 容量 | `6442450944` 字节（6 GiB），来自 `lpdump` | `9126805504` 字节（8.5 GiB） |
| 动态分区组 | `qti_dynamic_partitions_a`、`qti_dynamic_partitions_b`，各组上限 `6438256640` 字节 | 配置名为 `lenovo_dynamic_partitions` |
| 槽位与逻辑分区 | `lpdump` 显示 Virtual A/B，目前为 A；逻辑分区为 `system`、`system_ext`、`product`、`vendor` | Recovery 配置列出同名的四个逻辑分区 |
| Recovery | `recovery_a` 和 `boot_a` 指向不同块设备 | 设置了 `BOARD_USES_RECOVERY_AS_BOOT := true` |

分区布局应以实机或同版 EEA 固件为准。实机存在独立的 recovery 分区，仍需检查对应镜像和启动流程才能确定 Recovery 的打包方式。

## 可参考的整机源码

| 项目 | 可参考的内容 |
| --- | --- |
| LineageOS 三星 Galaxy A52 4G（`a52q`） | `lineage-24.0` manifest 基于 Android 17。SM7125 公共树使用 `atoll`，其内核分支为 4.14.357-openela。适合参考 Android 17 下该平台的构建配置、HAL 和 SELinux 集成；板级配置、内核 DTS 和 blobs 仍需按 Zelda 实机核对。 [设备树](https://github.com/LineageOS/android_device_samsung_a52q/tree/lineage-24.0) · [公共树](https://github.com/LineageOS/android_device_samsung_sm7125-common/tree/lineage-24.0) · [内核](https://github.com/LineageOS/android_kernel_samsung_sm7125/tree/lineage-24.0) · [manifest](https://github.com/LineageOS/android/blob/lineage-24.0/default.xml) |
| LineageOS 小米 `miatoll` | 其 `sm6250-common` 同样使用 `atoll`，适合交叉核对高通平台配置。已核对的公开分支最高为 `lineage-23.2`。 [设备树](https://github.com/LineageOS/android_device_xiaomi_miatoll/tree/lineage-23.2) · [公共树](https://github.com/LineageOS/android_device_xiaomi_sm6250-common/tree/lineage-23.2) |

## Android 17 适配的第一道检查

实机启用了 Treble，原厂 vendor 报告 VNDK 30、VINTF target-level 5，内核为 `4.14.190-perf+`。AOSP `android-17.0.0_r2` 的默认 Android 17 Framework Compatibility Matrix 从 level 7 起，配置里没有 level 5，应先验证原厂 vendor 与目标构建的 VINTF 及运行时兼容性。Google 提供 Android 17 ARM64 GSI 用于测试，目前还未验证它在这台 Zelda 上能否启动。 [AOSP Android 17 FCM 构建配置](https://android.googlesource.com/platform/hardware/interfaces/+/refs/tags/android-17.0.0_r2/compatibility_matrices/Android.bp) · [官方 Android 17 GSI](https://developer.android.com/about/versions/17/gsi-release-notes)

首轮可从同版 EEA 固件核对启动镜像、分区表、原厂 vendor 和手柄配置，再对目标构建做 VINTF 检查。系统能启动后，优先验证内置手柄、横屏、硬件视频解码、音频、Wi‑Fi、休眠唤醒和充电。

工作区现有 `.repo/manifests/default.xml` 固定在 `android-12.1.0_r4`。本次只读取设备和工作区信息，并记录调研结果。
