# TWRP 真机测试记录（Zelda_eea 14.0.693_210630）

测试设备：Lenovo L70121 `Zelda_eea`，Android 11 `14.0.693_210630`，A 槽，bootloader 解锁，Magisk 30.6 root，序列号 `8S007203H004ZN6011C008L`。

当前 FBE/MTP 新版镜像不在本目录，而在 [`../output/eea/twrp-Zelda-EEA-14.0.693-fbe-mtp.img`](../output/eea/twrp-Zelda-EEA-14.0.693-fbe-mtp.img)（SHA-256 `6254e4dc612148c3feab62ed1386cd8a0608334de741729c5ce8fe88182898a9`）；用于回退的 ADB 基线镜像为 [`../output/eea/twrp-Zelda-EEA-14.0.693-experimental.img`](../output/eea/twrp-Zelda-EEA-14.0.693-experimental.img)（SHA-256 `4e8334e1eb0c495a901768e1eb6d8c53a73053ef5d54db49c70c436d2c333c83`）。本目录保存基线排障过程中的中间镜像、日志和证据；当前新版的 FBE/MTP/OTG 验收记录见下文“FBE 与 MTP 新版”。当前系统卡刷包的真机刷入验证见 [flashable-package/README.md](./flashable-package/README.md)。

完整的适配经过、源码根因分析、每个问题的复现与修复方法见 [docs/twrp-porting-troubleshooting.md](../../docs/twrp-porting-troubleshooting.md)。

## 测试迭代摘要

| 镜像 / 时间 | SHA-256（前 8 位） | 结果与关键日志 |
| --- | --- | --- |
| 首个 EEA 候选（空 `recovery.fstab`），19:17 | `0fd1f7a9…`（已被覆盖，未归档） | EEA kernel/DTB 成功引导，约 26 秒出现 `adb recovery`（TWRP 3.7.1_12-0，内核 `4.14.190-perf+ #1 SMP PREEMPT Wed Jun 30 18:57:55 CST 2021`）。但 `recovery` 进程在 UI 初始化阶段 SIGSEGV：日志有 `failed to read default fstab`、`Unable to locate storage partition`、`No recovery folder found. Using default folder.`，随后 `Fatal signal 11 ... fault addr 0x270`。见 [recovery-empty-fstab-crash.log](./recovery-empty-fstab-crash.log)。 |
| 完整 fstab 候选，19:29 | `336187fc…` | UI 已经能显示，但 ① TWRP 启动 MTP 时先 `sys.usb.config=none` 再设 `mtp,adb`，本机 configfs USB init 没有 `mtp,adb` 绑定，导致 USB 彻底消失、ADB 不可用；② `/etc/fstab` 不含 `/misc`，`clear_bootloader_message()` 失败，重启反复进入 TWRP；③ SELinux 拦截 `/vendor` 挂载，触摸模块未加载，触摸无效。该镜像归档为 [twrp-full-fstab-ui-no-usb-336187fc.img](./twrp-full-fstab-ui-no-usb-336187fc.img)。 |
| MTP 禁用 + BCB 回退候选，20:04 | `0f397151…` | `adb recovery` 在 27 秒出现并持续在线，`sys.usb.config=adb`；`twrp.crash_counter=0`；`misc` 哈希变为 `e8ec860e…`（BCB 已清）；但日志显示 `Checking mounted /vendor` → `Failed to mount '/vendor' (Permission denied)`、`Modules Loaded: 0`，触摸设备未出现。见 [recovery-stage2.log](./recovery-stage2.log)。 |
| permissive + 预置触摸模块/固件候选，20:11 | `d7ef71cd…` | `getenforce=Permissive`；`Modules Loaded: 2`；`/proc/modules` 有 `ontim_hwinfo_debug_core` 与 `nvt_touch_i2c`；`/dev/input/event3` 为 `NVTCapacitiveTouchScreen`；内核日志显示 `novatek_ts_fw.bin` 校验通过。**用户实机确认触摸可操作**。但 `/system_root`、`/vendor` 的 TWRP 自身挂载仍失败（动态分区先被按 RW 挂载，内核因只读 ext4 `shared_blocks` 特征拒绝）。该镜像归档为 [twrp-working-touch-adb-d7ef71cd.img](./twrp-working-touch-adb-d7ef71cd.img)，日志见 [recovery-final-permissive-touch.log](./recovery-final-permissive-touch.log) 与 [dmesg-final-permissive-touch.txt](./dmesg-final-permissive-touch.txt)。 |
| **最终候选（logical 只读修复），20:20** | **`4e8334e1…`** | 在上一版基础上只把 `TWFLAG_LOGICAL` 分区的 `Mount_Read_Only` 设为 `true`。启动后日志不再出现 `/vendor`、`/system_root` 的挂载失败，`Modules Loaded: 2`，`NVTCapacitiveTouchScreen` 存在，ADB 持续在线，`crash_counter=0`，`misc` 保持 `e8ec860e…`。从 TWRP 执行 `adb reboot` 约 25 秒回到 Android，`sys.boot_completed=1`、A 槽、Magisk root 正常。日志见 [recovery-final-ro.log](./recovery-final-ro.log) 与 [dmesg-final-ro.txt](./dmesg-final-ro.txt)。 |

> 触摸确认发生在 `d7ef71cd` 构建（用户反馈“有反应，可以触摸操作”）。最终 `4e8334e1` 保留相同的触摸模块、固件和输入设备（运行时仍为 `NVTCapacitiveTouchScreen` / `event3`），仅增加 logical 分区只读挂载修复；未再单独要求用户重复点击，但输入链路和模块加载日志与上一版一致。

## 本目录文件

| 文件 | 说明 |
| --- | --- |
| `twrp-full-fstab-ui-no-usb-336187fc.img` | 完整 fstab、MTP 未禁用、BCB 未修复时的中间镜像；仅用于复现，不建议刷入 |
| `twrp-working-touch-adb-d7ef71cd.img` | 触摸/ADB/BCB 已工作、logical 分区挂载尚未修复的中间镜像 |
| `recovery-empty-fstab-crash.log` | 空 fstab 导致 `Get_Recovery_Folder()` 空指针崩溃的日志 |
| `recovery-stage2.log` | MTP 禁用 + BCB 回退后的日志（vendor 模块加载 0） |
| `recovery-final-permissive-touch.log` | permissive + 预置模块/固件后的日志（触摸可用，分区挂载失败） |
| `recovery-final-ro.log` | 最终候选日志（logical 只读挂载成功，仅 `/data` 加密挂载失败） |
| `dmesg-final-permissive-touch.txt` | `d7ef71cd` 启动时的内核日志（触摸探测、固件校验、挂载记录） |
| `dmesg-final-ro.txt` | 最终候选启动时的内核日志 |
| `misc-before.img` | 首次刷 TWRP 前的 `misc` 备份（1 MiB，SHA-256 `e8ec860e…`） |
| `twrp-boot-screen.png` | 首次空 fstab 启动时 `adb exec-out screencap` 的输出；TWRP 无 `screencap`，实际只有 53 字节错误文本 |

## 基线运行时验证摘要

```text
getenforce                              -> Permissive
ro.boot.selinux                         -> permissive
ro.twrp.version                         -> 3.7.1_12-0
ro.boot.slot_suffix                     -> _a
sys.usb.config / sys.usb.state          -> adb / adb
/proc/modules                           -> nvt_touch_i2c, ontim_hwinfo_debug_core
/sys/class/input/event3/device/name     -> NVTCapacitiveTouchScreen
sha256 /dev/block/by-name/misc          -> e8ec860eec459d090b8698d63eb0cf76e4aebaafea845dfd8221e3add2876739
recovery.log                            -> Modules Loaded: 2 / Set page: 'main2' / twrp.crash_counter=0
```

基线最终候选的 `recovery.log` 中只余 `/data` 相关的挂载失败（`F2FS` 魔数不匹配 / `Invalid argument`），这是原厂元数据加密 + FBE 在基线未启用 TWRP crypto/FBE 时的预期结果。`/system_root` 与 `/vendor` 的挂载失败已经消失；`/data` 解密和 MTP 已在当前 FBE/MTP 新版中实现，见下文。

## 基线补充回归

- 使用只在 `/tmp` 创建标记文件的 ZIP，分别通过 `twrp install` 和 `adb sideload` 安装。两次 updater 都返回 0，标记与当次 Recovery 的 boot ID 一致。
- 旧版命令行 sideload 在首次安装完成后又尝试打开 `/sideload/package.zip`。短暂恢复普通 ADB 后，设备再次枚举为 sideload。新版的 `0004-ors-sideload-single-install.patch` 移除重复安装步骤。
- OTG 切换到 xHCI 主机模式后，内核将 Kingston U 盘枚举为 USB Mass Storage，发现 `sdg1` 和 `sdg2`。重新接电脑后恢复普通 Recovery ADB。

## FBE 与 MTP 新版

镜像为 [twrp-Zelda-EEA-14.0.693-fbe-mtp.img](../output/eea/twrp-Zelda-EEA-14.0.693-fbe-mtp.img)，`recovery_a` 写入后读回的 SHA-256 为 `6254e4dc612148c3feab62ed1386cd8a0608334de741729c5ce8fe88182898a9`。

| 项目 | 真机结果 |
| --- | --- |
| 元数据加密 | 原厂 Keymaster 建立映射，`/data` 通过 `/dev/block/dm-4` 挂载为 F2FS，保留 `inlinecrypt`。 |
| FBE | 当前设备在默认凭据下成功解锁用户 0，`/sdcard/Download` 可读。PIN 和图案凭据未覆盖。 |
| MTP | USB 枚举为 `18d1:4ee2`，Windows WPD 识别到 Lenovo L70121。主机与设备之间双向复制测试文件，SHA-256 一致。 |
| ZIP 和 sideload | 本地安装及 ADB sideload 各执行一次仅写 `/tmp` 的测试 ZIP，updater 均返回 0。结束后 `mtp,adb` 和 WPD 恢复，`twrp.crash_counter=0`。 |
| BCB 和触摸链路 | `misc` 校验值保持 `e8ec860e…`，加载了两项原厂触摸模块。 |
| USB OTG 挂载 | Kingston U 盘的 FAT 和 exFAT 两个分区均由 TWRP 发现并挂载。重新插回电脑后，`mtp,adb` 恢复。 |
| 外部备份 | 用一份 OpenRecoveryScript 将 Boot 和 Data 备份到 U 盘的 exFAT 分区。目录为 `TWRP/BACKUPS/<设备序列号>/zelda-otg-backup-6254e4dc`。Boot 备份与 `boot_a` 的 SHA-256 一致，`data.f2fs.win` 通过 TWRP 生成的摘要校验。 |
| 逻辑分区 | `/system_root`、`/system_ext`、`/product` 和 `/vendor` 均以 ext4 只读挂载。 |
| 返回 Android | `adb reboot` 后原厂 `14.0.693_210630` 从 A 槽正常启动，`sys.boot_completed=1`，`/data` 的加密状态仍为 `encrypted`。Boot 完成后复核了 `recovery_a` 和 `misc` 的校验值。 |

备份完整性已通过读回校验。实际覆盖分区的恢复、带锁屏凭据的解密、microSD 和系统更新包留作单独回归。此次 Data 备份沿用 TWRP 的默认行为，排除 `/data/media`。

## 当前系统卡刷包验证

2026-12-29 22:44–22:48 对 `L70121-Zelda-EEA-14.0.693_210630-A-magisk-root-TWRP.zip`（1,158,092,360 字节，SHA-256 `21a205575949c8fc550587537e504f9af0a81ed1a6ae32fdcc7e893c13cd4bbb`）完成了真机刷入与重启回归：

- 通过 TWRP `twrp install /sdcard/Download/…zip` 安装：updater `RC=0`，`Install took 91 second(s)`；写入后 `sha256sum -c` 校验 5 个目标镜像全部 `OK`。
- `adb reboot` 后 36 秒进入 Android，`sys.boot_completed=1`；Magisk `su` 正常；`super`、`boot_a`、`dtbo_a`、`vbmeta_a`、`vbmeta_system_a`、`recovery_a`、`misc` 校验值与刷前一致；`/data` 和 `/sdcard/Download` 中的 ZIP 保留。
- 本次为原样回归（卡刷包内容与刷前设备一致），验证了 ZIP64/大文件入口、块设备直写、脚本门禁、自动校验和重启链路。未写 `recovery`/`misc`/`data`；包内 `images/boot.img` 为当前 Magisk 修补版 `boot_a`。
- 详细日志、哈希对比和限制说明：[flashable-package/README.md](./flashable-package/README.md)。构建与包结构见 [zelda-twrp/README.md](../README.md#卡刷包twrp-可刷当前系统a-槽)。
