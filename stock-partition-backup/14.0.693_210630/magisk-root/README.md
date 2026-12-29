# Magisk 修补后的 boot_a 备份

- 文件：`boot_a.magisk-patched.img`（67,108,864 字节）
- SHA-256：`2ed08426e6f0fa011de4c36ca8d8f677b7e5f7aab6ddf057b223d6f7e79d4a2d`
- 采集时间：2026-12-29 19:05
- 设备：Lenovo L70121 `Zelda_eea 14.0.693_210630`，A 槽位，Magisk 30.6（`su` 为 `u:r:magisk:s0`）
- 采集方式：通过 root 将 `/dev/block/by-name/boot_a` 复制到 `/data/local/tmp/` 后 `adb pull`，本地 SHA-256 与设备端 `sha256sum` 一致。

当时通过 root 读取的分区哈希：

| 分区 | SHA-256 | 与 EDL 备份比较 |
| --- | --- | --- |
| `boot_a` | `2ed08426e6f0fa011de4c36ca8d8f677b7e5f7aab6ddf057b223d6f7e79d4a2d` | 已被 Magisk 修改 |
| `boot_b` | `c1cdc01fec51884e6fddbd3415365d30684a862f17e372b8bf23d570c33e311d` | 与原厂备份相同 |
| `dtbo_a`、`dtbo_b` | `5df194fc986041e0455e69e7257119a389a8c21680dcd1f8bfffdc7865e30344` | 与原厂备份相同 |
| `recovery_a`、`recovery_b` | `c698263f52b68bb6573a7868aa18e07955e206f4b46be1d9125d5667377a3eb7` | 与原厂 `recovery_a.img` 相同 |
| `vbmeta_a`、`vbmeta_b` | `fdae341301164dac3aa0328d8cd432f8f56a2fda03ac37f4480aa7f76bb3411d` | 与原厂备份相同 |

> 原厂 `boot_a` 备份位于 `../edl/boot_a.img`。若需要恢复未 root 的原厂 boot，可从该备份写回；本文件用于保留 Magisk root 状态。

## 后续状态（2026-12-29 20:25；21:09 更新）

- 设备仍运行原厂 Android 11 EEA A 槽位，`boot_a` 仍为 Magisk 30.6 修补版（SHA-256 `2ed08426…`），未改动。
- `recovery_a` 已用于 TWRP 真机测试，当前写入 FBE/MTP 新版 TWRP（SHA-256 `6254e4dc…`）；此前 ADB 基线为 `4e8334e1…`。`recovery_b` 仍为原厂 `c698263f…`。
- `misc` 当前为清 BCB 状态 `e8ec860e…`。
- 上表中 `recovery_a`、`recovery_b` 的哈希是 19:05 采集时状态；`recovery_a` 之后已被 TWRP 替换。最终 TWRP 与限制见 [TWRP 文档](../../../zelda-twrp/README.md)。
