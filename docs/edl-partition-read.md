# 通过 Qualcomm EDL（9008）只读提取分区

以 Lenovo L70121 `Zelda_eea 14.0.693_210630` 为例。目标是在不刷机、不启动第三方系统、不依赖 root 的前提下，从实机读取原厂分区镜像。

> 对应的自动化脚本见 [edl-backup-all.ps1](../edl-readback/scripts/edl-backup-all.ps1) 与 [脚本说明](../edl-readback/scripts/README.md)。本文保留详细原理、命令和排错过程。

## 1. 为什么一开始读不了

读取尝试依次被四个层面挡住：

| 层面 | 实际结果 | 原因 |
| --- | --- | --- |
| Android `adb shell` | `dd if=/dev/block/by-name/boot_a` 返回 `Permission denied` | 设备是 `user` build，ADB shell 是普通 `shell` 用户，没有 `su`；`boot_a` 等块设备是 `root:root 0600`，且 SELinux 限制 `boot_block_device` 访问。ADB 也没有 root。 |
| fastboot `fetch` | `fastboot: error: Unable to get max-fetch-size. Device does not support fetch command.` | 当前 fastboot 客户端要先 `getvar:max-fetch-size` 才能 `fetch`；这台机器的 bootloader 没有该变量，且 `fetch` 返回 `unknown command`。fastbootd 同样不支持。 |
| 临时启动 Recovery 后 `dd` | `fastboot boot <image>` 返回 `Booting FAILED (remote: 'unknown command')` | bootloader 和 fastbootd 都不支持临时启动镜像；`fastboot oem` 命令同样被拒绝（`unknown command` / `Command not supported in default implementation`）。 |
| 匹配的 EEA 固件包 | 没有找到 `Zelda_eea 14.0.693_210630` 的公开可下载包 | 本地只有 `Zelda_row` / `Lenovo L71051` 的 ROW 包；解出的 `boot.img` 不能替代 EEA 实机 boot。 |

因此，问题不在“boot 分区不能被读”，而在于**没有任何有读取权限的执行环境**。直到设备进入 EDL 并把 Firehose loader 载入内存，才出现拥有 UFS 读取能力的特权环境。

## 2. 为什么后来能读

关键链路是：

1. 一次 TWRP 从 B 槽启动的失败尝试，让设备落到了 **Qualcomm EDL 9008**（Windows 枚举为 `Qualcomm HS-USB QDLoader 9008 (COMx)`，`USB\VID_05C6&PID_9008`）。
2. 从 `[DT2team]_L70121_ROW_SECURE_USER_..._14.0.615_...zip` 取出 `prog_firehose_ddr.elf`，作为 Firehose programmer。
3. 在一个**干净的 EDL 会话**中，用 `emmcdl` 的 `-f prog_firehose_ddr.elf` 把 loader 下载到设备内存。该工具在完成 loader 下载后自身崩溃（`-1073741676` / `0xC0000094`），但设备已经进入 Firehose 模式并保持运行。
4. 之后用固件包自带的 `fh_loader.exe` 通过 COM 口发送 Firehose XML `<read>`，按实机 GPT 的 LUN 和扇区读取分区；整个过程中不发送 reset，Firehose 一直驻留，直到读取/备份完成。

要点：

- 真正起作用的是 **EDL + Firehose**，不是 fastboot，也不是 ADB。
- **要先用一次 SSE/SAHARA 握手把 loader 载入内存**。Sahara 的 HELLO 是一次性的；一旦被某个只做 `info` 的工具读走，设备不会自动重新发送 HELLO；第二次工具只会等着接收 HELLO，最终超时/0 字节。
- `--noreset` 很重要：每次 reset 都会丢失内存中的 Firehose loader，下一次冷启动又从 Sahara 开始。

## 3. 环境、工具和文件

工作目录（相对项目根目录）：

- `edl-readback/row615-tools/`：从 ROW 14.0.615 ZIP 解出的 `apps/QSaharaServer.exe`、`apps/emmcdl.exe`、`apps/fh_loader.exe`、`prog_firehose_ddr.elf`、`rawprogram*.xml` 等。
- `stock-partition-backup/14.0.693_210630/edl/`：本次读取结果的存放位置。
- `edl-readback/gpt-fix/`：GPT 读取、修改、读回校验的工作区。
- WSL Debian 内：`/mnt/zelda-twrp-build/twrp-12.1`（TWRP 源码树，与 EDL 读取无关）。

> **不要直接用 ROW 包的 `rawprogram*.xml` 对 EEA 机器执行写操作。** EEA 与 ROW 的 `boot`/DTB 等载荷不同；本流程只使用 ROW 包里的 Firehose programmer，因为 atoll 平台的 Boot ROM 接受了它。

## 4. 确认设备在 EDL

Windows 下：

```powershell
Get-PnpDevice -PresentOnly |
  Where-Object InstanceId -match 'VID_05C6&PID_9008' |
  Select-Object Status,Class,FriendlyName,InstanceId
```

典型输出：

```text
Status   Class FriendlyName                          InstanceId
OK       Ports Qualcomm HS-USB QDLoader 9008 (COM5)  USB\VID_05C6&PID_9008\...
```

**每次重新枚举后 COM 号可能变化**（本次遇到过 COM5 ↔ COM6）。脚本里应动态提取 `COM\d+`，不要硬编码。

## 5. 载入 Firehose loader

### 5.1 先确保是新鲜会话

如果上一次工具只读过设备信息/做过 `info`，现在串口可能已经没有响应。需要设备复位并重新进入 9008。判断方法：用下面的方式载入失败，或先尝试一次全新的 `QSaharaServer` 握手；**不要先用 `emmcdl -info`**。

### 5.2 用 `emmcdl` 加载 programmer

本次实测可用的命令（在 `edl-readback/row615-tools` 下）：

```powershell
$com = 'COM5'   # 以实际枚举结果为准
.\apps\emmcdl.exe -p $com `
  -f .\prog_firehose_ddr.elf `
  -MemoryName ufs `
  -d boot_a `
  -o D:\Code\Android\L70121-Zelda\edl-readback\gpt-fix\load-probe.img
```

本次现象：

- 工具打印 `Downloading flash programmer...` 后以 `-1073741676`（`0xC0000094`，整除零）退出。
- **但 loader 已经成功加载**，设备进入了 Firehose。后面 `fh_loader` 的读取证明它已可用。
- 如果 `emmcdl` 失败且没有留下 Firehose，可以复位设备后换 `QSaharaServer`/QFIL 尝试；本次旧版 `QSaharaServer` 多次在 `SAHARA_WAIT_HELLO` 处读 0 字节失败，因此实际使用的是 `emmcdl` 加载 + `fh_loader` 读取的组合。

### 5.3 验证 Firehose 是否已经工作

用 `fh_loader` 做一次最小只读读取（例如读 `misc` 的 1 个扇区），出现 `All Finished Successfully` 且输出文件大小正确即成功：

```xml
<?xml version="1.0" ?>
<data>
  <read SECTOR_SIZE_IN_BYTES="4096" physical_partition_number="0"
        start_sector="8200" num_partition_sectors="1" filename="verify_sector.bin" />
</data>
```

```powershell
.\apps\fh_loader.exe --port=\\.\COM5 --noprompt --zlpawarehost=0 `
  --memoryname=ufs --loglevel=0 --noreset `
  --sendxml=read_verify.xml --search_path=D:\work\readback\
```

> `--zlpawarehost=0` 与厂商脚本一致；`--noreset` 防止读完后设备复位而丢失 Firehose。

## 6. 先读 GPT，再读数据

### 6.1 读所有 LUN 的 primary GPT

UFS 的多个 LUN 各自有 GPT。实际读取时每个 LUN 的扇区大小是 4096。下面的 XML 读每个 LUN 的 34 个扇区（MBR + GPT 头 + 表项）：

```xml
<?xml version="1.0" ?>
<data>
  <read SECTOR_SIZE_IN_BYTES="4096" physical_partition_number="0" start_sector="0" num_partition_sectors="34" filename="primary_lun0.bin" />
  <read SECTOR_SIZE_IN_BYTES="4096" physical_partition_number="1" start_sector="0" num_partition_sectors="34" filename="primary_lun1.bin" />
  <read SECTOR_SIZE_IN_BYTES="4096" physical_partition_number="2" start_sector="0" num_partition_sectors="34" filename="primary_lun2.bin" />
  <read SECTOR_SIZE_IN_BYTES="4096" physical_partition_number="3" start_sector="0" num_partition_sectors="34" filename="primary_lun3.bin" />
  <read SECTOR_SIZE_IN_BYTES="4096" physical_partition_number="4" start_sector="0" num_partition_sectors="34" filename="primary_lun4.bin" />
  <read SECTOR_SIZE_IN_BYTES="4096" physical_partition_number="5" start_sector="0" num_partition_sectors="34" filename="primary_lun5.bin" />
</data>
```

本次得到的实机布局（4 KiB 扇区）：

| LUN | 分区 | start_sector | 扇区数 | 字节数 |
| --- | --- | ---: | ---: | ---: |
| 0 | `super` | 8712 | 1572864 | 6,442,450,944 |
| 0 | `recovery_a` | 1581576 | 24576 | 100,663,296 |
| 0 | `recovery_b` | 1606152 | 24576 | 100,663,296 |
| 0 | `vbmeta_system_a` | 1630728 | 16 | 65,536 |
| 0 | `vbmeta_system_b` | 1630744 | 16 | 65,536 |
| 0 | `misc` | 8200 | 256 | 1,048,576 |
| 0 | `persist` | 8 | 8192 | 33,554,432 |
| 1 | `xbl_a` | 6 | 896 | 3,670,016 |
| 1 | `xbl_config_a` | 902 | 32 | 131,072 |
| 2 | `xbl_b` | 6 | 896 | 3,670,016 |
| 2 | `xbl_config_b` | 902 | 32 | 131,072 |
| 4 | `boot_a` | 55174 | 16384 | 67,108,864 |
| 4 | `boot_b` | 139334 | 16384 | 67,108,864 |
| 4 | `dtbo_a` | 71878 | 6144 | 25,165,824 |
| 4 | `dtbo_b` | 156038 | 6144 | 25,165,824 |
| 4 | `vbmeta_a` | 71862 | 16 | 65,536 |
| 4 | `vbmeta_b` | 156022 | 16 | 65,536 |
| 4 | `devinfo` | 163206 | 1 | 4,096 |
| 5 | `modemst1` | 32 | 512 | 2,097,152 |
| 5 | `modemst2` | 544 | 512 | 2,097,152 |
| 5 | `fsg` | 1056 | 512 | 2,097,152 |
| 5 | `fsc` | 1568 | 32 | 131,072 |

> 上表的 LUN/扇区来自**实机读取的 GPT**，不是直接照搬 ROW rawprogram。实际偏移务必以读回的 GPT 为准。

### 6.2 解析 GPT

GPT 入口 128 字节，关键字段：

- `type_guid`：0..15
- `unique_guid`：16..31
- `first_lba`：32..39（小端 u64）
- `last_lba`：40..47
- `attributes`：48..55（小端 u64）
- `name`：56..127（UTF-16LE）

分区表从 GPT 头的 `partition_entry_lba`（本机 primary 为 2）开始，`num_entries` × `entry_size`。本次 GDT 头在 LUN 的 LBA1（文件偏移 4096），表项在偏移 8192。

## 7. 读取 `boot_a`

在 `stock-partition-backup/14.0.693_210630/edl/` 下执行：

```xml
<?xml version="1.0" ?>
<data>
  <read SECTOR_SIZE_IN_BYTES="4096" physical_partition_number="4"
        start_sector="55174" num_partition_sectors="16384" filename="boot_a.img" />
</data>
```

```powershell
.\apps\fh_loader.exe --port=\\.\COM5 --noprompt --zlpawarehost=0 `
  --memoryname=ufs --loglevel=1 --noreset `
  --sendxml=read_boot_a.xml `
  --search_path=D:\Code\Android\L70121-Zelda\stock-partition-backup\14.0.693_210630\edl\
```

本次读取：

- 文件大小：**67,108,864 字节（64 MiB）**
- 速度约 35 MB/s，整体 1.8 秒
- 魔数：`ANDROID!`，header version 2
- SHA-256：`c1cdc01fec51884e6fddbd3415365d30684a862f17e372b8bf23d570c33e311d`

验证要点：

1. 大小等于分区大小（`num_partition_sectors × 4096`）。
2. 开头 8 字节是 `ANDROID!`；header version 2；page 4096。
3. 解析 boot header：本机 `kernel_size=14,618,245`、`ramdisk_size=1,151,798`、`dtb_size=1,358,408`、`dtb_addr=0x1f00000`、`kernel_addr=0x8000`、`ramdisk_addr=0x1000000`。
4. 内核解压后搜 `Linux version`：本机为 `4.14.190-perf+`，构建日期 **2021-06-30**；ROW `14.0.615` 为 2021-06-01。
5. DTB 与 ROW 的 DTB 不同（见下节）。

## 8. 读取其余备份分区

批量读取（可在同一 XML 中放多个 `<read>`）：

- 启动链：`boot_b`、`dtbo_a/b`、`vbmeta_a/b`、`vbmeta_system_a/b`、`recovery_a`、`recovery_b`
- 小分区：`misc`、`devinfo`、`persist`、`frp`、`modemst1/2`、`fsg`、`fsc`
- `super`：LUN0，起始 8712，1572864 扇区

本次 `super.img`：

- 大小 6,442,450,944 字节
- 用时约 168.6 秒，约 12.15 MB/s
- SHA-256：`e605de3cde1b6a37ac8df5de09756fb42c96f7b71d32f03e21aafa1fca0994b6`

> `fh_loader` 的输出文件相对其**进程当前工作目录**解析。后台启动时如果没有设置工作目录，`super.img` 会落在工作区根目录而不是备份目录。本次就发生了这种情况，之后移回备份目录。建议始终用 `Start-Process -WorkingDirectory <目标目录>` 或先 `Set-Location`。

## 9. 本次读取结果摘要

| 文件 | 大小（字节） | SHA-256 |
| --- | ---: | --- |
| `boot_a.img`、`boot_b.img` | 67,108,864 | `c1cdc01fec51884e6fddbd3415365d30684a862f17e372b8bf23d570c33e311d` |
| `dtbo_a.img`、`dtbo_b.img` | 25,165,824 | `5df194fc986041e0455e69e7257119a389a8c21680dcd1f8bfffdc7865e30344` |
| `recovery_a.img` | 100,663,296 | `c698263f52b68bb6573a7868aa18e07955e206f4b46be1d9125d5667377a3eb7` |
| `vbmeta_a.img`、`vbmeta_b.img` | 65,536 | `fdae341301164dac3aa0328d8cd432f8f56a2fda03ac37f4480aa7f76bb3411d` |
| `vbmeta_system_a/b.img` | 65,536 | `bacc63cb95d1552298fbd476a427e8aef8d0db9bef23834ef3eedb9761e9e545` |
| `super.img` | 6,442,450,944 | `e605de3cde1b6a37ac8df5de09756fb42c96f7b71d32f03e21aafa1fca0994b6` |
| `persist.img` | 33,554,432 | `f2406b4cd7b83ff105fc127881b111a3c5e94500794252aba3b3992fb0e30747` |

完整 30 项清单见 [SHA256SUMS](../stock-partition-backup/14.0.693_210630/edl/SHA256SUMS)。

EEA 与 ROW 14.0.615 的载荷差异：

- `boot_a/boot_b` 内核不同：EEA SHA `f2cb2df7...`，ROW `b9a17863...`；内核版本同为 4.14.190，配置清单一致。
- DTB 不同：EEA `fc207c47...`，ROW `801673b3...`。
- Recovery DTBO 相同：`44fd3f6a...`（1,817,025 字节）。
- Boot ramdisk 相同；Recovery ramdisk 不同。

## 10. 常见问题与排错

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| `QSaharaServer` 停在 `SAHARA_WAIT_HELLO`，读 0 字节后超时 | 设备没有处在新鲜 Sahara 状态（HELLO 已被上一次工具消耗），或旧版工具与当前 COM 状态不兼容 | 复位设备重新进入 9008；本次实测改用 `emmcdl -f` 加载 Firehose |
| `emmcdl -info` 第一次成功，之后 `-f`/其他工具都收不到响应 | `-info` 消耗了一次性的 Sahara HELLO，但未载入 Firehose | 不要再调用 `-info`；复位重新进 EDL 后先载入 loader |
| `fh_loader` 报 `Failed to read XML command 0`，但 summary 显示 `SUCCESS` | 某些 program/read 结束时目标返回的日志噪声 | 写操作必须再做一次**独立读回 + CRC/SHA 校验**；不要只看 SUCCESS |
| `fh_loader` 返回 `All Finished Successfully` 但文件不在目标目录 | 文件名相对于进程 cwd，而不是 `--search_path` | 用 `Start-Process -WorkingDirectory` 固定 cwd |
| COM 口消失或换了编号 | 设备重新枚举 | 用 `Get-PnpDevice` 动态取 `COM\d+`；重新做加载流程 |
| 复位后读操作全部失败 | Firehose loader 只在内存，复位后消失 | 重新走一次 EDL 加载流程 |

## 11. 参考

- 工具来源：`bkerler/edl`（Firehose/Sahara 参考实现）<https://github.com/bkerler/edl>
- `qdl.js`（Qualcomm A/B GPT 与 boot LUN 处理参考）<https://github.com/commaai/qdl.js>
- `qdl.js` PR #129：同步 UFS boot LUN 与 GPT active slot <https://github.com/commaai/qdl.js/pull/129>
- LineageOS `android_hardware_qcom_bootctrl`（GPT A/B 属性实现）<https://github.com/LineageOS/android_hardware_qcom_bootctrl>
- 本次备份与恢复记录：[stock-partition-backup/14.0.693_210630/edl/README.md](../stock-partition-backup/14.0.693_210630/edl/README.md)
- 写入/还原分区见：[edl-partition-restore.md](./edl-partition-restore.md)
