# ========================================================================
# CHUNK 3 of 6  |  Lines 713-857
# INVOKE-CHECK / CHECK-* FUNCTIONS / Show-SpeedTestWindow
# ========================================================================

# ================================================================
#  INVOKE-CHECK
# ================================================================
function Invoke-Check {
    param([string]$Id)

    # UI-thread checks (open modal dialogs -- must stay on UI thread)
    switch ($Id) {
        "touchpad" { Check-Touchpad; return }
        "keyboard" { Check-Keyboard; return }
        "updates"  { Check-Updates;  return }
        "volume"   { Check-Volume;   return }
        "camera"   { Check-Camera;   return }
        "wifi"     { Check-WiFi;     return }
        "ethernet" { Check-Ethernet; return }
    }

    # Background async checks
    $sb = switch ($Id) {
        "username"   { $SB_Username }
        "activation" { $SB_Activation }
        "sleep"      { $SB_Sleep }
        "notifs"     { $SB_Notifs }
        default      { $null }
    }
    if ($sb) { Start-CheckJob $Id $sb }
}

# ================================================================
#  UI-THREAD CHECK FUNCTIONS
# ================================================================
function Check-Serial  { Start-CheckJob "serial"  $SB_Serial }
function Check-Battery { Start-CheckJob "battery" $SB_Battery }

function Check-Touchpad {
    Set-Status "touchpad" "running" "Opening tester..."
    Show-TouchpadTester
    if (Ask-YesNo "Touchpad" "Did all touchpad functions work?`n`n- Move cursor`n- Left + Right click`n- Two-finger scroll") {
        Set-Status "touchpad" "pass" "PASS"
    } else { Set-Status "touchpad" "fail" "FAIL" }
}

function Check-Keyboard {
    Set-Status "keyboard" "running" "Opening tester..."
    Show-KeyboardTester
    if (Ask-YesNo "Keyboard" "Did ALL keys register correctly?") {
        Set-Status "keyboard" "pass" "PASS"
    } else {
        $dp = Join-Path $Script:RootDir "drivers\keyboard_driver.exe"
        if (Test-Path $dp) {
            if (Ask-YesNo "Install Driver" "Keyboard driver found on USB. Install?") {
                Start-Process $dp -Wait
                Set-Status "keyboard" "warn" "Driver installed -- reboot and retest"
            } else { Set-Status "keyboard" "fail" "FAIL  (driver skipped)" }
        } else { Set-Status "keyboard" "fail" "FAIL  (no driver found)" }
    }
}

function Check-Volume {
    Set-Status "volume" "running" "Playing test tone..."
    [System.Media.SystemSounds]::Exclamation.Play()
    Start-Sleep -Milliseconds 700
    [System.Media.SystemSounds]::Beep.Play()
    if (Ask-YesNo "Audio" "Two sounds played.`n`nDid you hear audio from speakers?") {
        Set-Status "volume" "pass" "PASS"
    } else { Set-Status "volume" "fail" "FAIL" }
}

function Check-Camera {
    Set-Status "camera" "running" "Opening camera app..."
    Start-Process "microsoft.windows.camera:"
    if (Ask-YesNo "Camera" "Camera app opened.`n`nIs the image clear and live?") {
        Set-Status "camera" "pass" "PASS"
    } else { Set-Status "camera" "fail" "FAIL" }
}

function Check-Updates { Show-UpdatesWindow }

function Check-WiFi     { Show-SpeedTestWindow "WiFi" }
function Check-Ethernet { Show-SpeedTestWindow "Ethernet" }

# ================================================================
#  SPEED TEST WINDOW
# ================================================================
function Show-SpeedTestWindow([string]$AdapterType) {
    $C = $Script:C

    $wf = New-Object System.Windows.Forms.Form
    $wf.Text            = "Speed Test - $AdapterType"
    $wf.ClientSize      = New-Object System.Drawing.Size(420, 200)
    $wf.StartPosition   = "CenterScreen"
    $wf.BackColor       = $C.BG0
    $wf.FormBorderStyle = "FixedDialog"
    $wf.MaximizeBox     = $false

    $lTitle = New-Object System.Windows.Forms.Label
    $lTitle.Text      = "Speed Test  ($AdapterType)"
    $lTitle.Font      = New-Object System.Drawing.Font("Consolas", 11, [System.Drawing.FontStyle]::Bold)
    $lTitle.ForeColor = $C.HI
    $lTitle.Location  = New-Object System.Drawing.Point(16, 16)
    $lTitle.AutoSize  = $true
    $wf.Controls.Add($lTitle)

    $lSub = New-Object System.Windows.Forms.Label
    $lSub.Text      = "Opens speed.cloudflare.com in your default browser.`r`nRun the test, note the results, then close."
    $lSub.Font      = New-Object System.Drawing.Font("Segoe UI", 9)
    $lSub.ForeColor = $C.TEXT
    $lSub.Location  = New-Object System.Drawing.Point(16, 50)
    $lSub.Size      = New-Object System.Drawing.Size(388, 40)
    $wf.Controls.Add($lSub)

    $bOpen = New-Object System.Windows.Forms.Button
    $bOpen.Text      = "Open Speed Test in Browser"
    $bOpen.Font      = New-Object System.Drawing.Font("Consolas", 9, [System.Drawing.FontStyle]::Bold)
    $bOpen.ForeColor = $C.BG0
    $bOpen.BackColor = $C.HI
    $bOpen.FlatStyle = "Flat"
    $bOpen.FlatAppearance.BorderSize = 0
    $bOpen.Size      = New-Object System.Drawing.Size(240, 32)
    $bOpen.Location  = New-Object System.Drawing.Point(16, 108)
    $bOpen.Add_Click({ Start-Process "https://speed.cloudflare.com/" })
    $wf.Controls.Add($bOpen)

    $bDone = New-Object System.Windows.Forms.Button
    $bDone.Text      = "Done"
    $bDone.Font      = New-Object System.Drawing.Font("Consolas", 9)
    $bDone.ForeColor = $C.TEXT
    $bDone.BackColor = $C.BG2
    $bDone.FlatStyle = "Flat"
    $bDone.FlatAppearance.BorderSize = 0
    $bDone.Size      = New-Object System.Drawing.Size(100, 32)
    $bDone.Location  = New-Object System.Drawing.Point(304, 108)
    $bDone.Add_Click({ $wf.Close() })
    $wf.Controls.Add($bDone)

    # Auto-open on show
    $wf.Add_Shown({ Start-Process "https://speed.cloudflare.com/" })

    [void]$wf.ShowDialog()
}


# ================================================================
#  UPDATES WINDOW

# ========================================================================
# END CHUNK 3 of 6
# ========================================================================