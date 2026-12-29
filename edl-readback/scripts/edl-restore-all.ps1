<#
.SYNOPSIS
    Restore partitions from a verified EDL backup produced by edl-backup-all.ps1.

.DESCRIPTION
    Safety behavior:
      - Without -Execute the script only validates the backup and prints the restore plan.
      - Every selected image and GPT chunk is verified against manifest.json (size + SHA-256).
      - With -Execute and without -RestoreGpt, the current device GPT layout is compared
        against the manifest before any write. A mismatch aborts the restore.
      - Every written partition is read back and SHA-256 verified by default.
      - The device is NOT reset unless -Reset is passed.

    The device must be in a FRESH 9008 session (unless -FirehoseLoaded is given) because
    the script uploads the Firehose loader through emmcdl.

    -RestoreGpt writes the saved primary and backup GPT chunks (for every LUN) before the
    partitions. Use it only when you really intend to restore the partition table too.
    Partition writes always use the LUN/sector coordinates stored in manifest.json.

.EXAMPLE
    .\edl-restore-all.ps1 -BackupDir D:\backups\zelda-2026-12-29
.EXAMPLE
    .\edl-restore-all.ps1 -BackupDir D:\backups\zelda-2026-12-29 -Execute -Skip misc
.EXAMPLE
    .\edl-restore-all.ps1 -BackupDir D:\backups\zelda-2026-12-29 -Execute -RestoreGpt -Reset
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$BackupDir,
    [switch]$Execute,
    [switch]$RestoreGpt,
    [switch]$Reset,
    [string[]]$Skip = @(),
    [switch]$SkipLocalVerify,
    [switch]$SkipReadbackVerify,
    [string]$Port,
    [string]$ToolsDir,
    [string]$Loader,
    [int]$MaxLun = 5,
    [switch]$FirehoseLoaded
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'edl-common.ps1')

function Resolve-BackupPath {
    param([string]$RelativePath)
    if (-not $RelativePath -or $RelativePath -match '^(/|\\|[A-Za-z]:)') {
        throw "Invalid relative path in manifest: $RelativePath"
    }
    $rootFull = [IO.Path]::GetFullPath($BackupDir).TrimEnd('\') + '\'
    $full = [IO.Path]::GetFullPath((Join-Path $BackupDir ($RelativePath -replace '/', '\')))
    if (-not $full.StartsWith($rootFull, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Manifest path escapes BackupDir: $RelativePath"
    }
    return $full
}

function Test-BackupRecord {
    param($Record, [string]$Kind, [switch]$SkipHash)
    $full = Resolve-BackupPath -RelativePath $Record.file
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) {
        throw "$Kind file missing: $full"
    }
    $len = (Get-Item -LiteralPath $full).Length
    if ($len -ne [long]$Record.size_bytes) {
        throw "$Kind size mismatch: $($Record.file) expected $($Record.size_bytes), actual $len"
    }
    if (-not $SkipHash) {
        $actual = Get-EdlFileSha256 -Path $full
        $expected = ([string]$Record.sha256).ToLowerInvariant()
        if ($actual -ne $expected) {
            throw "$Kind SHA-256 mismatch: $($Record.file) expected $expected, actual $actual"
        }
    }
    return $full
}

function Test-ManifestMatchesCopiedGpt {
    param($Manifest)
    $gptRecords = @($Manifest.gpt)
    $partMap = @{}
    foreach ($p in @($Manifest.partitions)) {
        $key = "{0}|{1}" -f ([int]$p.lun), $p.name
        $partMap[$key] = $p
    }
    $checked = @{}
    foreach ($g in $gptRecords) {
        $pfile = Resolve-BackupPath -RelativePath $g.primary.file
        $bytes = [IO.File]::ReadAllBytes($pfile)
        $hdr = $null
        for ($off = 0; ($off + 92) -le $bytes.Length; $off += 4096) {
            if ([Text.Encoding]::ASCII.GetString($bytes, $off, 8) -eq 'EFI PART') {
                $hdr = Read-GptHeaderFromBuffer -Bytes $bytes -HeaderOffset $off
                break
            }
        }
        if (-not $hdr) { throw "Primary GPT chunk has no EFI PART header: $($g.primary.file)" }
        $parts = @(Get-PartitionsFromGpt -Bytes $bytes -BaseSector ([long]$g.primary.start_sector) `
                -EntryLba ([long]$hdr.EntryLba) -NumEntries ([int]$hdr.NumEntries) `
                -EntrySize ([int]$hdr.EntrySize) -Lun ([int]$g.lun))
        foreach ($gp in $parts) {
            $key = "{0}|{1}" -f ([int]$g.lun), $gp.Name
            if ($partMap.ContainsKey($key)) {
                $rec = $partMap[$key]
                if ([long]$rec.start_sector -ne [long]$gp.FirstLba -or
                    [long]$rec.num_sectors -ne [long]$gp.NumSectors -or
                    [long]$rec.size_bytes -ne [long]$gp.SizeBytes) {
                    throw "Manifest partition $key does not match the copied GPT."
                }
                $checked[$key] = $true
            }
        }
    }
    foreach ($key in $partMap.Keys) {
        if (-not $checked.ContainsKey($key)) {
            throw "Manifest partition $key is absent from the copied GPT."
        }
    }
}

function Write-ProgramXmlAndRun {
    param(
        [string]$ToolsDir,
        [string]$Port,
        [string]$ImageFullPath,
        [long]$Lun,
        [long]$StartSector,
        [long]$Sectors,
        [string]$LogDir,
        [string]$LogPrefix,
        [int]$TimeoutSeconds
    )
    $dir = Split-Path -Parent $ImageFullPath
    $leaf = Split-Path -Leaf $ImageFullPath
    $xmlName = '__program_' + [guid]::NewGuid().ToString('N') + '.xml'
    $xmlPath = Join-Path $dir $xmlName
    $kb = [long]$Sectors * 4
    $xml = @"
<?xml version="1.0" ?>
<data>
  <program SECTOR_SIZE_IN_BYTES="4096" file_sector_offset="0" filename="$leaf" label="restore" num_partition_sectors="$Sectors" partofsingleimage="false" physical_partition_number="$Lun" readbackverify="false" size_in_KB="$kb" sparse="false" start_sector="$StartSector" />
</data>
"@
    Set-Content -LiteralPath $xmlPath -Value $xml -Encoding ASCII
    $ok = $false
    try {
        $res = Invoke-FhLoaderXml -ToolsDir $ToolsDir -Port $Port -WorkingDir $dir -XmlName $xmlName `
            -LogDir $LogDir -LogPrefix $LogPrefix -TimeoutSeconds $TimeoutSeconds
        $ok = $true
        return $res
    }
    finally {
        Remove-Item -LiteralPath $xmlPath -Force -ErrorAction SilentlyContinue
        if ($ok) {
            Remove-Item -LiteralPath (Join-Path $dir 'port_trace.txt') -Force -ErrorAction SilentlyContinue
        }
    }
}

function Test-FhLoaderSuccessLog {
    param($ProcessResult, [string]$Context)
    $text = ''
    if (Test-Path -LiteralPath $ProcessResult.StdOutPath) {
        $text = Get-Content -LiteralPath $ProcessResult.StdOutPath -Raw -ErrorAction SilentlyContinue
    }
    if (-not $text -or $text -notmatch 'All Finished Successfully') {
        throw "$Context did not report 'All Finished Successfully'. See $($ProcessResult.StdOutPath)"
    }
}

try {
    $BackupDir = [IO.Path]::GetFullPath($BackupDir)
    $manifestPath = Join-Path $BackupDir 'manifest.json'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        throw "manifest.json not found in $BackupDir"
    }
    $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ([int]$manifest.format_version -ne 1) { throw "Unsupported manifest format_version: $($manifest.format_version)" }
    if ($manifest.complete -ne $true) { throw 'Backup manifest is marked complete=false (interrupted backup).' }

    $gptRecords = @($manifest.gpt)
    $allPartitions = @($manifest.partitions)
    if ($RestoreGpt -and $gptRecords.Count -eq 0) { throw '-RestoreGpt requested but manifest has no GPT chunks.' }

    $selected = @()
    foreach ($p in $allPartitions) {
        $isSkipped = $false
        foreach ($pat in @($Skip)) {
            if ($p.name -like $pat) { $isSkipped = $true; break }
        }
        if ($isSkipped) {
            Write-Host ("Skip partition: LUN{0} {1}" -f ([int]$p.lun), $p.name)
        }
        else {
            $selected += $p
        }
    }
    if ($selected.Count -eq 0 -and -not $RestoreGpt) { throw 'No partition selected to restore.' }

    Write-Host ("Backup: {0}" -f $BackupDir)
    if ($manifest.PSObject.Properties.Name -contains 'label' -and $manifest.label) {
        Write-Host ("Label:  {0}" -f $manifest.label)
    }
    Write-Host ("Mode:   partitions={0}, restore_gpt={1}, execute={2}, reset={3}" -f `
            $selected.Count, [bool]$RestoreGpt, [bool]$Execute, [bool]$Reset)

    Write-Host 'Verifying local backup files ...'
    $verifiedBytes = [long]0
    foreach ($g in $gptRecords) {
        $null = Test-BackupRecord -Record $g.primary -Kind ("GPT primary LUN{0}" -f $g.lun) -SkipHash:$SkipLocalVerify
        $null = Test-BackupRecord -Record $g.backup -Kind ("GPT backup LUN{0}" -f $g.lun) -SkipHash:$SkipLocalVerify
        $verifiedBytes += [long]$g.primary.size_bytes + [long]$g.backup.size_bytes
    }
    foreach ($p in $selected) {
        $null = Test-BackupRecord -Record $p -Kind ("Partition LUN{0} {1}" -f $p.lun, $p.name) -SkipHash:$SkipLocalVerify
        $verifiedBytes += [long]$p.size_bytes
    }
    if ($gptRecords.Count -gt 0) {
        Test-ManifestMatchesCopiedGpt -Manifest $manifest
    }
    $selectedBytes = [long]0
    foreach ($p in $selected) { $selectedBytes += [long]$p.size_bytes }
    Write-Host ("Verified {0} files, {1} (selected partitions: {2})" -f `
            ($gptRecords.Count * 2 + $selected.Count), (Format-Bytes $verifiedBytes), (Format-Bytes $selectedBytes))

    if ($selected | Where-Object { $_.name -eq 'misc' }) {
        Write-Host 'WARNING: misc is selected. If the backup misc contains a recovery BCB, the device may boot into recovery after reset.'
    }

    if (-not $Execute) {
        Write-Host ''
        Write-Host 'DRY RUN only. No device was accessed.'
        Write-Host 'The following writes would be performed with -Execute:'
        if ($RestoreGpt) {
            foreach ($g in $gptRecords) {
                Write-Host ("  GPT  LUN{0} primary sectors {1}+{2}, backup sectors {3}+{4}" -f `
                        $g.lun, $g.primary.start_sector, $g.primary.sectors, $g.backup.start_sector, $g.backup.sectors)
            }
        }
        foreach ($p in $selected) {
            Write-Host ("  PART LUN{0} {1} sectors {2}+{3}  {4}" -f `
                    $p.lun, $p.name, $p.start_sector, $p.num_sectors, (Format-Bytes ([long]$p.size_bytes)))
        }
        Write-Host 'Re-run with -Execute to restore.'
        exit 0
    }

    if (-not $ToolsDir) {
        $ToolsDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'row615-tools'
    }
    if (-not $Loader) {
        $Loader = Join-Path $ToolsDir 'prog_firehose_ddr.elf'
    }
    $ToolsDir = [IO.Path]::GetFullPath($ToolsDir)
    $Loader = [IO.Path]::GetFullPath($Loader)
    foreach ($required in @(
            (Join-Path $ToolsDir 'apps\fh_loader.exe'),
            (Join-Path $ToolsDir 'apps\emmcdl.exe'),
            $Loader
        )) {
        if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
            throw "Required file missing: $required"
        }
    }

    if (-not $SkipReadbackVerify) {
        $maxPart = [long]0
        foreach ($p in $selected) {
            if ([long]$p.size_bytes -gt $maxPart) { $maxPart = [long]$p.size_bytes }
        }
        $freeBytes = Get-FreeBytes -Path $BackupDir
        $need = $maxPart + 134217728
        if ($freeBytes -lt $need) {
            $message = ("Not enough free space for readback verification: need {0}, free {1}. " +
                "Use -SkipReadbackVerify to skip readback (not recommended).") -f (Format-Bytes $need), (Format-Bytes $freeBytes)
            throw $message
        }
    }

    $port = Get-EdlPort -Port $Port
    $logDir = Join-Path $BackupDir ('restore-logs\' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
    New-Item -ItemType Directory -Force -Path $logDir | Out-Null
    Write-Host "EDL port: $port"
    Write-Host "Logs:     $logDir"
    Initialize-Firehose -ToolsDir $ToolsDir -Port $port -LoaderPath $Loader -LogDir $logDir -FirehoseLoaded:$FirehoseLoaded

    $tempRoot = Join-Path ([IO.Path]::GetTempPath()) ('edl-restore-' + [guid]::NewGuid().ToString('N'))
    $verifyRoot = Join-Path $BackupDir ('.restore-verify-' + [guid]::NewGuid().ToString('N'))
    try {
        if (-not $RestoreGpt) {
            New-Item -ItemType Directory -Force -Path $tempRoot | Out-Null
            Write-Host 'Reading current device GPT for layout verification ...'
            $current = @(Get-DeviceGptState -ToolsDir $ToolsDir -Port $port -GptDir $tempRoot `
                    -LogDir $logDir -MaxLun $MaxLun)
            $cmap = @{}
            foreach ($ls in $current) {
                foreach ($cp in @($ls.Partitions)) {
                    $cmap[("{0}|{1}" -f ([int]$ls.Lun), $cp.Name)] = $cp
                }
            }
            $mismatches = @()
            foreach ($p in $selected) {
                $key = "{0}|{1}" -f ([int]$p.lun), $p.name
                if (-not $cmap.ContainsKey($key)) {
                    $mismatches += "$key missing on device"
                    continue
                }
                $cp = $cmap[$key]
                if ([long]$cp.FirstLba -ne [long]$p.start_sector -or
                    [long]$cp.NumSectors -ne [long]$p.num_sectors) {
                    $mismatches += ("$key layout mismatch (device start={0} sectors={1}; manifest start={2} sectors={3})" -f `
                            $cp.FirstLba, $cp.NumSectors, $p.start_sector, $p.num_sectors)
                }
            }
            if ($mismatches.Count -gt 0) {
                throw ("Target GPT does not match this backup:`n  " + ($mismatches -join "`n  ") +
                    "`nAborting before any write. Use -RestoreGpt only if you intend to restore GPT as well.")
            }
            Write-Host 'Current device GPT matches the backup for all selected partitions.'
        }
        else {
            Write-Host 'Restoring GPT chunks first (primary and backup for every LUN in manifest) ...'
            $gi = 0
            foreach ($g in $gptRecords) {
                foreach ($channel in @('primary', 'backup')) {
                    $chunk = if ($channel -eq 'primary') { $g.primary } else { $g.backup }
                    $gi++
                    $full = Resolve-BackupPath -RelativePath $chunk.file
                    Write-Host ("  [{0}] LUN{1} GPT {2}: sectors {3}+{4}" -f $gi, ([int]$g.lun), $channel, $chunk.start_sector, $chunk.sectors)
                    $res = Write-ProgramXmlAndRun -ToolsDir $ToolsDir -Port $port -ImageFullPath $full `
                        -Lun ([long]$g.lun) -StartSector ([long]$chunk.start_sector) -Sectors ([long]$chunk.sectors) `
                        -LogDir $logDir -LogPrefix ("gpt-lun{0}-{1}" -f $g.lun, $channel) -TimeoutSeconds 60
                    if (-not $SkipReadbackVerify) {
                        if (-not (Test-Path -LiteralPath $verifyRoot)) { New-Item -ItemType Directory -Force -Path $verifyRoot | Out-Null }
                        $tmp = Join-Path $verifyRoot ("gpt-verify-{0}.bin" -f [guid]::NewGuid().ToString('N'))
                        try {
                            Read-DeviceRange -ToolsDir $ToolsDir -Port $port -Lun ([int]$g.lun) `
                                -StartSector ([long]$chunk.start_sector) -Sectors ([long]$chunk.sectors) `
                                -OutputPath $tmp -LogDir $logDir -LogPrefix ("verify-gpt-lun{0}-{1}" -f $g.lun, $channel) -TimeoutSeconds 60
                            $actual = Get-EdlFileSha256 -Path $tmp
                            if ($actual -ne ([string]$chunk.sha256).ToLowerInvariant()) {
                                throw "GPT readback SHA-256 mismatch: LUN$($g.lun) $channel expected $($chunk.sha256), actual $actual"
                            }
                        }
                        finally {
                            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
                        }
                    }
                    else {
                        Test-FhLoaderSuccessLog -ProcessResult $res -Context ("GPT write LUN$($g.lun) $channel")
                    }
                }
            }
            Write-Host 'GPT restore complete and verified.'
        }

        $index = 0
        foreach ($p in $selected) {
            $index++
            $full = Resolve-BackupPath -RelativePath $p.file
            $sec = [long]$p.num_sectors
            $kb = $sec * 4
            $timeout = [int][Math]::Max(120.0, [Math]::Ceiling(([double]$p.size_bytes / 5242880.0)) + 120.0)
            $safe = ConvertTo-SafeFileName -Name $p.name
            Write-Host ("[{0}/{1}] LUN{2} {3}  {4}  sectors {5}+{6}" -f $index, $selected.Count, `
                    ([int]$p.lun), $p.name, (Format-Bytes ([long]$p.size_bytes)), $p.start_sector, $p.num_sectors)
            $res = Write-ProgramXmlAndRun -ToolsDir $ToolsDir -Port $port -ImageFullPath $full `
                -Lun ([long]$p.lun) -StartSector ([long]$p.start_sector) -Sectors $sec `
                -LogDir $logDir -LogPrefix ("write-lun{0}-{1}" -f $p.lun, $safe) -TimeoutSeconds $timeout

            if (-not $SkipReadbackVerify) {
                if (-not (Test-Path -LiteralPath $verifyRoot)) { New-Item -ItemType Directory -Force -Path $verifyRoot | Out-Null }
                $tmp = Join-Path $verifyRoot ("verify-lun{0}-{1}.bin" -f $p.lun, [guid]::NewGuid().ToString('N'))
                try {
                    $vtimeout = [int][Math]::Max(120.0, [Math]::Ceiling(([double]$p.size_bytes / 5242880.0)) + 120.0)
                    Read-DeviceRange -ToolsDir $ToolsDir -Port $port -Lun ([int]$p.lun) `
                        -StartSector ([long]$p.start_sector) -Sectors $sec `
                        -OutputPath $tmp -LogDir $logDir -LogPrefix ("verify-lun{0}-{1}" -f $p.lun, $safe) -TimeoutSeconds $vtimeout
                    $actual = Get-EdlFileSha256 -Path $tmp
                    if ($actual -ne ([string]$p.sha256).ToLowerInvariant()) {
                        throw "Readback SHA-256 mismatch for LUN$($p.lun) $($p.name): expected $($p.sha256), actual $actual"
                    }
                    Write-Host ("      write + readback OK  sha256={0}" -f $actual)
                }
                finally {
                    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
                }
            }
            else {
                Test-FhLoaderSuccessLog -ProcessResult $res -Context ("Partition write LUN$($p.lun) $($p.name)")
                Write-Host '      write reported success (readback verification skipped)'
            }
        }
    }
    finally {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $verifyRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    Write-Host ''
    Write-Host ("Restore complete: {0} partitions{1} restored and verified." -f $selected.Count, $(if ($RestoreGpt) { ' + GPT' } else { '' }))
    if ($Reset) {
        Write-Host 'Resetting device ...'
        $null = Invoke-FhLoaderReset -ToolsDir $ToolsDir -Port $port -LogDir $logDir -LogPrefix 'final-reset'
        Write-Host 'Reset command sent.'
    }
    else {
        Write-Host 'Device remains in Firehose/EDL. Use -Reset when you are ready to reboot.'
    }
    exit 0
}
catch {
    Write-Host ("ERROR: " + $_.Exception.Message) -ForegroundColor Red
    Write-Host 'Restore did not complete. The device was not reset by this script.'
    exit 1
}
