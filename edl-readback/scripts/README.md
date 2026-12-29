# EDL 全分区备份/还原脚本

适用于 Lenovo L70121（Zelda_eea，A/B UFS，4 KiB 扇区）的 PowerShell 脚本，基于本次实测验证过的 ROW `14.0.615` 包内 EDL 工具：

| 文件 | 作用 |
| --- | --- |
| `edl-common.ps1` | 共用函数：EDL 端口探测、Firehose 初始化、范围读取、GPT 解析、SHA-256 等 |
| `edl-backup-all.ps1` | 读取 GPT（各 LUN primary + backup）与所有分区，生成 `manifest.json`、`SHA256SUMS` |
| `edl-restore-all.ps1` | 校验备份、按清单写回分区；可选恢复 GPT；默认读回校验、默认不写设备、不自动重启 |

## 前置条件

- Windows + Windows PowerShell 5.1 或 PowerShell 7。
- 工具目录默认 `..\row615-tools`（含 `apps\fh_loader.exe`、`apps\emmcdl.exe`、`prog_firehose_ddr.elf`）；可用 `-ToolsDir`、`-Loader` 覆盖。
- 设备处于**全新的 9008/EDL 会话**（不是已经执行过 `emmcdl -info` 的旧会话）。脚本默认会用 `emmcdl` 把 Firehose loader 上传到内存；若你已经手动加载好 Firehose 且未复位，可加 `-FirehoseLoaded`。
- 不要把 ROW 包里的 `rawprogram*.xml` 直接写 EEA 机器；脚本只写本备份清单中的镜像。

> 脚本会把 `emmcdl -p <COM> -f prog_firehose_ddr.elf -MemoryName ufs -d boot_a -o <probe>` 作为加载步骤。该工具在本机加载完 loader 后可能在 host 侧崩溃（`0xC0000094`），但 Firehose 已经驻留；脚本随后用 `fh_loader` 做验证读取。若你的环境里 `emmcdl` 没有加载成功，脚本会报错并提示重新进入新的 9008 会话。

## 备份：`edl-backup-all.ps1`

```powershell
cd D:\Code\Android\L70121-Zelda\edl-readback\scripts

# 默认：80 个分区，约 7.0 GiB；跳过 userdata(≈42.8 GiB) 与 rawdump(≈6.2 GiB)
.\edl-backup-all.ps1 -OutDir D:\Code\Android\L70121-Zelda\backups\zelda-full

# 真正读取全部 82 个分区（约 56.1 GiB，耗时较长）
.\edl-backup-all.ps1 -OutDir D:\Code\Android\L70121-Zelda\backups\zelda-everything -IncludeAll

# 指定端口/跳过项/备份后复位
.\edl-backup-all.ps1 -OutDir D:\backups\zelda -Port COM5 -Skip userdata,rawdump,metadata
.\edl-backup-all.ps1 -OutDir D:\backups\zelda -Reset
```

行为：

- 读取 LUN `0..MaxLun`（默认 `MaxLun=5`）的 primary GPT（34 扇区）与 backup GPT（按 GPT 头里的 `backup_lba`/`entries_lba` 定位，不假设固定偏移）。
- 解析每个分区的 LUN、名称、起始扇区、扇区数、字节数、type GUID、unique GUID、attributes。
- 逐个分区只读（Firehose `<read>`），严格校验文件大小并计算 SHA-256；每个分区完成后更新 `manifest.json`。
- 全部完成后把 `complete` 置为 `true`，生成 `SHA256SUMS`。中途失败会留下 `complete=false` 的清单，还原脚本拒绝使用。
- 默认跳过 `userdata`、`rawdump`（可用 `-Skip` 改；`-IncludeAll` 或 `-Skip @()` 读全部）。
- 默认**不复位**设备（Firehose 会话保留）；需要自动复位可加 `-Reset`。
- 输出目录非空时需要 `-Force`。
- 其他参数：`-Port`、`-ToolsDir`、`-Loader`、`-MaxLun`、`-Label`、`-FirehoseLoaded`。

输出结构：

```text
<OutDir>/
  manifest.json
  SHA256SUMS
  gpt/lun0_primary.bin ... lun5_backup.bin
  partitions/lun0/<name>.img ...
  partitions/lun4/boot_a.img ...
  logs/...
```

`manifest.json` 中每个分区记录 `lun / name / file / start_sector / num_sectors / size_bytes / sha256`，GPT 记录包含 primary/backup 文件与位置；`skipped` 记录未备份的分区名。还原脚本完全依据该清单工作。

## 还原：`edl-restore-all.ps1`

默认是**只校验、不写设备**的试运行模式：

```powershell
# 1) 校验本地备份并打印计划（不访问设备）
.\edl-restore-all.ps1 -BackupDir D:\Code\Android\L70121-Zelda\backups\zelda-full

# 2) 真正写入全部备份分区（先保持设备在新鲜 9008）
.\edl-restore-all.ps1 -BackupDir D:\backups\zelda-full -Execute

# 3) 同时恢复分区表（GPT primary+backup）并复位
.\edl-restore-all.ps1 -BackupDir D:\backups\zelda-full -Execute -RestoreGpt -Reset

# 4) 只恢复部分分区（例：跳过 misc）
.\edl-restore-all.ps1 -BackupDir D:\backups\zelda-full -Execute -Skip misc
```

安全行为：

- **必须显式 `-Execute` 才会写设备**；否则只做校验并打印计划。
- 要求 `manifest.json` 的 `complete=true`、`format_version=1`。
- 校验每个 GPT chunk 与所选分区镜像的**文件长度和 SHA-256**；并验证清单中的分区与备份 GPT 中的 LUN/start/sector 一致。
- `-Execute` 且未加 `-RestoreGpt` 时，先读取当前机器 GPT，核对所有所选分区的 LUN/start/sector 完全一致；不一致立即中止，不写任何分区。
- 默认每个写入后的分区都会**读回并比对 SHA-256**；GPT chunk 同样读回校验。需要足够临时空间（默认在 `BackupDir\.restore-verify-*` 下创建临时文件，完成后删除）。加 `-SkipReadbackVerify` 可跳过，但只检查 `fh_loader` 日志中的成功标记，不推荐。
- 只有 `-Reset` 才会在全部成功后复位设备；否则设备停留在 EDL/Firehose。
- `misc` 默认按备份原样写回。如果备份里的 `misc` 带 `boot-recovery`/`boot-fastboot` BCB，复位后可能再次进入 Recovery；不想恢复它可加 `-Skip misc`。
- `-RestoreGpt` 会先写 GPT primary/backup，再写各分区；只应在确实要把分区表也恢复成备份状态时使用，且不要跨机型/跨布局使用。
- `-Skip` 支持名称通配符；`-MaxLun` 默认 5（当前设备 LUN0–5）；`-Port`、`-ToolsDir`、`-Loader`、`-FirehoseLoaded` 同备份脚本。

## 已知边界与测试状态

- 面向本机 UFS、4 KiB 扇区和当前 GPT 布局；其他设备需自行核对 LUN/扇区/GPT 解析。
- 交付前已做：PowerShell 语法解析、共用函数对已保存 GPT 的离线解析测试、对合成备份的 `edl-restore-all.ps1` 试运行测试（文件 SHA 校验、GPT/清单一致性、计划输出）。
- 为避免再次把已恢复的实机切进 EDL，**没有**再次对实机端到端运行这两个脚本；脚本里的 EDL 命令、`fh_loader` XML 与 GPT/槽位处理均沿用本次实际验证过的步骤。
- 备份/还原的逻辑说明见 [docs/edl-partition-read.md](../../docs/edl-partition-read.md)、[docs/edl-partition-restore.md](../../docs/edl-partition-restore.md)、[docs/edl-brick-recovery.md](../../docs/edl-brick-recovery.md)。
