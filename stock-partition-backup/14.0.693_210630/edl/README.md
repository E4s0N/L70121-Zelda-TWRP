# Lenovo L70121（Zelda_eea）14.0.693_210630 EDL 分区备份

- 设备：Lenovo L70121（产品 `Zelda_eea`，序列号 `8S007203H004ZN6011C008L`）
- 系统指纹：`Lenovo/Zelda_eea/Zelda:11/RKQ1.210209.002/14.0.693_210630:user/release-keys`
- 采集日期：2026-12-29
- 采集方式：设备处于 Qualcomm EDL（9008）时，用 ROW `14.0.615` 包里的 `prog_firehose_ddr.elf` 作为 Firehose loader，通过 `fh_loader` 按 GPT 扇区读取 UFS。不依赖 root 或 Recovery。
- 文件校验：见 [SHA256SUMS](./SHA256SUMS)。读取本身只读；之后为恢复设备写过 `recovery_b`、GPT 和 `misc`（见文末“设备恢复记录”），没有写 `boot`、`dtbo`、`vbmeta`、`super`、`persist` 等备份分区。

详细方法、恢复步骤和 9008 救砖复盘见 [docs/README.md](../../../docs/README.md)。

## 关键镜像

| 文件 | 大小（字节） | SHA-256（前 16 位） | 说明 |
| --- | ---: | --- | --- |
| `boot_a.img`、`boot_b.img` | 67,108,864 | `c1cdc01fec51884e` | 两个槽位内容完全相同；EEA 原厂 boot，v2 启动头、4 KiB 页 |
| `dtbo_a.img`、`dtbo_b.img` | 25,165,824 | `5df194fc986041e0` | 两槽相同；11 项 DTBO 表，前 1,817,025 字节为有效表 |
| `recovery_a.img` | 100,663,296 | `c698263f52b68bb6` | 未改动的 EEA 原厂 Recovery |
| `recovery_b.after-twrp-flash.img` | 100,663,296 | `80ed15440625d32c` | **不是原厂**：写入 `recovery_b` 的 ROW615 TWRP 实验候选镜像 |
| `recovery_b.restored.img` | 100,663,296 | `c698263f52b68bb6` | 恢复后 `recovery_b` 的读回值，等于 `recovery_a.img` |
| `vbmeta_a/b.img`、`vbmeta_system_a/b.img` | 65,536 | `fdae3413…` / `bacc63cb…` | 两槽各自相同 |
| `super.img` | 6,442,450,944 | `e605de3cde1b6a37` | 原样 logical partition 容器，尚未解包 |
| `persist.img` | 33,554,432 | `f2406b4cd7b83ff1` | 含设备校准/持久数据 |
| `modemst1/2.img`、`fsg.img`、`fsc.img`、`frp.img` | 2 MiB / 2 MiB / 2 MiB / 128 KiB / 512 KiB | 见清单 | 基带与 FRP 相关 |
| `gpt_lun0..5_head.bin` | 139,264 | 见清单 | 修改前各 LUN 的 primary GPT（MBR + 头 + 表项） |
| `misc.img` | 1,048,576 | `f189bc54cb416bef` | 原始读回值，开头 BCB 为 `boot-recovery` |
| `misc_cleared_bcb.img`、`misc_after_clear.img` | 1,048,576 | `e8ec860eec459d09` | BCB 清零，保留 `0x8000` 的 6 字节元数据；设备恢复后当前即此状态 |

## EEA 原厂启动载荷验证

- `boot_a`：`kernel` 14,618,245 字节（gzip，解压 35,190,800 字节），版本 `4.14.190-perf+`，构建时间 **2021-06-30**；SHA-256 `f2cb2df72246cb2b…`。
- `boot_a` 的 DTB 1,358,408 字节，SHA-256 `fc207c4760b42a60…`；与 `recovery_a` 的 DTB 相同，与 ROW `14.0.615` 的 DTB（`801673b3…`）不同。
- `recovery_a` 的 `recovery_dtbo` 1,817,025 字节，SHA-256 `44fd3f6a26142f95…`，与 ROW `14.0.615` 的 Recovery DTBO 逐字节相同。
- `boot_a` 的 ramdisk 与 ROW `14.0.615` 的 boot ramdisk 相同；`recovery_a` 的 ramdisk（8,450,852 字节）与 ROW Recovery ramdisk 不同。
- 结论：这台 EEA 实机与 ROW `14.0.615` 的主要差异在内核和 DTB；`boot_a`/`boot_b`、`dtbo_a`/`dtbo_b` 内部各自相同，`vbmeta` 各自两槽相同。

## GPT 关键布局（4 KiB 扇区）

| LUN | 分区 | start_sector | 扇区数 |
| --- | --- | ---: | ---: |
| 4 | `boot_a` / `boot_b` | 55174 / 139334 | 16384 |
| 4 | `dtbo_a` / `dtbo_b` | 71878 / 156038 | 6144 |
| 4 | `vbmeta_a` / `vbmeta_b` | 71862 / 156022 | 16 |
| 0 | `super` | 8712 | 1572864 |
| 0 | `recovery_a` / `recovery_b` | 1581576 / 1606152 | 24576 |
| 0 | `vbmeta_system_a` / `_b` | 1630728 / 1630744 | 16 |
| 0 | `misc` | 8200 | 256 |
| 0 | `persist` | 8 | 8192 |
| 1 / 2 | `xbl_a` / `xbl_b` | 6 | 896 |
| 5 | `modemst1` / `modemst2` / `fsg` / `fsc` | 32 / 544 / 1056 / 1568 | 512 / 512 / 512 / 32 |

## 设备恢复记录（2026-12-29）

1. 把 TWRP 实验候选写入 `recovery_b`，`set_active b` 成功，`fastboot reboot recovery` 命令被接受，但设备没有启动 TWRP，而是重新枚举为 `Qualcomm HS-USB QDLoader 9008`（EDL）。
2. 该 bootloader **不支持** `fastboot boot`（bootloader 与 fastbootd 均返回 `unknown command`）、`fastboot oem` 和 `fastboot fetch`；因此只能通过 EDL 读取分区。
3. 恢复操作：
   - 把 `recovery_a.img` 写回 `recovery_b`，读回值一致（`c698263f…`）；原 `recovery_b` 在备份前已被 TWRP 覆盖，无法单独还原，只能用 EEA 原厂 `recovery_a` 恢复。
   - 按 Qualcomm ABL `SetActiveSlot` 规则把 GPT 恢复为 A 槽：`boot_a` 属性为 `0x003f000000000000`（priority=3、active、retry=7），`boot_b` 为 `0x003a000000000000`（inactive、priority=2）；其余 `_a` 分区置 active 位、`_b` 分区清 active 位；并把同 LUN 上各 A/B 分区对的 type GUID 交换回原厂方向（对照 ROW 包内 `gpt_main*.bin` 验证无误）。primary 与 backup GPT 的 CRC32 均重算并读回验证通过。
   - 通过 Firehose `<setbootablestoragedrive value="1"/>` 把 UFS boot LUN 切回 1（`_a`↔1、`_b`↔2）。
   - 把 `misc` 的 BCB 清零（保留 `0x8000` 元数据）后复位。
4. 设备成功启动回原厂 Android 11：`sys.boot_completed=1`、`ro.boot.slot_suffix=_a`，指纹与原厂一致。当前设备为 A 槽位、原厂 Recovery 已恢复。
5. 之后设备用 Magisk 30.6 修补了 `boot_a` 并 root；`boot_a` 与其余分区哈希见 [../magisk-root/README.md](../magisk-root/README.md)，Magisk 修补后的 `boot_a` 另存为 `../magisk-root/boot_a.magisk-patched.img`。当时 `recovery_a`、`recovery_b` 仍为原厂；EDL 备份本身未变。后续（21:09）`recovery_a` 已写入 FBE/MTP 新版 TWRP（SHA-256 `6254e4dc…`；此前 ADB 基线为 `4e8334e1…`），`recovery_b` 仍为原厂，详见 [TWRP 文档](../../../zelda-twrp/README.md)。

GPT 计算与读回验证产物位于 `D:\Code\Android\L70121-Zelda\edl-readback\gpt-fix`（含 `primary_lun*.bin`、`tail_lun*.bin`、`after_*`、`prepared` 及 `write_gpt_fix.xml`）。
