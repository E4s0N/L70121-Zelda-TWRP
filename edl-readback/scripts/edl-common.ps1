# Shared helpers for the Lenovo L70121 (Zelda_eea) EDL backup/restore scripts.
# Requires Windows PowerShell 5.1+ and the tools extracted from the ROW 14.0.615 package.
# ASCII only on purpose (Windows PowerShell 5.1 reads BOM-less scripts as ANSI).

$ErrorActionPreference = 'Stop'
$script:EdlSectorSize = 4096

function Quote-ProcessArg {
    param([string]$Value)
    if ($null -eq $Value) { return '""' }
    if ($Value -notmatch '[\s"]') { return $Value }
    $escaped = $Value -replace '(\\*)"', '$1$1\"'
    return '"' + $escaped + '"'
}

function Invoke-ProcessWithCapture {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string[]]$Arguments = @(),
        [Parameter(Mandatory = $true)][string]$WorkingDirectory,
        [int]$TimeoutSeconds = 60,
        [string]$StdOutPath,
        [string]$StdErrPath
    )
    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) {
        throw "Executable not found: $FilePath"
    }
    if (-not (Test-Path -LiteralPath $WorkingDirectory -PathType Container)) {
        throw "Working directory not found: $WorkingDirectory"
    }
    if (-not $StdOutPath) {
        $StdOutPath = Join-Path $WorkingDirectory ('__stdout_' + [guid]::NewGuid().ToString('N') + '.log')
    }
    if (-not $StdErrPath) {
        $StdErrPath = Join-Path $WorkingDirectory ('__stderr_' + [guid]::NewGuid().ToString('N') + '.log')
    }
    $parent = Split-Path -Parent $StdOutPath
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Force -Path $parent | Out-Null
    }
    Remove-Item -LiteralPath $StdOutPath -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $StdErrPath -Force -ErrorAction SilentlyContinue
    $argString = (@($Arguments | ForEach-Object { Quote-ProcessArg $_ }) -join ' ')
    $process = Start-Process -FilePath $FilePath -ArgumentList $argString `
        -WorkingDirectory $WorkingDirectory -PassThru -NoNewWindow `
        -RedirectStandardOutput $StdOutPath -RedirectStandardError $StdErrPath
    $waitMs = [int][Math]::Min(2000000000.0, [Math]::Max(1000.0, [double]$TimeoutSeconds * 1000.0))
    $exited = $process.WaitForExit($waitMs)
    if (-not $exited) {
        try { $process.Kill() } catch { }
        Start-Sleep -Milliseconds 300
    }
    $exitCode = $null
    if ($exited) {
        try { $exitCode = $process.ExitCode } catch { }
    }
    return [pscustomobject]@{
        Exited     = $exited
        ExitCode   = $exitCode
        TimedOut   = (-not $exited)
        StdOutPath = $StdOutPath
        StdErrPath = $StdErrPath
        CommandLine = $argString
    }
}

function Get-EdlPort {
    param([string]$Port)
    if ($Port) {
        $p = $Port.Trim()
        if ($p.StartsWith('\\.\')) { $p = $p.Substring(4) }
        if ($p -notmatch '^(?i)COM\d+$') { throw "Invalid COM port: $Port" }
        return $p.ToUpperInvariant()
    }
    $devices = @(Get-PnpDevice -PresentOnly -ErrorAction Stop |
        Where-Object { $_.InstanceId -match 'VID_05C6&PID_9008' -or $_.FriendlyName -match 'QDLoader 9008' })
    $ports = @()
    foreach ($d in $devices) {
        if ($d.FriendlyName -match '\((COM\d+)\)') { $ports += $Matches[1] }
    }
    $ports = @($ports | Sort-Object -Unique)
    if ($ports.Count -eq 0) {
        throw 'No Qualcomm HS-USB QDLoader 9008 (EDL) device found. Enter a fresh 9008 session first.'
    }
    if ($ports.Count -gt 1) {
        throw "Multiple EDL ports found: $($ports -join ', '). Pass -Port explicitly."
    }
    return $ports[0]
}

function Invoke-FhLoaderXml {
    param(
        [Parameter(Mandatory = $true)][string]$ToolsDir,
        [Parameter(Mandatory = $true)][string]$Port,
        [Parameter(Mandatory = $true)][string]$WorkingDir,
        [Parameter(Mandatory = $true)][string]$XmlName,
        [Parameter(Mandatory = $true)][string]$LogDir,
        [Parameter(Mandatory = $true)][string]$LogPrefix,
        [int]$TimeoutSeconds = 120
    )
    $fh = Join-Path $ToolsDir 'apps\fh_loader.exe'
    if (-not (Test-Path -LiteralPath $fh -PathType Leaf)) {
        throw "fh_loader.exe not found under $ToolsDir"
    }
    if (-not (Test-Path -LiteralPath $LogDir -PathType Container)) {
        New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
    }
    $args = @(
        "--port=\\.\$Port",
        '--noprompt',
        '--zlpawarehost=0',
        '--memoryname=ufs',
        '--loglevel=1',
        '--noreset',
        "--sendxml=$XmlName",
        '--search_path=.\'
    )
    $out = Join-Path $LogDir ($LogPrefix + '.stdout.log')
    $err = Join-Path $LogDir ($LogPrefix + '.stderr.log')
    return Invoke-ProcessWithCapture -FilePath $fh -Arguments $args `
        -WorkingDirectory $WorkingDir -TimeoutSeconds $TimeoutSeconds `
        -StdOutPath $out -StdErrPath $err
}

function Invoke-FhLoaderReset {
    param(
        [Parameter(Mandatory = $true)][string]$ToolsDir,
        [Parameter(Mandatory = $true)][string]$Port,
        [Parameter(Mandatory = $true)][string]$LogDir,
        [string]$LogPrefix = 'reset'
    )
    $fh = Join-Path $ToolsDir 'apps\fh_loader.exe'
    if (-not (Test-Path -LiteralPath $fh -PathType Leaf)) { throw "fh_loader.exe not found under $ToolsDir" }
    if (-not (Test-Path -LiteralPath $LogDir -PathType Container)) {
        New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
    }
    $args = @(
        "--port=\\.\$Port",
        '--noprompt',
        '--zlpawarehost=0',
        '--memoryname=ufs',
        '--loglevel=1',
        '--reset'
    )
    return Invoke-ProcessWithCapture -FilePath $fh -Arguments $args -WorkingDirectory $LogDir `
        -TimeoutSeconds 30 -StdOutPath (Join-Path $LogDir ($LogPrefix + '.stdout.log')) `
        -StdErrPath (Join-Path $LogDir ($LogPrefix + '.stderr.log'))
}

function Read-DeviceRange {
    param(
        [Parameter(Mandatory = $true)][string]$ToolsDir,
        [Parameter(Mandatory = $true)][string]$Port,
        [Parameter(Mandatory = $true)][int]$Lun,
        [Parameter(Mandatory = $true)][long]$StartSector,
        [Parameter(Mandatory = $true)][long]$Sectors,
        [Parameter(Mandatory = $true)][string]$OutputPath,
        [Parameter(Mandatory = $true)][string]$LogDir,
        [Parameter(Mandatory = $true)][string]$LogPrefix,
        [int]$TimeoutSeconds = 120
    )
    $outDir = Split-Path -Parent $OutputPath
    if (-not (Test-Path -LiteralPath $outDir -PathType Container)) {
        New-Item -ItemType Directory -Force -Path $outDir | Out-Null
    }
    Remove-Item -LiteralPath $OutputPath -Force -ErrorAction SilentlyContinue
    $leaf = Split-Path -Leaf $OutputPath
    $xmlName = '__read_' + [guid]::NewGuid().ToString('N') + '.xml'
    $xmlPath = Join-Path $outDir $xmlName
    $xml = @"
<?xml version="1.0" ?>
<data>
  <read SECTOR_SIZE_IN_BYTES="4096" physical_partition_number="$Lun" start_sector="$StartSector" num_partition_sectors="$Sectors" filename="$leaf" />
</data>
"@
    Set-Content -LiteralPath $xmlPath -Value $xml -Encoding ASCII
    $ok = $false
    try {
        $res = Invoke-FhLoaderXml -ToolsDir $ToolsDir -Port $Port -WorkingDir $outDir `
            -XmlName $xmlName -LogDir $LogDir -LogPrefix $LogPrefix -TimeoutSeconds $TimeoutSeconds
        $size = [long]$Sectors * [long]$script:EdlSectorSize
        if (-not (Test-Path -LiteralPath $OutputPath -PathType Leaf)) {
            $tail = ''
            if (Test-Path -LiteralPath $res.StdOutPath) {
                $tail = ((Get-Content -LiteralPath $res.StdOutPath -Tail 12 -ErrorAction SilentlyContinue) -join "`n")
            }
            throw "EDL read failed: LUN$Lun start=$StartSector sectors=$Sectors -> $OutputPath. TimedOut=$($res.TimedOut). Log: $($res.StdOutPath)`n$tail"
        }
        $actual = (Get-Item -LiteralPath $OutputPath).Length
        if ($actual -ne $size) {
            throw "EDL read size mismatch: LUN$Lun start=$StartSector expected=$size actual=$actual file=$OutputPath"
        }
        $ok = $true
    }
    finally {
        Remove-Item -LiteralPath $xmlPath -Force -ErrorAction SilentlyContinue
        if ($ok) {
            Remove-Item -LiteralPath (Join-Path $outDir 'port_trace.txt') -Force -ErrorAction SilentlyContinue
        }
    }
}

function Get-EdlFileSha256 {
    param([Parameter(Mandatory = $true)][string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Get-FreeBytes {
    param([Parameter(Mandatory = $true)][string]$Path)
    $probe = $Path
    while (-not (Test-Path -LiteralPath $probe)) {
        $parent = Split-Path -Parent $probe
        if (-not $parent -or $parent -eq $probe) { throw "Cannot resolve drive for $Path" }
        $probe = $parent
    }
    $root = [IO.Path]::GetPathRoot((Resolve-Path -LiteralPath $probe).Path)
    $di = New-Object IO.DriveInfo($root)
    return [long]$di.AvailableFreeSpace
}

function Format-Bytes {
    param([long]$Bytes)
    $units = @('B', 'KiB', 'MiB', 'GiB', 'TiB')
    $v = [double]$Bytes
    $i = 0
    while ($v -ge 1024.0 -and $i -lt ($units.Count - 1)) { $v = $v / 1024.0; $i++ }
    return ([string]::Format([Globalization.CultureInfo]::InvariantCulture, '{0:0.0} {1}', $v, $units[$i]))
}

function ConvertTo-SafeFileName {
    param([string]$Name)
    $invalid = [IO.Path]::GetInvalidFileNameChars()
    $sb = New-Object Text.StringBuilder
    foreach ($ch in $Name.ToCharArray()) {
        if ($invalid -contains $ch) { [void]$sb.Append('_') } else { [void]$sb.Append($ch) }
    }
    $result = $sb.ToString().Trim().TrimEnd('.')
    if (-not $result) { $result = 'partition' }
    return $result
}

function Read-GptHeaderFromBuffer {
    param([byte[]]$Bytes, [int]$HeaderOffset)
    if ($Bytes.Length -lt ($HeaderOffset + 92)) { return $null }
    $sig = [Text.Encoding]::ASCII.GetString($Bytes, $HeaderOffset, 8)
    if ($sig -ne 'EFI PART') { return $null }
    return [pscustomobject]@{
        HeaderOffset   = $HeaderOffset
        HeaderSize     = [BitConverter]::ToUInt32($Bytes, $HeaderOffset + 12)
        HeaderCrc32    = [BitConverter]::ToUInt32($Bytes, $HeaderOffset + 16)
        CurrentLba     = [BitConverter]::ToUInt64($Bytes, $HeaderOffset + 24)
        AlternateLba   = [BitConverter]::ToUInt64($Bytes, $HeaderOffset + 32)
        FirstUsableLba = [BitConverter]::ToUInt64($Bytes, $HeaderOffset + 40)
        LastUsableLba  = [BitConverter]::ToUInt64($Bytes, $HeaderOffset + 48)
        EntryLba       = [BitConverter]::ToUInt64($Bytes, $HeaderOffset + 72)
        NumEntries     = [BitConverter]::ToUInt32($Bytes, $HeaderOffset + 80)
        EntrySize      = [BitConverter]::ToUInt32($Bytes, $HeaderOffset + 84)
        EntriesCrc32   = [BitConverter]::ToUInt32($Bytes, $HeaderOffset + 88)
    }
}

function Get-PartitionsFromGpt {
    param(
        [byte[]]$Bytes,
        [long]$BaseSector,
        [long]$EntryLba,
        [int]$NumEntries,
        [int]$EntrySize,
        [int]$Lun,
        [int]$SectorSize = 4096
    )
    $entryOffset = [long](($EntryLba - $BaseSector) * $SectorSize)
    $entryBytes = [long]$NumEntries * [long]$EntrySize
    if ($entryOffset -lt 0 -or ($entryOffset + $entryBytes) -gt $Bytes.Length) {
        throw "Partition entry array is outside the read buffer for LUN$Lun"
    }
    $list = @()
    for ($i = 0; $i -lt $NumEntries; $i++) {
        $o = [int]($entryOffset + ($i * $EntrySize))
        $isZero = $true
        for ($j = 0; $j -lt 16; $j++) {
            if ($Bytes[$o + $j] -ne 0) { $isZero = $false; break }
        }
        if ($isZero) { continue }
        $first = [BitConverter]::ToUInt64($Bytes, $o + 32)
        $last = [BitConverter]::ToUInt64($Bytes, $o + 40)
        $attrs = [BitConverter]::ToUInt64($Bytes, $o + 48)
        $name = [Text.Encoding]::Unicode.GetString($Bytes, $o + 56, 72).TrimEnd([char]0)
        $typeHex = ([BitConverter]::ToString($Bytes, $o, 16) -replace '-', '').ToLowerInvariant()
        $uniqueHex = ([BitConverter]::ToString($Bytes, $o + 16, 16) -replace '-', '').ToLowerInvariant()
        $sectors = [long]($last - $first + 1)
        $list += [pscustomobject]@{
            Lun        = $Lun
            Name       = $name
            TypeGuid   = $typeHex
            UniqueGuid = $uniqueHex
            FirstLba   = $first
            LastLba    = $last
            NumSectors = $sectors
            SizeBytes  = [long]($sectors * $SectorSize)
            Attributes = $attrs
        }
    }
    return $list
}

function Get-DeviceGptState {
    param(
        [Parameter(Mandatory = $true)][string]$ToolsDir,
        [Parameter(Mandatory = $true)][string]$Port,
        [Parameter(Mandatory = $true)][string]$GptDir,
        [Parameter(Mandatory = $true)][string]$LogDir,
        [int]$MaxLun = 5,
        [switch]$IncludeBackup,
        [int]$TimeoutSeconds = 25
    )
    if (-not (Test-Path -LiteralPath $GptDir)) { New-Item -ItemType Directory -Force -Path $GptDir | Out-Null }
    if (-not (Test-Path -LiteralPath $LogDir)) { New-Item -ItemType Directory -Force -Path $LogDir | Out-Null }
    $luns = @()
    for ($lun = 0; $lun -le $MaxLun; $lun++) {
        $pfile = Join-Path $GptDir ("lun{0}_primary.bin" -f $lun)
        Read-DeviceRange -ToolsDir $ToolsDir -Port $Port -Lun $lun -StartSector 0 -Sectors 34 `
            -OutputPath $pfile -LogDir $LogDir -LogPrefix ("gpt-lun{0}-primary" -f $lun) -TimeoutSeconds $TimeoutSeconds
        $pbytes = [IO.File]::ReadAllBytes($pfile)
        $ph = Read-GptHeaderFromBuffer -Bytes $pbytes -HeaderOffset 4096
        if (-not $ph) { throw "LUN$lun does not contain a valid primary GPT header at sector 1" }
        $entSectors = [int][Math]::Ceiling(([double]$ph.NumEntries * [double]$ph.EntrySize) / 4096.0)
        if (($ph.EntryLba + $entSectors) -gt 34) {
            $need = [int]($ph.EntryLba + $entSectors)
            Read-DeviceRange -ToolsDir $ToolsDir -Port $Port -Lun $lun -StartSector 0 -Sectors $need `
                -OutputPath $pfile -LogDir $LogDir -LogPrefix ("gpt-lun{0}-primary" -f $lun) -TimeoutSeconds $TimeoutSeconds
            $pbytes = [IO.File]::ReadAllBytes($pfile)
            $ph = Read-GptHeaderFromBuffer -Bytes $pbytes -HeaderOffset 4096
            if (-not $ph) { throw "LUN$lun primary GPT header disappeared after re-read" }
        }
        $pSectors = [long]([Math]::Max(34, [int]($ph.EntryLba + $entSectors)))
        $parts = @(Get-PartitionsFromGpt -Bytes $pbytes -BaseSector 0 -EntryLba $ph.EntryLba `
            -NumEntries ([int]$ph.NumEntries) -EntrySize ([int]$ph.EntrySize) -Lun $lun)

        $state = [pscustomobject]@{
            Lun                = $lun
            PrimaryFile        = $pfile
            PrimaryStartSector = [long]0
            PrimarySectors     = $pSectors
            PrimaryHeader      = $ph
            Partitions         = $parts
            BackupFile         = $null
            BackupStartSector  = $null
            BackupSectors      = $null
            BackupHeader       = $null
        }

        if ($IncludeBackup) {
            $backupLba = [long]$ph.AlternateLba
            if ($backupLba -le 33) { throw "LUN$lun has invalid backup LBA: $backupLba" }
            $bStart = [long]([Math]::Max([long]0, $backupLba - 33))
            $bSectors = [long]($backupLba - $bStart + 1)
            $bfile = Join-Path $GptDir ("lun{0}_backup.bin" -f $lun)
            Read-DeviceRange -ToolsDir $ToolsDir -Port $Port -Lun $lun -StartSector $bStart -Sectors $bSectors `
                -OutputPath $bfile -LogDir $LogDir -LogPrefix ("gpt-lun{0}-backup" -f $lun) -TimeoutSeconds $TimeoutSeconds
            $bbytes = [IO.File]::ReadAllBytes($bfile)
            $bh = $null; $bhOff = -1
            for ($off = 0; ($off + 92) -le $bbytes.Length; $off += 4096) {
                if ([Text.Encoding]::ASCII.GetString($bbytes, $off, 8) -eq 'EFI PART') {
                    $bh = Read-GptHeaderFromBuffer -Bytes $bbytes -HeaderOffset $off
                    $bhOff = $off
                    break
                }
            }
            if (-not $bh) { throw "LUN$lun backup GPT header was not found in sectors $bStart..$backupLba" }
            $bEntLba = [long]$bh.EntryLba
            if ($bEntLba -lt $bStart) {
                $bStart = $bEntLba
                $bSectors = [long]($backupLba - $bStart + 1)
                Read-DeviceRange -ToolsDir $ToolsDir -Port $Port -Lun $lun -StartSector $bStart -Sectors $bSectors `
                    -OutputPath $bfile -LogDir $LogDir -LogPrefix ("gpt-lun{0}-backup" -f $lun) -TimeoutSeconds $TimeoutSeconds
                $bbytes = [IO.File]::ReadAllBytes($bfile)
                $bh = $null
                for ($off = 0; ($off + 92) -le $bbytes.Length; $off += 4096) {
                    if ([Text.Encoding]::ASCII.GetString($bbytes, $off, 8) -eq 'EFI PART') {
                        $bh = Read-GptHeaderFromBuffer -Bytes $bbytes -HeaderOffset $off
                        break
                    }
                }
                if (-not $bh) { throw "LUN$lun backup GPT header was not found after re-read" }
            }
            if ([long]$bh.CurrentLba -ne $backupLba) {
                throw "LUN$lun backup GPT header CurrentLba=$($bh.CurrentLba) does not match primary AlternateLba=$backupLba"
            }
            $state.BackupFile = $bfile
            $state.BackupStartSector = $bStart
            $state.BackupSectors = $bSectors
            $state.BackupHeader = $bh
        }

        Write-Host ("  LUN{0}: primary={1} sectors, partitions={2}, backup={3} sectors" -f `
            $lun, $state.PrimarySectors, @($state.Partitions).Count, $(if ($state.BackupSectors) { $state.BackupSectors } else { '-' }))
        $luns += $state
    }
    return $luns
}

function Initialize-Firehose {
    param(
        [Parameter(Mandatory = $true)][string]$ToolsDir,
        [Parameter(Mandatory = $true)][string]$Port,
        [Parameter(Mandatory = $true)][string]$LoaderPath,
        [Parameter(Mandatory = $true)][string]$LogDir,
        [switch]$FirehoseLoaded,
        [int]$TimeoutSeconds = 60
    )
    if (-not (Test-Path -LiteralPath $LogDir)) { New-Item -ItemType Directory -Force -Path $LogDir | Out-Null }
    if (-not $FirehoseLoaded) {
        $emmcdl = Join-Path $ToolsDir 'apps\emmcdl.exe'
        if (-not (Test-Path -LiteralPath $emmcdl -PathType Leaf)) { throw "emmcdl.exe not found under $ToolsDir" }
        if (-not (Test-Path -LiteralPath $LoaderPath -PathType Leaf)) { throw "Firehose loader not found: $LoaderPath" }
        $probe = Join-Path $LogDir ('loader-probe-' + [guid]::NewGuid().ToString('N') + '.img')
        Write-Host "Uploading Firehose loader to a fresh 9008 session via emmcdl ..."
        $res = Invoke-ProcessWithCapture -FilePath $emmcdl `
            -Arguments @('-p', $Port, '-f', $LoaderPath, '-MemoryName', 'ufs', '-d', 'boot_a', '-o', $probe) `
            -WorkingDirectory $LogDir -TimeoutSeconds $TimeoutSeconds `
            -StdOutPath (Join-Path $LogDir 'loader.emmcdl.stdout.log') `
            -StdErrPath (Join-Path $LogDir 'loader.emmcdl.stderr.log')
        if ($res.TimedOut) {
            throw "emmcdl did not finish within ${TimeoutSeconds}s while loading the Firehose loader. See $($res.StdOutPath)"
        }
        Start-Sleep -Milliseconds 800
        Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
    }
    else {
        Write-Host 'Using an already-loaded Firehose session (-FirehoseLoaded).'
    }
    $verify = Join-Path $LogDir 'firehose-verify.bin'
    try {
        Read-DeviceRange -ToolsDir $ToolsDir -Port $Port -Lun 0 -StartSector 0 -Sectors 1 `
            -OutputPath $verify -LogDir $LogDir -LogPrefix 'firehose-verify' -TimeoutSeconds 25
    }
    catch {
        throw ("Firehose is not responding. If this is a stale EDL session (Sahara HELLO already consumed), " +
            "reset the device and enter 9008 fresh, then rerun. Do not run 'emmcdl -info' before this script. " +
            "Details: " + $_.Exception.Message)
    }
    finally {
        Remove-Item -LiteralPath $verify -Force -ErrorAction SilentlyContinue
    }
}
