# Lenovo L70121（Zelda_eea）TWRP 适配与排障完整技术文档

> **日期**：2026-12-29  
> **设备**：Lenovo L70121 `Zelda_eea`，Android 11 `14.0.693_210630`，高通 atoll，A/B UFS，bootloader 已解锁，Magisk 30.6 root  
> **ADB 基线镜像**：[`zelda-twrp/output/eea/twrp-Zelda-EEA-14.0.693-experimental.img`](../zelda-twrp/output/eea/twrp-Zelda-EEA-14.0.693-experimental.img)  
> **大小 / SHA-256**：100,663,296 字节 / `4e8334e1eb0c495a901768e1eb6d8c53a73053ef5d54db49c70c436d2c333c83`  
> 第 1–18 节保留 ADB 基线的排障过程。后续修复见 [第 19 节](#19-fbemtp-与-otg-修复复盘)，当前镜像和验收结果见 [新版真机测试记录](../zelda-twrp/test-twrp-eea/README.md#fbe-与-mtp-新版)。
>
> 基线 TWRP 3.7.1_12-0 可在真机启动，显示 UI、触摸可用、ADB root 持续在线、自动清 BCB、可从 TWRP 正常重启回 Android。`system` 和 `vendor` 等 dynamic 分区只读挂载正常。基线镜像未启用 FBE 和 MTP。

本文记录这次适配从“旧 ROW 候选启动失败并落入 9008”到“EEA 载荷 TWRP 在真机可用”的完整过程，以及每一步的日志证据、源码根因、修复方法、构建/校验命令和遗留问题。项目摘要和当前文件索引见 [zelda-twrp/README.md](../zelda-twrp/README.md)，按版本组织的测试记录见 [test-twrp-eea/README.md](../zelda-twrp/test-twrp-eea/README.md)，EDL 救砖细节见 [edl-brick-recovery.md](./edl-brick-recovery.md)。

---

## 1. 先看结论

### 1.1 基线验证结果（4e8334e1）

| 项目 | 结果 | 证据 |
| --- | --- | --- |
| 启动 | TWRP 3.7.1_12-0，约 22–29 秒进入；内核 `4.14.190-perf+ #1 SMP PREEMPT Wed Jun 30 18:57:55 CST 2021` | `adb devices` 显示 `recovery product:twrp_Zelda`；TWRP 属性 `ro.twrp.version=3.7.1_12-0` |
| 内核 / DTB / DTBO | 与 EEA 原厂逐字节一致 | [verify_eea_image.py](../zelda-twrp/verify_eea_image.py) 通过 |
| 显示 | 正常；1080×1920 逻辑分辨率（`landscape_hdpi`） | `recovery.log` 的 DRM 初始化行 |
| 触摸 | 可用 | 用户实机确认；`NVTCapacitiveTouchScreen` 在 TWRP 中注册为 `event3`；最终日志中有页面切换记录 |
| ADB | 持续在线，root（`u:r:su:s0`） | `sys.usb.config=adb`、`sys.usb.state=adb`；等待 8–10 秒后仍在线 |
| BCB / 重启 | 自动清零 `misc` 的 BCB；`adb reboot` 约 25 秒回 Android | `misc` 哈希 `e8ec860e…`；Android `sys.boot_completed=1` |
| 分区挂载 | `system`/`system_ext`/`vendor`/`product` 只读挂载；`metadata`、boot 链镜像可用 | 最终 `recovery.log` 中 `/system_root`、`/vendor` 挂载失败消失；dmesg 仅见成功 ext4 挂载 |
| 触摸模块 | `ontim_hwinfo_debug_core.ko`、`nvt_touch_i2c.ko` 已加载 | `recovery.log`: `Modules Loaded: 2`；`/proc/modules` 两条记录 |
| `/data` | **未解密，不可挂载** | `F2FS-fs (sda14): Magic Mismatch ...` / `Failed to mount '/data' (Invalid argument)` |
| MTP | **禁用** | `TW_EXCLUDE_MTP := true`，recovery 二进制中无 `Starting MTP` / `mtp,adb` 字符串 |

### 1.2 基线测试结束时设备状态

- Android：原厂 EEA `14.0.693_210630`，`ro.boot.slot_suffix=_a`，`sys.boot_completed=1`，Magisk 30.6 root 正常。
- `boot_a`：Magisk 修补版，SHA-256 `2ed08426e6f0fa011de4c36ca8d8f677b7e5f7aab6ddf057b223d6f7e79d4a2d`（未改动）。
- `recovery_a`：基线最终 TWRP，SHA-256 `4e8334e1eb0c495a901768e1eb6d8c53a73053ef5d54db49c70c436d2c333c83`（后续已更新为 FBE/MTP 新版 `6254e4dc…`，见第 19 节）。
- `recovery_b`：原厂 Recovery，SHA-256 `c698263f52b68bb6573a7868aa18e07955e206f4b46be1d9125d5667377a3eb7`。
- `misc`：已清 BCB，SHA-256 `e8ec860eec459d090b8698d63eb0cf76e4aebaafea845dfd8221e3add2876739`。
- 旧的 ROW615 候选已废弃；`fastboot set_active` 未再使用。

### 1.3 这次适配解决的核心问题

按发生顺序：

1. **旧 TWRP 写入后进 9008**：使用了 ROW `14.0.615` 的 kernel/DTB，而 EEA 实机是另一版内核（2021-06-30）和 DTB。
2. **新 TWRP 能进 Recovery 但 UI 进程 SIGSEGV**：空 `recovery.fstab` 导致没有存储分区，`Get_Recovery_Folder()` 对空 `SDCard` 指针调用 `Mount()`。
3. **UI 显示后 USB/ADB 消失**：TWRP 默认启用 MTP，把 `sys.usb.config` 切成 `mtp,adb`；本机 configfs USB init 没有对应触发，UDC 被解绑且不再恢复。
4. **每次重启都回到 TWRP**：`clear_bootloader_message()` 从默认 fstab 找 `/misc`，而 TWRP 的 `Write_Fstab()` 不写 `emmc` 类型的 `/misc`，BCB 没被清掉。
5. **触摸完全无反应**：触摸驱动是 vendor 模块 `nvt_touch_i2c.ko`（依赖 `ontim_hwinfo_debug_core.ko`，需要 `novatek_ts_fw.bin`），TWRP 未加载；同时 SELinux Enforcing 阻止了 `/vendor` 挂载。cmdline 改为 permissive，并在启动早期加载/预置触摸模块和固件后解决。
6. **`/system_root`、`/vendor` 挂载失败**：dynamic 分区是带只读特性的 ext4（`shared_blocks`），TWRP 默认尝试 RW 挂载失败且不回退 RO；把 logical 分区标记为只读挂载后解决。
7. **基线剩余限制（已在第 19 节 FBE/MTP 新版中解决）**：基线 TWRP 未启用 crypto/FBE，`/data` 无法解密；MTP 为了保留 ADB 暂时编译去掉。

---

## 2. 设备、固件与初始状态

### 2.1 设备与分区

| 项目 | 数据 |
| --- | --- |
| 型号 / 产品 | Lenovo L70121 / `Zelda_eea` |
| 系统 | Android 11 `14.0.693_210630`，fingerprint `Lenovo/Zelda_eea/Zelda:11/RKQ1.210209.002/14.0.693_210630:user/release-keys` |
| SoC | 高通 atoll（ATOLL-AB），SoC ID 443，IDP，使用 DTB idx 9、DTBO idx 4 |
| 序列号 | `8S007203H004ZN6011C008L` |
| Bootloader | 解锁（orange 状态） |
| 物理分区 | `boot` 64 MiB、`dtbo` 24 MiB、`recovery` 96 MiB、`vbmeta`/`vbmeta_system` 64 KiB；均有 A/B 槽 |
| `super` | 6 GiB（6,442,450,944 字节），Virtual A/B，groups `qti_dynamic_partitions_a/b`，logical 分区：`system`、`system_ext`、`product`、`vendor` |
| 当前槽 | `_a`（后台脚本和每次操作都保持 A 槽） |

`lpdump` 中 `super` 的 A 槽 logical extents（512 字节扇区）：

| 分区 | super 内扇区范围 | 大小（扇区） |
| --- | --- | ---: |
| `system_a` | `2048 .. 2746144` | 2,744,096 |
| `system_ext_a` | `2746368 .. 3420856` | 674,488 |
| `product_a` | `3422208 .. 3742248` | 320,040 |
| `vendor_a` | `3743744 .. 4975120` | 1,231,376 |

这些偏移也是后来从 `super.img` 抽出 `vendor_a.img` 的依据（见 [extracted/README.md](../stock-partition-backup/14.0.693_210630/extracted/README.md)）。

### 2.2 EEA 与 ROW 启动载荷差异

| 组件 | 旧 ROW `14.0.615` TWRP 候选 | EEA 原厂 `recovery_a`/`boot_a` | 结论 |
| --- | --- | --- | --- |
| kernel | 14,617,731 字节，构建 2021-06-01，SHA `b9a17863…` | 14,618,245 字节，`4.14.190-perf+`，构建 2021-06-30，SHA `f2cb2df7…` | 不同，不能互换 |
| DTB | ROW DTB，SHA `801673b3…` | EEA DTB 1,358,408 字节，SHA `fc207c47…` | 不同 |
| recovery DTBO | 1,817,025 字节，SHA `44fd3f6a…` | 同左，逐字节相同 | 可复用 |
| 启动头 | v2、4 KiB page、kernel `0x8000`、ramdisk `0x1000000`、tags `0x100`、DTB `0x1f00000`、AVB footer | 同左 | 几何一致 |
| cmdline | `... buildvariant=user buildvariant=eng` | 原厂 `... buildvariant=user` | 不是主要问题 |

旧 ROW TWRP 写入 `recovery_b` 并 `set_active b` 后无法启动，落入 Qualcomm HS-USB QDLoader 9008；之后通过 EDL 备份并恢复 GPT A 槽属性、type GUID、UFS boot LUN=1、原厂 recovery 后回到 Android。完整经过见 [edl-brick-recovery.md](./edl-brick-recovery.md)。**这次适配的关键前提**：用 EEA 原厂 `boot_a`/`recovery_a` 提取出的 kernel、DTB、recovery DTBO 重新打包 TWRP。

### 2.3 初始环境与约束

- 设备已经通过 Magisk 30.6 修补 `boot_a` 并获得 root；`recovery_a`、`recovery_b` 当时均为原厂 Recovery。
- 这台机器的 bootloader **不支持** `fastboot boot`、`fastboot fetch`、`fastboot oem`（前次已验证）；临时启动不可行，写 Recovery 分区有失败风险。
- `fastboot set_active` 会联动修改 GPT A/B 属性、type GUID 和 UFS boot LUN，前次已踩坑；本次全程 A 槽、直接写 `recovery_a`，不使用 `set_active`。
- WSL 构建盘 `twrp-work.sparse.ext4` 约 125 GiB（ext4），TWRP 源码树在 `/mnt/zelda-twrp-build/twrp-12.1`；WSL 空闲会在两次调用之间丢失 loop 挂载，所以构建脚本必须在同一次 WSL 调用里完成挂载与编译。
- 主机为 Windows + WSL2 Debian；`adb`、`fastboot` 可用；PowerShell/Windows 终端用于驱动设备操作。
- 设备可用物理按键进入 Fastboot：同按 **音量下 + 电源**（用户实机确认，电脑能看到 `fastboot devices`）。

---

## 3. TWRP 启动流程与排障地图

### 3.1 TWRP 12.1 的 `main()` 启动顺序

本项目的 `recovery` 可执行文件链接的是 TWRP 的 `bootable/recovery/twrp.cpp`（不是 AOSP 的 `recovery_main.cpp`）。理解启动顺序是定位“卡在哪一层”的关键：

```text
main()
  ├─ 打开 /tmp/recovery.log
  ├─ DataManager::SetDefaultValues()
  ├─ PartitionManager.Process_Fstab(...)        ← 解析 recovery.fstab
  │    ├─ Get_Super_Status() → Setup_Super_Devices() → CreateLogicalPartitions()
  │    ├─ 解析分区项 / Prepare_Super_Volume()
  │    └─ TW_LOAD_VENDOR_MODULES → KernelModuleLoader::Load_Vendor_Modules()
  ├─ gui_init()                                 ← 图形系统初始化
  ├─ Setup_Fstab_Partitions(true)               ← 分区后处理、storage 设置、挂载检查
  ├─ gui_loadResources()                        ← 加载主题/页面；含 Get_Recovery_Folder 相关逻辑
  ├─ monitorBatteryInBackground 线程
  ├─ TWFunc::Clear_Bootloader_Message()         ← 清 BCB
  ├─ process_recovery_mode(...)                 ← MTP、解密、页面、输入处理、脚本
  ├─ PageManager::LoadLanguage(...)
  └─ gui_start()                                ← 进入主界面事件循环
```

几个容易混淆的点：

- **`failed to read default fstab`** 不只可能来自 fstab 解析本身；`Clear_Bootloader_Message()` 里面的 `clear_bootloader_message()` 也会打印这句话（来自 `bootloader_message.cpp`）。
- **`/super ... Size: 0MB` 是 TWRP 3.7.1 的既有输出行为**：`Setup_Super_Partition()` 创建合成 `/super` 项时没有调用 `Update_Size()`，所以显示 0MB；不代表 super 读不到。实际 `Get_Super_Status()` 为真、super 可读，dm 设备也成功建立。
- **MTP 在 `process_recovery_mode()` 里启用**，位置在 `gui_loadResources()` 之后、`gui_start()` 之前；因此 MTP 的问题只在 TWRP 跑过启动早期后出现，空 fstab 崩溃的版本反而不会触发。
- **init 的 USB 配置**在 TWRP 主进程之外：`bootable/recovery/etc/init.rc` 在 `on fs` 阶段设置 `sys.usb.config adb`、启动 `adbd`，并通过 configfs 绑定 `ffs.adb` 到 UDC；TWRP 主进程再通过属性切换 USB 模式。

### 3.2 症状到代码层的排障地图

| 现象 | 最可能所在阶段 | 首先检查 |
| --- | --- | --- |
| 写入 Recovery 后直接 9008 / 黑屏 | bootloader / 内核早期 | kernel、DTB、recovery DTBO、启动头几何、AVB footer、cmdline |
| 进 TWRP 但 `recovery` 反复 SIGSEGV | `gui_loadResources` / 存储分区 | `recovery.log` 是否有 `No recovery folder found`、`SIGSEGV`；fstab 是否有存储分区 |
| UI 可见但电脑没有任何 USB 设备 | `process_recovery_mode`（MTP）或 USB init | `TW_HAS_MTP`、`Enable_MTP()`、init.rc 对 `mtp,adb` 的支持、`sys.usb.config` |
| 重启总回 TWRP | BCB / `misc` | `Clear_Bootloader_Message()` 是否成功；`misc` 哈希；`/etc/fstab` 是否含 `/misc` |
| ADB 可用但触摸无响应 | SELinux / vendor 模块 / 输入设备 | `getenforce`、`/proc/modules`、`/dev/input`、`nvt_touch_i2c.ko`、固件 |
| 模块加载 0 / `/vendor` mount 失败 | SELinux 或挂载只读特性 | `getenforce`、dmesg、手动 `mount -t ext4 -o ro`、`mount` 返回码 |
| `/system_root`/`/vendor` mount Invalid argument | logical 分区 RW 挂载失败 | dmesg `couldn't mount RDWR ... (4000)`；`Mount_Read_Only` |
| `/data` mount Invalid argument / Magic Mismatch | 加密（FBE/元数据加密） | 原厂 /data 是否为密文、TWRP 是否启用 crypto/FBE |
| 重启进入 Recovery 而非 Android | BCB / boot 选择 / 按键 | `misc` 哈希、按键组合、slot、boot_a 是否完好 |
| Fastboot 写入被拒 | bootloader 电量检查 | `fastboot getvar battery-voltage / battery-soc-ok`，Android 内真实电量 |

---

## 4. 构建系统与第一次 EEA 重建

### 4.1 构建盘、脚本与遇到的问题

TWRP 源码在 WSL 的 sparse ext4 镜像上，增量构建复用已有 `out`。项目脚本：

- [`zelda-twrp/run-eea-wsl.sh`](../zelda-twrp/run-eea-wsl.sh)：挂载 `twrp-work.sparse.ext4`，校验 loop 后端文件，以 `tk` 用户执行构建，输出写入 `build-eea.log`。
- [`zelda-twrp/build-eea.sh`](../zelda-twrp/build-eea.sh)：把设备树和 EEA 载荷放入源码树、应用补丁、运行 `envsetup.sh` + `lunch twrp_Zelda-eng` + `m recoveryimage`，复制镜像到 `output/eea/` 并生成 `SHA256SUMS`。
- [`zelda-twrp/verify_eea_image.py`](../zelda-twrp/verify_eea_image.py)：离线验证启动头、EEA 载荷、ramdisk、触摸模块/固件、MTP 排除、BCB 补丁和 fstab。

实际排障中遇到的两个构建问题：

1. **`set -u` 与 Android `envsetup.sh` 冲突**：最初脚本使用 `set -euo pipefail`，读取 `build/envsetup.sh` 时报 `TOP: unbound variable` / `ZSH_VERSION: unbound variable`。后改为 `set -eo pipefail`。
2. **旧 ninja 规则引用 `prebuilt/row615/kernel`**：把设备树从项目复制到源码树时用了 `cp -a`，保留了旧 mtime，导致 Android 构建系统认为 `BoardConfig.mk` 没变，仍按旧规则找 `device/lenovo/Zelda/prebuilt/row615/kernel`，而目录里已经是 `prebuilt/eea`。修复：复制设备树和载荷后 `find "$device_dir" -type f -exec touch {} +`，强制刷新 mtime。之后增量构建成功，ninja 约 1 分半。

### 4.2 EEA 载荷替换与首版镜像

`eea-inputs/` 保存了从 EEA `boot_a`/`recovery_a` 提取的：

| 文件 | 大小 | SHA-256 |
| --- | ---: | --- |
| `kernel` | 14,618,245 | `f2cb2df72246cb2ba3f9859f55784ad489c66f0eb21b960eec1a3d6730a02826` |
| `dtb.img` | 1,358,408 | `fc207c4760b42a607041a9971a1cbfd854066477b06cd119cb31d69e114579d3` |
| `recovery-dtbo.img` | 1,817,025 | `44fd3f6a26142f951018d1b1574b58623f719d64d288bb8ab893690752e199c6` |

`BoardConfig.mk` 中强制使用它们（`TARGET_FORCE_PREBUILT_KERNEL := true`，`TARGET_PREBUILT_KERNEL` / `TARGET_PREBUILT_DTB` / `BOARD_PREBUILT_RECOVERY_DTBOIMAGE` 指向 `prebuilt/eea/`），并保持 v2 启动头、4 KiB 页、kernel/ramdisk/tags/DTB 偏移以及 AVB footer。

首版 EEA 候选：

- SHA-256：`0fd1f7a91717452bce9f1d8657075136792aa9bb56c00a15be887656748edd33`
- RAMDISK：20,874,544 字节（gzip），TWRP 3.7.1_12-0，ARM64，`twres` 资源 92 项
- **`recovery.fstab` 当时只有两行注释**（“分区导出环境不得挂载设备文件系统”），属于启动验证候选

### 4.3 真机测试的安全做法

- 不切换 active slot；只从当前 Android A 槽 root `dd` 写入 `recovery_a`，`sync` 后读回 SHA-256 确认。
- 先备份当前 Magisk 修补后的 `boot_a` 到 [magisk-root/boot_a.magisk-patched.img](../stock-partition-backup/14.0.693_210630/magisk-root/boot_a.magisk-patched.img)，并确认 `recovery_b` 仍为原厂、可作为恢复退路。
- 测试前保存了 `misc` 快照（`e8ec860e…`，已是清 BCB 状态）。
- 已知失败兜底：物理按键进 Fastboot；必要时 EDL 写回原厂 `recovery_a.img` 和 `misc_cleared_bcb.img`。
- 没有使用 `fastboot set_active`，没有修改 GPT。

---

## 5. 真机测试矩阵

| 版本 / 时间 | SHA-256 | 是否上机 | 结果摘要 |
| --- | --- | --- | --- |
| EEA 候选 1：空 `recovery.fstab`（约 19:13） | `0fd1f7a9…` | 是 | TWRP 启动，`adb recovery` 约 26 秒出现；`recovery` 进程在 UI 初始化阶段 SIGSEGV，无 UI。日志：[recovery-empty-fstab-crash.log](../zelda-twrp/test-twrp-eea/recovery-empty-fstab-crash.log) |
| EEA 候选 2：完整 fstab（约 19:29） | `336187fc…` | 是 | UI 已显示，但 MTP 导致 USB/ADB 完全消失；BCB 未清导致重启回 TWRP；触摸无效。中间镜像归档：[twrp-full-fstab-ui-no-usb-336187fc.img](../zelda-twrp/test-twrp-eea/twrp-full-fstab-ui-no-usb-336187fc.img) |
| EEA 候选 3：禁用 MTP + BCB 回退（约 20:04） | `0f397151…` | 是 | ADB 持续在线；`crash_counter=0`；`misc` 变 `e8ec860e…`；但 SELinux Enforcing 使 vendor 挂载失败，`Modules Loaded: 0`，无触摸设备。日志：[recovery-stage2.log](../zelda-twrp/test-twrp-eea/recovery-stage2.log) |
| EEA 候选 4：permissive + 预置触摸模块/固件（约 20:11） | `d7ef71cd…` | 是 | `Modules Loaded: 2`；`NVTCapacitiveTouchScreen` 注册；固件校验通过；**用户确认触摸可操作**。但 `/system_root`、`/vendor` 仍挂载失败（RW 尝试）。日志：[recovery-final-permissive-touch.log](../zelda-twrp/test-twrp-eea/recovery-final-permissive-touch.log)、[dmesg-final-permissive-touch.txt](../zelda-twrp/test-twrp-eea/dmesg-final-permissive-touch.txt) |
| EEA 候选 5（ADB 基线最终）：logical 只读挂载（约 20:20） | `4e8334e1…` | 是 | `/vendor`、`/system_root` 挂载失败消失；ADB、触摸模块、BCB、回 Android 均正常。日志：[recovery-final-ro.log](../zelda-twrp/test-twrp-eea/recovery-final-ro.log)、[dmesg-final-ro.txt](../zelda-twrp/test-twrp-eea/dmesg-final-ro.txt) |
| EEA 候选 6（FBE/MTP/OTG 新版，约 21:09） | `6254e4dc…` | 是 | 原厂 Keymaster/FBE 解锁 `/data`，MTP 双向传输、ZIP/sideload、OTG 挂载及外部备份通过；详见第 19 节与 [FBE/MTP 测试记录](../zelda-twrp/test-twrp-eea/README.md#fbe-与-mtp-新版) |

> 说明：期间还构建过只含 `/data` 的最小 fstab 隔离版本等未上机中间构建；在确认完整 fstab 版本已经能显示 UI 后，转向 MTP、BCB、SELinux、触摸和只读挂载问题，这些中间版本未刷入，未列入上表。除首版 `0fd1f7a9` 被后续构建覆盖（仅保留日志）外，其余上机版本都保存在 `test-twrp-eea/`，最终版另保存在 `output/eea/`。

第一次测试之后，设备已能进入 TWRP 的 `adb recovery` 会话；第二次完整 fstab 版本的 UI 可见，但 MTP 解绑了 USB，同时 BCB 和触摸问题也暴露出来。此后通过物理按键进入 Fastboot 完成恢复和后续迭代。用户观察到的重要现象包括：“能看到 TWRP 界面但触摸没反应、重启一直进 TWRP、连接电脑没反应”。

---

## 6. 排障一：空 fstab 导致 TWRP UI 进程 SIGSEGV

### 6.1 现象与日志

首版 EEA TWRP 用 EEA kernel/DTB 成功进入 Recovery 用户态，`adb devices` 出现 `recovery product:twrp_Zelda`，内核为 EEA 2021-06-30 版本；但 UI 不显示，`recovery` 进程反复重启（日志中 `Starting TWRP` 出现多次，`twrp.crash_counter` 从 0 递增到 3）。

`recovery-empty-fstab-crash.log` 的关键片段：

```text
I:Reading /etc/recovery.fstab
...
I:Unable to parse vendor fstab
...
E:Unable to locate storage partition for storing settings file.
I:Unable to find storage partition '/'.
/super | /dev/block/by-name/super | Size: 0MB
...
I:failed to read default fstab
twrp.crash_counter=3
...
I:No recovery folder found. Using default folder.
libc: Fatal signal 11 (SIGSEGV), code 1 (SEGV_MAPERR), fault addr 0x270 in tid 601 (recovery), pid 601 (recovery)
```

### 6.2 源码根因

`TWFunc::Get_Recovery_Folder()`（`bootable/recovery/twrp-functions.cpp`）在没有任何自定义恢复文件夹时执行以下逻辑（节选，简化）：

```cpp
if (oldFolder == "" && customTWRPFolders.empty()) {
    LOGINFO("No recovery folder found. Using default folder.\n");
    ...
    TWPartition* SDCard = PartitionManager.Find_Partition_By_Path(DataManager::GetCurrentStoragePath());
    if (SDCard->Mount(true)) {
        mainPath += TW_DEFAULT_RECOVERY_FOLDER;
        mkdir(mainPath.c_str(), 0777);
    }
    goto exit;
}
```

空 fstab 时没有任何 `/data` 或其他存储分区：

- `Get_Default_Storage_Partition()` 返回空，`tw_storage_path` 保持 `/`；
- `Find_Partition_By_Path("/")` 返回 `nullptr`；
- 代码没有判空，直接 `SDCard->Mount(true)`，访问空指针，最终 SIGSEGV（fault addr `0x270`）。

`Unable to locate storage partition` 和 `No recovery folder found` 都是**结果**，不是根因。`/super Size: 0MB` 也不是根因（见 6.4）。

### 6.3 修复思路

1. 在 `recovery.fstab` 中提供完整的 storage/settings 分区（最终保留 `/data`、`/metadata` 以及全部 dynamic 分区）。
2. `RECOVERY_SDCARD_ON_DATA := true` 让 TWRP 把 `/data/media` 作为模拟存储。
3. `TW_SKIP_ADDITIONAL_FSTAB := true` 防止 TWRP 再去读取/替换 vendor fstab，让自定义 `/data`、`/metadata` 配置保持权威。
4. 理解 `Setup_Settings_Storage_Partition()` 会直接 `DataManager::SetValue("tw_storage_path", Part->Storage_Path)`；即使 `/data` 因加密暂时挂不上，`tw_storage_path` 也会是 `/data/media`，`Find_Partition_By_Path("/data/media")` 通过 `Get_Root_Path("/data/media") == "/data"` 找到 `/data` 分区，避免空指针。

之后完整 fstab 版本 UI 能显示；后续 `/data` 仍无法解密挂载，但不会再因此触发 UI 崩溃。

### 6.4 关于 `/super Size: 0MB` 的澄清

TWRP 在 `Setup_Super_Partition()` 中创建合成 `/super` 项时只设置了 `Backup_Path`、`Actual_Block_Device`、`Backup_Method=dd` 等字段并调用 `Setup_Image()`，没有调用 `Update_Size()`，所以输出 `Size: 0MB`。此前一直看到这个值，但它不是缺失或读取失败：

- 日志有 `Trying to prepare system/system_ext/vendor/product from super partition` 和 `Symlinking /dev/block/dm-N => /dev/block/bootdevice/by-name/...`；
- dm 设备 `/sys/block/dm-*/dm/name` 正确为 `system_a`、`system_ext_a`、`product_a`、`vendor_a`；
- super 本身可正常读取元数据。

---

## 7. 排障二：TWRP 启用 MTP 导致 USB/ADB 完全消失

### 7.1 现象

完整 fstab 版本（`336187fc`）能显示 TWRP UI，但用户反馈“连接电脑没反应”：Windows 上既没有 ADB、Fastboot，也没有 9008/COM 端口。此状态无法通过 ADB 抓日志，只能先恢复设备。后来通过 **音量下 + 电源** 进入 Fastboot，确认设备本身正常；在后续带日志的构建中才完整定位到 MTP。

在 `0f397151`（已禁用 MTP）启动后，`sys.usb.config=adb`、`adb devices` 持续在线，证明只要不切 USB 配置，ADB 是稳定的。

### 7.2 源码链路

1. `TW_HAS_MTP` 默认被编译：`bootable/recovery/Android.mk` 中只有 `TW_EXCLUDE_MTP` 为空时才加 `-DTW_HAS_MTP` 并链接 `libtwrpmtp-ffs`。
2. TWRP 主流程 `process_recovery_mode()`（`twrp.cpp`）在默认设置下调用 `PartitionManager.Enable_MTP()`（`partitionmanager.cpp`）：

```cpp
property_get("sys.usb.config", old_value, "");
if (strcmp(old_value, "mtp,adb") != 0) {
    property_set("sys.usb.config", "none");      // ← 先解绑 UDC
    TWFunc::write_to_file("/sys/class/android_usb/android0/idVendor", ...);
    TWFunc::write_to_file("/sys/class/android_usb/android0/idProduct", ...);
    property_set("sys.usb.config", "mtp,adb");   // ← 再设 mtp,adb
}
```

3. 本机使用的是 **configfs**（`init.recovery.qcom.rc` 设置 `sys.usb.configfs=1`），而 `bootable/recovery/etc/init.rc` 的 configfs 触发只有：

- `sys.usb.config=none && configfs=1`：写 UDC `"none"`、停 adbd、解除 f1
- `sys.usb.config=sideload && ffs.ready=1 && configfs=1`
- `sys.usb.config=adb && ffs.ready=1 && configfs=1`
- `sys.usb.config=fastboot && ffs.ready=1 && configfs=1`

**没有 `sys.usb.config=mtp,adb` 的触发**。于是 MTP 代码先解绑 UDC，再设置 `mtp,adb`，init 不处理该状态，USB gadget 停留在未绑定状态；`adb` 进程可能还活着，但主机端收不到 USB 枚举。此外 MTP 代码写的 `/sys/class/android_usb/...` 是 legacy android_usb 路径，在 configfs 模式下也不适用。

### 7.3 修复

`BoardConfig.mk`：

```make
TW_EXCLUDE_MTP := true
```

验证：

- 离线扫描最终 `system/bin/recovery`，`Starting MTP`、`MTP Enabled`、`mtp,adb` 字符串计数均为 0；
- 真机 `sys.usb.config=adb`、`sys.usb.state=adb`，等待 8–10 秒后 `adb devices` 仍为 `recovery`。

> 这正是为什么空 fstab 首版反而能看到 `adb recovery`：它崩在 `gui_loadResources` 附近，还没走到 `process_recovery_mode()` 的 MTP 启用步骤。

### 7.4 如果以后要重新启用 MTP

当前是主动移除 MTP，不是修好 USB init。要恢复 MTP 需要：

1. 在 `init.rc`/USB init 中为 configfs 增加 `sys.usb.config=mtp,adb` 的触发：创建/配置 `ffs.mtp`，把 f1 同时指向 mtp 和 adb（或正确配置 functions 列表），最后写 UDC 绑定。
2. 挂载 MTP functionfs，配置 `/dev/mtp_usb`（例如 `TW_MTP_DEVICE`）和合适的 SELinux 规则。
3. 移除 `TW_EXCLUDE_MTP`，验证 `sys.usb.config=mtp,adb` 时 USB 仍被枚举、ADB 与 MTP 可同时工作。
4. 在没有完整验证前保持 MTP 禁用，避免再次出现“UI 可见但 USB 消失”。

### 7.5 当 USB 消失时如何救场

- 物理 **音量下 + 电源** 进入 Fastboot（用户实测有效）。
- 能读写 Fastboot 后：`fastboot flash misc stock-partition-backup\14.0.693_210630\edl\misc_cleared_bcb.img` 清 BCB，必要时 `fastboot flash recovery_a ...\recovery_a.img` 恢复原厂，再 `fastboot reboot`。
- 本次恢复过程中，Fastboot 曾以 `Warning: battery's capacity is very low` 拒绝写入（`fastboot getvar battery-voltage` 返回 0、`battery-soc-ok:no`，但 Android 内实测电量为 90% 且 USB powered）；稍后重试 `fastboot flash misc` 成功。

---

## 8. 排障三：BCB 清理失败导致重启反复进入 TWRP

### 8.1 现象与根因

`336187fc` 及后续测试中，用户长按电源重启后总是回到 TWRP，无法进入 Android。TWRP 启动时本应调用 `Clear_Bootloader_Message()`，但空 fstab 崩溃日志中出现了：

```text
I:failed to read default fstab
```

这个字符串来自 `bootable/recovery/bootloader_message/bootloader_message.cpp` 的 `get_misc_blk_device()`：

```cpp
Fstab fstab;
if (!ReadDefaultFstab(&fstab)) {
    *err = "failed to read default fstab";
    return "";
}
for (const auto& entry : fstab) {
    if (entry.mount_point == "/misc") {
        return entry.blk_device;
    }
}
*err = "failed to find /misc partition";
return "";
```

而 TWRP 在 `TWPartitionManager::Write_Fstab()` 里只把 `Can_Be_Mounted == true` 的分区写入生成的 `/etc/fstab`：

```cpp
for (auto* part : Partitions) {
    if (part->Can_Be_Mounted) {
        Line = part->Actual_Block_Device + " " + part->Mount_Point + " " + part->Current_File_System + ...
    }
}
```

`/misc` 在 TWRP fstab 中是 `emmc` 镜像分区（`Can_Be_Mounted` 为 false），不会被写入 `/etc/fstab`。于是 `ReadDefaultFstab()` 生成的 fstab 没有 `/misc` 项，`get_misc_blk_device()` 返回空，`clear_bootloader_message()` 失败，`misc` 里的 `boot-recovery` 命令保留。bootloader 每次复位都继续进入 Recovery，形成“重启一直进 TWRP”的循环。

> 另外，空 fstab 时 `/etc/fstab` 内容为空或不可用，也会走到 `failed to read default fstab`；不论哪种路径，结果都是 BCB 没清。

### 8.2 修复：补丁 0001

[`patches/0001-bootloader-message-misc-fallback.patch`](../zelda-twrp/patches/0001-bootloader-message-misc-fallback.patch) 修改 `get_misc_blk_device()`：

```cpp
Fstab fstab;
bool have_fstab = ReadDefaultFstab(&fstab);
if (have_fstab) {
    for (const auto& entry : fstab) {
        if (entry.mount_point == "/misc") {
            return entry.blk_device;
        }
    }
}

// TW_MISC_FALLBACK: TWRP's /etc/fstab only lists mountable filesystems, so
// the emmc /misc image partition is absent there.  Use the standard
// by-name node so clear_bootloader_message() still works in recovery.
if (access("/dev/block/by-name/misc", F_OK) == 0) {
    return "/dev/block/by-name/misc";
}

if (!have_fstab) {
    *err = "failed to read default fstab";
} else {
    *err = "failed to find /misc partition";
}
return "";
```

设计要点：

- 优先走原有 `ReadDefaultFstab` 查找，保持对普通设备/Android Recovery 的兼容；
- 即使 `ReadDefaultFstab()` 本身失败，也继续尝试 `/dev/block/by-name/misc`；
- 只在 TWRP 源码树中打补丁，解决的是 TWRP 自身 `Write_Fstab()` 不写 `/misc` 的结构性问题；
- 用字符串 `TW_MISC_FALLBACK` 作为已应用标记；`build-eea.sh` 通过反向 dry-run 自动跳过已应用补丁，重复构建不会重复打补丁。

### 8.3 验证

- 离线：最终 ramdisk 的 `system/lib64/libbootloader_message.so` 含 `/dev/block/by-name/misc`，编译日志显示该库重新编译/链接；
- 真机：TWRP 启动后 `misc` 哈希为 `e8ec860eec459d090b8698d63eb0cf76e4aebaafea845dfd8221e3add2876739`（清 BCB 备份值）；
- 从 TWRP 执行 `adb reboot`：约 25 秒后 Android ADB 上线，`sys.boot_completed=1`、A 槽、Magisk root 正常，不再回 TWRP。

### 8.4 手动清 BCB

```powershell
fastboot flash misc stock-partition-backup\14.0.693_210630\edl\misc_cleared_bcb.img
# 或在 Android root / TWRP ADB 中：
dd if=/dev/zero of=/dev/block/by-name/misc bs=4096 count=1
sync
```

注意：

- `misc_cleared_bcb.img` 是 1 MiB 完整分区镜像，SHA-256 `e8ec860e…`；
- Android 内 root 直接 `dd` 零前 4096 字节已在本次多次恢复中使用；
- 若做 Fastboot 写操作，bootloader 可能因电量读数异常报 `battery's capacity is very low`；先确认设备实际电量（`dumpsys battery`）并重试，必要时改用 Android root `dd`；
- `fastboot flash misc` 时 fastboot 客户端打印的 `Fetching super ... unknown command` 是它尝试探测动态分区时的正常提示（本机不支持 fetch），不影响 `misc`/`recovery_a` 等物理分区的写入。

---

## 9. 排障四：触摸完全无反应——vendor 模块、固件与 SELinux

### 9.1 从设备上确认触摸硬件与驱动

Android 正常启动时读取 `/proc/bus/input/devices`（root）：

```text
N: Name="NVTCapacitiveTouchScreen"
P: Phys=input/ts
S: Sysfs=/devices/virtual/input/input5
H: Handlers=kgsl event5 cpufreq
B: EV=b
B: KEY=400 ...
B: ABS=661800000000000
```

其他输入设备为 `qpnp_pon`、`Gamepad_Zelda`、`gpio-keys` 和音频 jack 设备，没有 `hbtp_vm`。因此 `TW_INPUT_BLACKLIST := "hbtp_vm"` 不会误伤触摸设备。

再看 EEA vendor（从 `super.img` 提取的 `vendor_a.img`）：

- `/vendor/lib/modules/modules.load` 包含 `nvt_touch_i2c.ko`、`ontim_hwinfo_debug_core.ko`、`ontim_hwinfo.ko`、`ontim_gpio_boardid.ko`、`ontim_bootinfo.ko` 等；
- `/vendor/lib/modules/modules.dep`：`nvt_touch_i2c.ko: ontim_hwinfo_debug_core.ko`；
- `modinfo nvt_touch_i2c.ko`：`description: Novatek Touchscreen Driver`、`vermagic: 4.14.190-perf+ ... aarch64`；
- 未定义符号包含 `ontim_dev_debug_file_exist`、`regester_and_init_ontim_debug`、`request_firmware`、`release_firmware`；
- 模块字符串中有 `NVTCapacitiveTouchScreen`、`novatek,36672c`、`novatek_ts_fw.bin`；
- `/vendor/firmware/novatek_ts_fw.bin` 存在（139,264 字节）；
- `/vendor/etc/init/hw/init.target.rc` 中有 `insmod /vendor/lib/modules/nvt_touch_i2c.ko`（原厂会先通过 modules.load/modprobe 机制加载依赖和其他模块）。

也就是说，触摸功能依赖：**`ontim_hwinfo_debug_core.ko` → `nvt_touch_i2c.ko` → 请求 `novatek_ts_fw.bin` → 注册输入设备 `NVTCapacitiveTouchScreen`**。

### 9.2 TWRP 的 vendor 模块加载机制

TWRP 只有在 `BoardConfig` 中定义 `TW_LOAD_VENDOR_MODULES` 时才会编译 `kernel_module_loader.cpp`。它大致按以下步骤工作：

1. 把请求列表按空格拆分成模块名；
2. 在 `Process_Fstab()` 末尾调用 `KernelModuleLoader::Load_Vendor_Modules()`；
3. 检查 `/vendor/lib/modules`、`/vendor/lib/modules/1.1`、`/vendor/lib/modules/4.14-gki`、`/vendor_dlkm/lib/modules` 等候选目录；
4. 把模块目录复制到 `/tmp/vendor/...`，写入 `modules.load.twrp`（列出请求的模块），再 bind mount 回 `/vendor/lib/modules`，由 libmodprobe 读取 `modules.dep` 处理依赖并 `finit_module`/`insmod`；
5. 使用 `ven->Mount(true)` 尝试挂载 `/vendor`，失败时仍会尝试读取目录（这就是后来预置 ramdisk 文件能兜底的原因）。

Display 能工作不代表触摸能工作：显示由内核 DRM 完成，而 Novatek 触摸驱动是 vendor 模块，TWRP 默认不加载并且 SELinux 默认 Enforcing 会阻挡 `/vendor` 挂载。

### 9.3 第一次尝试的失败证据

在 `0f397151` 版本中，TWRP 已禁用 MTP，因此能保留 ADB 抓日志：

```text
I:Attempting to load modules
I:Checking mounted /vendor
Failed to mount '/vendor' (Permission denied)
I:Actual block device: '/dev/block/dm-3', current file system: 'ext4'
I:Checking directory: /vendor/lib/modules
I:number of modules loaded by init: 0
I:mounting /tmp/vendor/lib/modules on /vendor/lib/modules
I:Modules Loaded: 0
...
```

同时在 TWRP 中检查：

- `getenforce` → `Enforcing`；
- `/dev/input` 只有 `event0..2`，没有 `NVTCapacitiveTouchScreen`；
- `/tmp/vendor/lib/modules` 只有 `modules.load.twrp`（0 字节），没有复制到任何 `.ko`（因为 `/vendor` 没有挂载，目录是空的）。

这暴露了两个叠加问题：

1. **SELinux Enforcing** 使 `mount('/dev/block/dm-3', '/vendor', 'ext4', ...)` 返回 `Permission denied`；
2. **TWRP 没有请求加载触摸模块**，即使 SELinux 允许，`/vendor/lib/modules` 里有模块也不会自动加载。

为了确认 SELinux 是直接原因，在 TWRP ADB 里手动执行：

```sh
echo 0 > /sys/fs/selinux/enforce
getenforce                      # Permissive
mount -t ext4 -o ro /dev/block/dm-3 /vendor
insmod /vendor/lib/modules/ontim_hwinfo_debug_core.ko
insmod /vendor/lib/modules/nvt_touch_i2c.ko
```

结果：

- 两次 `insmod` 返回 0；
- 内核日志出现 `nvt_ts_probe start`、`[NVT-ts] PID=11A0`、`input: NVTCapacitiveTouchScreen as /devices/virtual/input/input3`；
- `/dev/input` 增加 `event3`，名字为 `NVTCapacitiveTouchScreen`；
- 之后内核日志出现 `update_firmware_request ... filename is novatek_ts_fw.bin`、`firmware checksum match`，并完成固件检查/初始化。

所以必须在 TWRP 启动最早阶段就是 permissive，并让模块加载发生在 GUI/输入设备扫描之前。

### 9.4 修复组合

`BoardConfig.mk`：

```make
BOARD_KERNEL_CMDLINE := ... androidboot.selinux=permissive ... buildvariant=user
TW_LOAD_VENDOR_MODULES := "ontim_hwinfo_debug_core.ko nvt_touch_i2c.ko"
```

`device/lenovo/Zelda/recovery/root/vendor/` 预置：

| 文件（ramdisk 路径） | 大小 / SHA-256 |
| --- | --- |
| `lib/modules/ontim_hwinfo_debug_core.ko` | 48,638 字节 / `cd8405139af0896c29d0097c8a13b1d083ce8b2b11904fa16829874990e9d6ab` |
| `lib/modules/nvt_touch_i2c.ko` | 246,798 字节 / `3ad128334cfde200d32b98f7901d539a94db12b25a435f17e4aab775e3729a77` |
| `lib/modules/modules.dep` | 6,375 字节 / `e4e271a253db790e074bb0eb5f48530e221dcb4b37c08cb9d104bb71b52bfdcf` |
| `lib/modules/modules.alias` | 4,097 字节 / `b5e5bf70877c4148f727ac207afbca4b186b6aa6351d81df9599128d81dd7de2` |
| `lib/modules/modules.softdep` | 55 字节 / `ac2de753255c506934be29e69261f1485f51ee9cf9c2bf467bcc0c4cf95f8713` |
| `firmware/novatek_ts_fw.bin` | 139,264 字节 / `ef1ee7ad9f2d424e41df403ab83a86c784021af0ba84d9e9141fbb64df38e14e` |

这些文件由 [`stage-touch-files.sh`](../zelda-twrp/stage-touch-files.sh) 从 `stock-partition-backup/14.0.693_210630/extracted/vendor_a.img` 提取；`vendor_a.img` 来源与哈希见 [extracted/README.md](../stock-partition-backup/14.0.693_210630/extracted/README.md)。

为什么预置进 ramdisk 而不只依赖挂载 vendor：

- 即使 SELinux 配置正确，TWRP 的 vendor 挂载失败、vendor 被提前卸载或 timing 不稳定时，ramdisk 的 `/vendor/lib/modules` 仍可作为兜底；
- `nvt_touch_i2c.ko` 会在 probe 或后续延迟 workqueue 中请求 `novatek_ts_fw.bin`；ramdisk 预置 `/vendor/firmware/novatek_ts_fw.bin` 保证 `/vendor` 未挂载时也能找到固件；
- `/system/etc/ueventd.rc` 已经包含 `firmware_directories /etc/firmware/ /odm/firmware/ /vendor/firmware/ /firmware/image/`，无需额外修改 firmware 搜索路径。

### 9.5 验证结果

`d7ef71cd` 与最终 `4e8334e1` 构建中：

```text
I:Attempting to load modules
I:Checking mounted /vendor
I:Checking directory: /vendor/lib/modules
I:number of modules loaded by init: 0
I:mounting /tmp/vendor/lib/modules on /vendor/lib/modules
I:Modules Loaded: 2
```

在最终 `4e8334e1` 中，/vendor 已能成功挂载（见第 10 节），因此模块来自实际 vendor 挂载（或预置目录的等价内容）。

TWRP 运行时：

```text
# /proc/modules
nvt_touch_i2c 151552 0 - Live ... (O)
ontim_hwinfo_debug_core 28672 1 nvt_touch_i2c, Live ... (O)

# /sys/class/input/event*/device/name
qpnp_pon
Gamepad_Zelda
gpio-keys
NVTCapacitiveTouchScreen

# dmesg
[NVT-ts] nvt_ts_probe ...
input: NVTCapacitiveTouchScreen as /devices/virtual/input/input3
[NVT-ts] request irq 235 succeed
```

用户反馈：**“有反应，可以触摸操作。”** 最终 `recovery-final-ro.log` 末尾还记录了 `Set page: 'install'`、`Set page: 'advanced'`、`Set page: 'filemanagerlist'` 等页面切换，与触摸交互一致。

---

## 10. 排障五：dynamic/logical 分区只读挂载失败

### 10.1 现象

`d7ef71cd` 版本虽已让触摸工作，但启动日志仍显示：

```text
Failed to mount '/system_root' (Invalid argument)
I:Actual block device: '/dev/block/dm-0', current file system: 'ext4'
Failed to mount '/vendor' (Invalid argument)
I:Actual block device: '/dev/block/dm-3', current file system: 'ext4'
...
E:Unable to open /system_root/system/apex
E:Unable to load apex images from /system_root/system/apex
```

内核日志同时出现：

```text
EXT4-fs (dm-0): couldn't mount RDWR because of unsupported optional features (4000)
EXT4-fs (dm-0): couldn't mount RDWR because of unsupported optional features (4000)
EXT4-fs (dm-3): couldn't mount RDWR because of unsupported optional features (4000)
EXT4-fs (dm-3): couldn't mount RDWR because of unsupported optional features (4000)
...
EXT4-fs (dm-0): mounted filesystem without journal. Opts:
```

也就是说，同一批分区在启动早期能以只读方式挂载（`Update_Size` 临时设置 `Mount_Read_Only=true`），但之后 TWRP 的普通 `Mount()` 使用 `Mount_Read_Only=false` 尝试 RW 挂载，ext4 因 `shared_blocks` 等只读特性拒绝，TWRP 的 `Mount()` 只按原 flags 重试两次（不会自动追加 `MS_RDONLY`），最终失败。

### 10.2 源码分析

- logical 分区在 `Process_Fstab_Line()` 中由 `TWFLAG_LOGICAL` 标记为 `Is_Super = true`；`Prepare_Super_Volume()` 将其映射到 `/dev/block/dm-N` 并调用 `Update_Size(true)`。
- `TWPartition::Update_Size()` 会临时设置 `Mount_Read_Only = true`，所以初始尺寸探测能成功以 RO 挂载再卸载。
- `TWPartition` 构造时 `Mount_Read_Only = false`；`TWPartition::Mount()` 在失败后的两次尝试都使用相同 `flags`，不包含 `MS_RDONLY`。
- 手动验证：

```sh
mount -t ext4 -o ro /dev/block/dm-0 /system_root   # rc=0
mount -t ext4 -o ro /dev/block/dm-3 /vendor        # rc=0
```

因此不是分区/内核不支持，而是 TWRP 默认以 RW 方式挂载只读 dynamic 镜像。

### 10.3 修复：补丁 0002

[`patches/0002-logical-partitions-readonly.patch`](../zelda-twrp/patches/0002-logical-partitions-readonly.patch)：在 `partition.cpp` 的 `Apply_TW_Flag()` 中，处理 `TWFLAG_LOGICAL` 时设置只读：

```cpp
case TWFLAG_LOGICAL:
    Is_Super = true;
    // TW_LOGICAL_RO: dynamic partitions are read-only ext4 images
    // (shared_blocks); mount them read-only instead of failing RW mounts.
    Mount_Read_Only = true;
    break;
```

这比改 `Mount()` 的通用回退更小、更可控：Android dynamic 分区本来就是只读 ext4，不存在写回需求；同时避免影响 `/data`、外置存储等其他分区的挂载策略。后续如需支持写入 dynamic 分区，需要另外设计，不应直接打开 RW。

### 10.4 验证结果

最终 `4e8334e1` 版本：

- `recovery.log` 中不再出现 `Failed to mount '/vendor'`、`Failed to mount '/system_root'`；
- `Modules Loaded: 2`，`/vendor` 在模块加载阶段成功挂载；
- 运行时分区标志包含 `Mount_Read_Only Is_Super`；
- 内核 dmesg 只有 ext4 成功挂载记录，不再有 `couldn't mount RDWR` 错误；
- `/apex` 从 `dm-0` 只读挂载，`system_root`、`vendor` 在需要时可按只读访问；
- 从 TWRP 重启回 Android 正常。

---

## 11. 排障六（基线遗留；已由第 19 节解决）：`/data` 加密与内部存储

基线版本（`4e8334e1`）中唯一仍然反复出现的挂载错误是 `/data`；后续 FBE/MTP 新版已解决，见第 19 节：

```text
I:Can't probe device /dev/block/sda14
I:Unable to mount '/data'
I:Actual block device: '/dev/block/sda14', current file system: 'f2fs'
Failed to mount '/data' (Invalid argument)
...
F2FS-fs (sda14): Magic Mismatch, valid(0xf2f52010) - read(0x2046bd0c)
F2FS-fs (sda14): Can't find valid F2FS filesystem in 1th superblock
```

原因不是 fstab 写错，而是 `/data` 启用了 **Android 11 的元数据加密 + FBE**：裸分区上看到的是密文，直接按 F2FS 挂载必然魔数不匹配。Android 实机属性与挂载点的直接证据：

```text
[ro.crypto.state]: [encrypted]
[ro.crypto.type]: [file]
[ro.crypto.metadata.enabled]: [true]
[ro.crypto.uses_fs_ioc_add_encryption_key]: [true]
[ro.crypto.volume.filenames_mode]: [aes-256-cts]

/dev/block/sda11 on /metadata type ext4 (rw,seclabel,...)
/dev/block/dm-8 on /data type f2fs (rw,lazytime,seclabel,...inlinecrypt...)
```

也就是说 Android 中 `/data` 并不是直接挂载裸分区 `sda14`，而是经过 device-mapper 映射后的 `/dev/block/dm-8`；TWRP 里只有未解密的 `sda14`。当前 TWRP 构建没有启用 `TW_INCLUDE_CRYPTO`、`TW_INCLUDE_CRYPTO_FBE`、`BOARD_USES_QCOM_FBE_DECRYPTION`，也没有把 vendor keymaster HAL/相关库集成进 recovery，因此无法解密。

带来的限制：

- TWRP 主界面和触摸可用，但显示 `Unable to mount storage`、`Backup folder set to '/data/media/TWRP/BACKUPS/...'`（只是路径存在，未挂载）；
- 依赖 `/data` 的内部存储、数据备份/恢复、ADB 备份到 `/data` 等功能不可用；
- 后续若要成为完整可用的 TWRP，需要在参考树（如本项目 `reference-realme` 的 `TW_INCLUDE_CRYPTO`/`TW_INCLUDE_CRYPTO_FBE`/`BOARD_USES_QCOM_FBE_DECRYPTION` 配置）基础上，从 EEA vendor 提取 keymaster 及相关库、服务并实机验证。

---

## 12. 排障过程中遇到的误导性现象

| 现象 | 容易误判为 | 实际情况 |
| --- | --- | --- |
| `/super \| /dev/block/by-name/super \| Size: 0MB` | super 分区读不到 / 映射失败 | TWRP 的合成 `/super` 项没有调用 `Update_Size()`；dm 设备和 super 元数据都正常 |
| `I:failed to read default fstab` | 一定是 recovery.fstab 解析错 | 也可能来自 `clear_bootloader_message()` 的 `get_misc_blk_device()`，与 BCB 清理有关；空 fstab 时还会导致 BCB 清理失败 |
| `I:Unable to locate storage partition for storing settings file.` | 只是 TWRP 设置文件无法保存 | 空 fstab 的直接后果，并与随后 `Get_Recovery_Folder()` 空指针崩溃相关 |
| `Failed to mount '/vendor' (Permission denied)` | 分区权限/文件系统坏了 | 当时 SELinux Enforcing 阻挡了 `mount()`；手动设 permissive 后 `mount -t ext4 -o ro` 立即成功 |
| `Mount_Read_Only` 默认 false 导致 `Failed to mount (Invalid argument)` | ext4 镜像损坏 | dynamic 分区带只读特性（`shared_blocks`），RW 挂载不被允许；改 RO 后正常 |
| 旧 TWRP 进 9008 | TWRP 镜像格式错误 | 启动头/页大小/地址都匹配；是 kernel/DTB 载荷来自 ROW 而非 EEA |
| 设备能显示 TWRP UI 但“连接电脑无反应” | USB 线/驱动/Windows 问题 | TWRP 的 MTP 把 UDC 解绑，且 configfs 无 `mtp,adb` 绑定规则；ADB 被连带移除 |
| 重启总是回到 TWRP | TWRP 被刷进了 boot 或 slot 错了 | A 槽 boot_a 正常，是 BCB 没清 + bootloader 遵循 `boot-recovery` |
| Fastboot: `Fetching super ... FAILED (unknown command)` | 写入失败 / 设备异常 | fastboot 客户端为动态分区做的探测；本机不支持 fetch，但物理分区（recovery_a/misc）写入成功 |
| Fastboot: `Warning: battery's capacity is very low` / `battery-voltage: 0` / `battery-soc-ok:no` | 电池彻底没电 | Android `dumpsys battery` 当时显示 90%+ 且 USB charging；稍后重试写入成功。仍需按实际电量谨慎处理 |
| TWRP 里 `screencap: inaccessible or not found` | 截图功能异常 | TWRP ramdisk 没有 Android `screencap`；本次只能靠日志/用户肉眼确认界面和触摸 |
| 日志中出现 `adbd ... failed to write USB descriptors` 一类报错 | ADB 不可用 | 判断标准是 `adb devices` 和 `sys.usb.config`；这类 logd 噪声不代表 ADB 整体不可用（以实际连接为准） |

---

## 13. 基线最终配置与补丁（4e8334e1）

### 13.1 `recovery.fstab`

最终 [recovery.fstab](../zelda-twrp/device/lenovo/Zelda/recovery.fstab) 共 11 项：

| 挂载点 | 文件系统 | 设备 / logical 名 | flags | 说明 |
| --- | --- | --- | --- | --- |
| `/system` | ext4 | `system` | `display=system;logical;slotselect` | 实际映射到 `/system_root` |
| `/system_ext` | ext4 | `system_ext` | `display=system_ext;logical;slotselect` | 只读 logical |
| `/vendor` | ext4 | `vendor` | `display=vendor;logical;slotselect` | 只读 logical；触摸模块来源 |
| `/product` | ext4 | `product` | `display=product;logical;slotselect` | 只读 logical |
| `/metadata` | ext4 | `/dev/block/by-name/metadata` | `display=metadata` | 加密元数据分区 |
| `/data` | f2fs | `/dev/block/by-name/userdata` | `display=data` | 需要 FBE/元数据解密才能挂载 |
| `/misc` | emmc | `/dev/block/by-name/misc` | `display=misc` | BCB 所在分区 |
| `/boot` | emmc | `/dev/block/by-name/boot` | `display=boot;slotselect` | 镜像分区，按活动槽解析 `boot_a` |
| `/dtbo` | emmc | `/dev/block/by-name/dtbo` | `display=dtbo;slotselect;backup;flashimg` | 镜像分区 |
| `/recovery` | emmc | `/dev/block/by-name/recovery` | `display=recovery;slotselect;backup;flashimg` | 镜像分区 |
| `/vbmeta` | emmc | `/dev/block/by-name/vbmeta` | `display=vbmeta;slotselect;backup;flashimg` | 镜像分区 |

要点：

- 本机 `/dev/block/by-name` 中**不存在**无后缀的 `boot`、`dtbo`、`recovery`、`vbmeta`，只有 `boot_a/boot_b` 等；对带 `slotselect` 的项必须填无后缀路径，由 TWRP 在运行时追加 `_a`。`slotselect` 在 `Find_Actual_Block_Device()` 里完成。
- `/system`、`/system_ext`、`/vendor`、`/product` 使用 logical 名（不带路径），由 TWRP 通过 super 的 LP metadata 和 `fs_mgr_update_logical_partition()` 解析成 `/dev/block/dm-N`。
- `TW_SKIP_ADDITIONAL_FSTAB := true` 避免 TWRP 再次读取 vendor fstab 并用它覆盖 `/data`、`/metadata` 配置。

### 13.2 `BoardConfig.mk` 关键配置

```make
BOARD_BOOTIMG_HEADER_VERSION := 2
BOARD_KERNEL_PAGESIZE := 4096
BOARD_KERNEL_OFFSET := 0x00008000
BOARD_RAMDISK_OFFSET := 0x01000000
BOARD_KERNEL_TAGS_OFFSET := 0x00000100
BOARD_DTB_OFFSET := 0x01f00000

BOARD_KERNEL_CMDLINE := ... androidboot.usbcontroller=a600000.dwc3 \
    androidboot.selinux=permissive earlycon=msm_geni_serial,0xa88000 \
    loop.max_part=7 buildvariant=user

TARGET_FORCE_PREBUILT_KERNEL := true
TARGET_PREBUILT_KERNEL := $(DEVICE_PATH)/prebuilt/eea/kernel
TARGET_PREBUILT_DTB := $(DEVICE_PATH)/prebuilt/eea/dtb.img
BOARD_PREBUILT_RECOVERY_DTBOIMAGE := $(DEVICE_PATH)/prebuilt/eea/recovery-dtbo.img

TARGET_RECOVERY_FSTAB := $(DEVICE_PATH)/recovery.fstab
TW_THEME := landscape_hdpi
TW_INPUT_BLACKLIST := "hbtp_vm"
TW_USE_TOOLBOX := true
TW_LOAD_VENDOR_MODULES := "ontim_hwinfo_debug_core.ko nvt_touch_i2c.ko"
TW_SKIP_ADDITIONAL_FSTAB := true
RECOVERY_SDCARD_ON_DATA := true
TW_EXCLUDE_MTP := true
```

> `TW_LOAD_VENDOR_MODULES` 的格式是空格分隔的 `.ko` 文件名列表，必须带引号传给编译器；写成列表后构建系统会加入 `kernel_module_loader.cpp` 和 `libmodprobe`。`TW_EXCLUDE_MTP := true` 会同时移除 MTP 代码和 `libtwrpmtp-ffs`。

### 13.3 源树补丁

| 补丁 | 文件 | 作用 |
| --- | --- | --- |
| 0001 | [0001-bootloader-message-misc-fallback.patch](../zelda-twrp/patches/0001-bootloader-message-misc-fallback.patch) | `get_misc_blk_device()` 在默认 fstab 无 `/misc`（甚至默认 fstab 不可读）时回退到 `/dev/block/by-name/misc`，使 `clear_bootloader_message()` 生效 |
| 0002 | [0002-logical-partitions-readonly.patch](../zelda-twrp/patches/0002-logical-partitions-readonly.patch) | `TWFLAG_LOGICAL` 处理时设 `Mount_Read_Only = true`，使 dynamic 分区只读挂载成功 |

`build-eea.sh` 在每次构建前遍历 `patches/*.patch`：

```bash
for patch_file in "$project"/patches/*.patch; do
    [ -f "$patch_file" ] || continue
    if patch -d "$source_tree" -p1 -R --dry-run -s -f < "$patch_file" >/dev/null 2>&1; then
        printf 'Patch already applied: %s\n' "$(basename "$patch_file")"
    else
        printf 'Applying patch: %s\n' "$(basename "$patch_file")"
        patch -d "$source_tree" -p1 --forward < "$patch_file"
    fi
done
```

### 13.4 触摸文件预置与来源

- 设备树目录：[`zelda-twrp/device/lenovo/Zelda/recovery/root/vendor/`](../zelda-twrp/device/lenovo/Zelda/recovery/root/vendor/)
- 生成脚本：[`stage-touch-files.sh`](../zelda-twrp/stage-touch-files.sh)
- 来源：[`stock-partition-backup/14.0.693_210630/extracted/vendor_a.img`](../stock-partition-backup/14.0.693_210630/extracted/vendor_a.img)，说明与哈希见 [extracted/README.md](../stock-partition-backup/14.0.693_210630/extracted/README.md)
- 预置文件 SHA-256 见本文 9.4 节。

---

## 14. 复现、验证与恢复命令

### 14.1 构建与离线校验

```powershell
cd D:\Code\Android\L70121-Zelda

# 挂载构建文件系统并构建当前设备树（新镜像命名为 *-fbe-mtp.img）
wsl.exe -d Debian -u root -- bash /mnt/d/Code/Android/L70121-Zelda/zelda-twrp/run-eea-wsl.sh

# 校验本文记录的 ADB-only 基线成品
python -B zelda-twrp\verify_eea_image.py --baseline zelda-twrp\output\eea\twrp-Zelda-EEA-14.0.693-experimental.img
```

- 构建日志：[build-eea.log](../zelda-twrp/build-eea.log)
- 镜像清单：[output/eea/SHA256SUMS](../zelda-twrp/output/eea/SHA256SUMS)
- 构建脚本：[build-eea.sh](../zelda-twrp/build-eea.sh)、[run-eea-wsl.sh](../zelda-twrp/run-eea-wsl.sh)

### 14.2 从 Android root 刷入 Recovery 并启动

```powershell
$s = '8S007203H004ZN6011C008L'
$img = 'D:\Code\Android\L70121-Zelda\zelda-twrp\output\eea\twrp-Zelda-EEA-14.0.693-experimental.img'
adb -s $s push $img /data/local/tmp/twrp.img
adb -s $s shell "su -c 'dd if=/data/local/tmp/twrp.img of=/dev/block/by-name/recovery_a bs=4096'"
adb -s $s shell "su -c 'sync'"
adb -s $s shell "su -c 'sha256sum /dev/block/by-name/recovery_a'"   # 必须等于 4e8334e1...
adb -s $s reboot recovery
```

约 22–29 秒后 `adb devices` 出现 `recovery`。**不要写 `recovery_b` 或执行 `set_active`**；保持 A 槽可避免再次触发 GPT/boot LUN 联动问题。

### 14.3 TWRP 内验证命令

```powershell
$s = '8S007203H004ZN6011C008L'
adb -s $s shell 'id; getenforce; getprop ro.twrp.version; getprop ro.boot.slot_suffix; getprop sys.usb.config; getprop sys.usb.state; uname -a'
adb -s $s shell 'cat /proc/modules'              # nvt_touch_i2c, ontim_hwinfo_debug_core
adb -s $s shell 'ls /dev/input; for f in /sys/class/input/event*/device/name; do echo -n "$f: "; cat "$f"; done'
adb -s $s shell 'sha256sum /dev/block/by-name/misc'   # e8ec860e...
adb -s $s pull /tmp/recovery.log .\recovery-final-ro.log
adb -s $s shell 'dmesg' | Out-File .\dmesg-final-ro.txt
```

关键预期：

- `getenforce` → `Permissive`；
- `sys.usb.config` / `sys.usb.state` → `adb` / `adb`；
- `/proc/modules` 含 `nvt_touch_i2c` 与 `ontim_hwinfo_debug_core`；
- `/sys/class/input/event*/device/name` 含 `NVTCapacitiveTouchScreen`；
- `recovery.log` 含 `Modules Loaded: 2`、`twrp.crash_counter=0`、`Set page: 'main2'`；
- `recovery.log` 不再出现 `/vendor`、`/system_root` 挂载失败；仅保留 `/data` 加密失败；
- `misc` 哈希为 `e8ec860e...`。

### 14.4 返回 Android / Fastboot 救场

```powershell
# TWRP 中回 Android
adb -s $s reboot

# 如果再次遇到 USB 消失或重启循环，利用物理按键进 Fastboot：
# 同时按住 音量下 + 电源 约 10–15 秒，电脑出现 fastboot 设备后：
fastboot devices
fastboot flash misc stock-partition-backup\14.0.693_210630\edl\misc_cleared_bcb.img
fastboot flash recovery_a stock-partition-backup\14.0.693_210630\edl\recovery_a.img   # 如需恢复原厂 Recovery
fastboot reboot
```

- 原厂 `recovery_a.img`：SHA-256 `c698263f…`（96 MiB）；
- `misc_cleared_bcb.img`：SHA-256 `e8ec860e…`（1 MiB）；
- 如果 `fastboot flash` 因电量提示被拒绝，先确认实际电量，稍后重试；或回 Android 后 root `dd`；
- 不要写 GPT，不要 `fastboot set_active b`；EDL 方案见 [edl-brick-recovery.md](./edl-brick-recovery.md)。

### 14.5 本机如何做“是否真的可用”的判断

- **不要只看 TWRP 能显示界面**：还要看 USB/ADB、触摸、BCB、`/data` 或 system 挂载、回 Android 是否正常。
- TWRP 没有 `screencap`；本次用 `recovery.log` + 用户肉眼/触摸确认。
- 触摸验证：让用户实际滑动/点击，同时用 `getevent` 或 `recovery.log` 里的页面变化交叉验证。
- 重启验证：要在 TWRP 里真实执行 `adb reboot`/触摸“Reboot System”，确认进 Android 而不是 TWRP；再核对 `sys.boot_completed=1`、slot、root 和 `misc` 哈希。

---

## 15. 经验总结与检查清单

### 15.1 对类似 QCOM A/B + dynamic 分区平板移植 TWRP 的检查清单

**启动阶段：**

- [ ] 用与实机同固件版本的 boot/recovery 提取 kernel、DTB、recovery DTBO；检查启动头版本、page size、偏移、AVB footer。
- [ ] 不要仅凭“旧包能打包成功”判断能启动；用离线比对确认字节一致。
- [ ] 不要使用 `set_active` 切槽试验；优先写 active 槽的 recovery 分区并保留原厂 recovery 备份。
- [ ] 记录物理进 Fastboot 的按键组合，确认 EDL/原厂备份路径。

**fstab 与存储：**

- [ ] 确保至少有一个 storage/settings 分区（如 `/data`），不要留空 fstab。
- [ ] dynamic 分区项使用 `logical;slotselect`；启动链镜像用 `slotselect` 指向**无后缀**设备路径。
- [ ] 明确是否要 `TW_SKIP_ADDITIONAL_FSTAB`；自定义 fstab 与 vendor fstab 冲突时要二选一。
- [ ] 不要把 `Size: 0MB` 的合成 `/super` 当故障。

**USB / MTP / BCB：**

- [ ] 如果 configfs USB init 没有 `mtp,adb` 绑定，先 `TW_EXCLUDE_MTP := true` 保 ADB。
- [ ] 验证 /misc 是否进入 TWRP 生成的 `/etc/fstab`；`emmc` 镜像分区通常不会，需要 BCB fallback 补丁或手动清 BCB。
- [ ] 用 `misc` 哈希和真实重启确认 BCB 真的清掉。

**SELinux / vendor 模块：**

- [ ] 启动 cmdline 检查 `androidboot.selinux=permissive`（TWRP bring-up 阶段通常需要）。
- [ ] 确认 TWRP 进程中 `getenforce` 状态。
- [ ] 触摸、Wi-Fi、音频等若依赖 vendor `.ko`，用 `TW_LOAD_VENDOR_MODULES` 明确请求并检查依赖（modules.dep）。
- [ ] 驱动需要的固件/模块可预置到 ramdisk `vendor/`，防止 vendor 挂载失败或卸载后请求固件。
- [ ] 不要用桌面系统“设备能显示”来判断输入模块已加载；看 `/proc/modules` 和 `/dev/input`。

**只读 dynamic 分区：**

- [ ] 如果 `/system_root`、`/vendor` mount 报 `Invalid argument`，先看 dmesg 是否有 `couldn't mount RDWR ... unsupported optional features (4000)`。
- [ ] 对只读 ext4 dynamic 分区用 RO 挂载；如果 TWRP 没自动回退，需要补丁或合适的 mount flag。
- [ ] 用 `mount -t ext4 -o ro` 手动验证内核/分区本身是否正常。

**加密与完整功能：**

- [ ] `/data` F2FS Magic Mismatch 通常意味着加密，不是 fstab 写错；需要 crypto/FBE + keymaster。
- [ ] MTP 要按 configfs 的 functionfs 规则完整接入，不能只打开 `TW_HAS_MTP`。
- [ ] 最终验收：启动、显示、触摸、ADB、system/vendor、BCB、重启、回 Android、备份/恢复路径逐项确认。

### 15.2 本次最关键的排障经验

1. **先分层定位启动/用户态**：能进 `adb recovery` 说明 bootloader/kernel/init 已基本工作；问题在 TWRP 用户态或 USB/输入。
2. **用版本对照隔离变量**：每修一类问题就重建、记录 SHA、抓日志；`0f397151`、`d7ef71cd` 等中间版本分别证明了 MTP、SELinux、触摸、只读挂载的因果关系。
3. **源码搜索比猜测快**：MTP、BCB、`Update_Size`/`Mount()`、`Get_Recovery_Folder()` 的根因都来自对 TWRP 源码的快速定位。
4. **不要被无关日志带偏**：`/super 0MB`、`failed to read default fstab`、`screencap`、`Fetching super` 等都在文中单独说明。
5. **保留退路**：原厂 recovery、misc、Magisk boot 备份、Fastboot 按键组合、EDL 文档和脚本全部提前准备；每次只改必要范围。

### 15.3 ADB 基线留下的工作

FBE、MTP、sideload 和 USB OTG 备份的后续进展见 [第 19 节](#19-fbemtp-与-otg-修复复盘)。

- **FBE/元数据解密**：让 `/data` 可挂载、内部存储可用、备份恢复完整。
- **MTP**：补全 configfs USB init 后重新启用；当前 ADB/sideload 可用。
- **其他 TWRP 功能验证**：如 ADB sideload、刷 zip、备份到外部存储、USB OTG 等；本次未做全面功能回归，仅验证了启动/显示/触摸/ADB/BCB/只读挂载/重启。
- **若后续更新 vendor 或固件**：触摸模块和固件需按新固件重新提取、核对 vermagic 和签名，重新运行 `stage-touch-files.sh` 与 `verify_eea_image.py`。

---

## 16. 证据与产物索引

### 16.1 最终产物

| 产物 | 路径 / 说明 |
| --- | --- |
| 最终 TWRP 镜像 | [twrp-Zelda-EEA-14.0.693-experimental.img](../zelda-twrp/output/eea/twrp-Zelda-EEA-14.0.693-experimental.img)（SHA-256 `4e8334e1…`） |
| SHA-256 清单 | [output/eea/SHA256SUMS](../zelda-twrp/output/eea/SHA256SUMS) |
| 构建/排障总文档 | [zelda-twrp/README.md](../zelda-twrp/README.md) |
| 测试记录 | [test-twrp-eea/README.md](../zelda-twrp/test-twrp-eea/README.md) |
| 构建脚本 | [build-eea.sh](../zelda-twrp/build-eea.sh)、[run-eea-wsl.sh](../zelda-twrp/run-eea-wsl.sh) |
| 离线校验 | [verify_eea_image.py](../zelda-twrp/verify_eea_image.py) |
| 源树补丁 | [patches/0001-bootloader-message-misc-fallback.patch](../zelda-twrp/patches/0001-bootloader-message-misc-fallback.patch)、[patches/0002-logical-partitions-readonly.patch](../zelda-twrp/patches/0002-logical-partitions-readonly.patch) |
| 触摸文件提取 | [stage-touch-files.sh](../zelda-twrp/stage-touch-files.sh) |

### 16.2 测试日志

| 日志 | 对应版本 / 价值 |
| --- | --- |
| [recovery-empty-fstab-crash.log](../zelda-twrp/test-twrp-eea/recovery-empty-fstab-crash.log) | `0fd1f7a9`：空 fstab 下 `No recovery folder found` → SIGSEGV，`crash_counter` 递增 |
| [recovery-stage2.log](../zelda-twrp/test-twrp-eea/recovery-stage2.log) | `0f397151`：ADB/BCB 已正常，但 SELinux 导致 vendor 挂载失败、`Modules Loaded: 0` |
| [recovery-final-permissive-touch.log](../zelda-twrp/test-twrp-eea/recovery-final-permissive-touch.log) | `d7ef71cd`：触摸/模块加载正常，但 `/system_root`、`/vendor` 挂载失败 |
| [recovery-final-ro.log](../zelda-twrp/test-twrp-eea/recovery-final-ro.log) | `4e8334e1`：最终版，modules=2、只余 `/data` 加密失败；尾部有触摸页面切换 |
| [dmesg-final-permissive-touch.txt](../zelda-twrp/test-twrp-eea/dmesg-final-permissive-touch.txt) | `d7ef71cd` 启动内核日志（触摸 probe、固件请求/校验） |
| [dmesg-final-ro.txt](../zelda-twrp/test-twrp-eea/dmesg-final-ro.txt) | 最终版内核日志（SELinux permissive、ext4 RO 挂载、Novatek input 注册） |
| `misc-before.img` / `twrp-boot-screen.png` | 首次测试前 `misc` 快照 / TWRP 缺少 `screencap` 的 53 字节错误输出 |

### 16.3 中间镜像（仅用于复现排障）

- [twrp-full-fstab-ui-no-usb-336187fc.img](../zelda-twrp/test-twrp-eea/twrp-full-fstab-ui-no-usb-336187fc.img)：完整 fstab，无 MTP/BCB/SELinux 修复。
- [twrp-working-touch-adb-d7ef71cd.img](../zelda-twrp/test-twrp-eea/twrp-working-touch-adb-d7ef71cd.img)：触摸/ADB/BCB 已正常，logical 分区尚未强制只读。
- 这些镜像不建议再刷入；仅用于对照复现。

### 16.4 分区备份与来源

- 原厂分区与 EDL 说明：[stock-partition-backup/14.0.693_210630/edl/README.md](../stock-partition-backup/14.0.693_210630/edl/README.md)
- Magisk 修补后的 boot 备份与当前分区状态：[magisk-root/README.md](../stock-partition-backup/14.0.693_210630/magisk-root/README.md)
- `vendor_a.img` 抽取来源：[extracted/README.md](../stock-partition-backup/14.0.693_210630/extracted/README.md)
- EEA 载荷来源：[zelda-twrp/eea-inputs/PROVENANCE.txt](../zelda-twrp/eea-inputs/PROVENANCE.txt)
- EDL 只读/还原/救砖文档：[docs/README.md](./README.md)

---

## 17. 术语简表

| 术语 | 本文含义 |
| --- | --- |
| BCB | Bootloader Control Block，位于 `misc` 分区的启动命令块；`boot-recovery` 会让 bootloader 下次进入 Recovery |
| fstab | 分区挂载表；TWRP 使用自己的 `recovery.fstab`，同时会生成 `/etc/fstab` 供部分代码使用 |
| dynamic / logical 分区 | 位于 `super` 内的逻辑分区（`system`、`vendor` 等），通过 device-mapper 映射为 `/dev/block/dm-N` |
| dm-linear / liblp | Android dynamic partition 的映射机制与 metadata 库；TWRP 启动时创建 dm 设备并读取 logical 分区 |
| MTP | Media Transfer Protocol；TWRP 的 MTP 需要 USB init 正确绑定 `mtp,adb` |
| SELinux Enforcing / Permissive | Enforcing 下未授权操作会被拒绝；Permissive 下只记录 AVC 不阻止（但仍会记录日志） |
| FBE / 元数据加密 | File-Based Encryption 与 Android 11 的 metadata encryption；`/data` 裸分区为密文，直接按 F2FS 挂载会失败 |
| `TW_LOAD_VENDOR_MODULES` | TWRP 构建变量，列出要从 `/vendor/lib/modules` 加载的 `.ko` 文件名 |
| `TW_EXCLUDE_MTP` | TWRP 构建变量，非空时不再编译 MTP 与 `libtwrpmtp-ffs` |
| `Mount_Read_Only` | TWRP `TWPartition` 的挂载属性；为 true 时 `Mount()` 加 `MS_RDONLY` |
| `slotselect` | TWRP fstab flag，根据活动槽自动给设备路径追加 `_a`/`_b` |
| `logical` | TWRP fstab flag，标记分区在 super 中，需要通过 liblp/dm 准备 |
| `TW_INPUT_BLACKLIST` | TWRP 输入设备黑名单，以换行分隔名称（不是分号）；本次仅 `hbtp_vm` |
| AVB footer | Android Verified Boot 的校验页脚；启动镜像末尾的 `AVBf` 结构 |
| 9008 / EDL / Firehose | Qualcomm 紧急下载模式；通过 Firehose loader 读写 UFS |

---

## 18. 一句话留给下一次

**先确认启动载荷与实机固件同源，再让 TWRP 能稳定拿到存储分区和分区表；随后优先保住 ADB（不要盲开 MTP），用补丁解决 BCB，按需打开 permissive 并加载 vendor 触摸模块/固件，最后处理只读 dynamic 分区与加密。** 每一步都要用版本化镜像、`recovery.log`/`dmesg` 和真实重启验证，不要只看屏幕是否亮。

## 19. FBE、MTP 与 OTG 修复复盘

以下结论对应 EEA `14.0.693_210630` A 槽。新版镜像 SHA-256 以 `6254e4dc` 开头，已核对 `recovery_a` 写入后的读回值，并验证重启可返回原厂 Android。保留 `4e8334e1` 的 ADB 基线用于回退。 [真机测试记录](../zelda-twrp/test-twrp-eea/README.md#fbe-与-mtp-新版)

### 19.1 FBE 要按四个阶段验收

| 故障信号 | 定位与修复 |
| --- | --- |
| ADB 在线，`init.svc.recovery=restarting`，没有 `/tmp/recovery.log` | 用 `/system/bin/linker64 --list /system/bin/recovery` 检查运行时依赖。首个 FBE 候选缺少 `libresetprop.so`，Recovery 在进入主程序前就退出。把它和原厂 HAL 所需的 `libion.so`、`libxml2.so` 纳入 ramdisk 校验。 |
| Keystore2 无法读取 VINTF，或服务显示 `running` 但客户端仍在等待 | 先挂载当前槽 `vendor` 和固件分区，再由分区管理器发出 `twrp.crypto.start=1`，启动原厂 QSEE、Keymaster、Gatekeeper、Boot Control 和 Keystore2。可解析的 Android fstab 曾让 `ro.crypto.type=file` 提前出现，因此它不适合作为服务启动信号。保留框架的 HIDL ServiceManager 声明，并使用实机原厂 vendor 补丁日期 `2021-05-05`。 |
| 已出现 `userdata` 的 `dm-*`，但 `/data` 仍未挂载 | 在 `logcat` 中检查 Boot Control 是否注册。原厂实现是 1.1，尝试按 1.2 启动时，挂载前的 checkpoint 查询反复等待。换用原厂 1.1 服务，并使用 Android 格式的 `recovery.fstab`，让 TWRP、`fs_mgr` 和 Boot Control 读取同一份配置。 |
| `/data` 已挂载，但用户 0 仍解锁失败 | 检查 fscrypt 会话钥匙环。曾出现密钥已载入文件系统、随后记录 `Unable to find device keyring` 的情况。通过 init 的 `install_keyring` 初始化钥匙环，保留原厂 `wrappedkey_v0`、`inlinecrypt` 和元数据密钥目录。以用户 0 解锁成功及 `/sdcard/Download` 实际可访问为验收条件。 |

每次冷启动都要分别核对 Recovery 进程、HAL 注册、F2FS 挂载和用户密钥解锁。 `ro.crypto.fs_crypto_blkdev` 有值只能说明建立了块设备映射，实际挂载与文件访问要分别检查。 [设备 fstab](../zelda-twrp/device/lenovo/Zelda/recovery.fstab) · [设备 init](../zelda-twrp/device/lenovo/Zelda/recovery/root/init.recovery.qcom.rc) · [源树补丁](../zelda-twrp/patches/)

### 19.2 MTP 要覆盖进入、退出和 sideload 往返

- configfs 需为复合模式绑定 `ffs.mtp` 和 `ffs.adb`。等待两路 FunctionFS 就绪再绑 UDC，切到 `none` 时清两路链接，并等待状态切换完成。等待超时走 ADB 回退。 Windows 能枚举 WPD 且 ADB 仍在线后，再做双向文件复制和摘要比对。 [configfs 切换补丁](../zelda-twrp/patches/0003-configfs-mtp-transitions.patch)
- 原命令行 sideload 在底层已经执行 updater 后又尝试安装同一个 ZIP，设备一度回到普通 ADB 随后再次枚举为 sideload。复用底层的单次安装，并按切换前的实际 `sys.usb.state` 恢复 MTP。退出 miniadbd 时恢复原来的 `SIGPIPE` 处理。回归时检查 updater 只运行一次、USB 回到 `mtp,adb`、Windows WPD 恢复，且 `twrp.crash_counter=0`。 [单次安装补丁](../zelda-twrp/patches/0004-ors-sideload-single-install.patch) · [USB 状态恢复补丁](../zelda-twrp/patches/0006-preserve-mtp-across-sideload.patch)

### 19.3 OTG 要核对挂载点、容量和写入结果

- 同一个 U 盘发现了 FAT 和 exFAT 两个分区。分区的枚举顺序不能用来判断备份目标，应按实际挂载点和可用空间选择。Recovery 的 shell 曾在计算 `可用块数 × 块大小 ÷ 1024` 时发生整数溢出，把约 11.6 GiB 算成了负数。测试脚本改用 `stat -f` 获取块数和块大小，再由 `awk` 计算 KiB。
- 单独执行 `twrp set tw_storage_path` 时，Recovery 日志已显示命令结束，命令行客户端仍阻塞在读取 ORS 输出。把选择路径和 `backup BD` 放在同一份 OpenRecoveryScript，并以完成标记和实际备份文件判断结果。
- 实测 Boot 备份的 SHA-256 与 `boot_a` 一致，`data.f2fs.win` 通过摘要校验。Data 备份按 TWRP 默认规则排除 `/data/media`。覆盖式恢复、带锁屏 PIN 或图案的解密、microSD 和正式 OTA 包仍未验证。 [备份与验收记录](../zelda-twrp/test-twrp-eea/README.md#fbe-与-mtp-新版)

## 20. updater 构建、ZIP64 与卡刷包验证

以下对应 2026-12-29 制作的当前系统 A 槽卡刷包：`L70121-Zelda-EEA-14.0.693_210630-A-magisk-root-TWRP.zip`（1,158,092,360 字节，SHA-256 `21a205575949c8fc550587537e504f9af0a81ed1a6ae32fdcc7e893c13cd4bbb`）。它只写入 `super`、`boot_a`、`dtbo_a`、`vbmeta_a`、`vbmeta_system_a`，不覆盖 `recovery`、`misc` 或 `data`。 [真机验证记录](../zelda-twrp/test-twrp-eea/flashable-package/README.md) · [生成脚本](../zelda-twrp/build-flashable.py) · [updater 构建脚本](../zelda-twrp/build-updater-wsl.sh)

### 20.1 TWRP 怎样执行非 A/B ZIP

- `twrpinstall/install.cpp` 的 `SetUpNonAbUpdateCommands()` 查找 `META-INF/com/google/android/update-binary`，解压到临时路径并以 `(RECOVERY_API_VERSION=3, status_fd, zip_path)` 执行；`updater-script` 由 updater 自己读取并解析。没有 `update-binary` 时 TWRP 才会按 A/B 包处理。因此卡刷包必须自带与 recovery 匹配的 `updater`。
- `updater` 模块在 `bootable/recovery/updater/`，`recoveryimage` 正常不会编到它。本次以与 TWRP 同源的构建树执行 `m updater`，得到 2,058,376 字节的静态 AArch64 ELF（SHA-256 `ec0f73e4735f1adc559ca3ea730c8e9a5f8b661d085d4144ddd12660c52164e7`，无动态依赖）。`package_extract_file()` 直接以流式解压写目标 fd，适合 6.4GB `super` 且不占 `/tmp` 内存（TWRP 的 `/tmp` 仅 1.7GB）。

### 20.2 android-12.1 updater 源树的构建问题

当前 TWRP `android-12.1` 源树的 `updater` 存在与构建树状态无关的历史遗留问题；不修无法编出 `update-binary`：

- `applypatch/applypatch.cpp`：`Android.bp` 未包含 recovery 根目录，找不到被 TWRP 加入的 `bmlutils/bmlutils.h`、`mtdutils/mtdutils.h`（实际也未使用这些符号）；`WriteBufferToPartition()` 的校验循环被无关的 `pieces[1]` 代码替换，缺了 `buffer`、`start = len` 和循环头部。补丁依据 AOSP 同版本逻辑恢复校验循环并移除无用 include。
- `updater/install.cpp`：混入旧 TWRP 的 `PackageExtractDirFn` 与第二个 `PackageExtractFileFn`，仍引用旧 `UpdaterInfo`/`state->cookie`/`VAL_BLOB`/`ota_open`；`make_parents`、`uiPrintf` 在新框架中已无定义。删除旧重复块及 `package_extract_dir` 注册（本包不使用），改用 `mkdir_recursively()`，同时补充一个 `uiPrintf()` 包装并处理 `-Werror` 的未使用参数。
- `updater/blockimg.cpp`：`PerformCommandComputeHashTree()` 中多出一个 `#endif`。
- 配置时沿用 `ALLOW_MISSING_DEPENDENCIES=true`；否则 Soong 会因源码树里其他未同步的测试模块依赖而停下。修复集中为 [0008-fix-updater-build-and-legacy-code.patch](../zelda-twrp/patches/0008-fix-updater-build-and-legacy-code.patch)，不改变 recovery 的运行逻辑。

### 20.3 ZIP64、校验和与动态分区写入

- 7-Zip 使用 Deflate 压缩 ZIP，主条目 `images/super.img` 的未压缩大小为 6,442,450,944（>4GB）。该条目的本地文件头和中央目录都使用 ZIP64 extra field（`0x0001`）保存 64 位未压缩大小/压缩大小；因为总 ZIP 只有约 1.16GB，不需要 ZIP64 EOCD。TWRP 的 `system/libziparchive`（`ZipEntry64`/`ZipArchive`）实际成功解压了该条目；`7z t` 和 Python `zipfile.testzip()` 也通过。 [ZIP 测试证据](../zelda-twrp/test-twrp-eea/flashable-package/zip-validation.txt)
- `updater-script` 先用 `getprop` 断言 `ro.product.device == "Zelda"`、`ro.boot.slot_suffix == "_a"`，依次用 `package_extract_file()` 写入 5 个块设备，再把包内 `verify.sha256` 解到 `/tmp`，执行 `run_program("/system/bin/sha256sum", "-c", ...)` 并断言返回 0。`RunProgram` 返回原始 `waitpid` 状态，成功为 `0`；错误哈希会使 `sha256sum` 退出 1，`assert` 令 updater 失败（已用故意写错哈希的小包验证）。
- TWRP 启动 FBE 后 `/vendor`（`dm-3`）与 `/apex`（`dm-0` 上的 `system_a`）仍处于只读挂载，且 `/vendor` 上有 `qseecomd`、Keymaster、Gatekeeper、Boot Control 服务运行，因此不能直接依赖 `unmap_partition("vendor")` 成功。本包不改写与原系统有差异的 super：直接顺序写 `/dev/block/by-name/super`（实测可写），写入内容就是设备当前完全一致的 6.4GB `super.img`，然后再做全量 SHA-256 读回校验。若将来制作内容不同的 super 镜像，应先验证 TWRP 下的 unmap/重映射流程，或用 `Unmap Super Devices` 后重启等更稳妥的路径。

### 20.4 真机验收摘要

| 项目 | 结果 |
| --- | --- |
| 主机/设备 ZIP 哈希 | `21a20557…` 一致；push 到 `/sdcard/Download/`，设备端 1,158,092,360 字节 |
| 安装 | `twrp install` → updater `RC=0`，`Install took 91 second(s)`；5 个 `sha256sum -c` 均 `OK` |
| 重启 | `adb reboot` 后 36 秒回到 Android，`sys.boot_completed=1`，A 槽指纹不变 |
| 启动链/系统 | `super`、`boot_a`、`dtbo_a`、`vbmeta_a`、`vbmeta_system_a` 哈希与目标一致 |
| Root | `su -c id` 为 `uid=0(root)`、`context=u:r:magisk:s0` |
| 未改动数据 | `recovery_a`（TWRP `6254e4dc…`）、`misc`（`e8ec860e…`）、`/data` 以及 Download 中 ZIP 均保持 |

本次是“原样回归”：包内镜像与刷前设备逐字节相同，因此重点验证的是入口、ZIP64 大条目、块设备直写、校验门禁、重启和未覆盖分区，而不是不同固件版本之间的升级。 [详细日志与哈希](../zelda-twrp/test-twrp-eea/flashable-package/README.md)
