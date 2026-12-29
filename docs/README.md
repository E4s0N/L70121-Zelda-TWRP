# Lenovo L70121（Zelda_eea）技术文档索引

本目录记录 2026-12-29 对 `Zelda_eea 14.0.693_210630`（Lenovo L70121，A/B 槽位，高通 atoll）进行的 EDL 读取、分区还原、9008 救砖，以及 EEA TWRP 的适配、构建、真机测试和排障实践。

| 文档 | 内容 |
| --- | --- |
| [edl-partition-read.md](./edl-partition-read.md) | 为什么一开始读不了分区、为什么后来能读；通过 9008/EDL + Firehose 只读提取 `boot`、`dtbo`、`recovery`、`vbmeta`、`super` 等的完整流程和命令 |
| [edl-partition-restore.md](./edl-partition-restore.md) | 通过 9008/EDL 写回 `recovery_b`、`misc` 和 GPT，恢复 A/B 槽位状态；GPT 属性、type GUID、CRC 与 UFS boot LUN 的处理 |
| [edl-brick-recovery.md](./edl-brick-recovery.md) | 这次 TWRP 写入 B 槽失败 → 9008 → 备份 → 恢复 Android A 槽的详细时间线、根因分析、踩坑和检查清单 |
| [twrp-porting-troubleshooting.md](./twrp-porting-troubleshooting.md) | EEA 载荷重建、fstab、BCB、触摸和逻辑分区的排障过程，以及 FBE、MTP、sideload 和 OTG 备份的修复复盘 |

可执行脚本位于 [`edl-readback/scripts/`](../edl-readback/scripts/README.md)：`edl-backup-all.ps1`（读取所有分区）、`edl-restore-all.ps1`（按清单还原所有分区/可选 GPT，带试运行与读回校验）。

## EDL 一句话结论

**一开始读不了**，是因为 Android 用户态的 ADB shell 没有 root、`/dev/block/by-name/*` 被 root 权限和 SELinux 挡住；fastboot 层面这台机器的 bootloader 不支持 `fetch`、`boot` 和 `oem` 读取命令；公开渠道也没有匹配的 EEA 固件包可解包。

**后来能读**，是因为设备进入了 Qualcomm EDL（9008），并且在一次干净的 Sahara 会话里把 `prog_firehose_ddr.elf` loader 载入了内存；之后 `fh_loader` 发送 Firehose `<read>` 指令就可以按实际 GPT 的 LUN/扇区读取原始分区，直到复位前都不用再次握手。

## TWRP 适配结论

新版 TWRP 3.7.1_12-0 已在 EEA A 槽验证 `/data` 解密、MTP 双向传输、ZIP 安装、ADB sideload 和 OTG 备份。Boot 和 Data 备份均通过校验，覆盖式恢复未执行。重启后原厂 Android 正常启动。此外，已基于当前 EEA `super` 和 Magisk 修补版 `boot_a` 生成 A 槽 TWRP 卡刷包，并完成真机安装、自动校验、重启及分区哈希回归。 [修复复盘](./twrp-porting-troubleshooting.md#19-fbemtp-与-otg-修复复盘) · [真机测试记录](../zelda-twrp/test-twrp-eea/README.md#fbe-与-mtp-新版)

## 本次产出

- 原厂分区备份：[stock-partition-backup/14.0.693_210630/edl/](../stock-partition-backup/14.0.693_210630/edl/README.md)
- EEA TWRP 重建输入：[zelda-twrp/eea-inputs/PROVENANCE.txt](../zelda-twrp/eea-inputs/PROVENANCE.txt)
- TWRP 移植、最终状态与已知限制：[zelda-twrp/README.md](../zelda-twrp/README.md)
- TWRP 完整适配与排障技术文档：[docs/twrp-porting-troubleshooting.md](./twrp-porting-troubleshooting.md)
- 新版 TWRP 镜像（SHA-256 `6254e4dc…`）。 [新版镜像](../zelda-twrp/output/eea/twrp-Zelda-EEA-14.0.693-fbe-mtp.img) · [校验值](../zelda-twrp/output/eea/twrp-Zelda-EEA-14.0.693-fbe-mtp.img.sha256)
- 用于回退的 ADB 基线（SHA-256 `4e8334e1…`）。 [基线镜像](../zelda-twrp/output/eea/twrp-Zelda-EEA-14.0.693-experimental.img)
- 当前系统 TWRP 卡刷包（A 槽，保留 Magisk root；1,158,092,360 字节，SHA-256 `21a20557…`）。 [卡刷包](../zelda-twrp/output/eea/L70121-Zelda-EEA-14.0.693_210630-A-magisk-root-TWRP.zip) · [校验值](../zelda-twrp/output/eea/L70121-Zelda-EEA-14.0.693_210630-A-magisk-root-TWRP.zip.sha256) · [真机验证记录](../zelda-twrp/test-twrp-eea/flashable-package/README.md)
- TWRP 真机测试记录、中间镜像与日志：[zelda-twrp/test-twrp-eea/README.md](../zelda-twrp/test-twrp-eea/README.md)
- 大型产物/工具工作目录：`edl-readback/`（Firehose 工具、GPT 修复工作区、探测日志）
