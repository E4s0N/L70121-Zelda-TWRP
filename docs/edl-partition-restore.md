# 通过 Qualcomm EDL（9008）恢复分区与 A/B 槽位

本文以 Lenovo L70121 `Zelda_eea 14.0.693_210630` 为例，说明如何通过 EDL/Firehose 写回分区，以及本次如何把设备从“TWRP 写 B 槽启动失败 → 反复进入 9008”恢复到原厂 Android A 槽。

> 对应的自动化还原脚本见 [edl-restore-all.ps1](../edl-readback/scripts/edl-restore-all.ps1) 与 [脚本说明](../edl-readback/scripts/README.md)；默认先试运行校验，`-Execute` 才写设备。

> **原则**
>
> 1. 先完整备份，并保存 SHA-256；没有读回校验的备份不要用来恢复。
> 2. 只用与实机匹配的镜像写目标分区；**不要把 ROW 包里的 `rawprogram*.xml` 整包写到 EEA 机器**。
> 3. 写完后必须**独立读回**，核对大小、SHA-256、GPT CRC 与 A/B 标志。
> 4. EDL 写入能力很强，错误写入 bootloader/分区表可能导致设备无法进入系统甚至无法进入 EDL；操作前确认有可恢复路径。

## 1. 本次恢复结果

- 起始状态：`recovery_b` 被写入 ROW615 TWRP 候选，active slot 被切到 B；尝试从 B 槽启动失败，设备落入 EDL；`misc` 的 BCB 为 `boot-recovery`；复位后反复回到 EDL。
- 结束状态：
  - 设备成功启动原厂 Android 11 EEA，A 槽位：`sys.boot_completed=1`、`ro.boot.slot_suffix=_a`。
  - `recovery_b` 恢复为 EEA 原厂 Recovery（来自 `recovery_a.img`）。
  - GPT primary/backup 恢复 A 槽 active，type GUID 恢复原厂 A 槽方向。
  - UFS boot LUN 设回 1（`_a` ↔ 1）。
  - `misc` 的 BCB 清零（保留 `0x8000` 元数据）。
  - 原 TWRP 候选已不在设备上；备份在 `stock-partition-backup/14.0.693_210630/edl/recovery_b.after-twrp-flash.img`。

## 2. 恢复前必须知道的状态

### 2.1 GPT 与备份 GPT

本机 UFS 各 LUN 的扇区大小是 4096 字节，GPT 布局如下：

- Primary GPT：LBA1 为 GPT 头，LBA2 开始为分区表项（LUN4 的 64 项占 2 个扇区；LUN0/1/2 的 32 项占 1 个扇区）。
- Backup GPT：**不能假设表项一定紧邻备份头前一个扇区**。这次实测：
  - LUN0：备份头在 `14499839`，备份表项在 `14499835`（`entries_lba` 字段）。
  - LUN1/LUN2：备份头在 `2047`，备份表项在 `2043`。
  - LUN4：备份头在 `1048575`，备份表项在 `1048571`（占 2 个扇区）。
- 表项数组 CRC32 存在 GPT 头偏移 88，头 CRC32 存在偏移 16。修改表项或头后必须重算，且 primary 与 backup 都要更新。

本次先读回 `primary_lun*.bin` 和各 LUN 末尾的 `tail_lun*.bin`，用实机备份头里的 `entries_lba` 定位备份表项；**不要照搬本文的固定扇区**，换机或分区表变化后必须重新读取。

### 2.2 Qualcomm 的 A/B 元数据在 GPT 属性高 16 位

这台机器**不使用 `misc` 里的 `bootloader_control`** 来决定 active slot；A/B 状态放在 GPT 分区表项的 `attributes` 字段。位定义（与 Qualcomm ABL / `qdl.js` 一致）：

| 位 | 名称 | 说明 |
| ---: | --- | --- |
| 48–49 | priority | 0–3；越大越优先 |
| 50 | active | 1 = 当前激活槽位 |
| 51–53 | retry count | 重试计数（最大 7） |
| 54 | successful | 是否成功启动过 |
| 55 | unbootable | 是否标记为不可启动 |

要注意它们位于 64 位 attributes 的高 16 位中的**第 6 个字节**（相对于分区表项起始的偏移 54）：

- `active` 是 `1 << 50`，也就是该字节的 `0x04`。
- `successful` 是 `1 << 54`，即字节的 `0x40`。
- `unbootable` 是 `1 << 55`，即字节的 `0x80`。

ABL 的 `SetActiveSlot()` 逻辑（`qdl.js` 的 `GPT.setActiveSlot()` 等价实现）：

- 对名字以 `boot` 开头的 `_a/_b` 分区：
  - 目标 active 侧：清除 priority/active/retry/successful/unbootable，写入 `priority=3、active=1、retry=7`；
  - 非 active 侧：清除 priority 和 active，写入 `priority=2`（其余位保留）。
- 其他 `_a/_b` 分区（包括 `recovery_a/b`、`xbl_a/b`、`dtbo_a/b` 等）：
  - active 侧置 `active` 位；
  - 非 active 侧清 `active` 位。

本次最终写入后，LUN4 上：

- `boot_a` attributes = `0x003f000000000000`（priority=3、active、retry=7、successful=0、unbootable=0）
- `boot_b` attributes = `0x003a000000000000`（priority=2、active=0、retry=7）

### 2.3 Type GUID 也会随 active slot 交换

本机的 fastbootd/QCOM `bootctrl` 在 `set_active` 时还会交换同一 LUN 上 A/B 分区对的 **type GUID**：

- 出厂时（A 槽方向）：`boot_a` 等 A 侧分区有各自的唯一 type GUID；B 侧部分分区是通用值 `77036cd4-03d5-42bb-8ed1-37e5a88baa34`。
- 切换 active 为 B 后，B 侧拿到 A 侧唯一 GUID，A 侧变成通用值。

因此恢复 A 槽时，除了 active 属性，还要把同 LUN 上所有 `_a/_b` 分区对的 type GUID 交换回原厂方向。本次在修改后与 ROW 包的 `gpt_main*.bin` 对照，**所有分区的 type GUID 均与原厂 A 槽方向一致**，无 mismatch。

> ROW 包的 `gpt_main*.bin` 可以作为 A 槽 type GUID 方向的参照，但其中的属性字节是全 0（未初始化），**不要把整个 `gpt_main` 当作设备当前状态的完整模板**直接写回；实机还有运行时 A/B 标志与 `userdata` 大小等差异。

### 2.4 UFS boot LUN

Qualcomm UFS 上，active slot 与 UFS boot LUN 必须匹配：

- `_a` → boot LUN **1**（`xbl_a` 在 LUN1）
- `_b` → boot LUN **2**（`xbl_b` 在 LUN2）

`fastboot set_active b` 在修改 GPT 之外还会通过 bootcontrol HAL 调用 `gpt_utils_set_xbl_boot_partition()` 切换 UFS boot LUN。若 GPT 标记 `_b` active 而 boot LUN 仍旧是 1，ABL 会在 `FindBootableSlot()` 阶段报错并停止启动。社区已经记录过这个故障模式（[qdl.js PR #129](https://github.com/commaai/qdl.js/pull/129)）。

在 Firehose 里对应命令是：

```xml
<setbootablestoragedrive value="1" />
```

其中 1 = A / LUN1，2 = B / LUN2。这个命令通过 `fh_loader` 的 XML 或 `--setactivepartition=1` 等价发送。

### 2.5 BCB（`misc`）

`misc` 分区偏移 0 开始是 `bootloader_message`：

- 前 32 字节 `command`，常见 `boot-recovery`、`boot-fastboot`。
- 本次读回原始 `misc.img` 时，开头是 `boot-recovery`，意味着 bootloader 会优先尝试启动 Recovery。
- 当 `recovery_b` 是启动失败的 TWRP 时，BCB 保持 `boot-recovery` 会造成每次复位都再次尝试 TWRP 并回到 EDL。
- 本次清 BCB 时只清 `misc[0:2048]`，保留 `misc[0x8000:0x8006]` 的 6 字节设备元数据。

> 不要直接 `dd` 清整个 `misc` 分区；本机 `0x8000` 处有非零数据，虽然用途未确认，但保留它更安全。

## 3. 本次实际写操作清单

| 目标 | 位置 | 写入内容 | 结果/校验 |
| --- | --- | --- | --- |
| `recovery_b` | LUN0，sector 1606152，24576 扇区 | `recovery_a.img`（EEA 原厂 96 MiB） | 读回 SHA `c698263f52b68bb6573a7868aa18e07955e206f4b46be1d9125d5667377a3eb7`，与源一致 |
| `misc`（实验 BCB） | LUN0，sector 8200，256 扇区 | `misc_boot_fastboot.img` | 用于尝试从 stock recovery 进 fastbootd；读回核对 |
| `misc`（最终清 BCB） | LUN0，sector 8200，256 扇区 | `misc_cleared_bcb.img` | 读回 SHA `e8ec860eec459d090b8698d63eb0cf76e4aebaafea845dfd8221e3add2876739` |
| GPT LUN0/1/2/4 primary & backup | 表项与头各自的 LBA | 计算后的 A 槽 GPT | 读回 CRC 正确、primary==backup、GUID 与原厂一致 |
| UFS boot LUN | Firehose 属性 | `<setbootablestoragedrive value="1"/>` | 日志显示 `Calling handler for setbootablestoragedrive` |

### 3.1 `recovery_b` 恢复

`recovery_b` 分区是 LUN0 的 1606152..1630727（24576 个 4096 字节扇区 = 100,663,296 字节）。

```xml
<?xml version="1.0" ?>
<data>
  <program SECTOR_SIZE_IN_BYTES="4096" file_sector_offset="0"
           filename="recovery_a.img" label="recovery_b"
           num_partition_sectors="24576" partofsingleimage="false"
           physical_partition_number="0" readbackverify="true"
           size_in_KB="98304.0" sparse="false"
           start_byte_hex="0x62058000" start_sector="1606152" />
</data>
```

说明：

- 这次 TWRP 写入前没有单独备份原 `recovery_b`；所以只能使用 **EEA 原厂 `recovery_a.img`** 恢复。`recovery_a` 和 `recovery_b` 在 GPT 里大小、位置对称，且 `boot_a==boot_b`、`dtbo_a==dtbo_b`，原厂 `recovery_b` 很可能与 `recovery_a` 相同，但这一点无法再直接验证。
- 写入后单独读回 `recovery_b` 到 `recovery_b.restored.img`，哈希与 `recovery_a.img` 一致。

### 3.2 `misc` 的 1 字节坑

第一次构造 `misc_boot_fastboot.img` 时，把 13 字节的 `b'boot-fastboot'` 赋值到 `misc2[0:12]`，导致 `bytearray` 变成 **1,048,577 字节**（比 1 MiB 多 1 字节）。写入时只发了前 256 个扇区（1,048,576 字节），因此开头命令正确，但原本位于 `0x8000` 的 6 字节元数据被整体后移了 1 字节。

修正方式是保证输出长度严格等于 1,048,576 字节：

```python
out = bytearray(misc)          # len == 1048576
out[0:2048] = b"\x00" * 2048
out[0:13] = b"boot-fastboot"   # 13 bytes，不再越界
assert len(out) == 1048576
```

后续 `misc_cleared_bcb.img`（最终使用）也按同样方式生成并读回校验：

```python
out = bytearray(misc)
out[0:2048] = b"\x00" * 2048
assert len(out) == 1048576
```

**规则：写分区前 `assert len(image) == size_in_sectors * sector_size`；写完必须读回对比。**

### 3.3 GPT 恢复

离线准备文件在 `edl-readback/gpt-fix/`：

- `prepared/primary_entries_lunN.bin`、`primary_header_lunN.bin`、`backup_entries_lunN.bin`、`backup_header_lunN.bin`
- `write_gpt_fix.xml`（把 4 个 LUN 的 primary/backup 表项与头、`misc` 清 BCB 一次写入）
- `after_*`：写后读回验证文件

计算步骤：

1. 读 primary GPT（`primary_lun*.bin`）和备份 GPT（`tail_lun*.bin`，从备份头取 `entries_lba`）。
2. 校验原始 primary/backup CRC，且确认两者的分区表项一致。
3. 对每份表项：
   - 对同 LUN 上的 `_a/_b` 对交换 type GUID（恢复 A 槽方向）；
   - 按 §2.2 的 `SetActiveSlot` 规则修改 attributes；
   - 重算 entries CRC32 → 写入头偏移 88；
   - 清零头 CRC 字段、重算头 CRC32 → 写入头偏移 16。
4. 生成写回 payload；每个 payload 的长度严格等于覆盖扇区数 × 4096。
5. 写后读回全部 primary/backup GPT 与 `misc`，独立验证：
   - 每 LUN `primary_crc=True`、`backup_crc=True`、`primary==backup_entries=True`；
   - 所有 `_a` 分区带 active 位、所有 `_b` 分区不带；
   - `boot_a` = `0x003f000000000000`、`boot_b` = `0x003a000000000000`；
   - 与 factory `gpt_main*.bin` 对比，type GUID 方向 mismatch 为空；
   - 最后清 BCB 的 `misc` 前 2048 字节全 0。

实际结果：

```text
LUN0: primary_crc=True backup_crc=True primary==backup_entries=True
LUN1: primary_crc=True backup_crc=True primary==backup_entries=True
LUN2: primary_crc=True backup_crc=True primary==backup_entries=True
LUN4: primary_crc=True backup_crc=True primary==backup_entries=True
boot_a attr=0x003f000000000000 active=True priority=3 retry=7 success=False
boot_b attr=0x003a000000000000 active=False priority=2
misc after write: bcb_clear=True sha256=e8ec860e...
```

> 参考实现：`qdl.js` 的 `GPT.setActiveSlot()`、`qdlDevice.setActiveSlot()`；Qualcomm 旧版 `bootctrl` 的 `UPDATE_SLOT` 说明 type GUID 交换。README 中的算法是两者在本机实测状态上的组合：**ABL 的 attributes 规则 + bootctrl 的 type GUID 恢复**。

## 4. 用它恢复的完整流程（可复用）

以下是在本机实际奏效的顺序，适用于“GPT active slot 与 boot LUN 不一致、recovery_b 已损坏、BCB 留在 boot-recovery，且设备会自动回到 EDL”的情况。

### 步骤 0：确认设备在 EDL、重新加载 Firehose

按 [edl-partition-read.md](./edl-partition-read.md) 第 4–5 节操作。关键点：

- 不要先运行 `emmcdl -info`（会消耗一次性 Sahara HELLO）。
- 用 `emmcdl -f prog_firehose_ddr.elf ...` 把 loader 装入内存（即使 host 随后崩溃）。
- 用 `fh_loader` 的小读取确认 Firehose 可用。
- 后续所有操作带 `--noreset`，直到全部校验完成后再显式 reset。

### 步骤 1：只读写回原厂 `recovery_b`

按 §3.1 执行 `restore_recovery_b.xml`，再读回并校验 SHA-256。

### 步骤 2：读取当前 primary/backup GPT 并备份

读各 LUN 的 primary（0..33 扇区）和备份尾部；保存原始版本，不要覆盖式修改原文件。

### 步骤 3：离线生成 A 槽 GPT

按 §3.3 生成 4 个 LUN 的 primary/backup 新表项与头，验证 CRC 和 GUID 方向。

### 步骤 4：写 GPT + 清 BCB，并读回验证

使用生成的 `write_gpt_fix.xml` 写入（每个 `<program>` 指定精准 LUN/扇区），随后重新读取至少：

- 所有 4 个 LUN 的 primary GPT 与备份尾部；
- `misc` 完整 1 MiB。

在确认 CRC/属性/GUID/BCB 全部正确之前，**不要 reset**。

### 步骤 5：同步 UFS boot LUN = 1

通过 `fh_loader` 发送：

```xml
<?xml version="1.0" ?>
<data>
  <setbootablestoragedrive value="1" />
</data>
```

核对日志中出现 `TARGET SAID: 'INFO: Calling handler for setbootablestoragedrive'`。

### 步骤 6：复位并验收

```powershell
fh_loader.exe --port=\\.\COM5 --noprompt --zlpawarehost=0 `
  --memoryname=ufs --loglevel=0 --reset
```

本次复位后约 37 秒 `adb devices` 出现设备，随后验证：

```text
boot_completed=1
ro.boot.slot_suffix=_a
Lenovo/Zelda_eea/Zelda:11/RKQ1.210209.002/14.0.693_210630:user/release-keys
```

## 5. 失败模式、回滚与注意事项

- **不要写错 LUN 或扇区**：GPT 的 primary/backup 位置要用每个 LUN 当前头里的字段计算；`boot_a` 等其他数据分区也一样。
- **只写已校验的文件**：本次写入的 `recovery_a.img`、`misc_cleared_bcb.img` 和 GPT payload 均有 SHA-256 记录。
- **`fh_loader` 日志不要只看最后一行**：曾出现目标返回 `ERROR: Failed to read XML command 0` 的噪声日志，但读回证明写成功；反之，`SUCCESS` 也不能替代读回。
- **如果 GPT 写坏**：只要 EDL 可用，可以重新读回并恢复备份的 GPT primary/backup（原始备份在 `edl-readback/gpt-fix/primary_lun*.bin`、`tail_lun*.bin`）；不要在没确认前重启。
- **不要用 `fastboot set_active` 之后直接 rely on 复位**：若你仍能进入 fastboot，`set_active` 是官方路径，会同时处理 GPT 与 boot LUN；但一旦因失败进入 EDL，就需要按本文从 EDL 侧恢复。
- **不要用 ROW rawprogram 整包写 EEA**：硬件同平台不等于分区内容相同；只使用从本机读出的、或与 EEA 版本匹配的镜像。
- **保留用户数据**：本次操作没有写 `userdata`、`super`、`metadata` 等；设备恢复后数据仍在。不要把恢复分区表与恢复用户数据混为一谈。

## 6. 相关文件

- 只读提取方法：[edl-partition-read.md](./edl-partition-read.md)
- 完整救砖复盘：[edl-brick-recovery.md](./edl-brick-recovery.md)
- 备份说明与哈希：[stock-partition-backup/14.0.693_210630/edl/README.md](../stock-partition-backup/14.0.693_210630/edl/README.md)、[SHA256SUMS](../stock-partition-backup/14.0.693_210630/edl/SHA256SUMS)
- 本次 GPT 计算与验证工作区：`edl-readback/gpt-fix/`
