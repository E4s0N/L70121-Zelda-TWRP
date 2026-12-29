# 从 `super.img` 提取的 `vendor_a`

- 文件：`vendor_a.img`
- 大小：630,464,512 字节（约 601.3 MiB）
- SHA-256：`6e6556897272950c62016f9bd2985ace9d53f056e67fce56239041d2713e1bf7`
- 文件系统：ext4（superblock magic `0xef53`）

## 来源

由 [`../edl/super.img`](../edl/super.img)（6,442,450,944 字节，SHA-256 `e605de3cde1b6a37…`）按实机 `lpdump` 的 logical 分区表直接截取：

- `vendor_a`：super 内扇区范围 `3743744 .. 4975120`（1,231,376 个 512 字节扇区）
- 文件偏移：`3743744 × 512 = 1,916,796,928` 字节
- 长度：`1,231,376 × 512 = 630,464,512` 字节

该文件只读用于离线检查 vendor 内容（模块、固件、init 配置、fstab 等），不用于直接刷回分区。

## 用途

- `zelda-twrp/stage-touch-files.sh` 从这里提取触摸所需文件到 TWRP ramdisk 树：
  - `/lib/modules/ontim_hwinfo_debug_core.ko`（SHA-256 `cd8405139af0896c29d0097c8a13b1d083ce8b2b11904fa16829874990e9d6ab`）
  - `/lib/modules/nvt_touch_i2c.ko`（SHA-256 `3ad128334cfde200d32b98f7901d539a94db12b25a435f17e4aab775e3729a77`）
  - `/firmware/novatek_ts_fw.bin`（SHA-256 `ef1ee7ad9f2d424e41df403ab83a86c784021af0ba84d9e9141fbb64df38e14e`）
  - `modules.dep`、`modules.alias`、`modules.softdep`
- 相关测试与限制见 [`zelda-twrp/README.md`](../../../zelda-twrp/README.md)。
