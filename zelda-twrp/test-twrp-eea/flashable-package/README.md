# 卡刷包真机验证：L70121 Zelda_eea 当前系统（A 槽）

**测试时间**：2026-12-29 22:44–22:48（Asia/Shanghai）  
**设备**：Lenovo L70121 `Zelda_eea`，Android 11 `14.0.693_210630`，A 槽，序列号 `8S007203H004ZN6011C008L`  
**Recovery**：TWRP 3.7.1_12-0 FBE/MTP/OTG（`recovery_a` SHA-256 `6254e4dc…`）  
**卡刷包**：[`L70121-Zelda-EEA-14.0.693_210630-A-magisk-root-TWRP.zip`](../../output/eea/L70121-Zelda-EEA-14.0.693_210630-A-magisk-root-TWRP.zip)  
**大小 / SHA-256**：1,158,092,360 字节 / `21a205575949c8fc550587537e504f9af0a81ed1a6ae32fdcc7e893c13cd4bbb`

本目录保存这次真机刷入的脚本、日志和哈希证据。卡刷包本体与生成脚本见主 [README](../../README.md)。

## 包内容

| ZIP 条目 | 写入目标 | 未压缩字节数 | 源 SHA-256 |
| --- | --- | ---: | --- |
| `images/super.img` | `/dev/block/by-name/super` | 6,442,450,944 | `e605de3cde1b6a37ac8df5de09756fb42c96f7b71d32f03e21aafa1fca0994b6` |
| `images/boot.img` | `/dev/block/by-name/boot_a` | 67,108,864 | `2ed08426e6f0fa011de4c36ca8d8f677b7e5f7aab6ddf057b223d6f7e79d4a2d` |
| `images/dtbo.img` | `/dev/block/by-name/dtbo_a` | 25,165,824 | `5df194fc986041e0455e69e7257119a389a8c21680dcd1f8bfffdc7865e30344` |
| `images/vbmeta.img` | `/dev/block/by-name/vbmeta_a` | 65,536 | `fdae341301164dac3aa0328d8cd432f8f56a2fda03ac37f4480aa7f76bb3411d` |
| `images/vbmeta_system.img` | `/dev/block/by-name/vbmeta_system_a` | 65,536 | `bacc63cb95d1552298fbd476a427e8aef8d0db9bef23834ef3eedb9761e9e545` |

`super.img` 与刷机前设备 `super` 的 root 实测 SHA-256 一致，即 EEA 原厂 `14.0.693_210630` 的 `system`、`system_ext`、`product`、`vendor`（以及同一份镜像内的动态分区元数据）。`boot.img` 是当前 Magisk 30.6 修补后的 `boot_a`。包内另有同源 TWRP `updater` 作为 `META-INF/com/google/android/update-binary`。

不写入：`recovery_a`/`recovery_b`、`misc`、`data`、`metadata`、其他物理分区或 GPT。

## 刷入与启动验证

1. 主机把 ZIP 推到 TWRP 的 `/sdcard/Download/`（`adb push` 11.4 秒）；设备端 `sha256sum` 与主机一致（`21a20557…`）。
2. 在 TWRP 中执行 `twrp install /sdcard/Download/L70121-Zelda-EEA-14.0.693_210630-A-magisk-root-TWRP.zip`：
   - updater 进程 `RC=0`，`Install took 91 second(s)`；
   - 依次写入 `super`、`boot_a`、`dtbo_a`、`vbmeta_a`、`vbmeta_system_a`；
   - updater 内执行 `sha256sum -c /tmp/verify.sha256`，5 个设备全部 `OK`，输出 `All images verified successfully.`。
3. 不擦除 data，直接从 TWRP `adb reboot`；约 36 秒后 Android 出现，`sys.boot_completed=1`。
4. Android 内 `su -c id` 返回 `uid=0(root)`（`u:r:magisk:s0`）；A 槽、指纹和所有目标分区哈希不变；`recovery_a`、`misc` 哈希不变；`/data` 与 Download 中的 ZIP 保留。

### 刷前 / 刷后校验值

| 分区 | 刷前（Android） | 刷后（TWRP） | 刷后（Android） |
| --- | --- | --- | --- |
| `super` | `e605de3c…0994b6` | `e605de3c…0994b6` | `e605de3c…0994b6` |
| `boot_a` | `2ed08426…9d4a2d` | `2ed08426…9d4a2d` | `2ed08426…9d4a2d` |
| `dtbo_a` | `5df194fc…e30344` | `5df194fc…e30344` | `5df194fc…e30344` |
| `vbmeta_a` | `fdae3413…b3411d` | `fdae3413…b3411d` | `fdae3413…b3411d` |
| `vbmeta_system_a` | `bacc63cb…e9e545` | `bacc63cb…e9e545` | `bacc63cb…e9e545` |
| `recovery_a`（未写入） | `6254e4dc…898a9` | `6254e4dc…898a9` | `6254e4dc…898a9` |
| `misc`（未写入） | `e8ec860e…876739` | `e8ec860e…876739` | `e8ec860e…876739` |

本次是“原样回归”：包内镜像与刷机前设备内容完全一致，因此刷后哈希应与刷前相同；这验证了 TWRP 入口、ZIP64/大文件读取、块设备直写、脚本执行、校验门禁、重启和 TWRP/数据保留的完整链路。

## 说明与限制

- 仅适用于 **A 槽（`ro.boot.slot_suffix=_a`）** 的 `Zelda`。脚本开头断言 `ro.product.device == "Zelda"` 与 `ro.boot.slot_suffix == "_a"`，不满足即中止。
- 需要支持 ZIP64/大条目的 TWRP（本机 `ziptool`/libziparchive 已经过本次 6.4GB 条目实测）。本次测试使用当前 FBE/MTP/OTG 版；不保证其他过旧 TWRP。
- 刷入时 TWRP 的 `/vendor` 与 `/apex` 仍处于只读挂载状态，updater 直接打开 `/dev/block/by-name/super` 顺序写入（未调用 unmap）。由于写入内容与设备现有 `super` 逐字节一致，本次为无损回归。若把本包改成其他差异较大的 `super`，建议先单独评估/测试 TWRP 下动态分区映射或 `Unmap Super Devices` 流程。
- ZIP 未做签名，依赖解锁 bootloader 与 TWRP；`verify.sha256` 只校验写入后的镜像内容，不提供来源签名。
- 卡刷包约 1.16GB，未提交进 Git；本目录只记录测试证据，ZIP 位于 `zelda-twrp/output/eea/`（也被 `.gitignore` 排除）。

## 本目录文件

| 文件 | 说明 |
| --- | --- |
| `install-result.txt` | TWRP CLI 捕获的完整 updater 输出 |
| `recovery-after-install.log` | 刷入会话结束时的 TWRP `/tmp/recovery.log`（含 updater 输出和 5 个 `OK`） |
| `recovery-before-install.log` | 刷入前 TWRP 会话日志 |
| `zip-validation.txt` | 主机 `7z t` 全量测试、ZIP64 扩展字段、条目 CRC/大小及 `update-binary` 哈希 |
| `before-hashes.txt` / `after-twrp.txt` / `after-android.txt` | 刷前 Android、刷后 TWRP、刷后 Android 的分区哈希与设备状态 |
| `before-env.txt` | 刷前 TWRP 版本、槽位、内核与存储信息 |
| `updater-script.txt`、`verify.sha256`、`flash-info.txt` | 卡刷包内对应文本内容的副本，便于审查 |
