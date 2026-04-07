# ========================================================================
# CHUNK 1 of 6  |  Lines 1-198
# IMPORTS / PALETTE / CONSTANTS / Start-CheckJob / Send-Result / NuGet / Checks / Set-Status / Ask-YesNo
# ========================================================================
# ================================================================
#  LAPTOP REFURBISH TOOLKIT  v4.0
#  Run via Launch.bat -- requires administrator rights
#  Reports saved to USB. Nothing written to the laptop.
#
#  ASYNC ARCHITECTURE:
#    - Each background check runs in its own PS Runspace (isolated)
#    - Workers write results to a shared ConcurrentQueue[string]
#      using "ID|STATUS|RESULT" wire format
#    - A WinForms Timer on the UI thread drains the queue every 100ms
#      and calls Set-Status -- no cross-thread WinForms access ever
#    - UI-only checks (touchpad, keyboard, updates, volume, camera)
#      run synchronously on the UI thread via ShowDialog
# ================================================================
#Requires -Version 5.1

$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltinRole]::Administrator)
if (-not $IsAdmin) {
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Verb RunAs
    exit
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$Script:RootDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$Script:StCtrls  = @{}
$Script:DotCtrls = @{}
$Script:TagCtrls = @{}
$Script:ResCtrls = @{}
$Script:HwLabels = @{}

# ================================================================
#  PALETTE
# ================================================================
$Script:C = @{
    BG0        = [System.Drawing.Color]::FromArgb(10,  10,  14)
    BG1        = [System.Drawing.Color]::FromArgb(16,  16,  22)
    BG2        = [System.Drawing.Color]::FromArgb(22,  22,  32)
    BG3        = [System.Drawing.Color]::FromArgb(30,  30,  44)
    LINE       = [System.Drawing.Color]::FromArgb(38,  38,  55)
    DIM        = [System.Drawing.Color]::FromArgb(75,  75, 105)
    TEXT       = [System.Drawing.Color]::FromArgb(210, 210, 230)
    HI         = [System.Drawing.Color]::FromArgb(240, 240, 255)
    PASS       = [System.Drawing.Color]::FromArgb(52,  211, 153)
    FAIL       = [System.Drawing.Color]::FromArgb(251,  87,  87)
    WARN       = [System.Drawing.Color]::FromArgb(251, 191,  36)
    RUN        = [System.Drawing.Color]::FromArgb(99,  179, 237)
    PEND       = [System.Drawing.Color]::FromArgb(55,  55,  75)
    DARK_GREEN = [System.Drawing.Color]::FromArgb(5,   20,  15)
    DARK_BLUE  = [System.Drawing.Color]::FromArgb(5,   10,  25)
}
$C = $Script:C

# ================================================================
#  ASYNC INFRASTRUCTURE
#  Queue wire format: "ID|STATUS|RESULT"
# ================================================================
$Script:ResultQueue = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
$Script:AsyncJobs   = [System.Collections.Generic.List[object]]::new()

# Launch a self-contained scriptblock in a fresh isolated Runspace.
# The ConcurrentQueue is injected via InitialSessionState so the worker
# can enqueue results without touching any WinForms controls.
function Start-CheckJob {
    param([string]$Id, [scriptblock]$SB)

    $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    $iss.Variables.Add([System.Management.Automation.Runspaces.SessionStateVariableEntry]::new(
        'ResultQueue', $Script:ResultQueue, ''))
    $iss.Variables.Add([System.Management.Automation.Runspaces.SessionStateVariableEntry]::new(
        'RootDir', $Script:RootDir, ''))

    $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace($iss)
    $rs.ApartmentState = [System.Threading.ApartmentState]::MTA
    $rs.Open()

    $ps = [System.Management.Automation.PowerShell]::Create()
    $ps.Runspace = $rs

    # Inject Send-Result helper so workers just call Send-Result "id" "status" "result"
    [void]$ps.AddScript(@'
function Send-Result {
    param([string]$Id,[string]$St,[string]$Res)
    $ResultQueue.Enqueue("$Id|$St|$Res")
}
'@)
    [void]$ps.AddScript($SB.ToString())

    $Script:AsyncJobs.Add([pscustomobject]@{ PS=$ps; RS=$rs })
    [void]$ps.BeginInvoke()

    # Optimistically mark as running so user sees immediate feedback
    Set-Status $Id "running" "Running..."
}

# ================================================================
#  NUGET BOOTSTRAP
# ================================================================
function Install-NuGetFromUSB {
    $nugetDll    = Join-Path $Script:RootDir "modules\nuget\Microsoft.PackageManagement.NuGetProvider.dll"
    $providerDir = Join-Path $env:LOCALAPPDATA "PackageManagement\ProviderAssemblies"
    $targetDll   = Join-Path $providerDir "Microsoft.PackageManagement.NuGetProvider.dll"
    $Script:NuGetCopied = $false

    if (Get-PackageProvider -Name NuGet -ErrorAction SilentlyContinue |
        Where-Object { $_.Version -ge [version]"2.8.5.201" }) { return $true }

    if (Test-Path $nugetDll) {
        try {
            if (-not (Test-Path $providerDir)) { New-Item -ItemType Directory -Path $providerDir -Force | Out-Null }
            Copy-Item $nugetDll $targetDll -Force -ErrorAction Stop
            $Script:NuGetCopied = $true
            Import-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -ErrorAction Stop | Out-Null
            Register-EngineEvent -SourceIdentifier PowerShell.Exiting -SupportEvent -Action {
                if ($Script:NuGetCopied -and (Test-Path $targetDll)) {
                    Remove-Item $targetDll -Force -ErrorAction SilentlyContinue
                }
            } | Out-Null
            return $true
        } catch { return $false }
    }
    try {
        Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Scope CurrentUser -ErrorAction Stop | Out-Null
        return $true
    } catch { return $false }
}

# ================================================================
#  CHECK DEFINITIONS
# ================================================================
$Script:Checks = [ordered]@{
    username   = @{ Name = "Username / Password";  Tag = "USR"; Status = "pending"; Result = "-" }
    updates    = @{ Name = "Windows Updates";      Tag = "UPD"; Status = "pending"; Result = "-" }
    sleep      = @{ Name = "Disable Sleep";        Tag = "SLP"; Status = "pending"; Result = "-" }
    notifs     = @{ Name = "Disable Suggestions";  Tag = "NTF"; Status = "pending"; Result = "-" }
    activation = @{ Name = "Windows Activation";   Tag = "ACT"; Status = "pending"; Result = "-" }
    wifi       = @{ Name = "WiFi";                 Tag = "WIF"; Status = "pending"; Result = "-" }
    ethernet   = @{ Name = "Ethernet";             Tag = "ETH"; Status = "pending"; Result = "-" }
    touchpad   = @{ Name = "Touchpad";             Tag = "TCH"; Status = "pending"; Result = "-" }
    keyboard   = @{ Name = "Keyboard";             Tag = "KBD"; Status = "pending"; Result = "-" }
    volume     = @{ Name = "Volume / Audio";       Tag = "VOL"; Status = "pending"; Result = "-" }
    camera     = @{ Name = "Camera";               Tag = "CAM"; Status = "pending"; Result = "-" }
}

# ================================================================
#  STATUS UPDATER -- ALWAYS called on the UI thread (via Timer or direct)
# ================================================================
function Set-Status {
    param([string]$Id, [string]$St, [string]$Res)

    if ($Script:Checks.Contains($Id)) {
        $Script:Checks[$Id].Status = $St
        $Script:Checks[$Id].Result = $Res
    }

    $col = switch ($St) {
        "pass"    { $Script:C.PASS }; "fail" { $Script:C.FAIL }
        "warn"    { $Script:C.WARN }; "running" { $Script:C.RUN }
        default   { $Script:C.DIM }
    }
    $stTxt = switch ($St) {
        "pass"    {"PASS"}; "fail" {"FAIL"}; "warn" {"WARN"}; "running" {"..."}; default {"----"}
    }

    $dot = $Script:DotCtrls[$Id]
    if ($dot) {
        $dot.BackColor                  = $col
        $Script:TagCtrls[$Id].ForeColor = $col
        $Script:ResCtrls[$Id].Text      = $Res
        $Script:ResCtrls[$Id].ForeColor = $col
        $Script:StCtrls[$Id].Text       = $stTxt
        $Script:StCtrls[$Id].ForeColor  = $col
    }

    # Live-update header chips
    if ($Id -eq "serial" -and $Script:HwLabels["serial"]) {
        $Script:HwLabels["serial"].Text = "S/N: $Res"
    }
    if ($Id -eq "battery" -and $Script:HwLabels["battery"]) {
        $pct = ($Res -split '\s')[0]
        $Script:HwLabels["battery"].Text      = "Bat: $pct"
        $Script:HwLabels["battery"].ForeColor = $col
    }

    [System.Windows.Forms.Application]::DoEvents()
}

function Ask-YesNo {
    param([string]$T, [string]$M)
    return ([System.Windows.Forms.MessageBox]::Show($M, $T,
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Question) -eq [System.Windows.Forms.DialogResult]::Yes)
}

# ================================================================

# ========================================================================
# END CHUNK 1 of 6
# ========================================================================