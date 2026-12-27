# Windows PowerShell 5.1 / WinForms. No listener or telemetry is started by this panel.
param([switch]$SelfTest)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

function Get-PairLink($Text) {
    $match = [regex]::Match($Text, 'https?://[^\s\x1b<>"\x27]+/auth/connect/[^\s\x1b<>"\x27]+')
    if ($match.Success) { return $match.Value }
}

function Get-LaptopSessionLink($Text) {
    # App-mode arguments only ever receive a one-time link for the local service.
    $match = [regex]::Match($Text, '(^|[\s\x1b])(?<url>http://127\.0\.0\.1:[1-9][0-9]{0,4}/auth/connect/[A-Za-z0-9._~-]+)(?=$|[\s\x1b])')
    if ($match.Success) {
        $url = $null
        if ([uri]::TryCreate($match.Groups['url'].Value, [UriKind]::Absolute, [ref]$url)) { return $url.AbsoluteUri }
    }
}

function Get-MeterUrl($Text) {
    if ($Text -cmatch '\Ahttps://[a-f0-9]{16}\.[a-z0-9-]+\.opentunnel\.xyz/?\z') { return $Text.TrimEnd('/') }
}

function Get-SessionsBrowser {
    @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:LOCALAPPDATA) | Where-Object { $_ } | ForEach-Object {
        Join-Path $_ 'Microsoft\Edge\Application\msedge.exe'
        Join-Path $_ 'Google\Chrome\Application\chrome.exe'
    } | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
}

function Show-LaptopSessions($Url) {
    $browser = Get-SessionsBrowser
    if ($browser) {
        Start-Process -FilePath $browser -ArgumentList @('--window-size=1000,740', "--app=$Url") -ErrorAction Stop
    } else {
        Start-Process -FilePath $Url -ErrorAction Stop
    }
}

function Get-RemoteSetting($Text) {
    switch -Regex ($Text.Trim()) {
        '^true$'  { return 'On' }
        '^false$' { return 'Off' }
        default   { return 'Unknown' }
    }
}

function Format-Bytes([double]$Count) {
    if ($Count -ge 1000000000) { return '{0:N1} GB' -f ($Count / 1000000000) }
    if ($Count -ge 1000000) { return '{0:N1} MB' -f ($Count / 1000000) }
    if ($Count -ge 1000) { return '{0:N1} KB' -f ($Count / 1000) }
    return '{0:N0} B' -f $Count
}

function New-Text($Text, $Size, $Bold = $false) {
    $label = New-Object Windows.Forms.Label
    $label.Text = $Text
    $style = if ($Bold) { [Drawing.FontStyle]::Bold } else { [Drawing.FontStyle]::Regular }
    $label.Font = [Drawing.Font]::new('Segoe UI', [single]$Size, $style)
    $label.AutoSize = $true
    $label.MaximumSize = New-Object Drawing.Size(475, 0)
    $label.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 7)
    return $label
}

function New-Button($Text) {
    $button = New-Object Windows.Forms.Button
    $button.Text = $Text
    $button.AutoSize = $true
    $button.Padding = New-Object Windows.Forms.Padding(8, 3, 8, 3)
    return $button
}

function New-Row {
    $row = New-Object Windows.Forms.FlowLayoutPanel
    $row.AutoSize = $true
    $row.WrapContents = $false
    $row.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 8)
    return $row
}

$form = New-Object Windows.Forms.Form
$form.Text = 'OpenCode Control Panel'
$form.Font = New-Object Drawing.Font('Segoe UI', 10)
$form.ClientSize = New-Object Drawing.Size(520, 590)
$form.MinimumSize = New-Object Drawing.Size(520, 465)
$form.StartPosition = 'CenterScreen'

$body = New-Object Windows.Forms.FlowLayoutPanel
$body.Dock = 'Fill'
$body.FlowDirection = 'TopDown'
$body.WrapContents = $false
$body.AutoScroll = $true
$body.Padding = New-Object Windows.Forms.Padding(18)
$form.Controls.Add($body)

$title = New-Text 'OpenCode Control Panel' 19 $true
$sessionButton = New-Button 'Open laptop sessions'
$sessionInfo = New-Text 'Read and send messages, start sessions, and attach files. Uses the same OpenCode sessions as your phone.' 10
$access = New-Text 'Old internet tunnel: checking...' 10 $true
$buttons = New-Row
$off = New-Button 'Turn off old tunnel'
$refresh = New-Button 'Check status'
$buttons.Controls.AddRange(@($off, $refresh))

$meterTitle = New-Text 'Wireless phone stream' 14 $true
$meterButtons = New-Row
$startStream = New-Button '1. Start metered stream'
$pair = New-Button '2. Pair phone'
$stopStream = New-Button 'Stop stream'
$meterButtons.Controls.AddRange(@($startStream, $pair, $stopStream))
$meter = New-Text 'Off. Click Start metered stream to connect wirelessly.' 12 $true
$meterInfo = New-Text 'Only data through this new tunnel. Does not count AI provider traffic, the old tunnel, or encryption overhead. Keep this panel open while connected.' 10
$phoneRow = New-Row
$phoneStatus = New-Text 'Phone enrollment: checking...' 10
$enroll = New-Button 'Enroll phone'
$revoke = New-Button 'Revoke phone'
$phoneRow.Controls.AddRange(@($phoneStatus, $enroll, $revoke))
$ownerRow = New-Row
$setOwner = New-Button 'Set owner password'
$confirmPhone = New-Button 'Confirm phone'
$ownerRow.Controls.AddRange(@($setOwner, $confirmPhone))

$message = New-Text 'Keep this laptop awake while using OpenCode on your phone.' 10
$linkRow = New-Row
$link = New-Object Windows.Forms.TextBox
$link.Width = 342
$link.ReadOnly = $true
$link.AccessibleName = 'One-time pairing link'
$copy = New-Button 'Copy link'
$linkRow.Controls.AddRange(@($link, $copy))
$linkRow.Visible = $false

$footer = New-Text 'Closing this panel stops the metered stream, but does not stop the old tunnel.' 9
$footer.Margin = New-Object Windows.Forms.Padding(0, 15, 0, 0)
$body.Controls.AddRange(@($title, $sessionButton, $sessionInfo, $meterTitle, $meterButtons, $meter, $meterInfo, $phoneRow, $ownerRow, $message, $linkRow, $access, $buttons, $footer))

$script:remote = 'Unknown'
$script:job = $null
$script:expires = $null
$script:qrWindow = $null
$script:cli = Get-Command opencode -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
$script:desktopCli = Join-Path $env:LOCALAPPDATA 'Programs\@opencode-aidesktop\resources\opencode-cli.exe'
$script:node = Get-Command node.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
$script:meterRoot = Join-Path $PSScriptRoot 'stream-meter'
$script:phoneCert = Join-Path $env:LOCALAPPDATA 'OpenCodeControlPanel\StreamState\phone-certificate.der'
$script:ownerFile = Join-Path (Split-Path -Parent $script:phoneCert) 'owner-password.json'
$script:stream = $null
$script:streamUrl = $null
$script:streamOnline = $false
$script:enrollment = $null

function Update-Controls {
    $idle = $null -eq $script:job
    $available = ($null -ne $script:cli) -or (Test-Path -LiteralPath $script:desktopCli -PathType Leaf)
    $access.Text = "Old internet tunnel: $($script:remote) (not metered)"
    $access.ForeColor = switch ($script:remote) {
        'On' { [Drawing.Color]::DarkGreen }
        'Off' { [Drawing.Color]::DimGray }
        default { [Drawing.Color]::DarkSlateGray }
    }
    $startStream.Enabled = $idle -and $available -and -not $script:stream -and -not $script:enrollment
    $pair.Enabled = $idle -and $available -and $script:stream -and $script:streamUrl -and $script:streamOnline -and -not $script:stream.Stopping
    $stopStream.Enabled = ($null -ne $script:stream) -and -not $script:stream.Stopping
    $sessionButton.Enabled = $idle -and $available
    # Allow a retry when the setting could not be verified.
    $off.Enabled = $idle -and $available -and -not $script:enrollment -and ($script:remote -ne 'Off')
    $refresh.Enabled = $idle -and $available
    Update-PhoneStatus
}

function Update-PhoneStatus {
    $enrolled = Test-Path -LiteralPath $script:phoneCert -PathType Leaf
    $phoneStatus.Text = if ($enrolled) { 'One phone enrolled' } else { 'No phone enrolled' }
    $revoke.Enabled = $enrolled -and -not $script:stream -and -not $script:job -and -not $script:enrollment
    $enroll.Text = if ($script:enrollment) { 'Cancel enrollment' } else { 'Enroll phone' }
    $enroll.Enabled = [bool]$script:node -and -not $script:stream -and -not $script:job -and ((-not $enrolled) -or $script:enrollment)
    $hasOwner = Test-Path -LiteralPath $script:ownerFile -PathType Leaf
    $setOwner.Visible = -not $hasOwner
    $setOwner.Enabled = [bool]$script:node -and -not $script:stream -and -not $script:job -and -not $script:enrollment
    $confirmPhone.Visible = [bool]$script:enrollment
    $confirmPhone.Enabled = $script:enrollment -and $script:enrollment.Ready -and -not $script:enrollment.StopAt -and -not $script:enrollment.Result
    $ownerRow.Visible = (-not $hasOwner) -or [bool]$script:enrollment
}

function Clear-Link {
    $script:expires = $null
    if ($script:qrWindow) { $script:qrWindow.Close() }
    $link.Clear()
    $linkRow.Visible = $false
}

function New-PairBitmap([string]$Url) {
    if (-not $script:node -or $Url.Length -gt 512) { throw 'QR generator unavailable' }
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $script:node.Source
    $info.Arguments = '"' + (Join-Path $script:meterRoot 'pair-qr.mjs') + '"'
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $process = [Diagnostics.Process]::Start($info)
    try {
        $output = $process.StandardOutput.ReadToEndAsync()
        [void]$process.StandardError.ReadToEndAsync()
        $process.StandardInput.WriteLine($Url)
        $process.StandardInput.Close()
        if (-not $process.WaitForExit(2500)) { $process.Kill(); throw 'QR generator timed out' }
        if ($process.ExitCode -ne 0 -or -not $output.Wait(500)) { throw 'QR generator failed' }
        $rows = $output.Result.Trim() -split '\r?\n'
        $n = $rows.Length
        if ($n -lt 21 -or $n -gt 177 -or (($n - 21) % 4) -ne 0) { throw 'Invalid QR size' }
        $scale = [int][Math]::Floor(330 / ($n + 8))
        $size = ($n + 8) * $scale
        $bmp = [Drawing.Bitmap]::new($size, $size)
        $graphics = [Drawing.Graphics]::FromImage($bmp)
        try {
            $graphics.Clear([Drawing.Color]::White)
            for ($y = 0; $y -lt $n; $y++) {
                if ($rows[$y].Length -ne $n -or $rows[$y] -cmatch '[^01]') { throw 'Invalid QR row' }
                foreach ($run in [regex]::Matches($rows[$y], '1+')) {
                    $graphics.FillRectangle([Drawing.Brushes]::Black, ($run.Index + 4) * $scale, ($y + 4) * $scale, $run.Length * $scale, $scale)
                }
            }
        } catch { $bmp.Dispose(); throw }
        finally { $graphics.Dispose() }
        return $bmp
    } finally { $process.Dispose() }
}

function Show-PairQr([string]$Url, [switch]$Enrollment) {
    $bmp = New-PairBitmap $Url
    $dialog = New-Object Windows.Forms.Form
    $dialog.Text = if ($Enrollment) { 'Enroll OpenCode Mobile' } else { 'Pair OpenCode Mobile' }
    $dialog.StartPosition = 'CenterParent'
    $dialog.FormBorderStyle = 'FixedDialog'
    $dialog.MaximizeBox = $false
    $dialog.MinimizeBox = $false
    $dialog.ShowInTaskbar = $false
    $dialog.Font = $form.Font
    $dialog.ClientSize = New-Object Drawing.Size(365, 442)
    $instructions = if ($Enrollment) { New-Text "Scan in OpenCode Mobile, then click`r`nConfirm phone on this laptop." 10 }
        else { New-Text "In OpenCode Mobile, tap Scan QR code.`r`nPrivate code: one use, expires in 5 minutes." 10 }
    $instructions.Location = New-Object Drawing.Point(17, 12)
    $picture = New-Object Windows.Forms.PictureBox
    $picture.AccessibleName = 'One-time OpenCode pairing QR code'
    $picture.Size = New-Object Drawing.Size(330, 330)
    $picture.Location = New-Object Drawing.Point(17, 65)
    $picture.BackColor = [Drawing.Color]::White
    $picture.SizeMode = 'CenterImage'
    $picture.Image = $bmp
    $done = New-Button 'Close'
    $done.Location = New-Object Drawing.Point(17, 399)
    $done.DialogResult = 'Cancel'
    $done.Add_Click({ $script:qrWindow.Close() })
    $dialog.CancelButton = $done
    $dialog.Controls.AddRange(@($instructions, $picture, $done))
    $dialog.Add_FormClosed({ param($sender, $eventArgs)
        $image = $sender.Controls | Where-Object { $_ -is [Windows.Forms.PictureBox] } | Select-Object -First 1
        if ($image -and $image.Image) { $image.Image.Dispose(); $image.Image = $null }
        $script:qrWindow = $null
    })
    try {
        $script:qrWindow = $dialog
        $dialog.Show($form)
    } catch {
        $script:qrWindow = $null
        $bmp.Dispose()
        $dialog.Dispose()
        throw
    }
}

function Start-Cli($Action, $Arguments, $StatusText) {
    $process = $null
    try {
        $info = New-Object Diagnostics.ProcessStartInfo
        if ($script:cli -and $script:cli.Source -like '*.exe') {
            $info.FileName = $script:cli.Source
            $info.Arguments = $Arguments
        } elseif ($script:cli) {
            $info.FileName = $env:ComSpec
            # The path comes from Get-Command; arguments are fixed by the panel.
            $info.Arguments = '/d /s /c ""' + $script:cli.Source + '" ' + $Arguments + '"'
        } elseif (Test-Path -LiteralPath $script:desktopCli -PathType Leaf) {
            $info.FileName = $script:desktopCli
            $info.Arguments = $Arguments
        } else {
            throw 'OpenCode CLI not found.'
        }
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        $process = [Diagnostics.Process]::Start($info)
        $script:job = @{
            Process = $process; Action = $Action
            Output = $process.StandardOutput.ReadToEndAsync()
            Error = $process.StandardError.ReadToEndAsync()
            Started = [DateTime]::UtcNow
        }
        if ($StatusText) { $message.Text = $StatusText }
    } catch {
        if ($process) { $process.Dispose() }
        $message.Text = 'Could not start the OpenCode CLI. Check that OpenCode V2 is installed.'
    }
    Update-Controls
}

function Complete-Cli {
    $pending = $script:job
    if (-not $pending) { return }
    $timedOut = ([DateTime]::UtcNow - $pending.Started).TotalSeconds -ge 45
    if (-not $timedOut -and (-not $pending.Process.HasExited -or -not $pending.Output.IsCompleted -or -not $pending.Error.IsCompleted)) { return }

    $script:job = $null
    $succeeded = $false
    $text = ''
    try {
        if ($timedOut) {
            if (-not $pending.Process.HasExited) { $pending.Process.Kill() }
        } elseif ($pending.Output.Status -eq 'RanToCompletion' -and $pending.Error.Status -eq 'RanToCompletion') {
            $succeeded = $pending.Process.ExitCode -eq 0
            $text = $pending.Output.Result
        }
    } catch {
        $succeeded = $false
    } finally {
        $pending.Process.Dispose()
    }

    switch ($pending.Action) {
        'Status' {
            $script:remote = if ($succeeded) { Get-RemoteSetting $text } else { 'Unknown' }
            if ($script:remote -eq 'Unknown') {
                $message.Text = 'Could not verify access. Try running opencode service get remote in PowerShell.'
            } else {
                $message.Text = 'Keep this laptop awake while using OpenCode on your phone.'
            }
        }
        'Pair' {
            $url = if ($succeeded) { Get-PairLink $text }
            if ($script:streamUrl -and $script:streamOnline -and $url -and $url.StartsWith($script:streamUrl + '/auth/connect/', [StringComparison]::Ordinal)) {
                $script:expires = $pending.Started.AddMinutes(5)
                $link.Text = $url
                $linkRow.Visible = $true
                $message.Text = 'Scan the private code in OpenCode Mobile, or use Copy link. It expires in 5 minutes.'
                try { Show-PairQr $url } catch { $message.Text = 'QR unavailable. Use Copy link and paste it in OpenCode Mobile within 5 minutes.' }
            } else {
                $message.Text = 'Could not create a link for the metered stream. Check that it is online and try again.'
            }
        }
        'VerifyDeviceRoute' {
            $script:remote = if ($succeeded) { Get-RemoteSetting $text } else { 'Unknown' }
            if ($script:remote -eq 'Off') {
                Start-Cli 'MeterStatus' 'service status' 'Checking your local OpenCode service...'
                return
            }
            $message.Text = 'The old tunnel must be off before starting the device-bound route. Turn it off or verify its status.'
        }
        'MeterStatus' {
            if ($succeeded -and $text.Trim() -match '\Ahttp://127\.0\.0\.1:([1-9][0-9]{0,4})/?\z' -and [int]$Matches[1] -le 65535) {
                Start-StreamProcess ([int]$Matches[1])
                return
            }
            $message.Text = 'Start OpenCode locally first. The metered stream requires its loopback address.'
        }
        'LaptopSessions' {
            $url = if ($succeeded) { Get-LaptopSessionLink $text }
            if ($url) {
                try {
                    Show-LaptopSessions $url
                    $message.Text = 'Opened laptop sessions. Phone connection settings were not changed.'
                } catch {
                    $message.Text = 'Could not open a browser window for laptop sessions.'
                }
            } else {
                $message.Text = 'Could not get a local sign-in link. Check that OpenCode is running on this laptop.'
            }
        }
        'Off' {
            if ($succeeded) {
                $script:remote = 'Off'
                Start-Cli 'Start' 'service start' 'Old tunnel is off. Restarting the local OpenCode service...'
                return
            }
            $script:remote = 'Unknown'
            $message.Text = 'Could not confirm the old tunnel was turned off. Check status and try again.'
        }
        'Start' {
            $message.Text = if ($succeeded) { 'Old tunnel is off. OpenCode is available locally.' } else { 'Old tunnel is off. Local restart failed; run opencode service start in PowerShell.' }
        }
    }
    Update-Controls
}

function Start-StreamProcess($Port) {
    $process = $null
    try {
        if (-not $script:node -or -not (Test-Path -LiteralPath (Join-Path $script:meterRoot 'node_modules\@opentunnel\client\package.json'))) {
            throw 'Stream helper unavailable'
        }
        $info = New-Object Diagnostics.ProcessStartInfo
        $info.FileName = $script:node.Source
        $info.Arguments = '"' + (Join-Path $script:meterRoot 'meter.mjs') + '" ' + $Port
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $info.RedirectStandardInput = $true
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        $process = [Diagnostics.Process]::Start($info)
        $script:stream = @{
            Process = $process; Line = $process.StandardOutput.ReadLineAsync()
            Error = $process.StandardError.ReadToEndAsync()
            Stopping = $false; Requested = [DateTime]::UtcNow; Failed = $false; Sample = $null
        }
        $meter.Text = 'Starting metered stream...'
        $message.Text = 'Pair phone is disabled until the stream comes online. The first start can take a few minutes.'
    } catch {
        if ($process) { $process.Dispose() }
        $message.Text = 'Could not start the metered stream helper. It requires Node.js 22 and the bundled dependencies.'
    }
    Update-Controls
}

function Stop-StreamProcess {
    if (-not $script:stream -or $script:stream.Stopping) { return }
    $entry = $script:stream
    $entry.Stopping = $true
    $entry.Requested = [DateTime]::UtcNow
    $script:streamOnline = $false
    Clear-Link
    try { $entry.Process.StandardInput.Close() } catch { }
    Update-Controls
}

function Read-OwnerInput([ValidateSet('Setup','Confirm','Revoke')][string]$Mode) {
    $dialog = New-Object Windows.Forms.Form
    $dialog.Text = switch ($Mode) { 'Setup' { 'Set your owner password' } 'Confirm' { 'Confirm your phone' } 'Revoke' { 'Revoke phone' } }
    $dialog.StartPosition = 'CenterParent'
    $dialog.FormBorderStyle = 'FixedDialog'
    $dialog.ClientSize = New-Object Drawing.Size(445, 245)
    $dialog.MaximizeBox = $false
    $dialog.MinimizeBox = $false
    $dialog.ShowInTaskbar = $false
    $instructions = switch ($Mode) {
        'Setup' { "Choose a password of 16-64 characters you'll remember.`r`nUse it on this laptop every time you add or revoke a phone." }
        'Confirm' { "Type the confirmation code shown on YOUR phone,`r`nthen enter your reusable owner password." }
        'Revoke' { 'Enter your owner password to remove the enrolled phone.' }
    }
    $label = New-Text $instructions 10
    $label.Location = New-Object Drawing.Point(12, 12)
    $field = New-Object Windows.Forms.TextBox
    $field.Name = 'Secret'
    $field.AccessibleName = 'Private enrollment passphrase'
    $field.Location = New-Object Drawing.Point(12, 136)
    $field.Width = 393
    $field.MaxLength = 64
    $field.UseSystemPasswordChar = $true
    $extra = New-Object Windows.Forms.TextBox
    $extra.Name = 'Extra'
    $extra.Location = New-Object Drawing.Point(12, 78)
    $extra.Width = 393
    $extra.Visible = $Mode -ne 'Revoke'
    if ($Mode -eq 'Setup') { $extra.UseSystemPasswordChar = $true; $extra.MaxLength = 64 }
    else { $extra.MaxLength = 16; $extra.CharacterCasing = 'Upper' }
    $extra.AccessibleName = if ($Mode -eq 'Setup') { 'Repeat owner password' } else { 'Phone confirmation code' }
    $fieldLabel = New-Text 'Owner password' 10
    $fieldLabel.Location = New-Object Drawing.Point(12, 115)
    $extraLabel = New-Text $extra.AccessibleName 10
    $extraLabel.Location = New-Object Drawing.Point(12, 57)
    $extraLabel.Visible = $Mode -ne 'Revoke'
    if ($Mode -eq 'Setup' -or $Mode -eq 'Revoke') {
        $field.Location = New-Object Drawing.Point(12, 78)
        $fieldLabel.Location = New-Object Drawing.Point(12, 57)
        $extra.Location = New-Object Drawing.Point(12, 136)
        $extraLabel.Location = New-Object Drawing.Point(12, 115)
    }
    $field.AccessibleName = 'Owner password'
    $dialog.Tag = $Mode
    $ok = New-Button 'Continue'
    $ok.Location = New-Object Drawing.Point(12, 185)
    $ok.Add_Click({ param($sender, $eventArgs)
        $window = $sender.FindForm()
        $password = $window.Controls['Secret'].Text
        $value = $window.Controls['Extra'].Text
        $hint = $null
        if ($password -cnotmatch '\A[!-~][ -~]{14,62}[!-~]\z') { $hint = 'Enter an owner password of 16-64 characters.' }
        elseif ($window.Tag -eq 'Setup' -and $password -cne $value) { $hint = 'Enter the same password in both boxes.' }
        elseif ($window.Tag -eq 'Confirm' -and ($value -replace '[-\s]', '') -cnotmatch '\A[A-F0-9]{12}\z') { $hint = 'Enter the 12-character confirmation code on your phone.' }
        if ($hint) { [void][Windows.Forms.MessageBox]::Show($window, $hint, 'Check input') }
        else { $window.DialogResult = 'OK' }
    })
    $cancel = New-Button 'Cancel'
    $cancel.Location = New-Object Drawing.Point(128, 185)
    $cancel.DialogResult = 'Cancel'
    $dialog.AcceptButton = $ok
    $dialog.CancelButton = $cancel
    if ($Mode -eq 'Confirm') { $dialog.Controls.AddRange(@($label, $extraLabel, $extra, $fieldLabel, $field, $ok, $cancel)) }
    else { $dialog.Controls.AddRange(@($label, $fieldLabel, $field, $extraLabel, $extra, $ok, $cancel)) }
    try {
        if ($dialog.ShowDialog($form) -eq 'OK') {
            return @{ password = $field.Text; code = if ($Mode -eq 'Confirm') { $extra.Text -replace '[-\s]', '' } }
        }
    } finally { $field.Clear(); $extra.Clear(); $dialog.Dispose() }
}

function Invoke-OwnerAction([string]$Action, [string]$Password) {
    $process = $null
    try {
        $info = New-Object Diagnostics.ProcessStartInfo
        $info.FileName = $script:node.Source
        $info.Arguments = '"' + (Join-Path $script:meterRoot 'owner-password.mjs') + '" ' + $Action
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $info.RedirectStandardInput = $true
        $process = [Diagnostics.Process]::Start($info)
        $process.StandardInput.WriteLine((ConvertTo-Json -InputObject $Password -Compress))
        $process.StandardInput.Close()
        if (-not $process.WaitForExit(3000)) { $process.Kill(); return $false }
        return $process.ExitCode -eq 0
    } catch { return $false }
    finally { if ($process) { $process.Dispose() } }
}

function Set-OwnerPassword {
    if (Test-Path -LiteralPath $script:ownerFile -PathType Leaf) { return $true }
    $entry = Read-OwnerInput 'Setup'
    if (-not $entry) { return $false }
    $ok = Invoke-OwnerAction 'setup' $entry.password
    $message.Text = if ($ok) { 'Owner password set. Use it on this laptop to add or revoke a phone.' } else { 'Could not set the owner password.' }
    Update-PhoneStatus
    return $ok
}

function Start-Enrollment {
    $process = $null
    try {
        $info = New-Object Diagnostics.ProcessStartInfo
        $info.FileName = $script:node.Source
        $info.Arguments = '"' + (Join-Path $script:meterRoot 'wire-enroll.mjs') + '"'
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $info.RedirectStandardInput = $true
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        $process = [Diagnostics.Process]::Start($info)
        [void]$process.StandardError.ReadToEndAsync()
        $script:enrollment = @{ Process = $process; Line = $process.StandardOutput.ReadLineAsync(); Result = $null; StopAt = $null; Ready = $false }
        $message.Text = 'Starting the wireless enrollment window. This can take a few minutes the first time.'
    } catch {
        if ($process) { try { $process.StandardInput.Close() } catch { }; $process.Dispose() }
        $message.Text = 'Could not start wireless enrollment.'
    }
    Update-Controls
}

function Stop-Enrollment {
    $entry = $script:enrollment
    if (-not $entry -or $entry.StopAt) { return }
    $entry.StopAt = [DateTime]::UtcNow.AddSeconds(5)
    if (-not $entry.Result) { $entry.Result = 'canceled' }
    Clear-Link
    try { $entry.Process.StandardInput.Close() } catch { }
}

function Update-Enrollment {
    $entry = $script:enrollment
    if (-not $entry) { return }
    for ($i = 0; $entry.Line -and $entry.Line.IsCompleted -and $i -lt 15; $i++) {
        try { $line = $entry.Line.GetAwaiter().GetResult() } catch { $line = $null }
        $entry.Line = if ($null -ne $line) { $entry.Process.StandardOutput.ReadLineAsync() }
        if (-not $line) { continue }
        try { $event = ConvertFrom-Json -InputObject $line } catch { continue }
        if ($event.type -in @('enrolled','expired','locked','error')) { $entry.Result = $event.type; Clear-Link }
        if ($event.type -eq 'denied') { $message.Text = 'Owner password did not match. Click Confirm phone to try again.' }
        if ($event.type -eq 'no-match') { $message.Text = 'Phone code did not match. Check your phone and click Confirm phone again.' }
        if ($event.type -eq 'ready' -and -not $entry.StopAt -and -not $entry.Result) {
            if ($event.url -cnotmatch '\Ahttps://[a-f0-9]{16}\.[a-z0-9-]+\.opentunnel\.xyz/device-enroll\z') {
                $entry.Result = 'error'; Stop-Enrollment; continue
            }
            try { $script:expires = [DateTimeOffset]::FromUnixTimeMilliseconds([long]$event.expires).UtcDateTime }
            catch { $entry.Result = 'error'; Stop-Enrollment; continue }
            $link.Text = $event.url
            $linkRow.Visible = $true
            $entry.Ready = $true
            $message.Text = 'Scan the QR with your phone, then click Confirm phone here.'
            try { Show-PairQr $event.url -Enrollment } catch { $message.Text = 'QR unavailable. Copy the enrollment link and paste it in the phone app.' }
        }
    }
    if ($entry.StopAt -and -not $entry.Process.HasExited -and [DateTime]::UtcNow -ge $entry.StopAt) {
        try { $entry.Process.Kill() } catch { }
    }
    if ($entry.Process.HasExited -and $null -eq $entry.Line) {
        $entry.Process.Dispose()
        $script:enrollment = $null
        Clear-Link
        $message.Text = switch ($entry.Result) {
            'enrolled' { 'Phone enrolled. Now start the metered stream.' }
            'expired' { 'Enrollment expired. Choose Enroll phone to try again.' }
            'locked' { 'Too many wrong owner passwords. Enrollment closed.' }
            'canceled' { 'Enrollment canceled.' }
            default { 'Wireless enrollment could not start or disconnected. Try again.' }
        }
        Update-Controls
    }
}

function Format-StreamSample($Value, [bool]$Rates) {
    if ($Rates) {
        return "To phone: $(Format-Bytes $Value.sent)  ($(Format-Bytes $Value.sendRate)/s)`r`nFrom phone: $(Format-Bytes $Value.received)  ($(Format-Bytes $Value.receiveRate)/s)"
    }
    return "Last stream: $(Format-Bytes $Value.sent) to phone, $(Format-Bytes $Value.received) from phone"
}

function Update-StreamProcess {
    $entry = $script:stream
    if (-not $entry) { return }
    for ($i = 0; $entry.Line -and $entry.Line.IsCompleted -and $i -lt 25; $i++) {
        try { $line = $entry.Line.GetAwaiter().GetResult() } catch { $line = $null }
        $entry.Line = if ($null -ne $line) { $entry.Process.StandardOutput.ReadLineAsync() }
        if (-not $line) { continue }
        try { $json = ConvertFrom-Json -InputObject $line } catch { continue }
        switch ($json.type) {
            'ready' {
                if (-not $entry.Stopping) {
                    $script:streamUrl = Get-MeterUrl $json.url
                    if (-not $script:streamUrl) { $entry.Failed = $true; Stop-StreamProcess; break }
                    $script:streamOnline = $true
                    $message.Text = 'Click Pair phone for a new QR code. Later, use Open OpenCode on the phone.'
                }
            }
            'bridge' {
                if (-not $entry.Stopping) {
                    $script:streamOnline = $json.online -eq $true
                    if (-not $script:streamOnline) { $meter.Text = 'Metered stream reconnecting...'; Clear-Link }
                }
            }
            'sample' {
                $entry.Sample = $json
                if (-not $entry.Stopping -and $script:streamOnline) { $meter.Text = Format-StreamSample $json $true }
            }
            'error' { $entry.Failed = $true; $entry.ErrorCode = $json.code }
        }
        if ($json.type -ne 'sample') { Update-Controls }
    }
    if ($entry.Stopping -and -not $entry.Process.HasExited -and ([DateTime]::UtcNow - $entry.Requested).TotalSeconds -ge 8) {
        try { $entry.Process.Kill() } catch { }
    }
    if (-not $entry.Stopping -and -not $script:streamUrl -and ([DateTime]::UtcNow - $entry.Requested).TotalSeconds -ge 180) {
        $entry.Failed = $true
        Stop-StreamProcess
    }
    if ($entry.Process.HasExited -and $null -eq $entry.Line) {
        $failed = $entry.Failed -or -not $entry.Stopping
        $entry.Process.Dispose()
        $script:stream = $null
        $script:streamUrl = $null
        $script:streamOnline = $false
        Clear-Link
        $meter.Text = if ($entry.Sample) { Format-StreamSample $entry.Sample $false } else { 'Off. Click Start metered stream to connect wirelessly.' }
        $message.Text = if ($entry.ErrorCode -eq 'PHONE_NOT_ENROLLED') { 'No valid phone certificate. Revoke the old enrollment if one is shown, then choose Enroll phone.' }
            elseif ($failed) { 'The device-bound stream could not start or exited. Check your internet connection and the installed panel files.' }
            else { 'Metered stream stopped. The old tunnel setting was not changed.' }
        Update-Controls
    }
}

$sessionButton.Add_Click({ Start-Cli 'LaptopSessions' 'pair' 'Opening your laptop sessions...' })
$pair.Add_Click({
    if (-not $script:streamUrl -or -not $script:streamOnline) { return }
    Clear-Link
    Start-Cli 'Pair' ('pair --url ' + $script:streamUrl) 'Creating a QR code for the metered stream...'
})
$startStream.Add_Click({
    if ($script:stream -or $script:enrollment) { return }
    if (-not (Test-Path -LiteralPath $script:phoneCert -PathType Leaf)) {
        $message.Text = 'Choose Enroll phone to set up wireless access first.'
        return
    }
    $answer = [Windows.Forms.MessageBox]::Show($form, 'Start the internet route for the enrolled phone? It still requires OpenCode sign-in. Keep the old tunnel off.', 'Start metered stream?', 'YesNo', 'Question', 'Button2')
    if ($answer -eq 'Yes') { Start-Cli 'VerifyDeviceRoute' 'service get remote' 'Verifying the old tunnel is off...' }
})
$stopStream.Add_Click({ Stop-StreamProcess })
$setOwner.Add_Click({ [void](Set-OwnerPassword) })
$enroll.Add_Click({
    if ($script:enrollment) { Stop-Enrollment; return }
    if ($script:stream -or $script:job -or (Test-Path -LiteralPath $script:phoneCert -PathType Leaf)) { return }
    if (Set-OwnerPassword) { Start-Enrollment }
})
$confirmPhone.Add_Click({
    $entry = $script:enrollment
    if (-not $entry -or -not $entry.Ready -or $entry.StopAt -or $entry.Result) { return }
    $approval = Read-OwnerInput 'Confirm'
    if (-not $approval -or $entry -ne $script:enrollment -or $entry.Result -or $entry.StopAt) { return }
    try {
        $entry.Process.StandardInput.WriteLine((ConvertTo-Json -InputObject $approval -Compress))
        $entry.Process.StandardInput.Flush()
        $message.Text = 'Checking your approval...'
    } catch { $message.Text = 'Enrollment is no longer available. Start again.' }
})
$revoke.Add_Click({
    if ($script:stream -or $script:job -or $script:enrollment -or -not (Test-Path -LiteralPath $script:phoneCert -PathType Leaf)) { return }
    if (-not (Set-OwnerPassword)) { return }
    $entry = Read-OwnerInput 'Revoke'
    if (-not $entry) { return }
    try {
        if (-not (Invoke-OwnerAction 'revoke' $entry.password)) { throw 'Denied' }
        Clear-Link
        $message.Text = 'Phone revoked. The metered route stays off until a phone is enrolled again.'
    } catch { $message.Text = 'Could not revoke the phone. Check your owner password.' }
    Update-PhoneStatus
})
$off.Add_Click({
    $answer = [Windows.Forms.MessageBox]::Show($form, 'Turning off the old tunnel restarts the OpenCode service and can briefly interrupt active work and this metered stream. Continue?', 'Turn off the old tunnel?', 'YesNo', 'Question', 'Button2')
    if ($answer -ne 'Yes') { return }
    Clear-Link
    Start-Cli 'Off' 'service set remote false' 'Turning off phone access...'
})
$refresh.Add_Click({ Start-Cli 'Status' 'service get remote' 'Checking remote access...' })
$copy.Add_Click({
    if (-not $script:expires -or [DateTime]::UtcNow -ge $script:expires) { return }
    try {
        [Windows.Forms.Clipboard]::SetText($link.Text)
        $message.Text = 'Private link copied. Paste it into OpenCode Mobile before it expires.'
    } catch {
        $message.Text = 'Clipboard unavailable. Select and copy the link manually.'
    }
})
$commandTimer = New-Object Windows.Forms.Timer
$commandTimer.Interval = 250
$commandTimer.Add_Tick({
    Complete-Cli
    Update-StreamProcess
    Update-Enrollment
    Update-PhoneStatus
    if ($script:expires -and [DateTime]::UtcNow -ge $script:expires) {
        Clear-Link
        if (-not $script:job) { $message.Text = if ($script:enrollment) { 'Enrollment expired. Choose Enroll phone to try again.' } else { 'Pairing code expired. Choose Pair phone to make a new one.' } }
    }
})
$form.Add_FormClosing({ param($sender, $eventArgs)
    if ($script:job) {
        $eventArgs.Cancel = $true
        $message.Text = 'Wait for the current OpenCode command before closing.'
        return
    }
    if ($script:stream) {
        Stop-StreamProcess
        $process = $script:stream.Process
        try {
            if (-not $process.WaitForExit(2500)) { $process.Kill() }
        } catch { }
        $process.Dispose()
    }
    if ($script:enrollment) {
        Stop-Enrollment
        $process = $script:enrollment.Process
        try { if (-not $process.WaitForExit(2500)) { $process.Kill() } } catch { }
        $process.Dispose()
    }
})

if ($SelfTest) {
    if ((Get-PairLink "Open a link`r`n  https://example.test/auth/connect/opaque`r`n") -ne 'https://example.test/auth/connect/opaque') { throw 'Link parsing failed' }
    if ((Get-LaptopSessionLink "Open a link`r`n  http://127.0.0.1:28894/auth/connect/Abc-123_zzz`r`n") -ne 'http://127.0.0.1:28894/auth/connect/Abc-123_zzz') { throw 'Laptop link parsing failed' }
    if ((Get-LaptopSessionLink 'http://example.test:28894/auth/connect/abc') -or (Get-LaptopSessionLink 'http://127.0.0.1:28894/auth/connect/abc&other')) { throw 'Unsafe laptop link was accepted' }
    if ((Get-RemoteSetting "false`r`n") -ne 'Off' -or (Get-RemoteSetting 'true') -ne 'On' -or (Get-RemoteSetting 'error') -ne 'Unknown') { throw 'Status parsing failed' }
    $testUrl = 'https://0123456789abcdef.identity.opentunnel.xyz'
    if ((Get-MeterUrl ($testUrl + '/')) -ne $testUrl -or (Get-MeterUrl ($testUrl + '.other.test'))) { throw 'Meter route validation failed' }
    $testBitmap = New-PairBitmap ($testUrl + '/auth/connect/test-code_123')
    try {
        if ($testBitmap.Width -lt 240 -or $testBitmap.GetPixel(0,0).ToArgb() -ne [Drawing.Color]::White.ToArgb()) { throw 'QR rendering failed' }
    } finally { $testBitmap.Dispose() }
    $enrollBitmap = New-PairBitmap ($testUrl + '/device-enroll')
    $enrollBitmap.Dispose()
    $sample = @{ sent = 23; received = 46; sendRate = 7; receiveRate = 8 }
    if ((Format-StreamSample $sample $true) -ne "To phone: 23 B  (7 B/s)`r`nFrom phone: 46 B  (8 B/s)") { throw 'Meter formatting failed' }
    if (-not $script:node -or -not (Test-Path -LiteralPath (Join-Path $script:meterRoot 'node_modules\@opentunnel\client\package.json'))) { throw 'Missing metered stream dependencies' }
    # This is a read-only command. Do not enable or disable access in tests.
    Start-Cli 'Status' 'service get remote' 'Checking...'
    if (-not $script:job) { throw $message.Text }
    if (-not $script:job.Process.WaitForExit(10000) -or -not $script:job.Output.Wait(1000) -or -not $script:job.Error.Wait(1000)) { throw 'OpenCode CLI did not finish' }
    Complete-Cli
    if ($script:remote -eq 'Unknown') { throw $message.Text }
    $configuredRemote = $script:remote
    $script:remote = 'Off'
    Update-Controls
    if (-not $startStream.Enabled -or $pair.Enabled -or $off.Enabled) { throw 'Turning off the old tunnel must leave the new Start button available' }
    $script:stream = @{ Stopping = $false }
    $script:streamUrl = $testUrl
    $script:streamOnline = $true
    Update-Controls
    if ($startStream.Enabled -or -not $pair.Enabled -or -not $stopStream.Enabled) { throw 'Metered stream controls failed to switch to ready' }
    $script:stream = $null
    $script:streamUrl = $null
    $script:streamOnline = $false
    $script:remote = $configuredRemote
    Write-Output "PASS: UI construction, offline QR rendering, local link validation, stream meter formatting, old tunnel status ($script:remote)"
    $form.Dispose()
    return
}

$form.Add_Shown({
    Start-Cli 'Status' 'service get remote' 'Checking remote access...'
    $commandTimer.Start()
})
[void]$form.ShowDialog()
$commandTimer.Dispose()
$form.Dispose()
