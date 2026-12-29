<#
.SYNOPSIS
    Read all GPT partitions from a fresh Qualcomm EDL (9008) session into a verified backup.

.DESCRIPTION
    Designed for Lenovo L70121 (Zelda_eea). Uses the ROW 14.0.615 vendor EDL tools:
      emmcdl.exe      -> uploads prog_firehose_ddr.elf into a fresh EDL session
      fh_loader.exe   -> Firehose XML <read> operations (no reset between reads)
    The device must be in a FRESH 9008 session (not an already-consumed EDL session).
    The script reads and saves the GPT of every LUN 0..MaxLun and every partition image,
    then writes manifest.json and SHA256SUMS.

    By default userdata and rawdump are skipped because they are ~49 GiB of the ~56 GiB
    total. Use -IncludeAll (or -Skip @()) to include every partition.

.EXAMPLE
    .\edl-backup-all.ps1 -OutDir D:\backups\zelda-2026-12-29
.EXAMPLE
    .\edl-backup-all.ps1 -OutDir D:\backups\zelda-full -IncludeAll -Port COM5
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$OutDir,
    [string]$Port,
    [string]$ToolsDir,
    [string]$Loader,
    [int]$MaxLun = 5,
    [string[]]$Skip = @('userdata', 'rawdump'),
    [switch]$IncludeAll,
    [switch]$Force,
    [switch]$FirehoseLoaded,
    [switch]$Reset,
    [string]$Label = ''
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'edl-common.ps1')

function Get-RelativeBackupPath {
    param([string]$Root, [string]$FullPath)
    $rootFull = [IO.Path]::GetFullPath($Root).TrimEnd('\') + '\'
    $full = [IO.Path]::GetFullPath($FullPath)
    if (-not $full.StartsWith($rootFull, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Path is outside the backup directory: $FullPath"
    }
    return $full.Substring($rootFull.Length).Replace('\', '/')
}

function Write-ManifestFile {
    param([hashtable]$Manifest, [string]$Path)
    $json = $Manifest | ConvertTo-Json -Depth 10
    $tmp = $Path + '.tmp'
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($tmp, $json, $utf8NoBom)
    Move-Item -LiteralPath $tmp -Destination $Path -Force
}

try {
    if (-not $ToolsDir) {
        $ToolsDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'row615-tools'
    }
    if (-not $Loader) {
        $Loader = Join-Path $ToolsDir 'prog_firehose_ddr.elf'
    }
    $ToolsDir = [IO.Path]::GetFullPath($ToolsDir)
    $Loader = [IO.Path]::GetFullPath($Loader)
    $OutDir = [IO.Path]::GetFullPath($OutDir)

    foreach ($required in @(
            (Join-Path $ToolsDir 'apps\fh_loader.exe'),
            (Join-Path $ToolsDir 'apps\emmcdl.exe'),
            $Loader
        )) {
        if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
            throw "Required file missing: $required"
        }
    }

    if (Test-Path -LiteralPath $OutDir) {
        if (-not (Test-Path -LiteralPath $OutDir -PathType Container)) {
            throw "OutDir exists and is not a directory: $OutDir"
        }
        $existing = @(Get-ChildItem -LiteralPath $OutDir -Force -ErrorAction SilentlyContinue)
        if ($existing.Count -gt 0 -and -not $Force) {
            throw "Output directory is not empty: $OutDir. Use -Force to overwrite."
        }
    }
    else {
        New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
    }

    $gptDir = Join-Path $OutDir 'gpt'
    $partitionsDir = Join-Path $OutDir 'partitions'
    $logDir = Join-Path $OutDir 'logs'
    foreach ($d in @($gptDir, $partitionsDir, $logDir)) {
        New-Item -ItemType Directory -Force -Path $d | Out-Null
    }

    $effectiveSkip = @()
    if (-not $IncludeAll) { $effectiveSkip = @($Skip) }

    $port = Get-EdlPort -Port $Port
    Write-Host "EDL port: $port"
    Write-Host "Output:  $OutDir"
    Write-Host 'Initializing Firehose (fresh 9008 session required unless -FirehoseLoaded is given) ...'
    Initialize-Firehose -ToolsDir $ToolsDir -Port $port -LoaderPath $Loader -LogDir $logDir -FirehoseLoaded:$FirehoseLoaded

    Write-Host "Reading GPT from LUN 0..$MaxLun (primary and backup) ..."
    $luns = @(Get-DeviceGptState -ToolsDir $ToolsDir -Port $port -GptDir $gptDir -LogDir $logDir `
            -MaxLun $MaxLun -IncludeBackup)
    if ($luns.Count -eq 0) { throw 'No GPT found on any LUN.' }

    $gptRecords = @()
    foreach ($ls in $luns) {
        $prel = Get-RelativeBackupPath -Root $OutDir -FullPath $ls.PrimaryFile
        $brel = Get-RelativeBackupPath -Root $OutDir -FullPath $ls.BackupFile
        $gptRecords += @{
            lun     = $ls.Lun
            primary = @{
                file         = $prel
                start_sector = [long]$ls.PrimaryStartSector
                sectors      = [long]$ls.PrimarySectors
                size_bytes   = [long](Get-Item -LiteralPath $ls.PrimaryFile).Length
                sha256       = (Get-EdlFileSha256 -Path $ls.PrimaryFile)
            }
            backup  = @{
                file         = $brel
                start_sector = [long]$ls.BackupStartSector
                sectors      = [long]$ls.BackupSectors
                size_bytes   = [long](Get-Item -LiteralPath $ls.BackupFile).Length
                sha256       = (Get-EdlFileSha256 -Path $ls.BackupFile)
            }
        }
    }

    $allParts = @()
    foreach ($ls in $luns) {
        foreach ($part in @($ls.Partitions)) { $allParts += $part }
    }

    $selected = @()
    $skipped = @()
    foreach ($part in $allParts) {
        $isSkipped = $false
        foreach ($pattern in $effectiveSkip) {
            if ($part.Name -like $pattern) { $isSkipped = $true; break }
        }
        if ($isSkipped) { $skipped += $part } else { $selected += $part }
    }

    $totalBytes = [long]0
    foreach ($part in $selected) { $totalBytes += [long]$part.SizeBytes }
    $skippedBytes = [long]0
    foreach ($part in $skipped) { $skippedBytes += [long]$part.SizeBytes }
    $freeBytes = Get-FreeBytes -Path $OutDir

    Write-Host ''
    Write-Host ("Partitions selected: {0} ({1}); skipped: {2} ({3})" -f `
            $selected.Count, (Format-Bytes $totalBytes), $skipped.Count, (Format-Bytes $skippedBytes))
    if ($skipped.Count -gt 0) {
        Write-Host ("Skipped names: {0}" -f (($skipped | ForEach-Object { $_.Name }) -join ', '))
    }
    Write-Host ("Free space: {0}" -f (Format-Bytes $freeBytes))
    if ($freeBytes -lt ($totalBytes + 268435456)) {
        throw ("Not enough free space for selected partitions plus 256 MiB margin. Need {0}, free {1}." -f `
                (Format-Bytes ($totalBytes + 268435456)), (Format-Bytes $freeBytes))
    }
    if ($IncludeAll -or $effectiveSkip.Count -eq 0) {
        Write-Host 'WARNING: all partitions are selected. userdata/rawdump are very large and slow to read.'
    }

    $manifest = @{
        format_version = 1
        complete       = $false
        created_utc    = (Get-Date).ToUniversalTime().ToString('o')
        tool           = 'edl-backup-all.ps1'
        label          = $Label
        sector_size    = 4096
        max_lun        = $MaxLun
        source_port    = $port
        gpt            = $gptRecords
        partitions     = @()
        skipped        = @($skipped | ForEach-Object {
                @{ lun = $_.Lun; name = $_.Name; size_bytes = [long]$_.SizeBytes }
            })
    }
    $manifestPath = Join-Path $OutDir 'manifest.json'
    Write-ManifestFile -Manifest $manifest -Path $manifestPath

    $usedFiles = @{}
    $index = 0
    foreach ($part in $selected) {
        $index++
        $lunDir = Join-Path $partitionsDir ("lun{0}" -f $part.Lun)
        if (-not (Test-Path -LiteralPath $lunDir)) {
            New-Item -ItemType Directory -Force -Path $lunDir | Out-Null
        }
        $base = ConvertTo-SafeFileName -Name $part.Name
        $leaf = $base + '.img'
        $key = "{0}|{1}" -f $part.Lun, $leaf.ToLowerInvariant()
        if ($usedFiles.ContainsKey($key)) {
            $leaf = ("{0}_{1}.img" -f $base, $index)
            $key = "{0}|{1}" -f $part.Lun, $leaf.ToLowerInvariant()
        }
        $usedFiles[$key] = $true
        $outFile = Join-Path $lunDir $leaf
        if (Test-Path -LiteralPath $outFile) {
            if ($Force) { Remove-Item -LiteralPath $outFile -Force }
            else { throw "Output file already exists: $outFile" }
        }

        $timeout = [int][Math]::Max(120.0, [Math]::Ceiling(([double]$part.SizeBytes / 5242880.0)) + 120.0)
        Write-Host ("[{0}/{1}] LUN{2} {3}  {4}" -f $index, $selected.Count, $part.Lun, $part.Name, (Format-Bytes $part.SizeBytes))
        $logPrefix = "read-lun{0}-{1}" -f $part.Lun, $base
        $sw = [Diagnostics.Stopwatch]::StartNew()
        Read-DeviceRange -ToolsDir $ToolsDir -Port $port -Lun $part.Lun -StartSector $part.FirstLba `
            -Sectors $part.NumSectors -OutputPath $outFile -LogDir $logDir -LogPrefix $logPrefix `
            -TimeoutSeconds $timeout
        $sw.Stop()

        $actualSize = (Get-Item -LiteralPath $outFile).Length
        if ($actualSize -ne [long]$part.SizeBytes) {
            throw "Size mismatch for LUN$($part.Lun) $($part.Name): expected $($part.SizeBytes), got $actualSize"
        }
        $sha = Get-EdlFileSha256 -Path $outFile
        $rel = Get-RelativeBackupPath -Root $OutDir -FullPath $outFile
        $record = @{
            lun          = $part.Lun
            name         = $part.Name
            file         = $rel
            start_sector = [long]$part.FirstLba
            num_sectors  = [long]$part.NumSectors
            size_bytes   = [long]$part.SizeBytes
            sha256       = $sha
        }
        $manifest.partitions = @($manifest.partitions) + $record
        Write-ManifestFile -Manifest $manifest -Path $manifestPath
        Write-Host ("      ok  {0}  sha256={1}  ({2:0.0}s)" -f (Format-Bytes $actualSize), $sha, $sw.Elapsed.TotalSeconds)
    }

    $manifest.complete = $true
    Write-ManifestFile -Manifest $manifest -Path $manifestPath

    $lines = @()
    foreach ($g in @($manifest.gpt)) {
        $lines += ("{0}  {1}" -f $g.primary.sha256, $g.primary.file)
        $lines += ("{0}  {1}" -f $g.backup.sha256, $g.backup.file)
    }
    foreach ($p in @($manifest.partitions)) {
        $lines += ("{0}  {1}" -f $p.sha256, $p.file)
    }
    $shaPath = Join-Path $OutDir 'SHA256SUMS'
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($shaPath, (($lines -join "`n") + "`n"), $utf8NoBom)

    Write-Host ''
    Write-Host ("Backup complete: {0} partitions, {1}" -f @($manifest.partitions).Count, (Format-Bytes $totalBytes))
    Write-Host "Manifest: $manifestPath"
    Write-Host "Checksums: $shaPath"

    if ($Reset) {
        Write-Host 'Resetting device ...'
        $null = Invoke-FhLoaderReset -ToolsDir $ToolsDir -Port $port -LogDir $logDir -LogPrefix 'final-reset'
        Write-Host 'Reset command sent.'
    }
    else {
        Write-Host 'Device remains in Firehose/EDL. Reset it manually when ready (or rerun with -Reset).'
    }
    exit 0
}
catch {
    Write-Host ("ERROR: " + $_.Exception.Message) -ForegroundColor Red
    Write-Host 'Backup did not complete. A partial manifest (complete=false) may exist and is rejected by the restore script.'
    exit 1
}
