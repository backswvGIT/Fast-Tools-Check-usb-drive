param([string]$RequestPath, [string]$LogPath, [switch]$FailAnchor)
$ErrorActionPreference = 'Stop'
Microsoft.PowerShell.Utility\Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
public sealed class RawVolume : IDisposable {
    public static bool FailAnchor;
    private readonly Dictionary<long, int> values = new Dictionary<long, int>();
    public RawVolume(char letter) {}
    public void Write(long block, int seed) { values[block] = seed; }
    public void Flush() {}
    public bool Matches(long block, int seed) { return !(FailAnchor && block == 1) && values.ContainsKey(block) && values[block] == seed; }
    public void Dispose() {}
}
'@
[RawVolume]::FailAnchor = $FailAnchor.IsPresent
function Add-Type { [CmdletBinding()] param([string]$Path) }
function Get-Partition {
    [CmdletBinding()] param($DriveLetter, $DiskNumber)
    [pscustomobject]@{ DiskNumber = 7; Offset = 1MB; Size = 64MB; IsBoot = $false; IsSystem = $false }
}
function Get-Disk {
    [CmdletBinding()] param($Number)
    [pscustomobject]@{ Number = 7; BusType = 'USB'; IsBoot = $false; IsSystem = $false; IsReadOnly = $false; UniqueId = 'fake'; Size = 65MB }
}
& (Join-Path (Split-Path $PSScriptRoot -Parent) 'Worker.ps1') -RequestPath $RequestPath -LogPath $LogPath
exit $LASTEXITCODE
