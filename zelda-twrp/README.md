# Lenovo L70121 Zelda_eea 的 TWRP 移植（EEA 14.0.693_210630）

EEA 原厂固件 `Zelda_eea 14.0.693_210630` 的 A 槽已运行新版 [TWRP 镜像](./output/eea/twrp-Zelda-EEA-14.0.693-fbe-mtp.img)。新版已自动解锁用户 0，挂载 `/data`，并通过 MTP 读写及 sideload 回归。真机结果见 [测试记录](./test-twrp-eea/README.md)。

以下是保留作回退的 [基线镜像](./output/eea/twrp-Zelda-EEA-14.0.693-experimental.img)（SHA-256 `4e8334e1eb0c495a901768e1eb6d8c53a73053ef5d54db49c70c436d2c333c83`）的验证记录。

**基线已验证**：

- 进入 TWRP 3.7.1_12-0（约 22–29 秒），EEA 原厂 kernel/DTB 启动正常。
- 触摸输入正常（`NVTCapacitiveTouchScreen`，`nvt_touch_i2c.ko` + `ontim_hwinfo_debug_core.ko` + `novatek_ts_fw.bin`）；触摸交互已在同一触摸配置的 `d7ef71cd` 构建上由实机确认，最终 `4e8334e1` 保留相同模块/固件并仍注册该输入设备。
- ADB root 持续在线（`sys.usb.config=adb`，MTP 已禁用）。
- 自动清 BCB（`misc` 哈希为 `e8ec860e…`）；从 TWRP `adb reboot` 约 25 秒正常回到 Android，不再循环进入 Recovery。
- `/system_root`、`/vendor` 等 dynamic 分区以只读方式挂载成功；`/super`、`/boot`、`/dtbo`、`/recovery`、`/vbmeta`、`/misc` 等条目已配置。

**基线限制**：

- **`/data` 无法解密挂载**：设备为 Android 11 元数据加密 + FBE，当前 TWRP 未启用 `TW_INCLUDE_CRYPTO` / FBE / QCOM FBE decryption，也没有接入 vendor keymaster；启动日志中 `/data` 为 `F2FS Magic Mismatch` / `Invalid argument`。因此内部存储不可用，依赖 `/data` 的备份/恢复尚不可用。
- **MTP 已禁用**：本机 configfs USB init 没有 `mtp,adb` 绑定规则，启用 MTP 会解绑 USB 并导致 ADB 消失；当前仅 ADB / sideload 可用。
- dynamic 分区只读是预期行为（其 ext4 带 `shared_blocks` 等只读特性，无法 RW 挂载）。

完整的故障链、源码分析、日志证据、排障命令和检查清单见 [docs/twrp-porting-troubleshooting.md](../docs/twrp-porting-troubleshooting.md)。

基线测试结束时，`recovery_a` 为 TWRP `4e8334e1…`，`recovery_b` 为原厂 Recovery `c698263f…`，`boot_a` 为 Magisk 修补版 `2ed08426…`，`misc` 为已清 BCB `e8ec860e…`。

## 真机测试与修复历程

详细日志和中间镜像在 [test-twrp-eea/README.md](./test-twrp-eea/README.md)。关键迭代：

| 阶段 | 结果 | 发现的根因 / 修复 |
| --- | --- | --- |
| 1. 空 fstab 候选（`0fd1f7a9`） | 26 秒出现 `adb recovery`，EEA 内核已进入 TWRP；但 `recovery` 进程 SIGSEGV，无 UI | `Get_Recovery_Folder()` 在没有任何存储分区时拿到 `SDCard == nullptr`，随后 `SDCard->Mount()` 崩溃。补 `/data` + 完整 fstab。 |
| 2. 完整 fstab 候选（`336187fc`） | UI 已显示，但 USB 消失、重启总回 TWRP、触摸无效 | ① 默认启用 MTP：`Enable_MTP()` 先设 `sys.usb.config=none` 再设 `mtp,adb`，configfs init 无对应触发，USB 被解绑；用 `TW_EXCLUDE_MTP := true` 修复。② `clear_bootloader_message()` 依赖默认 fstab 的 `/misc` 项，但 TWRP 只把可挂载分区写进 `/etc/fstab`，emmc `/misc` 不写入；用 `0001` 补丁回退到 `/dev/block/by-name/misc`。 |
| 3. MTP 禁用 + BCB 修复（`0f397151`） | ADB 持续在线；BCB 成功清零；UI 主界面正常、`crash_counter=0`；但触摸模块未加载 | TWRP 启动时 SELinux 为 Enforcing，无法挂载/logical vendor，模块加载 `Modules Loaded: 0`。同时触摸驱动是 vendor 模块，TWRP 未请求加载它。 |
| 4. permissive + 预置触摸文件（`d7ef71cd`） | `Modules Loaded: 2`，`NVTCapacitiveTouchScreen` 注册、固件校验通过；**用户确认触摸可操作**；但 `/system_root`、`/vendor` 自身挂载仍失败 | cmdline 增加 `androidboot.selinux=permissive`；`TW_LOAD_VENDOR_MODULES := "ontim_hwinfo_debug_core.ko nvt_touch_i2c.ko"`；把模块/`modules.dep`/固件预置进 ramdisk（vendor 挂载失败或后续被卸载时仍有兜底）。 |
| 5. logical 只读修复（`4e8334e1`，最终） | `/vendor`、`/system_root` 的挂载失败消失；ADB、触摸模块、BCB、Android 重启全部保持正常 | dynamic 分区是带只读 ext4 特性的镜像，TWRP 默认先按 RW 挂载会失败；在 `TWFLAG_LOGICAL` 处理时设 `Mount_Read_Only = true`（`0002` 补丁）。 |

触摸和固件链路：`nvt_touch_i2c.ko` 依赖 `ontim_hwinfo_debug_core.ko`，并从 `/vendor/firmware/novatek_ts_fw.bin` 读取固件。最终构建把这两个模块、`modules.dep`、`modules.alias`、`modules.softdep` 和固件预置到 `device/lenovo/Zelda/recovery/root/vendor/`；构建时随 `recovery/root` 进入 ramdisk。`stage-touch-files.sh` 可从提取出的 `vendor_a.img` 重新生成这些文件。来源与散列见 [extracted/vendor_a.img 说明](../stock-partition-backup/14.0.693_210630/extracted/README.md)。

## 基线配置要点

- [`device/lenovo/Zelda/recovery.fstab`](./device/lenovo/Zelda/recovery.fstab)：11 个挂载项：
  - logical：`/system`、`/system_ext`、`/vendor`、`/product`（`logical;slotselect`）
  - 物理：`/metadata`、`/data`、`/misc`
  - 启动链：`/boot`、`/dtbo`、`/recovery`、`/vbmeta`（后四者带 `slotselect`）
- [`device/lenovo/Zelda/BoardConfig.mk`](./device/lenovo/Zelda/BoardConfig.mk) 关键项：
  ```make
  BOARD_KERNEL_CMDLINE := ... androidboot.selinux=permissive ... buildvariant=user
  TW_SKIP_ADDITIONAL_FSTAB := true
  RECOVERY_SDCARD_ON_DATA := true
  TW_EXCLUDE_MTP := true
  TW_LOAD_VENDOR_MODULES := "ontim_hwinfo_debug_core.ko nvt_touch_i2c.ko"
  ```
- 源树补丁（[`patches/`](./patches/)，`build-eea.sh` 自动按目录顺序应用并跳过已打补丁）：
  - [`0001-bootloader-message-misc-fallback.patch`](./patches/0001-bootloader-message-misc-fallback.patch)：`get_misc_blk_device()` 在默认 fstab 无法提供 `/misc` 时回退到 `/dev/block/by-name/misc`，保证清除 BCB。
  - [`0002-logical-partitions-readonly.patch`](./patches/0002-logical-partitions-readonly.patch)：`TWFLAG_LOGICAL` 分区设置 `Mount_Read_Only = true`。
- 触摸文件（ramdisk `vendor/` 下）与重新提取脚本：[`stage-touch-files.sh`](./stage-touch-files.sh)

## 构建与校验

```powershell
# 增量构建；脚本会在同一次 WSL 调用里挂载 twrp-work.sparse.ext4 并应用补丁
wsl.exe -d Debian -u root -- bash /mnt/d/Code/Android/L70121-Zelda/zelda-twrp/run-eea-wsl.sh

# 离线校验新版
python -B zelda-twrp\verify_eea_image.py zelda-twrp\output\eea\twrp-Zelda-EEA-14.0.693-fbe-mtp.img

# 校验保留的基线
python -B zelda-twrp\verify_eea_image.py --baseline zelda-twrp\output\eea\twrp-Zelda-EEA-14.0.693-experimental.img
```

- 构建脚本和日志见 [build-eea.sh](./build-eea.sh)、[run-eea-wsl.sh](./run-eea-wsl.sh) 和 [build-eea.log](./build-eea.log)。
- 新版构建生成同名 `.img.sha256` 文件。基线校验值保存在 [output/eea/SHA256SUMS](./output/eea/SHA256SUMS)。
- 完整技术文档：[docs/twrp-porting-troubleshooting.md](../docs/twrp-porting-troubleshooting.md)。

## 上机 / 恢复原厂 Recovery

同时按住 **音量下键 + 电源键** 进入 Fastboot/Bootloader（`fastboot devices` 可见）。`adb reboot recovery` 进入 TWRP，`adb reboot` 回 Android。

- 从 Android root 刷入 TWRP：
  ```powershell
  adb push zelda-twrp\output\eea\twrp-Zelda-EEA-14.0.693-fbe-mtp.img /data/local/tmp/twrp.img
  adb shell "su -c 'dd if=/data/local/tmp/twrp.img of=/dev/block/by-name/recovery_a bs=4096'"
  adb shell "su -c 'sync; sha256sum /dev/block/by-name/recovery_a'"
  adb reboot recovery
  ```
- 恢复原厂 Recovery（`recovery_a.img` SHA-256 `c698263f…`）：
  ```powershell
  fastboot flash recovery_a stock-partition-backup\14.0.693_210630\edl\recovery_a.img
  ```
- 清除 BCB（如曾手动写入/异常，保持 `misc` 为 `e8ec860e…`）：
  ```powershell
  fastboot flash misc stock-partition-backup\14.0.693_210630\edl\misc_cleared_bcb.img
  ```
  本次测试中 Fastboot 曾报 `battery's capacity is very low` 并拒绝写入；检查 `fastboot getvar battery-voltage` / `battery-soc-ok` 显示 `0` / `no`（但 Android 内电量实际为 90%），稍后重试 `fastboot flash misc` 成功。若 Fastboot 写不进，可从 Android root 用 `dd` 写回。
- **不要使用 `fastboot set_active b`**：此前实测会联动修改 GPT A/B 属性、type GUID 和 UFS boot LUN，曾导致设备落 EDL；保持 A 槽并直接写 `recovery_a` 即可。
- EDL/救砖细节见 [docs/edl-brick-recovery.md](../docs/edl-brick-recovery.md) 与 [EDL 备份说明](../stock-partition-backup/14.0.693_210630/edl/README.md)。

## 已核对的数据

| 项目 | 数据与来源 |
| --- | --- |
| 实机 SoC 与启动选择 | ATOLL-AB、SoC ID 443、IDP，正在使用的 DTB 索引为 9、DTBO 索引为 4 |
| 启动镜像格式参考 | 两个本地 ROW 包均为 v2 启动头、4 KiB 页、kernel 地址 `0x8000`、ramdisk 地址 `0x1000000`、DTB 地址 `0x1f00000`；原厂 Recovery 还包含独立的嵌入式 DTBO。EEA 实机 `boot_a` 实测格式相同。 |
| 实机物理分区 | `boot` 64 MiB、`dtbo` 24 MiB、`recovery` 96 MiB、`vbmeta` 与 `vbmeta_system` 各 64 KiB，以上均有 A/B 槽位。`super` 为 6 GiB。 |
| 实机逻辑分区 | Virtual A/B，`qti_dynamic_partitions_a/b`，每组上限 `6438256640` 字节，包含 `system`、`system_ext`、`product`、`vendor` |
| 内核对照 | ROW `14.0.615` 的内嵌内核配置与 EEA 实机一致，但构建时间不同（2021-06-01 vs 2021-06-30），DTB 不同。 |
| EEA 原厂启动载荷 | 已从 `boot_a`/`recovery_a` 提取：kernel 14,618,245 字节（`4.14.190-perf+`，2021-06-30 构建），DTB 1,358,408 字节（`fc207c47…`，与 ROW 不同），`recovery_dtbo` 与 ROW 相同；放在 `eea-inputs/`。 |

[原厂启动头检查](stock-image-layout.txt) · [实机 super 分区表](eea-lpdump.txt) · [内核比较](kernel-comparison.txt) · [DTB/DTBO 比较](board-selection.txt) · [EDL 分区备份说明](../stock-partition-backup/14.0.693_210630/edl/README.md)

## 旧 TWRP 为何进入 9008

旧候选 `output/twrp-Zelda-ROW615-experimental-NOT-BOOT-TESTED.img` 写入了 `recovery_b`，`set_active b` 与 `fastboot reboot recovery` 都被接受，但设备没有进入 TWRP，而是枚举为 Qualcomm HS-USB QDLoader 9008。离线对比旧镜像与 EEA 原厂 `recovery_a`：

| 组件 | 旧 TWRP 候选 | EEA 原厂 `recovery_a` | 最终 EEA TWRP |
| --- | --- | --- | --- |
| kernel | ROW `14.0.615`，14,617,731 字节，2021-06-01，SHA `b9a17863…` | EEA `4.14.190-perf+`，14,618,245 字节，2021-06-30，SHA `f2cb2df7…` | EEA kernel（逐字节一致） |
| DTB | ROW DTB，SHA `801673b3…` | EEA DTB，SHA `fc207c47…` | EEA DTB（逐字节一致） |
| Recovery DTBO | 1,817,025 字节，SHA `44fd3f6a…` | 同左，逐字节相同 | 同左 |
| 启动头 | v2、4 KiB 页、地址 `0x8000/0x1000000/0x100/0x1f00000`、AVB footer | 同左 | 同左 |

启动头格式、地址、页大小和 Recovery DTBO 都一致；**只有 kernel 和 DTB 来自不同固件**。ROW615 内核/DTB 在 EEA 实机上早期启动失败，Qualcomm 平台落入 EDL；另外 `set_active b` 同时改了 GPT 属性、type GUID 与 UFS boot LUN，BCB 又留下 `boot-recovery`，所以后续复位也反复回到 9008。恢复过程见 [docs/edl-brick-recovery.md](../docs/edl-brick-recovery.md)。

## 旧的 ROW615 实验候选（已废弃）

- 镜像：[output/twrp-Zelda-ROW615-experimental-NOT-BOOT-TESTED.img](./output/twrp-Zelda-ROW615-experimental-NOT-BOOT-TESTED.img)，SHA-256 `80ed15440625d32c3555ec8aa16fbcbd6f4d3d76df6e1256af9d366726cf784e`。
- 基于 ROW `14.0.615` 内核/DTB，**已实测失败并导致 9008**，不要再次刷入；仅保留作对比。

## 文件索引

- 新版镜像（FBE/MTP/OTG，SHA-256 `6254e4dc…`）：[output/eea/twrp-Zelda-EEA-14.0.693-fbe-mtp.img](./output/eea/twrp-Zelda-EEA-14.0.693-fbe-mtp.img)、[校验文件](./output/eea/twrp-Zelda-EEA-14.0.693-fbe-mtp.img.sha256)
- 回退用 ADB 基线（SHA-256 `4e8334e1…`）：[output/eea/twrp-Zelda-EEA-14.0.693-experimental.img](./output/eea/twrp-Zelda-EEA-14.0.693-experimental.img)、[output/eea/SHA256SUMS](./output/eea/SHA256SUMS)
- 测试记录与日志：[test-twrp-eea/README.md](./test-twrp-eea/README.md)
- 完整适配与排障技术文档：[docs/twrp-porting-troubleshooting.md](../docs/twrp-porting-troubleshooting.md)
- 构建脚本与日志：[build-eea.sh](./build-eea.sh)、[run-eea-wsl.sh](./run-eea-wsl.sh)、[build-eea.log](./build-eea.log)
- 校验脚本：[verify_eea_image.py](./verify_eea_image.py)
- 补丁：[patches/](./patches/)
- 触摸文件提取脚本：[stage-touch-files.sh](./stage-touch-files.sh)
- Magisk 修补后的 `boot_a` 备份：[../stock-partition-backup/14.0.693_210630/magisk-root/boot_a.magisk-patched.img](../stock-partition-backup/14.0.693_210630/magisk-root/boot_a.magisk-patched.img)（SHA-256 `2ed08426…`）
- 原厂分区备份：[../stock-partition-backup/14.0.693_210630/edl/README.md](../stock-partition-backup/14.0.693_210630/edl/README.md)
- EDL 文档索引：[../docs/README.md](../docs/README.md)

## 新版变更

FBE 启动顺序、USB 状态切换和 OTG 自动备份遇到的问题，见 [修复复盘](../docs/twrp-porting-troubleshooting.md#19-fbemtp-与-otg-修复复盘)。

- 使用 Android fstab 格式保留原厂 F2FS 加密参数。Recovery 安装 fscrypt 会话钥匙环，挂载同槽位的原厂 `vendor` 后启动 Keymaster、Gatekeeper、Boot Control 和 Keystore 服务。
- 在 configfs 上为 `mtp,adb` 绑定两路 FunctionFS，切换 USB 配置时清理两路绑定。MTP 等待超时会切回 ADB。
- 为 microSD 和 OTG 加入原厂设备路径。命令行 sideload 复用单次安装流程并恢复此前的 USB 模式。
