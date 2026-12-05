$ErrorActionPreference = 'Stop'
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    try {
        Start-Process powershell.exe -Verb RunAs -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"')) -ErrorAction Stop
    } catch {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.MessageBox]::Show("Administrator permission is required: $($_.Exception.Message)", 'USB checker') | Out-Null
    }
    return
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$form = New-Object System.Windows.Forms.Form
$form.Text = 'Fast USB Drive Checker'
$form.Size = New-Object System.Drawing.Size(720, 600)
$form.StartPosition = 'CenterScreen'
$form.MinimumSize = $form.Size

$warning = New-Object System.Windows.Forms.Label
$warning.Location = New-Object System.Drawing.Point(15, 15)
$warning.Size = New-Object System.Drawing.Size(670, 55)
$warning.ForeColor = [System.Drawing.Color]::DarkRed
$warning.Text = 'คำเตือน: การตรวจเขียนข้อมูลลงไดรฟ์และอาจลบข้อมูลทั้งหมด สำรองก่อนใช้งาน ผลตรวจเร็วไม่ยืนยันความจุจริง และควรเปลี่ยนไดรฟ์ที่มีปัญหา'
$form.Controls.Add($warning)

$driveLabel = New-Object System.Windows.Forms.Label
$driveLabel.Location = New-Object System.Drawing.Point(15, 82)
$driveLabel.Size = New-Object System.Drawing.Size(130, 25)
$driveLabel.Text = 'เลือกไดรฟ์:'
$form.Controls.Add($driveLabel)
$driveBox = New-Object System.Windows.Forms.ComboBox
$driveBox.Location = New-Object System.Drawing.Point(130, 78)
$driveBox.Size = New-Object System.Drawing.Size(440, 25)
$driveBox.DropDownStyle = 'DropDownList'
$form.Controls.Add($driveBox)
$refresh = New-Object System.Windows.Forms.Button
$refresh.Location = New-Object System.Drawing.Point(580, 76)
$refresh.Size = New-Object System.Drawing.Size(105, 28)
$refresh.Text = 'รีเฟรช'
$form.Controls.Add($refresh)

$modeLabel = New-Object System.Windows.Forms.Label
$modeLabel.Location = New-Object System.Drawing.Point(15, 123)
$modeLabel.Size = New-Object System.Drawing.Size(130, 25)
$modeLabel.Text = 'เลือกการทำงาน:'
$form.Controls.Add($modeLabel)
$modeBox = New-Object System.Windows.Forms.ComboBox
$modeBox.Location = New-Object System.Drawing.Point(130, 119)
$modeBox.Size = New-Object System.Drawing.Size(555, 25)
$modeBox.DropDownStyle = 'DropDownList'
[void]$modeBox.Items.Add('ตรวจเร็วอย่างเดียว (ลบข้อมูล ผลเป็นค่าประมาณ)')
[void]$modeBox.Items.Add('ตรวจเต็ม ปรับขนาด และฟอร์แมต (ใช้เวลานาน)')
$modeBox.SelectedIndex = 0
$form.Controls.Add($modeBox)

$formatLabel = New-Object System.Windows.Forms.Label
$formatLabel.Location = New-Object System.Drawing.Point(15, 163)
$formatLabel.Size = New-Object System.Drawing.Size(130, 25)
$formatLabel.Text = 'ฟอร์แมตเป็น:'
$form.Controls.Add($formatLabel)
$formatBox = New-Object System.Windows.Forms.ComboBox
$formatBox.Location = New-Object System.Drawing.Point(130, 159)
$formatBox.Size = New-Object System.Drawing.Size(160, 25)
$formatBox.DropDownStyle = 'DropDownList'
[void]$formatBox.Items.AddRange(@('FAT32', 'exFAT', 'NTFS'))
$formatBox.SelectedIndex = 0
$formatBox.Enabled = $false
$form.Controls.Add($formatBox)

$start = New-Object System.Windows.Forms.Button
$start.Location = New-Object System.Drawing.Point(580, 155)
$start.Size = New-Object System.Drawing.Size(105, 32)
$start.Text = 'เริ่ม'
$form.Controls.Add($start)

$output = New-Object System.Windows.Forms.TextBox
$output.Location = New-Object System.Drawing.Point(15, 205)
$output.Size = New-Object System.Drawing.Size(670, 330)
$output.Multiline = $true
$output.ReadOnly = $true
$output.ScrollBars = 'Vertical'
$output.Anchor = 'Top,Bottom,Left,Right'
$form.Controls.Add($output)

$state = @{ Drives = @(); Process = $null; Directory = $null; Log = $null }
$loadDrives = {
    $driveBox.Items.Clear()
    $state.Drives = @()
    try {
        foreach ($disk in @(Get-Disk | Where-Object { $_.BusType -eq 'USB' -and -not $_.IsBoot -and -not $_.IsSystem -and -not $_.IsReadOnly -and $_.UniqueId })) {
            $parts = @(Get-Partition -DiskNumber $disk.Number)
            if ($parts.Count -ne 1) { continue }
            $part = $parts[0]
            if (-not $part.DriveLetter -or $part.IsBoot -or $part.IsSystem -or $part.Size -lt 32MB) { continue }
            $item = [pscustomobject]@{
                Letter = [string]$part.DriveLetter
                DiskNumber = $disk.Number
                UniqueId = $disk.UniqueId
                DiskSize = $disk.Size
                Offset = $part.Offset
                PartitionSize = $part.Size
            }
            $state.Drives += $item
            [void]$driveBox.Items.Add(("{0}:  {1}  (disk {2}, partition {3:N2} GiB)" -f $part.DriveLetter, $disk.FriendlyName, $disk.Number, ($part.Size / 1GB)))
        }
        if ($driveBox.Items.Count -gt 0) { $driveBox.SelectedIndex = 0 }
        else { $output.Text = 'ไม่พบไดรฟ์ USB ที่รองรับ ต้องมีหนึ่งพาร์ทิชันที่มีอักษรไดรฟ์' }
    } catch {
        $output.Text = "Cannot list drives: $($_.Exception.Message)"
    }
}
$refresh.Add_Click($loadDrives)
$modeBox.Add_SelectedIndexChanged({ $formatBox.Enabled = ($modeBox.SelectedIndex -eq 1) })

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 1000
$timer.Add_Tick({
    if (-not $state.Process) { return }
    try {
        if (Test-Path -LiteralPath $state.Log) {
            $output.Text = Get-Content -LiteralPath $state.Log -Raw -Encoding UTF8
            $output.SelectionStart = $output.TextLength
            $output.ScrollToCaret()
        }
        $state.Process.Refresh()
        if ($state.Process.HasExited) {
            $timer.Stop()
            $code = $state.Process.ExitCode
            if ($code -ne 0) { $output.AppendText("`r`nOperation failed (exit $code). Read the error above.`r`n") }
            $state.Process.Dispose()
            $state.Process = $null
            $start.Enabled = $true
            $refresh.Enabled = $true
            $driveBox.Enabled = $true
            $modeBox.Enabled = $true
            $formatBox.Enabled = ($modeBox.SelectedIndex -eq 1)
            [System.IO.File]::Delete((Join-Path $state.Directory 'request.json'))
            [System.IO.File]::Delete($state.Log)
            [System.IO.Directory]::Delete($state.Directory)
        }
    } catch {
        $timer.Stop()
        $output.AppendText("`r`nStatus error: $($_.Exception.Message)`r`n")
    }
})

$start.Add_Click({
    if ($driveBox.SelectedIndex -lt 0) {
        $output.Text = 'กรุณาเลือกไดรฟ์ USB ก่อน'
        return
    }
    try {
        $target = $state.Drives[$driveBox.SelectedIndex]
        $mode = if ($modeBox.SelectedIndex -eq 1) { 'resize' } else { 'check' }
        $target | Add-Member -NotePropertyName Mode -NotePropertyValue $mode -Force
        $target | Add-Member -NotePropertyName FileSystem -NotePropertyValue $formatBox.SelectedItem -Force
        $state.Directory = Join-Path ([System.IO.Path]::GetTempPath()) ('usb-check-' + [guid]::NewGuid().ToString('N'))
        [void][System.IO.Directory]::CreateDirectory($state.Directory)
        $requestPath = Join-Path $state.Directory 'request.json'
        $state.Log = Join-Path $state.Directory 'progress.log'
        $target | ConvertTo-Json | Set-Content -LiteralPath $requestPath -Encoding UTF8
        $worker = Join-Path $PSScriptRoot 'Worker.ps1'
        $args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $worker + '"'), '-RequestPath', ('"' + $requestPath + '"'), '-LogPath', ('"' + $state.Log + '"'))
        $state.Process = Start-Process powershell.exe -ArgumentList $args -WindowStyle Hidden -PassThru -ErrorAction Stop
        $output.Text = 'กำลังเริ่ม กรุณาอย่าถอดไดรฟ์'
        $start.Enabled = $false
        $refresh.Enabled = $false
        $driveBox.Enabled = $false
        $modeBox.Enabled = $false
        $formatBox.Enabled = $false
        $timer.Start()
    } catch {
        $output.Text = "Could not start: $($_.Exception.Message)"
    }
})
$form.Add_FormClosing({
    param($sender, $eventArgs)
    if ($state.Process -and -not $state.Process.HasExited) {
        $eventArgs.Cancel = $true
        $output.AppendText("`r`nรอให้การทำงานเสร็จก่อนปิดโปรแกรม`r`n")
    }
})
& $loadDrives
[void]$form.ShowDialog()
