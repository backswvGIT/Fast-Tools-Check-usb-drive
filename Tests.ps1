$ErrorActionPreference = 'Stop'
$tokens = $null
$errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'Worker.ps1'), [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw ($errors | Out-String) }
foreach ($name in @('Test-Points', 'Find-SampledBlocks')) {
    $definition = $ast.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name }, $true)
    if (-not $definition) { throw "Missing function $name" }
    Invoke-Expression $definition.Extent.Text
}
function Log([string]$message) {}
Add-Type -Path (Join-Path $PSScriptRoot 'RawVolume.cs')
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
public sealed class FakeVolume {
    public long Capacity;
    public bool FailAnchor;
    public long BadBlock = -1;
    private readonly Dictionary<long, int> values = new Dictionary<long, int>();
    public FakeVolume(long capacity) { Capacity = capacity; }
    public void Write(long block, int seed) { values[block] = seed; }
    public void Flush() {}
    public bool Matches(long block, int seed) {
        return !(FailAnchor && block == 1) && block < Capacity && block != BadBlock && values.ContainsKey(block) && values[block] == seed;
    }
}
'@

$full = New-Object FakeVolume 256
if ((Find-SampledBlocks $full 255) -ne 256) { throw 'Full-size sample failed.' }
$limited = New-Object FakeVolume 214
if ((Find-SampledBlocks $limited 255) -ne 214) { throw 'Binary boundary search failed.' }
$alias = New-Object FakeVolume 256
$alias.FailAnchor = $true
$caught = $false
try { $null = Find-SampledBlocks $alias 255 } catch { $caught = $true }
if (-not $caught) { throw 'Failed anchor should stop the search.' }
$directory = Join-Path ([System.IO.Path]::GetTempPath()) ('usb-check-test-' + [guid]::NewGuid().ToString('N'))
[void][System.IO.Directory]::CreateDirectory($directory)
try {
    $request = Join-Path $directory 'request.json'
    $log = Join-Path $directory 'progress.log'
    @{
        Letter = 'Z'; Mode = 'check'; FileSystem = 'FAT32'; DiskNumber = 7
        UniqueId = 'fake'; DiskSize = 65MB; Offset = 1MB; PartitionSize = 64MB
    } | ConvertTo-Json | Set-Content -LiteralPath $request -Encoding UTF8
    $harness = Join-Path $PSScriptRoot 'tests\WorkerHarness.ps1'
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $harness -RequestPath $request -LogPath $log
    if ($LASTEXITCODE -ne 0 -or (Get-Content -LiteralPath $log -Raw) -notmatch 'Done\.') {
        throw 'Simulated worker success failed.'
    }
    Remove-Item -LiteralPath $log
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $harness -RequestPath $request -LogPath $log -FailAnchor
    if ($LASTEXITCODE -eq 0 -or (Get-Content -LiteralPath $log -Raw) -notmatch 'ERROR:') {
        throw 'Simulated worker failure was not reported.'
    }
    Remove-Item -LiteralPath $log
    @{
        Letter = 'Z'; Mode = 'resize'; FileSystem = 'FAT32'; DiskNumber = 7
        UniqueId = 'fake'; DiskSize = 65MB; Offset = 1MB; PartitionSize = 64MB
    } | ConvertTo-Json | Set-Content -LiteralPath $request -Encoding UTF8
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $harness -RequestPath $request -LogPath $log
    if ($LASTEXITCODE -eq 0 -or (Get-Content -LiteralPath $log -Raw) -notmatch 'SIMULATED_FORMAT_REACHED') {
        throw 'Resize did not reach formatting after only three sample writes and reads.'
    }
} finally {
    [System.IO.File]::Delete($request)
    [System.IO.File]::Delete($log)
    [System.IO.Directory]::Delete($directory)
}

foreach ($path in @('DriveCheck.ps1', 'Tests.ps1')) {
    $errors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $path), [ref]$tokens, [ref]$errors)
    if ($errors.Count) { throw ($errors | Out-String) }
}
Write-Output 'All simulated checks passed.'
