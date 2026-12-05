param(
    [Parameter(Mandatory = $true)][string]$RequestPath,
    [Parameter(Mandatory = $true)][string]$LogPath
)

$ErrorActionPreference = 'Stop'
function Log([string]$message) {
    Add-Content -LiteralPath $LogPath -Value $message -Encoding UTF8
}

function Get-CheckedTarget($request) {
    $partition = Get-Partition -DriveLetter $request.Letter -ErrorAction Stop
    $disk = Get-Disk -Number $partition.DiskNumber -ErrorAction Stop
    $partitions = @(Get-Partition -DiskNumber $disk.Number)
    if ($disk.Number -ne $request.DiskNumber -or $disk.BusType -ne 'USB' -or
        $disk.IsBoot -or $disk.IsSystem -or $disk.IsReadOnly -or $partition.IsBoot -or $partition.IsSystem -or
        $disk.UniqueId -ne $request.UniqueId -or $disk.Size -ne $request.DiskSize -or
        $partition.Offset -ne $request.Offset -or $partition.Size -ne $request.PartitionSize -or
        $partitions.Count -ne 1) {
        throw 'Disk identity, partition layout or safety check changed. Stopping.'
    }
    return $partition
}

function Test-Points($raw, [long]$endBlock) {
    $middle = [long][Math]::Floor($endBlock / 2)
    $points = @(1L, $middle, $endBlock)
    if ($middle -le 1) { throw 'Device is too small to test safely.' }
    for ($i = 0; $i -lt 3; $i++) {
        $raw.Write($points[$i], 81001 + $i)
    }
    $raw.Flush()
    $failed = @()
    for ($i = 0; $i -lt 3; $i++) {
        if (-not $raw.Matches($points[$i], 81001 + $i)) { $failed += $i }
    }
    return ,$failed
}

function Find-SampledBlocks($raw, [long]$lastBlock) {
    $end = $lastBlock
    $low = 0L
    $high = $lastBlock + 1
    while ($end -ge 16) {
        $failed = Test-Points $raw $end
        Log ("Sampled through {0} MiB; failed points: {1}" -f $end, $(if ($failed.Count) { ($failed | ForEach-Object { $_ + 1 }) -join ', ' } else { 'none' }))
        if ($failed.Count -eq 0) {
            $low = $end
            if ($high -eq $lastBlock + 1) { break }
        } else {
            if ($failed -contains 0) { throw 'The first sample failed or was overwritten. Cannot safely estimate capacity.' }
            if ($failed -contains 1) {
                $high = [long][Math]::Min($high, [Math]::Floor($end / 2))
            } else {
                $high = [long][Math]::Min($high, $end)
            }
        }
        if ($high -le $low) { throw 'Inconsistent sample results. Cannot safely estimate capacity.' }
        if ($high - $low -le 1) { break }
        $end = [long][Math]::Floor(($low + $high) / 2)
    }
    if ($low -lt 16) { throw 'No usable sampled range was found.' }
    return $low + 1
}

function Test-FullRange($raw, [long]$blocks) {
    for ($i = 0L; $i -lt $blocks; $i++) {
        $raw.Write($i, [int]($i % 2147480000))
        if (($i + 1) % 256 -eq 0) { Log ("Written {0}/{1} MiB" -f ($i + 1), $blocks) }
    }
    $raw.Flush()
    for ($i = 0L; $i -lt $blocks; $i++) {
        if (-not $raw.Matches($i, [int]($i % 2147480000))) {
            throw ("Full verification failed at {0} MiB. No partition changes made." -f $i)
        }
        if (($i + 1) % 256 -eq 0) { Log ("Verified {0}/{1} MiB" -f ($i + 1), $blocks) }
    }
}

try {
    $request = Get-Content -LiteralPath $RequestPath -Raw | ConvertFrom-Json
    if ($request.Letter -notmatch '^[A-Z]$' -or $request.Mode -notin @('check', 'resize') -or
        $request.FileSystem -notin @('FAT32', 'exFAT', 'NTFS')) {
        throw 'Invalid request.'
    }
    Add-Type -Path (Join-Path $PSScriptRoot 'RawVolume.cs')
    $partition = Get-CheckedTarget $request
    $lastBlock = [long][Math]::Floor($partition.Size / 1MB) - 1
    if ($lastBlock -lt 32) { throw 'Partition is too small to test.' }
    Log 'Writing and reading three sample points. Do not disconnect the drive.'
    $raw = New-Object RawVolume ([char]$request.Letter)
    try {
        $blocks = Find-SampledBlocks $raw $lastBlock
        Log ("Sampled range: {0} MiB. Unsampled blocks are not verified; this is not physical capacity." -f $blocks)
        if ($request.Mode -eq 'resize') {
            $alignmentMiB = [long][Math]::Ceiling($partition.Offset / 1MB)
            $newOffset = $alignmentMiB * 1MB
            $overhead = [long][Math]::Ceiling(($newOffset - $partition.Offset) / 1MB)
            $newSize = $blocks - $overhead - 1
            if ($newSize -lt 40) { throw 'Verified range would be too small to format safely.' }
            if ($request.FileSystem -eq 'FAT32' -and $newSize -ge 32768) {
                throw 'Windows FAT32 formatting is limited to 32 GiB. Choose exFAT or NTFS.'
            }
            Log ("Full verification: writing and reading {0} MiB. This may take hours." -f $blocks)
            Test-FullRange $raw $blocks
            Log 'Full range matched. Preparing to recreate the partition.'
        }
    } finally {
        $raw.Dispose()
    }
    if ($request.Mode -eq 'resize') {
        $null = Get-CheckedTarget $request
        Log 'Recreating and formatting the selected disk.'
        Clear-Disk -Number $request.DiskNumber -RemoveData -Confirm:$false -ErrorAction Stop
        $cleared = Get-Disk -Number $request.DiskNumber -ErrorAction Stop
        if ($cleared.UniqueId -ne $request.UniqueId -or $cleared.Size -ne $request.DiskSize) {
            throw 'Disk identity changed after clearing; stopping.'
        }
        if ($cleared.PartitionStyle -eq 'RAW') {
            Initialize-Disk -Number $request.DiskNumber -PartitionStyle MBR -ErrorAction Stop
        } elseif ($cleared.PartitionStyle -ne 'MBR') {
            throw 'Unexpected partition style after clearing; stopping.'
        }
        $created = New-Partition -DiskNumber $request.DiskNumber -Offset $newOffset -Size ($newSize * 1MB) -DriveLetter $request.Letter -ErrorAction Stop
        if ($created.DiskNumber -ne $request.DiskNumber -or $created.Offset -ne $newOffset -or $created.Size -ne $newSize * 1MB) {
            throw 'New partition does not match the verified region; stopping before formatting.'
        }
        $null = $created | Format-Volume -FileSystem $request.FileSystem -NewFileSystemLabel 'CHECKED' -Confirm:$false -ErrorAction Stop
        $resultPartition = Get-Partition -DriveLetter $request.Letter -ErrorAction Stop
        $resultVolume = Get-Volume -DriveLetter $request.Letter -ErrorAction Stop
        if ($resultPartition.DiskNumber -ne $request.DiskNumber -or
            $resultPartition.Offset -ne $newOffset -or $resultPartition.Size -ne $newSize * 1MB -or
            $resultVolume.FileSystem -ne $request.FileSystem) {
            throw 'Formatting did not produce the expected partition. Inspect the disk before using it.'
        }
        $testFile = '{0}:\usb-check-{1}.tmp' -f $request.Letter, [guid]::NewGuid().ToString('N')
        try {
            $content = [guid]::NewGuid().ToString()
            [System.IO.File]::WriteAllText($testFile, $content)
            if ([System.IO.File]::ReadAllText($testFile) -ne $content) {
                throw 'Formatted volume failed the file read/write check.'
            }
        } finally {
            if (Test-Path -LiteralPath $testFile) { Remove-Item -LiteralPath $testFile -ErrorAction Stop }
        }
        Log ("Formatted {0}: {1}, partition {2} MiB." -f $request.Letter, $request.FileSystem, $newSize)
    }
    Log 'Done. A test cannot guarantee future reliability.'
    exit 0
} catch {
    Log ("ERROR: {0}" -f $_.Exception.Message)
    exit 1
}
