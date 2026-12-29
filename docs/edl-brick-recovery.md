# Qualcomm 9008（EDL）救砖详细技术文档

**案例：Lenovo L70121（Zelda_eea，14.0.693_210630）把 ROW615 TWRP 写入 B 槽后启动失败，落入 EDL，最终恢复到原厂 Android A 槽。**

日期：2026-12-29  
设备：Lenovo L70121，产品 `Zelda_eea`，序列号 `8S007203H004ZN6011C008L`  
原系统：Android 11 / `14.0.693_210630` / `Lenovo/Zelda_eea/Zelda:11/RKQ1.210209.002/14.0.693_210630:user/release-keys`  
Bootloader：已解锁，Verified Boot 为 `orange`

> 本文是该事件的完整技术复盘，不是“通用刷机教程”。EDL 写入可导致不可逆损坏；下面记录的命令和偏移均来自本次实机实测，换机或换固件后必须先重新读取 GPT 并核对。

## 1. 先看结论

1. **9008 不是“死了”**：Windows 能看到 `Qualcomm HS-USB QDLoader 9008 (COMx)`，说明 Boot ROM/Sahara 还在运行。此时 Android、ADB、fastboot 全都不可用，但 EDL 通道可用。
2. **EDL 读写的门槛不是 fastboot 的权限，而是“载入 Firehose loader”**：先完成一次 Sahara 握手，把 `prog_firehose_ddr.elf` 送入设备内存；之后用 Firehose XML 才能按 LUN/扇区读 UFS。Sahara HELLO 是一次性的，`emmcdl -info` 会把它消耗掉。
3. **这台机器没有“临时启动 Recovery”路线**：`fastboot boot` 在 bootloader 和 fastbootd 都返回 `unknown command`；`fastboot oem`、`fastboot fetch` 也不可用。
4. **`fastboot set_active b` 不是只改一个“当前槽位”变量**：它同时改 GPT 的 A/B attributes、A/B 分区的 type GUID，并通过 bootcontrol HAL 改 UFS boot LUN（A→1，B→2）。恢复时必须把这些状态一起还原，否则即使你清掉 BCB，设备仍可能反复进入 EDL。
5. 本次最终恢复动作：用 EEA 原厂 `recovery_a.img` 覆盖 `recovery_b`；按 ABL `SetActiveSlot` 算法恢复 GPT（A active，type GUID 换回原厂方向，primary+backup 同步，重算 CRC）；`<setbootablestoragedrive value="1"/>` 把 boot LUN 设回 1；清 `misc` 的 BCB；复位。约 37 秒后进入 Android A 槽。
6. 这次失败换来了完整 EEA 原厂备份，包括之前公开渠道找不到的 **EEA 原厂 `boot_a/boot_b` 和 `recovery_a`**。后续 TWRP 应使用提取出的 EEA kernel/DTB 重做，不要再用 ROW 载荷的旧候选。

## 2. 事件前状态与约束

### 2.1 已经做过的工作

- 用 TWRP 12.1 源码和改造过的 `device/lenovo/Zelda` 树，基于 ROW `14.0.615` 的 kernel、DTB、recovery DTBO 构建了 96 MiB 的 TWRP 候选：

```text
output/twrp-Zelda-ROW615-experimental-NOT-BOOT-TESTED.img
100,663,296 bytes
SHA-256 80ed15440625d32c3555ec8aa16fbcbd6f4d3d76df6e1256af9d366726cf784e
```

- 候选内容：TWRP 3.7.1_12-0、arm64 recovery、v2 启动头、ROW615 内核/DTB/Recovery DTBO、空 `recovery.fstab`（只有注释，不声明挂载）。
- 实机：Android 11 user build，无 root/su；bootloader 已解锁；当前 A 槽。

### 2.2 当时已知的限制

| 途径 | 结果 |
| --- | --- |
| ADB `dd` 读 `/dev/block/by-name/boot_a` | `Permission denied`（普通 shell 无权限） |
| `fastboot fetch` | bootloader/fastbootd 都不支持；缺少 `max-fetch-size`，无法开始读取 |
| `fastboot boot <img>` | bootloader 和 fastbootd 都返回 `unknown command` |
| `fastboot oem` | 不支持 |
| 匹配的 EEA 固件包解包 | 公开渠道没有找到 `14.0.693_210630` 的 EEA 包 |

所以，在 TWRP 候选完成后，唯一能“从实机读分区”的候选路线就是：**写入 B 槽 Recovery 并尝试启动它**。A 槽原厂系统不动，预期可在失败时切回 A。问题在于当时还不知道**切到 B 后设备可能回不到 fastboot**。

## 3. 操作经过

### 3.1 先把 TWRP 写到 B 槽

```text
fastboot flash recovery_b output\twrp-Zelda-ROW615-experimental-NOT-BOOT-TESTED.img
```

实际输出（关键行）：

```text
Fetching super (offset=0, size=100000) FAILED (fetch:super:... remote: 'unknown command')
Failed to fetch first 1048576 bytes of super partition
Sending 'recovery_b' (98304 KB)    OKAY [ 0.266s]
Writing 'recovery_b'               OKAY [ 0.379s]
Finished. Total time: 0.654s
```

`Fetching super` 是 fastboot 客户端为了处理动态分区而做的探测，这台机器的 fastboot 不支持 `fetch`，对物理分区 `recovery_b` 的写入没有影响。

随后：

```text
fastboot set_active b
Setting current slot to 'b'        OKAY
getvar current-slot -> b
fastboot reboot recovery
Rebooting into recovery            OKAY
```

### 3.2 设备没有进入 TWRP，而是进入 9008

- 之后轮询 70 秒，既没有 ADB，也没有 fastboot。
- Windows PnP 出现 `Qualcomm HS-USB QDLoader 9008 (COM5)`。
- 设备屏幕没有可用于判断的画面信息；没有串口/串口日志。

此时到底发生了什么，只能根据之后的发现推断：

1. `recovery_b` 里的 TWRP 候选是用 **ROW615 的内核和 DTB** 打包的；实机后来证明 EEA 的 kernel 和 DTB 都与 ROW 不同；
2. 启动该 Recovery 失败后，设备落到了 Qualcomm EDL；
3. 更麻烦的是，这时 `set_active b` 已经改写了 GPT 的 A/B 状态和 UFS boot LUN，原厂 A 槽的“`fastboot set_active a` 回退”在设备进入 EDL 后不再可用。

### 3.3 第一次进入 EDL 时做了什么（以及为什么卡住）

刚看到 9008 时，做了如下探测：

```powershell
emmcdl.exe -p COM5 -info
```

输出成功，读到了：

```text
SerialNumber: 0xf5287f84
MSM_HW_ID: 0x001490e1
OEM_PK_HASH: 0x7c21593ca39e538b9a3147b15ff385e23e158fc3243beaae280f5d98e7fc8188
SBL SW Version: 0xb84b2bed
Status: 0 The operation completed successfully.
```

这是一个关键的误导点：看起来“工具能连上 9008”，但这次 `-info` 已经把该次启动的 Sahara HELLO 消耗掉了，而它没有下载 Firehose loader。随后：

```text
emmcdl -p COM5 -f prog_firehose_ddr.elf -MemoryName ufs -d boot_a -o boot_a.img
```

返回：

```text
Failed to write hello response back to device
Did not receive Sahara hello packet
!!!!!!!!!!!! WARNING: Flash programmer failed to load trying to continue !!!!!!!!!!!!
...
Status: 31 A device attached to the system is not functioning.
```

再尝试：

- 再次 `emmcdl -info` → `No response from device after switch mode command`；
- 固件包自带的 `QSaharaServer -p \\.\COM5 -s 13:prog_firehose_ddr.elf` → 进入 `SAHARA_WAIT_HELLO` 后读 0 字节超时；
- 用 `fh_loader` 直接读 → 等待约 1 分 46 秒后 `Could not read from '\\.\COM5'`；
- 用 .NET `SerialPort` 发 Sahara reset / reset-state-machine / HELLO_RSP → 全部无响应；
- 拔插 USB → 只让 COM 从 `COM5` 变成 `COM6`，设备内部状态没有重置，仍不回 HELLO。

当时把这些现象误判为“设备 EDL 卡死了”，实际上它是 **Sahara 状态机已经过了 HELLO 阶段，且当前会话里没有 host 在继续把 loader 送进去**。之后确认：**必须让设备重新进入一次 EDL（重新拿到 HELLO），并在同一个会话里把 Firehose 装进去。**

与此同时还犯了另一个错误：复位设备后，`misc` 的 BCB 仍然是 `boot-recovery`；bootloader 每次复位都会再尝试启动 `recovery_b`（当时的 TWRP 或后续的恢复尝试），失败后回到 EDL。所以在用户看来“长按电源没反应、还是 9008”，实际上设备一直在复位并回 EDL。

### 3.4 突破：一次成功的 Firehose 加载

后续把设备复位后得到了一次**新的 EDL 会话**（新枚举成 COM5），然后直接运行：

```powershell
emmcdl.exe -p COM5 -f D:\...\row615-tools\prog_firehose_ddr.elf `
  -MemoryName ufs -d boot_a `
  -o D:\...\edl-readback\output\boot_a.img
```

工具在输出 `Downloading flash programmer...` 后以 `-1073741676`（`0xC0000094`，整除零异常）崩溃，没有写出 `boot_a.img`。**但是设备此时已经被载入 Firehose 并保持在该模式中。**

随后改用 `fh_loader` 发送只读 `<read>` XML：

```xml
<read SECTOR_SIZE_IN_BYTES="4096" physical_partition_number="4"
      start_sector="55174" num_partition_sectors="16384" filename="boot_a.img" />
```

第一次读取 LUN4 GPT 头（0..33 扇区）就成功，取得了 `EFI PART` 和完整表项；接着读取 `boot_a`、`boot_b`、`dtbo`、`recovery_a`、`vbmeta`、`super` 等分区，全部成功。

**从此以后，读取分区不再需要再次握手**；Firehose 一直驻留在内存中，所有读取都通过 `fh_loader --noreset` 完成，直到显式复位。

### 3.5 备份内容与验证

在保持 Firehose 的情况下，按实际 GPT 读取并校验：

- `boot_a.img`、`boot_b.img`（64 MiB，两槽内容相同）
- `dtbo_a.img`、`dtbo_b.img`（24 MiB）
- `recovery_a.img`（EEA 原厂 Recovery，96 MiB）
- `recovery_b.after-twrp-flash.img`（当时 B 槽的 TWRP 镜像，96 MiB，SHA 与写入的候选一致）
- `vbmeta_a/b`、`vbmeta_system_a/b`
- `super.img`（6 GiB）
- `persist`、`modemst1/2`、`fsg`、`fsc`、`frp`
- `misc`、`devinfo`
- 各 LUN primary GPT 头/表项

校验重点：

- `boot_a` 和 `boot_b` 都是 EEA 原厂 `v2` 启动头，kernel 构建于 **2021-06-30**；
- `boot_a` 内核和 DTB 与 ROW615 不同，直接证明了为什么 ROW615 TWRP 不能在 EEA 上直接信任；
- `recovery_a` 的内核/DTB 与 `boot_a` 相同；
- `recovery_dtbo` 与 ROW615 的 Recovery DTBO 相同；
- 每个备份文件的 SHA-256 记录在 `SHA256SUMS`。

### 3.6 恢复设备：为什么不能只清 BCB

备份完成后，先做了两件事：

1. 生成 `misc_cleared_bcb.img`（只清开头 2048 字节的 BCB）并写回 `misc`；读回哈希 `e8ec860e…`。
2. 用 `fh_loader --reset` 复位。

结果：设备**仍然回到 EDL**。

随后又尝试：

- 恢复 `recovery_b ← recovery_a.img`（用 EEA 原厂 Recovery 替换 TWRP），并写入 `misc` BCB=`boot-fastboot`，期望进入原厂 fastbootd；
- 复位后仍回到 EDL（`boot-fastboot` 没有被 bootloader 采纳，或 B 槽仍无法走通）。
- 用 `<setbootablestoragedrive value="2"/>` 把 boot LUN 对齐 B（当时 GPT 是 B active）再复位，仍回到 EDL。

到这里才把问题拆开：

1. **A/B GPT 状态**：`set_active b` 修改了所有 `_a/_b` 分区的 active 标志、type GUID，以及 `boot_a/boot_b` 的 priority/retry；B 槽本身没有验证可启动，A 槽的系统在但已不是 active。
2. **UFS boot LUN**：A 对应 LUN1，B 对应 LUN2；两者必须与 GPT active slot 一致。
3. **BCB**：`misc` 的 `boot-recovery` 会让 bootloader 优先尝试 recovery；而 B 槽 Recovery 已不再原厂。
4. **Recovery B**：必须先换回原厂 `recovery_a.img`，再考虑任何恢复启动。

### 3.7 最终恢复步骤

1. **恢复 `recovery_b`** 为 EEA 原厂 `recovery_a.img`：
   - 写入 LUN0 sector 1606152，24576 扇区；
   - 读回 SHA `c698263f52b68bb6573a7868aa18e07955e206f4b46be1d9125d5667377a3eb7`，与 `recovery_a.img` 一致。
2. **恢复 GPT 为 A 槽状态**：
   - 读取 LUN0/1/2/4 的 primary 与 backup GPT；
   - 对同 LUN 的 `_a/_b` 分区对交换 type GUID，恢复原厂方向；
   - 按 ABL `SetActiveSlot` 规则：
     - `boot_a` = priority 3、active、retry 7；
     - `boot_b` = priority 2、inactive；
     - 其余 `_a` 置 active，`_b` 清 active；
   - 重算 entries CRC32 与 header CRC32，写回 primary+backup；
   - 读回验证 CRC、primary/backup 一致、type GUID 与原厂一致。
3. **`misc` 清 BCB**：保留 `0x8000` 6 字节元数据（此时 BCB 已全 0）。
4. **UFS boot LUN = 1**：

```xml
<setbootablestoragedrive value="1" />
```

5. **复位**（Firehose `<power value="reset"/>` / `fh_loader --reset`）。

结果：约 37 秒后 ADB 出现；随后：

```text
boot_completed=1
slot=_a
fingerprint=Lenovo/Zelda_eea/Zelda:11/RKQ1.210209.002/14.0.693_210630:user/release-keys
```

设备恢复正常，原厂 A 槽系统、`recovery_b` 为 EEA 原厂 Recovery（由 `recovery_a` 恢复）、BCB 已清、boot LUN=1、GPT A active。

## 4. 根因分析

### 4.1 为什么 TWRP 的 B 槽尝试失败

直接证据：

- 写入和切换命令均成功（`recovery_b` 读回 SHA 与 TWRP 候选 `80ed1544…` 一致）；
- `fastboot reboot recovery` 被接受，但设备最终枚举为 9008；
- EEA 实机的 kernel（2021-06-30）和 DTB 与 TWRP 使用的 ROW615 载荷（2021-06-01）不同。

因此最可能的原因是 **ROW615 内核/DTB 在 EEA 实机上启动失败**。由于没有屏幕日志/UART 日志，只能列为高度怀疑而非绝对证明。可以确定的是：之后使用 EEA 自己的 boot/recovery 备份恢复后，设备可以正常启动。

### 4.2 为什么一开始 EDL 也“读不了”

不是 EDL 不能读，而是：

- `emmcdl -info` 消耗了一次性的 Sahara HELLO；
- 没有在同一个会话中把 Firehose loader 下载进去；
- 后续工具都在等一个不会再来 HELLO，于是表现为超时/0 字节；
- 某些工具（旧版 `QSaharaServer`）在本次环境下也没能完成握手；
- 复位/拔插 USB 只让 COM 串口号变化，并未自动把会话恢复成可读状态。

后续成功的关键是：**重新获得一个干净的 Sahara 会话后，不先执行 `info`，而是直接用可用的工具把 `prog_firehose_ddr.elf` 送进内存**。虽然 `emmcdl` 在 host 侧崩溃，但 loader 已驻留；`fh_loader` 随即可以无限次（直到 reset）发送 Firehose 读写 XML。

### 4.3 为什么复位后总是回到 9008

复位后 bootloader 尝试启动 B 槽/Recovery（BCB 一度是 `boot-recovery`），而 B 槽路径没有成功；叠加 `set_active b` 留下的 GPT/type GUID/boot LUN 状态，设备回到 EDL。单纯清 BCB 或单纯设 boot LUN 2 都没有恢复出可启动路径。把 **GPT 恢复成 A active + boot LUN 1 + 原厂 recovery_b** 后，A 槽启动成功。

## 5. 换机/复用时的检查清单

### 5.1 在尝试给非 active 槽写 Recovery 之前

- [ ] 确认目标分区大小：本机 `recovery_b` 是 96 MiB；`boot_b` 只有 64 MiB，**96 MiB 的 TWRP 不能写 `boot_b`**。
- [ ] 确认已备份原 `recovery_a` 和 `recovery_b`（本次是在 `recovery_b` 被覆盖后才开始 EDL 备份，导致原 `recovery_b` 无法单独还原）。
- [ ] 确认 `fastboot boot` 是否支持（本机不支持）；不支持时，写 B 槽会是“唯一启动尝试途径”，失败后必须靠 EDL 回退。
- [ ] 确认有可用 EDL 入口：`adb reboot edl`、按键组合、或已知的失败进入路径；并准备 Firehose loader、COM 驱动、`fh_loader`。
- [ ] 记录备份、SHA-256 与厂机固件版本；确认 **不要写 ROW 固件到 EEA**。
- [ ] 知道 `fastboot set_active` 的副作用：GPT 属性、type GUID、UFS boot LUN。

### 5.2 进入 EDL 之后

- [ ] 确认 `VID_05C6&PID_9008` 和当前 COM 号；不要硬编码 COM。
- [ ] 不要在 loader 未加载前运行 `emmcdl -info` 或任何只读“探测”工具；那可能消耗唯一 HELLO。
- [ ] 如果已经误用 `-info`：复位到新的 9008 会话，再一次性载入 Firehose。
- [ ] 载入 Firehose 后先用 `fh_loader` 读一个 **1 扇区的已知分区**验证成功；不要直接写。
- [ ] 先读实际 GPT，再读/写数据；不要凭 ROW 包的 rawprogram 猜偏移。
- [ ] 读大分区（`super`）时确保工作目录、磁盘空间和超时足够；`fh_loader` 不会跟随 PowerShell 的当前目录变化，必须设进程 cwd。
- [ ] 所有 `fh_loader` 调用带 `--noreset`，直到读完/写完并验证完毕。

### 5.3 写入与恢复

- [ ] 每次写入前 `assert` 镜像长度 == 分区大小；重点小心 `misc` 这种 1 MiB 小分区的构造 bug。
- [ ] 写 GPT：先校验原 primary/backup CRC 和表项一致；修改后重算 CRC；同时更新 primary 与 backup；读回校验。
- [ ] 恢复 A 槽：同时处理 (1) GPT active 标志与 priority/retry；(2) type GUID；(3) UFS boot LUN；(4) `misc` BCB；(5) `recovery_b` 原厂镜像。
- [ ] 复位前完成读回校验；复位后先用 `adb devices` / `fastboot devices` 确认模式，不要立刻重复写入。
- [ ] 若复位后仍进入 EDL：不用慌，9008 仍在。重新检查 GPT/BCB/boot LUN 三者的目标槽位是否一致，而不是盲目写入。

## 6. 本次踩坑一览

| 坑 | 表现 | 教训 |
| --- | --- | --- |
| 用 `emmcdl -info` 做第一次探测 | 第一次成功，之后所有工具收不到 HELLO | EDL 的 HELLO 是一次性；先载入 Firehose，不要先 info |
| 把“设备不回 HELLO”当作砖 | 反复 QSahara/复位/拔插，浪费时间 | 9008 代表 Boot ROM 还活着；需要的是一个新的 EDL 会话 + 正确加载顺序 |
| 旧版 `QSaharaServer` 握手失败 | `SAHARA_WAIT_HELLO` 后读 0 字节 | 换用本机实测可加载的路径（`emmcdl -f`），再用 `fh_loader` |
| `emmcdl` host 崩溃 | 退出码 `-1073741676`（`0xC0000094`） | 崩溃不等于 loader 没加载；用 `fh_loader` 小读取验证 |
| `fh_loader` 的 `SUCCESS` 日志含 `Failed to read XML command 0` | 看起来像错误 | 写操作必须独立读回；本次写 `recovery_b`/GPT 实际成功 |
| `fh_loader` 输出文件落错位置 | `super.img` 出现在工作区根目录 | 显式设置进程 cwd 和 `--search_path`（尾部带反斜杠） |
| 1 字节长度错误构造 `misc` | `misc_boot_fastboot.img` 变成 1,048,577 字节 | 用 `assert len == 1048576`；写后读回对比 |
| 只清 BCB 就期待恢复 | 清 BCB 后仍回 EDL | 还要恢复 GPT A/B 状态、type GUID、boot LUN、原厂 recovery_b |
| 只设 boot LUN 2 就期待恢复 | 仍回 EDL | B 槽不是已验证的可启动目标；最终回到 A |
| `fastboot set_active b` 的副作用 | 复位后无法正常 boot | A/B 状态、type GUID、boot LUN 联动；恢复要一起处理 |
| 没有提前备份 `recovery_b` | TWRP 覆盖后无法还原原始 B 槽 | 写之前先备份或确认有同版本原厂镜像；本次用 `recovery_a` 恢复 |
| 断开/长按电源判断状态 | 屏幕可能无显示，设备实际已复位并回 EDL | 以 Windows PnP/COM 枚举和设备日志为准 |

## 7. 常用命令速查

> 下面的 `COM5` 仅为本次示例；以实际 PnP 枚举为准。

```powershell
# 1) 查看 EDL 设备与 COM
Get-PnpDevice -PresentOnly | Where-Object InstanceId -match 'VID_05C6&PID_9008'

# 2) 一次性加载 Firehose（host 可能随后崩溃，但 loader 已在设备内存）
.\apps\emmcdl.exe -p COM5 -f .\prog_firehose_ddr.elf `
  -MemoryName ufs -d boot_a -o .\probe.img

# 3) 用 fh_loader 只读（示例：读 GPT LUN4 头）
.\apps\fh_loader.exe --port=\\.\COM5 --noprompt --zlpawarehost=0 `
  --memoryname=ufs --loglevel=1 --noreset `
  --sendxml=read_gpt_lun4.xml `
  --search_path=D:\Code\Android\L70121-Zelda\edl-readback\gpt-fix\

# 4) 写回前校验镜像与目标扇区（示意；必须替换成实际计算后的文件）
.\apps\fh_loader.exe --port=\\.\COM5 --noprompt --zlpawarehost=0 `
  --memoryname=ufs --loglevel=1 --noreset `
  --sendxml=write_gpt_fix.xml --search_path=...\

# 5) 设 UFS boot LUN=1（A）
# XML: <data><setbootablestoragedrive value="1" /></data>

# 6) 复位
.\apps\fh_loader.exe --port=\\.\COM5 --noprompt --zlpawarehost=0 `
  --memoryname=ufs --loglevel=0 --reset

# 7) 验收
adb devices -l
adb -s 8S007203H004ZN6011C008L shell `
  "getprop sys.boot_completed; getprop ro.boot.slot_suffix; getprop ro.build.fingerprint"
```

## 8. 关键产物与证据

- 只读分区提取方法：[edl-partition-read.md](./edl-partition-read.md)
- 分区/槽位恢复方法与 GPT 细节：[edl-partition-restore.md](./edl-partition-restore.md)
- 备份说明与 30 项 SHA-256：[stock-partition-backup/14.0.693_210630/edl/README.md](../stock-partition-backup/14.0.693_210630/edl/README.md)、[SHA256SUMS](../stock-partition-backup/14.0.693_210630/edl/SHA256SUMS)
- TWRP 候选与失败结论：[zelda-twrp/README.md](../zelda-twrp/README.md)
- EEA 载荷重建输入：[zelda-twrp/eea-inputs/PROVENANCE.txt](../zelda-twrp/eea-inputs/PROVENANCE.txt)
- `fastboot boot`/OEM 探测记录：[boot-command-probe.txt](../stock-partition-backup/14.0.693_210630/fastboot/boot-command-probe.txt)
- GPT 修改与读回验证工作区：`edl-readback/gpt-fix/`
- 参考：`qdl.js`（ABL GPT slot 与 boot LUN 同步）<https://github.com/commaai/qdl.js>；`qdl.js` PR #129 <https://github.com/commaai/qdl.js/pull/129>；`bkerler/edl` <https://github.com/bkerler/edl>；LineageOS QCOM bootctrl <https://github.com/LineageOS/android_hardware_qcom_bootctrl>

## 9. 一句话留给下一次

**看到 9008 先别急着反复刷/复位：先确认是否有一个干净的 Sahara 会话，把 Firehose 正确加载进去，先只读读 GPT 和关键分区；任何写操作（尤其是 GPT、misc、recovery 槽位）之前先备份，并把 GPT 的 A/B 属性、type GUID、UFS boot LUN、BCB 当作一组状态一起考虑。**
