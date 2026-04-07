# IMPORTS / PALETTE / CONSTANTS / Start-CheckJob / Send-Result / NuGet / Checks / Set-Status / Ask-YesNo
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

#  PALETTE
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

#  ASYNC INFRASTRUCTURE
#  Queue wire format: "ID|STATUS|RESULT"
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

#  NUGET BOOTSTRAP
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

#  CHECK DEFINITIONS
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

#  STATUS UPDATER -- ALWAYS called on the UI thread (via Timer or direct)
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


# SCRIPTBLOCKS: SB_Username / SB_Activation / SB_Sleep / SB_Notifs / SB_WiFi / SB_Ethernet / SB_Serial / SB_Battery
#  BACKGROUND CHECK SCRIPTBLOCKS
#  Rules:
#   - NO $Script: variables (different runspace, they don't exist)
#   - NO WinForms control access
#   - Only call Send-Result to report back
#   - $Script:RootDir is injected and available as $Script:RootDir

$SB_Username = {
    Send-Result "username" "running" "Checking..."
    $user   = $env:USERNAME
    $uOk    = ($user -eq "Gebruiker")
    $noPass = $false
    try {
        $out    = net user $user 2>&1 | Out-String
        $noPass = ($out -match "Password required\s+No") -or ($out -match "Wachtwoord vereist\s+Nee")
    } catch {}
    if      ( $uOk -and  $noPass) { Send-Result "username" "pass" "User OK  |  No password OK" }
    elseif  ( $uOk -and !$noPass) { Send-Result "username" "warn" "User OK  |  Password is set!" }
    elseif  (!$uOk -and  $noPass) { Send-Result "username" "fail" "User='$user' (need: Gebruiker)  |  No password" }
    else                           { Send-Result "username" "fail" "User='$user' (need: Gebruiker)  |  Has password!" }
}

$SB_Activation = {
    Send-Result "activation" "running" "Querying..."
    try {
        $status = (Get-WmiObject -Query "SELECT LicenseStatus FROM SoftwareLicensingProduct WHERE PartialProductKey IS NOT NULL AND Name LIKE 'Windows%'" -ErrorAction Stop |
                   Select-Object -First 1).LicenseStatus
        switch ($status) {
            1       { Send-Result "activation" "pass" "Activated" }
            5       { Send-Result "activation" "warn" "Grace / notification mode" }
            $null   { Send-Result "activation" "warn" "No license found" }
            default { Send-Result "activation" "fail" "NOT activated  (code: $status)" }
        }
    } catch { Send-Result "activation" "fail" "Query error: $_" }
}

$SB_Sleep = {
    Send-Result "sleep" "running" "Applying..."
    try {
        powercfg /change standby-timeout-ac   0 2>$null
        powercfg /change standby-timeout-dc   0 2>$null
        powercfg /change hibernate-timeout-ac 0 2>$null
        powercfg /change hibernate-timeout-dc 0 2>$null
        powercfg /change monitor-timeout-ac   0 2>$null
        powercfg /change monitor-timeout-dc   0 2>$null
        powercfg /h off                         2>$null
        Send-Result "sleep" "pass" "Sleep + hibernate + screen-off disabled (AC + DC)"
    } catch { Send-Result "sleep" "fail" "Error: $_" }
}

$SB_Notifs = {
    Send-Result "notifs" "running" "Writing registry..."
    try {
        $p1 = "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\UserProfileEngagement"
        $p2 = "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager"
        if (!(Test-Path $p1)) { New-Item -Path $p1 -Force | Out-Null }
        Set-ItemProperty -Path $p1 -Name "ScoobeSystemSettingEnabled" -Value 0 -Type DWord
        if (!(Test-Path $p2)) { New-Item -Path $p2 -Force | Out-Null }
        foreach ($n in @("SoftLandingEnabled","SubscribedContent-338389Enabled",
                         "SubscribedContent-338388Enabled","SubscribedContent-353698Enabled",
                         "SystemPaneSuggestionsEnabled","SilentInstalledAppsEnabled")) {
            Set-ItemProperty -Path $p2 -Name $n -Value 0 -Type DWord
        }
        Send-Result "notifs" "pass" "Tips + suggestions disabled"
    } catch { Send-Result "notifs" "fail" "Registry error: $_" }
}

$SB_WiFi = {
    Send-Result "wifi" "running" "Checking adapter..."
    $a = Get-NetAdapter | Where-Object {
        $_.PhysicalMediaType -like "*802.11*" -or
        $_.InterfaceDescription -like "*Wireless*" -or
        $_.InterfaceDescription -like "*Wi-Fi*" -or
        $_.Name -like "*Wi-Fi*"
    } | Select-Object -First 1

    if (!$a)                { Send-Result "wifi" "fail" "No WiFi adapter found"; return }
    if ($a.Status -ne "Up") { Send-Result "wifi" "warn" "Adapter found but not connected"; return }

    # SSID + signal via netsh
    $signal = ""; $ssid = $a.Name
    try {
        $wlan = netsh wlan show interfaces 2>$null | Out-String
        if ($wlan -match "Signal\s*:\s*(\d+)%")    { $signal = "  Sig:$($Matches[1])%" }
        if ($wlan -match "SSID\s*:\s*(.+)
?
")   { $ssid   = $Matches[1].Trim() }
    } catch {}

    # Gateway: use DestinationPrefix 0.0.0.0/0 -- more reliable than metric filter
    $gw = $null
    try {
        $gw = (Get-NetRoute -AddressFamily IPv4 -DestinationPrefix "0.0.0.0/0" -ErrorAction SilentlyContinue |
               Sort-Object RouteMetric | Select-Object -First 1).NextHop
    } catch {}

    # Ping helper using .NET -- works in any runspace, no module needed
    function DoPings([string]$Target, [int]$Count=8, [int]$TimeoutMs=1000) {
        $ping = New-Object System.Net.NetworkInformation.Ping
        $opts = New-Object System.Net.NetworkInformation.PingOptions
        $opts.DontFragment = $true
        $buf  = [byte[]]::new(32)
        $ms   = [System.Collections.Generic.List[long]]::new()
        for ($i=0; $i -lt $Count; $i++) {
            try {
                $r = $ping.Send($Target, $TimeoutMs, $buf, $opts)
                if ($r.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                    $ms.Add($r.RoundtripTime)
                }
            } catch {}
        }
        $ping.Dispose()
        $recv = $ms.Count
        if ($recv -eq 0) { return @{Loss=100;Avg=0;Jit=0;Ok=$false} }
        $loss = [math]::Round((($Count - $recv) / $Count) * 100)
        $avg  = [math]::Round(($ms | Measure-Object -Average).Average, 1)
        $jit  = if ($recv -gt 1) {
                    [math]::Round(($ms | Measure-Object -Maximum).Maximum - ($ms | Measure-Object -Minimum).Minimum, 1)
                } else { 0 }
        return @{Loss=$loss; Avg=$avg; Jit=$jit; Ok=$true}
    }

    # Gateway check
    $gwOk = $false
    if ($gw -and $gw -ne "0.0.0.0") {
        Send-Result "wifi" "running" "Pinging gateway ($gw)..."
        $gwR = DoPings $gw 4 500
        $gwOk = $gwR.Ok
    }

    # Internet: try 3 targets, use first that responds
    $targets = @("8.8.8.8","1.1.1.1","9.9.9.9")
    $netS = $null
    foreach ($t in $targets) {
        Send-Result "wifi" "running" "Pinging $t (8 pings)..."
        $r = DoPings $t 8 1000
        if ($r.Ok) { $netS = $r; break }
    }
    if (!$netS) { $netS = @{Loss=100;Avg=0;Jit=0;Ok=$false} }


    # Accurate bandwidth measurement -- mimics Cloudflare's multi-sample approach.
    # Download: 4 transfers (1MB warmup + 3x25MB), discard slowest, median of rest.
    # Upload:   3 transfers (1MB warmup + 2x5MB), discard slowest, median of rest.
    # Uses HttpWebRequest to measure only transfer time, not connection setup.
    function MeasureBandwidth([string]$Id) {

        function OneDownload([long]$Bytes, [int]$TimeoutMs=20000) {
            try {
                $req = [System.Net.HttpWebRequest]::Create(
                    "https://speed.cloudflare.com/__down?bytes=$Bytes")
                $req.Method  = "GET"
                $req.Timeout = $TimeoutMs
                $req.Headers.Add("User-Agent","LaptopToolkit/4.0")
                $resp = $req.GetResponse()
                $stream = $resp.GetResponseStream()
                $buf = [byte[]]::new(65536)
                $total = 0L
                $sw = [System.Diagnostics.Stopwatch]::StartNew()
                while ($true) {
                    $read = $stream.Read($buf, 0, $buf.Length)
                    if ($read -le 0) { break }
                    $total += $read
                }
                $sw.Stop()
                $stream.Close(); $resp.Close()
                $secs = $sw.Elapsed.TotalSeconds
                if ($secs -gt 0.1 -and $total -gt 0) {
                    return ($total * 8) / $secs / 1000000   # Mbps
                }
            } catch {}
            return 0
        }

        function OneUpload([long]$Bytes, [int]$TimeoutMs=20000) {
            try {
                $req = [System.Net.HttpWebRequest]::Create(
                    "https://speed.cloudflare.com/__up")
                $req.Method        = "POST"
                $req.Timeout       = $TimeoutMs
                $req.ContentLength = $Bytes
                $req.ContentType   = "application/octet-stream"
                $req.Headers.Add("User-Agent","LaptopToolkit/4.0")
                $stream = $req.GetRequestStream()
                $buf    = [byte[]]::new(65536)
                $rng    = [System.Security.Cryptography.RandomNumberGenerator]::Create()
                $sent   = 0L
                $sw     = [System.Diagnostics.Stopwatch]::StartNew()
                while ($sent -lt $Bytes) {
                    $chunk = [math]::Min(65536, $Bytes - $sent)
                    $rng.GetBytes($buf, 0, $chunk)
                    $stream.Write($buf, 0, $chunk)
                    $sent += $chunk
                }
                $stream.Close()
                $null = $req.GetResponse()
                $sw.Stop()
                $rng.Dispose()
                $secs = $sw.Elapsed.TotalSeconds
                if ($secs -gt 0.1 -and $sent -gt 0) {
                    return ($sent * 8) / $secs / 1000000   # Mbps
                }
            } catch {}
            return 0
        }

        function Median([double[]]$vals) {
            $s = $vals | Sort-Object
            $n = $s.Count
            if ($n -eq 0) { return 0 }
            if ($n % 2 -eq 1) { return $s[[int]($n/2)] }
            return ($s[$n/2 - 1] + $s[$n/2]) / 2
        }

        # --- Download ---
        Send-Result $Id "running" "Measuring download (warmup)..."
        $null = OneDownload 1000000   # 1MB warmup -- discard

        $dlSamples = [System.Collections.Generic.List[double]]::new()
        foreach ($sz in @(25000000, 25000000, 25000000)) {
            Send-Result $Id "running" "Measuring download ($([math]::Round($sz/1MB))MB)..."
            $r = OneDownload $sz
            if ($r -gt 0) { $dlSamples.Add($r) }
        }
        $dlMbps = if ($dlSamples.Count -gt 0) {
            # Drop slowest sample (TCP still ramping up on first real transfer)
            $arr = ($dlSamples | Sort-Object)[1..($dlSamples.Count-1)]
            [math]::Round((Median $arr), 1)
        } else { 0 }

        # --- Upload ---
        Send-Result $Id "running" "Measuring upload (warmup)..."
        $null = OneUpload 1000000   # 1MB warmup -- discard

        $ulSamples = [System.Collections.Generic.List[double]]::new()
        foreach ($sz in @(5000000, 5000000)) {
            Send-Result $Id "running" "Measuring upload ($([math]::Round($sz/1MB))MB)..."
            $r = OneUpload $sz
            if ($r -gt 0) { $ulSamples.Add($r) }
        }
        $ulMbps = if ($ulSamples.Count -gt 0) {
            [math]::Round((Median $ulSamples), 1)
        } else { 0 }

        return @{ Dl=$dlMbps; Ul=$ulMbps }
    }


    $stats = "  Loss:$($netS.Loss)%  Avg:$($netS.Avg)ms  Jit:$($netS.Jit)ms"

    if ($netS.Ok) {
        $bw = MeasureBandwidth "wifi"
        $bwStr = ""
        if ($bw.Dl -gt 0 -or $bw.Ul -gt 0) {
            $bwStr = "  DL:$($bw.Dl)Mbps  UL:$($bw.Ul)Mbps"
        }
        if      ($netS.Loss -eq 0)  { Send-Result "wifi" "pass" "$ssid$signal$stats$bwStr" }
        elseif  ($netS.Loss -le 10) { Send-Result "wifi" "warn" "$ssid$signal$stats$bwStr  (some loss)" }
        else                        { Send-Result "wifi" "fail" "$ssid$signal$stats$bwStr  (HIGH LOSS)" }

    } elseif ($gwOk) {
        Send-Result "wifi" "warn" "$ssid$signal  |  Gateway OK but no internet (all targets blocked)"
    } else {
        Send-Result "wifi" "fail" "$ssid$signal  |  No gateway or internet response"
    }
}

$SB_Ethernet = {
    Send-Result "ethernet" "running" "Checking adapter..."
    $a = Get-NetAdapter | Where-Object {
        $_.PhysicalMediaType -notlike "*802.11*" -and
        $_.InterfaceDescription -notlike "*Wireless*" -and
        $_.InterfaceDescription -notlike "*Wi-Fi*" -and
        $_.InterfaceDescription -notlike "*Loopback*" -and
        $_.InterfaceDescription -notlike "*Virtual*" -and
        ($_.InterfaceDescription -like "*Ethernet*" -or $_.Name -like "*Ethernet*" -or $_.Name -like "*LAN*")
    } | Select-Object -First 1

    if (!$a)                { Send-Result "ethernet" "warn" "No ethernet adapter detected"; return }
    if ($a.Status -ne "Up") { Send-Result "ethernet" "warn" "Adapter found but cable not connected"; return }

    $speed = ""
    try { if ($a.LinkSpeed) { $speed = "  $([math]::Round($a.LinkSpeed/1000000))Mbps" } } catch {}

    # Gateway
    $gw = $null
    try {
        $gw = (Get-NetRoute -AddressFamily IPv4 -DestinationPrefix "0.0.0.0/0" -ErrorAction SilentlyContinue |
               Where-Object { $_.InterfaceAlias -eq $a.Name } |
               Sort-Object RouteMetric | Select-Object -First 1).NextHop
        if (-not $gw) {
            $gw = (Get-NetRoute -AddressFamily IPv4 -DestinationPrefix "0.0.0.0/0" -ErrorAction SilentlyContinue |
                   Sort-Object RouteMetric | Select-Object -First 1).NextHop
        }
    } catch {}

    function DoPings([string]$Target, [int]$Count=8, [int]$TimeoutMs=1000) {
        $ping = New-Object System.Net.NetworkInformation.Ping
        $opts = New-Object System.Net.NetworkInformation.PingOptions
        $opts.DontFragment = $true
        $buf  = [byte[]]::new(32)
        $ms   = [System.Collections.Generic.List[long]]::new()
        for ($i=0; $i -lt $Count; $i++) {
            try {
                $r = $ping.Send($Target, $TimeoutMs, $buf, $opts)
                if ($r.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                    $ms.Add($r.RoundtripTime)
                }
            } catch {}
        }
        $ping.Dispose()
        $recv = $ms.Count
        if ($recv -eq 0) { return @{Loss=100;Avg=0;Jit=0;Ok=$false} }
        $loss = [math]::Round((($Count - $recv) / $Count) * 100)
        $avg  = [math]::Round(($ms | Measure-Object -Average).Average, 1)
        $jit  = if ($recv -gt 1) {
                    [math]::Round(($ms | Measure-Object -Maximum).Maximum - ($ms | Measure-Object -Minimum).Minimum, 1)
                } else { 0 }
        return @{Loss=$loss; Avg=$avg; Jit=$jit; Ok=$true}
    }

    $gwOk = $false
    if ($gw -and $gw -ne "0.0.0.0") {
        Send-Result "ethernet" "running" "Pinging gateway ($gw)..."
        $gwOk = (DoPings $gw 4 500).Ok
    }

    $targets = @("8.8.8.8","1.1.1.1","9.9.9.9")
    $netS = $null
    foreach ($t in $targets) {
        Send-Result "ethernet" "running" "Pinging $t (8 pings)..."
        $r = DoPings $t 8 1000
        if ($r.Ok) { $netS = $r; break }
    }
    if (!$netS) { $netS = @{Loss=100;Avg=0;Jit=0;Ok=$false} }


    # Accurate bandwidth measurement -- mimics Cloudflare's multi-sample approach.
    # Download: 4 transfers (1MB warmup + 3x25MB), discard slowest, median of rest.
    # Upload:   3 transfers (1MB warmup + 2x5MB), discard slowest, median of rest.
    # Uses HttpWebRequest to measure only transfer time, not connection setup.
    function MeasureBandwidth([string]$Id) {

        function OneDownload([long]$Bytes, [int]$TimeoutMs=20000) {
            try {
                $req = [System.Net.HttpWebRequest]::Create(
                    "https://speed.cloudflare.com/__down?bytes=$Bytes")
                $req.Method  = "GET"
                $req.Timeout = $TimeoutMs
                $req.Headers.Add("User-Agent","LaptopToolkit/4.0")
                $resp = $req.GetResponse()
                $stream = $resp.GetResponseStream()
                $buf = [byte[]]::new(65536)
                $total = 0L
                $sw = [System.Diagnostics.Stopwatch]::StartNew()
                while ($true) {
                    $read = $stream.Read($buf, 0, $buf.Length)
                    if ($read -le 0) { break }
                    $total += $read
                }
                $sw.Stop()
                $stream.Close(); $resp.Close()
                $secs = $sw.Elapsed.TotalSeconds
                if ($secs -gt 0.1 -and $total -gt 0) {
                    return ($total * 8) / $secs / 1000000   # Mbps
                }
            } catch {}
            return 0
        }

        function OneUpload([long]$Bytes, [int]$TimeoutMs=20000) {
            try {
                $req = [System.Net.HttpWebRequest]::Create(
                    "https://speed.cloudflare.com/__up")
                $req.Method        = "POST"
                $req.Timeout       = $TimeoutMs
                $req.ContentLength = $Bytes
                $req.ContentType   = "application/octet-stream"
                $req.Headers.Add("User-Agent","LaptopToolkit/4.0")
                $stream = $req.GetRequestStream()
                $buf    = [byte[]]::new(65536)
                $rng    = [System.Security.Cryptography.RandomNumberGenerator]::Create()
                $sent   = 0L
                $sw     = [System.Diagnostics.Stopwatch]::StartNew()
                while ($sent -lt $Bytes) {
                    $chunk = [math]::Min(65536, $Bytes - $sent)
                    $rng.GetBytes($buf, 0, $chunk)
                    $stream.Write($buf, 0, $chunk)
                    $sent += $chunk
                }
                $stream.Close()
                $null = $req.GetResponse()
                $sw.Stop()
                $rng.Dispose()
                $secs = $sw.Elapsed.TotalSeconds
                if ($secs -gt 0.1 -and $sent -gt 0) {
                    return ($sent * 8) / $secs / 1000000   # Mbps
                }
            } catch {}
            return 0
        }

        function Median([double[]]$vals) {
            $s = $vals | Sort-Object
            $n = $s.Count
            if ($n -eq 0) { return 0 }
            if ($n % 2 -eq 1) { return $s[[int]($n/2)] }
            return ($s[$n/2 - 1] + $s[$n/2]) / 2
        }

        # --- Download ---
        Send-Result $Id "running" "Measuring download (warmup)..."
        $null = OneDownload 1000000   # 1MB warmup -- discard

        $dlSamples = [System.Collections.Generic.List[double]]::new()
        foreach ($sz in @(25000000, 25000000, 25000000)) {
            Send-Result $Id "running" "Measuring download ($([math]::Round($sz/1MB))MB)..."
            $r = OneDownload $sz
            if ($r -gt 0) { $dlSamples.Add($r) }
        }
        $dlMbps = if ($dlSamples.Count -gt 0) {
            # Drop slowest sample (TCP still ramping up on first real transfer)
            $arr = ($dlSamples | Sort-Object)[1..($dlSamples.Count-1)]
            [math]::Round((Median $arr), 1)
        } else { 0 }

        # --- Upload ---
        Send-Result $Id "running" "Measuring upload (warmup)..."
        $null = OneUpload 1000000   # 1MB warmup -- discard

        $ulSamples = [System.Collections.Generic.List[double]]::new()
        foreach ($sz in @(5000000, 5000000)) {
            Send-Result $Id "running" "Measuring upload ($([math]::Round($sz/1MB))MB)..."
            $r = OneUpload $sz
            if ($r -gt 0) { $ulSamples.Add($r) }
        }
        $ulMbps = if ($ulSamples.Count -gt 0) {
            [math]::Round((Median $ulSamples), 1)
        } else { 0 }

        return @{ Dl=$dlMbps; Ul=$ulMbps }
    }


    $stats = "  Loss:$($netS.Loss)%  Avg:$($netS.Avg)ms  Jit:$($netS.Jit)ms"
    $name  = "$($a.Name)$speed"

    if ($netS.Ok) {
        $bw = MeasureBandwidth "ethernet"
        $bwStr = ""
        if ($bw.Dl -gt 0 -or $bw.Ul -gt 0) {
            $bwStr = "  DL:$($bw.Dl)Mbps  UL:$($bw.Ul)Mbps"
        }
        if      ($netS.Loss -eq 0)  { Send-Result "ethernet" "pass" "$name$stats$bwStr" }
        elseif  ($netS.Loss -le 10) { Send-Result "ethernet" "warn" "$name$stats$bwStr  (some loss)" }
        else                        { Send-Result "ethernet" "fail" "$name$stats$bwStr  (HIGH LOSS)" }

    } elseif ($gwOk) {
        Send-Result "ethernet" "warn" "$name  |  Gateway OK but no internet"
    } else {
        Send-Result "ethernet" "fail" "$name  |  No gateway or internet response"
    }
}

$SB_Serial = {
    $sn = (Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue).SerialNumber
    if ($sn -and $sn.Trim() -ne "" -and
        $sn -notmatch "(?i)(O\.E\.M\.|Default string|To be filled|Not Specified)") {
        Send-Result "serial" "pass" $sn.Trim()
        $ResultQueue.Enqueue("header_serial|pass|$($sn.Trim())")
    } else {
        Send-Result "serial" "warn" "OEM placeholder / not available"
        $ResultQueue.Enqueue("header_serial|warn|N/A")
    }
}

$SB_Battery = {
    try {
        $st = Get-CimInstance -Namespace root\wmi -ClassName BatteryStaticData          -EA Stop
        $fc = Get-CimInstance -Namespace root\wmi -ClassName BatteryFullChargedCapacity -EA Stop
        $d  = [int]$st.DesignedCapacity; $f = [int]$fc.FullChargedCapacity
        if ($d -gt 0 -and $f -gt 0) {
            $p   = [math]::Round(($f / $d) * 100, 1)
            $lvl = if ($p -ge 80) {"pass"} elseif ($p -ge 60) {"warn"} else {"fail"}
            Send-Result "battery" $lvl "$p%  (Full: $f mWh / Design: $d mWh)"
            $ResultQueue.Enqueue("header_battery|$lvl|$p%")
            return
        }
    } catch {}
    $rpt = "$env:TEMP\tbatt_toolkit.html"
    try {
        powercfg /batteryreport /output $rpt 2>$null
        if (Test-Path $rpt) {
            $h  = Get-Content $rpt -Raw -Encoding UTF8
            Remove-Item $rpt -Force -EA SilentlyContinue
            $dm = [regex]::Match($h, '(?i)DESIGN CAPACITY[\s\S]{0,300}?([\d][0-9,\.]+)\s*mWh')
            $fm = [regex]::Match($h, '(?i)FULL CHARGE CAPACITY[\s\S]{0,300}?([\d][0-9,\.]+)\s*mWh')
            if ($dm.Success -and $fm.Success) {
                $d   = [int]($dm.Groups[1].Value -replace '[,\. ]','')
                $f   = [int]($fm.Groups[1].Value -replace '[,\. ]','')
                if ($d -gt 0) {
                    $p   = [math]::Round(($f / $d) * 100, 1)
                    $lvl = if ($p -ge 80) {"pass"} elseif ($p -ge 60) {"warn"} else {"fail"}
                    Send-Result "battery" $lvl "$p%  (Full: $f mWh / Design: $d mWh)"
                    $ResultQueue.Enqueue("header_battery|$lvl|$p%")
                    return
                }
            }
        }
    } catch {}
    Send-Result "battery" "warn" "Could not read -- run 'powercfg /batteryreport' manually"
    $ResultQueue.Enqueue("header_battery|warn|N/A")
}

# INVOKE-CHECK / CHECK-* FUNCTIONS / Show-SpeedTestWindow

#  INVOKE-CHECK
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

#  UI-THREAD CHECK FUNCTIONS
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

#  SPEED TEST WINDOW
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


#  UPDATES WINDOW

# Show-UpdatesWindow / Show-TouchpadTester / Show-KeyboardTester / Show-Extras / Export-Report
function Show-UpdatesWindow {
    $modRoot = Join-Path $Script:RootDir "modules"
    $modPath = Join-Path $modRoot "PSWindowsUpdate"

    $uf = New-Object System.Windows.Forms.Form
    $uf.Text="Windows Update Check"; $uf.ClientSize=New-Object System.Drawing.Size(700,420)
    $uf.StartPosition="CenterScreen"; $uf.BackColor=$Script:C.BG0
    $uf.FormBorderStyle="FixedDialog"; $uf.MaximizeBox=$false

    $lTitle=New-Object System.Windows.Forms.Label; $lTitle.Text="WINDOWS UPDATE"; $lTitle.AutoSize=$true
    $lTitle.Font=New-Object System.Drawing.Font("Consolas",11,[System.Drawing.FontStyle]::Bold)
    $lTitle.ForeColor=$Script:C.HI; $lTitle.Location=New-Object System.Drawing.Point(14,12)
    $uf.Controls.Add($lTitle)

    $lStatus=New-Object System.Windows.Forms.Label
    $lStatus.Text="Click CHECK to query Windows Update..."
    $lStatus.Font=New-Object System.Drawing.Font("Consolas",8); $lStatus.ForeColor=$Script:C.DIM
    $lStatus.Location=New-Object System.Drawing.Point(14,38); $lStatus.Size=New-Object System.Drawing.Size(670,16)
    $uf.Controls.Add($lStatus)

    $listBox=New-Object System.Windows.Forms.ListBox
    $listBox.Location=New-Object System.Drawing.Point(14,60); $listBox.Size=New-Object System.Drawing.Size(670,300)
    $listBox.Font=New-Object System.Drawing.Font("Consolas",8); $listBox.BackColor=$Script:C.BG1
    $listBox.ForeColor=$Script:C.TEXT; $listBox.BorderStyle="None"; $listBox.SelectionMode="None"
    $uf.Controls.Add($listBox)

    $c_run=$Script:C.RUN; $c_pass=$Script:C.PASS; $c_fail=$Script:C.FAIL; $c_warn=$Script:C.WARN

    $bCheck=New-Object System.Windows.Forms.Button; $bCheck.Text="CHECK"
    $bCheck.Size=New-Object System.Drawing.Size(100,30); $bCheck.Location=New-Object System.Drawing.Point(14,374)
    $bCheck.Font=New-Object System.Drawing.Font("Consolas",9,[System.Drawing.FontStyle]::Bold)
    $bCheck.BackColor=$c_run; $bCheck.ForeColor=$Script:C.DARK_BLUE; $bCheck.FlatStyle="Flat"
    $bCheck.FlatAppearance.BorderSize=0; $uf.Controls.Add($bCheck)

    $bTrigger=New-Object System.Windows.Forms.Button; $bTrigger.Text="TRIGGER INSTALL"
    $bTrigger.Size=New-Object System.Drawing.Size(150,30); $bTrigger.Location=New-Object System.Drawing.Point(124,374)
    $bTrigger.Font=New-Object System.Drawing.Font("Consolas",9,[System.Drawing.FontStyle]::Bold)
    $bTrigger.BackColor=$Script:C.BG3; $bTrigger.ForeColor=$Script:C.TEXT; $bTrigger.FlatStyle="Flat"
    $bTrigger.FlatAppearance.BorderColor=$Script:C.LINE; $bTrigger.FlatAppearance.BorderSize=1
    $uf.Controls.Add($bTrigger)

    $bClose=New-Object System.Windows.Forms.Button; $bClose.Text="CLOSE"
    $bClose.Size=New-Object System.Drawing.Size(90,30); $bClose.Location=New-Object System.Drawing.Point(596,374)
    $bClose.Font=New-Object System.Drawing.Font("Consolas",9,[System.Drawing.FontStyle]::Bold)
    $bClose.BackColor=$Script:C.BG3; $bClose.ForeColor=$Script:C.TEXT; $bClose.FlatStyle="Flat"
    $bClose.FlatAppearance.BorderColor=$Script:C.LINE; $bClose.FlatAppearance.BorderSize=1
    $bClose.Add_Click({$uf.Close()}); $uf.Controls.Add($bClose)

    $bCheck.Add_Click({
        $bCheck.Enabled=$false; $listBox.Items.Clear()
        $lStatus.ForeColor=$c_run; $lStatus.Text="Bootstrapping NuGet..."
        [System.Windows.Forms.Application]::DoEvents()
        try {
            if (-not (Install-NuGetFromUSB)) { throw "NuGet provider unavailable" }
            if (-not (Test-Path $modPath)) {
                $lStatus.Text="Downloading PSWindowsUpdate to USB..."
                [System.Windows.Forms.Application]::DoEvents()
                if (-not (Test-Path $modRoot)) { New-Item -ItemType Directory -Path $modRoot -Force | Out-Null }
                Save-Module -Name PSWindowsUpdate -Path $modRoot -Force -ErrorAction Stop
            }
            if (-not ($env:PSModulePath -like "*$modRoot*")) { $env:PSModulePath="$modRoot;$env:PSModulePath" }
            Import-Module PSWindowsUpdate -ErrorAction Stop
            $lStatus.Text="Querying Microsoft Update servers..."
            [System.Windows.Forms.Application]::DoEvents()
            $updates=@(Get-WindowsUpdate -MicrosoftUpdate -ErrorAction Stop)
            $n=$updates.Count; $listBox.Items.Clear()
            if ($n -eq 0) {
                $listBox.Items.Add("  [OK]  System is up to date.")
                $lStatus.Text="Up to date  (0 pending)"; $lStatus.ForeColor=$c_pass
                Set-Status "updates" "pass" "Up to date  (0 pending)"
            } else {
                foreach ($u in $updates) {
                    $kn=if($u.KBArticleIDs-and$u.KBArticleIDs.Count-gt 0){" [KB$($u.KBArticleIDs[0])]"}else{""}
                    $sz=try{$b=[long]$u.MaxDownloadSize;if($b-gt 0){"  ($([math]::Round($b/1048576,1)) MB)"}else{""}}catch{""}
                    $listBox.Items.Add("  $($u.Title)$kn$sz")
                }
                $lStatus.Text="$n update(s) pending"; $lStatus.ForeColor=$c_fail
                Set-Status "updates" "fail" "$n pending -- see update window"
            }
        } catch {
            $listBox.Items.Add("  ERROR: $($_.Exception.Message)")
            $lStatus.Text="Query failed"; $lStatus.ForeColor=$c_warn
            Set-Status "updates" "warn" "Query failed -- open Windows Update manually"
        }
        $bCheck.Enabled=$true
    }.GetNewClosure())

    $bTrigger.Add_Click({
        $lStatus.Text="Triggering..."; $lStatus.ForeColor=$c_run
        [System.Windows.Forms.Application]::DoEvents()
        & wuauclt.exe /detectnow 2>&1 | Out-Null; Start-Sleep -Seconds 2
        Start-Process "UsoClient.exe" -ArgumentList "StartScan"     -NoNewWindow -Wait -EA SilentlyContinue
        Start-Process "UsoClient.exe" -ArgumentList "StartDownload" -NoNewWindow       -EA SilentlyContinue
        Start-Process "UsoClient.exe" -ArgumentList "StartInstall"  -NoNewWindow       -EA SilentlyContinue
        $lStatus.Text="Triggered -- check Settings > Windows Update"; $lStatus.ForeColor=$c_pass
    }.GetNewClosure())

    [void]$uf.ShowDialog()
}

#  TOUCHPAD TESTER
function Show-TouchpadTester {
    $cbg0=$Script:C.BG0; $cbg1=$Script:C.BG1; $cbg2=$Script:C.BG2; $cbg3=$Script:C.BG3
    $chi=$Script:C.HI; $ctxt=$Script:C.TEXT; $cdim=$Script:C.DIM
    $cpass=$Script:C.PASS; $cwarn=$Script:C.WARN; $crun=$Script:C.RUN
    $cline=$Script:C.LINE; $cdg=$Script:C.DARK_GREEN

    $tf=New-Object System.Windows.Forms.Form; $tf.Text="Touchpad Tester"
    $tf.ClientSize=New-Object System.Drawing.Size(615,475); $tf.StartPosition="CenterScreen"
    $tf.BackColor=$cbg0; $tf.FormBorderStyle="FixedDialog"; $tf.MaximizeBox=$false

    $pInst=New-Object System.Windows.Forms.Panel
    $pInst.Location=New-Object System.Drawing.Point(8,8); $pInst.Size=New-Object System.Drawing.Size(185,420)
    $pInst.BackColor=$cbg1; $tf.Controls.Add($pInst)

    $lh=New-Object System.Windows.Forms.Label; $lh.Text="TEST STEPS"; $lh.AutoSize=$true
    $lh.Font=New-Object System.Drawing.Font("Consolas",9,[System.Drawing.FontStyle]::Bold)
    $lh.ForeColor=$chi; $lh.Location=New-Object System.Drawing.Point(10,10); $pInst.Controls.Add($lh)

    $sy=36
    foreach ($s in @("1. Move finger on`n   the draw area","2. Draw a circle or`n   write something",
                     "3. Two-finger scroll`n   (up/down)","4. Right-click:`n   two-finger tap",
                     "5. Left-click`n   somewhere","6. CLEAR to reset`n   and retry")) {
        $l=New-Object System.Windows.Forms.Label; $l.Text=$s
        $l.Font=New-Object System.Drawing.Font("Segoe UI",8); $l.ForeColor=$ctxt
        $l.Location=New-Object System.Drawing.Point(10,$sy); $l.Size=New-Object System.Drawing.Size(165,50)
        $pInst.Controls.Add($l); $sy+=56
    }

    $lDet=New-Object System.Windows.Forms.Label; $lDet.Text="DETECTED:"; $lDet.AutoSize=$true
    $lDet.Font=New-Object System.Drawing.Font("Consolas",8,[System.Drawing.FontStyle]::Bold)
    $lDet.ForeColor=$cdim; $lDet.Location=New-Object System.Drawing.Point(10,380); $pInst.Controls.Add($lDet)

    $lGV=New-Object System.Windows.Forms.Label; $lGV.Text="none yet"
    $lGV.Font=New-Object System.Drawing.Font("Consolas",7); $lGV.ForeColor=$cdim
    $lGV.Location=New-Object System.Drawing.Point(10,398); $lGV.Size=New-Object System.Drawing.Size(165,18)
    $pInst.Controls.Add($lGV)

    $Script:TPBitmap=New-Object System.Drawing.Bitmap(400,390)
    $Script:TPGfx=[System.Drawing.Graphics]::FromImage($Script:TPBitmap)
    $Script:TPGfx.Clear($cbg2); $Script:TPDrawing=$false; $Script:TPLastPt=$null; $Script:TPClickCount=0
    $dp=New-Object System.Drawing.Pen($cpass,2); $db=New-Object System.Drawing.SolidBrush($crun)

    $cv=New-Object System.Windows.Forms.Panel; $cv.Location=New-Object System.Drawing.Point(200,8)
    $cv.Size=New-Object System.Drawing.Size(400,390); $cv.BackColor=$cbg2
    $cv.Cursor=[System.Windows.Forms.Cursors]::Cross; $tf.Controls.Add($cv)

    $lH2=New-Object System.Windows.Forms.Label; $lH2.Text="Draw here with your finger on the touchpad"
    $lH2.Font=New-Object System.Drawing.Font("Consolas",7); $lH2.ForeColor=$cdim
    $lH2.Location=New-Object System.Drawing.Point(200,400); $lH2.AutoSize=$true; $tf.Controls.Add($lH2)

    $cv.Add_MouseDown({param($s,$e)
        $Script:TPDrawing=$true; $Script:TPLastPt=$e.Location; $Script:TPClickCount++
        $t=if($e.Button-eq[System.Windows.Forms.MouseButtons]::Right){"R-click"}else{"L-click"}
        $lGV.Text="$t #$($Script:TPClickCount)"; $lGV.ForeColor=$cpass
        if($null-ne$Script:TPGfx){$Script:TPGfx.FillEllipse($db,($e.X-4),($e.Y-4),8,8)}
        $cv.Invalidate()
    }.GetNewClosure())
    $cv.Add_MouseMove({param($s,$e)
        if($Script:TPDrawing-and$null-ne$Script:TPLastPt-and$null-ne$Script:TPGfx){
            $Script:TPGfx.DrawLine($dp,$Script:TPLastPt,$e.Location)
            $Script:TPLastPt=$e.Location; $cv.Invalidate()}
    }.GetNewClosure())
    $cv.Add_MouseUp({param($s,$e) $Script:TPDrawing=$false; $Script:TPLastPt=$null}.GetNewClosure())
    $cv.Add_MouseWheel({param($s,$e)
        $dir=if($e.Delta-gt 0){"scroll UP"}else{"scroll DOWN"}
        $lGV.Text=$dir; $lGV.ForeColor=$cwarn
        if($null-ne$Script:TPGfx){
            $sp=New-Object System.Drawing.Pen($cwarn,2); $rx=Get-Random -Minimum 10 -Maximum 370
            $Script:TPGfx.DrawLine($sp,$rx,8,($rx+20),8); $sp.Dispose()}
        $cv.Invalidate()
    }.GetNewClosure())
    $cv.Add_Paint({param($s,$e)
        if($null-ne$Script:TPBitmap){$e.Graphics.DrawImage($Script:TPBitmap,0,0)}
    }.GetNewClosure())

    $bCl=New-Object System.Windows.Forms.Button; $bCl.Text="CLEAR"
    $bCl.Size=New-Object System.Drawing.Size(90,30); $bCl.Location=New-Object System.Drawing.Point(200,432)
    $bCl.Font=New-Object System.Drawing.Font("Consolas",9,[System.Drawing.FontStyle]::Bold)
    $bCl.BackColor=$cbg3; $bCl.ForeColor=$ctxt; $bCl.FlatStyle="Flat"
    $bCl.FlatAppearance.BorderColor=$cline; $bCl.FlatAppearance.BorderSize=1
    $bCl.Add_Click({
        if($null-ne$Script:TPGfx){$Script:TPGfx.Clear($cbg2)}
        $Script:TPClickCount=0; $lGV.Text="none yet"; $lGV.ForeColor=$cdim; $cv.Invalidate()
    }.GetNewClosure()); $tf.Controls.Add($bCl)

    $bDn=New-Object System.Windows.Forms.Button; $bDn.Text="DONE"
    $bDn.Size=New-Object System.Drawing.Size(100,30); $bDn.Location=New-Object System.Drawing.Point(510,432)
    $bDn.Font=New-Object System.Drawing.Font("Consolas",9,[System.Drawing.FontStyle]::Bold)
    $bDn.BackColor=$cpass; $bDn.ForeColor=$cdg; $bDn.FlatStyle="Flat"; $bDn.FlatAppearance.BorderSize=0
    $bDn.Add_Click({$tf.Close()}); $tf.Controls.Add($bDn)

    [void]$tf.ShowDialog()
    if($null-ne$Script:TPGfx){$Script:TPGfx.Dispose();$Script:TPGfx=$null}
    if($null-ne$Script:TPBitmap){$Script:TPBitmap.Dispose();$Script:TPBitmap=$null}
}

#  KEYBOARD TESTER
function Show-KeyboardTester {
    $cbg0=$Script:C.BG0; $cbg2=$Script:C.BG2; $cbg3=$Script:C.BG3
    $cdim=$Script:C.DIM; $ctxt=$Script:C.TEXT; $cline=$Script:C.LINE
    $cpass=$Script:C.PASS; $cdg=$Script:C.DARK_GREEN

    Add-Type -ReferencedAssemblies System.Windows.Forms,System.Drawing -TypeDefinition @'
using System.Windows.Forms;
public class KbForm : Form {
    protected override bool ProcessCmdKey(ref Message msg, Keys keyData) {
        Keys baseKey = keyData & Keys.KeyCode;
        if (baseKey != Keys.None) OnKeyDown(new KeyEventArgs(baseKey));
        return true;
    }
    protected override void OnKeyDown(KeyEventArgs e) {
        base.OnKeyDown(e); e.Handled=true; e.SuppressKeyPress=true;
    }
}
'@ 2>$null

    $CELL=40; $OX=10; $OY=28; $KH=36; $KG=2
    $kf=New-Object KbForm; $kf.Text="Keyboard Tester  --  press every key"
    $kf.ClientSize=New-Object System.Drawing.Size(920,310); $kf.StartPosition="CenterScreen"
    $kf.BackColor=$cbg0; $kf.KeyPreview=$true; $kf.FormBorderStyle="FixedDialog"; $kf.MaximizeBox=$false
    $kf.AcceptButton=$null; $kf.CancelButton=$null
    $kf.AutoScaleMode=[System.Windows.Forms.AutoScaleMode]::None

    $hint=New-Object System.Windows.Forms.Label
    $hint.Text="Amber=1st press. Green=confirmed (2nd press). ScrLk/Pause=click. NumLock on for numpad."
    $hint.Font=New-Object System.Drawing.Font("Consolas",7); $hint.ForeColor=$cdim
    $hint.Location=New-Object System.Drawing.Point($OX,8); $hint.AutoSize=$true; $kf.Controls.Add($hint)

    $kb=@{}
    $keys=@(
        @("Esc",27,0.0,0,1.0,0),
        @("F1",112,1.5,0,1.0,0),@("F2",113,2.5,0,1.0,0),@("F3",114,3.5,0,1.0,0),@("F4",115,4.5,0,1.0,0),
        @("F5",116,5.75,0,1.0,0),@("F6",117,6.75,0,1.0,0),@("F7",118,7.75,0,1.0,0),@("F8",119,8.75,0,1.0,0),
        @("F9",120,10.0,0,1.0,0),@("F10",121,11.0,0,1.0,0),@("F11",122,12.0,0,1.0,0),@("F12",123,13.0,0,1.0,0),
        @("PrtSc",44,15.25,0,1.0,0),@("ScrLk*",145,16.25,0,1.0,0),@("Pause*",19,17.25,0,1.0,0),
        @("``",192,0.0,1,1.0,0),@("1",49,1.0,1,1.0,0),@("2",50,2.0,1,1.0,0),@("3",51,3.0,1,1.0,0),@("4",52,4.0,1,1.0,0),
        @("5",53,5.0,1,1.0,0),@("6",54,6.0,1,1.0,0),@("7",55,7.0,1,1.0,0),@("8",56,8.0,1,1.0,0),@("9",57,9.0,1,1.0,0),
        @("0",48,10.0,1,1.0,0),@("-",189,11.0,1,1.0,0),@("=",187,12.0,1,1.0,0),@("Bksp",8,13.0,1,1.75,0),
        @("Ins",45,15.25,1,1.0,0),@("Home",36,16.25,1,1.0,0),@("PgUp",33,17.25,1,1.0,0),
        @("NLk",144,18.5,1,1.0,0),@("N/",111,19.5,1,1.0,0),@("N*",106,20.5,1,1.0,0),@("N-",109,21.5,1,1.0,0),
        @("Tab",9,0.0,2,1.5,0),
        @("Q",81,1.5,2,1.0,0),@("W",87,2.5,2,1.0,0),@("E",69,3.5,2,1.0,0),@("R",82,4.5,2,1.0,0),@("T",84,5.5,2,1.0,0),
        @("Y",89,6.5,2,1.0,0),@("U",85,7.5,2,1.0,0),@("I",73,8.5,2,1.0,0),@("O",79,9.5,2,1.0,0),@("P",80,10.5,2,1.0,0),
        @("[",219,11.5,2,1.0,0),@("]",221,12.5,2,1.0,0),@("\",220,13.5,2,1.25,0),
        @("Del",46,15.25,2,1.0,0),@("End",35,16.25,2,1.0,0),@("PgDn",34,17.25,2,1.0,0),
        @("N7",103,18.5,2,1.0,0),@("N8",104,19.5,2,1.0,0),@("N9",105,20.5,2,1.0,0),@("N+",107,21.5,2,1.0,78),
        @("Caps",20,0.0,3,1.75,0),
        @("A",65,1.75,3,1.0,0),@("S",83,2.75,3,1.0,0),@("D",68,3.75,3,1.0,0),@("F",70,4.75,3,1.0,0),@("G",71,5.75,3,1.0,0),
        @("H",72,6.75,3,1.0,0),@("J",74,7.75,3,1.0,0),@("K",75,8.75,3,1.0,0),@("L",76,9.75,3,1.0,0),
        @(";",186,10.75,3,1.0,0),@("'",222,11.75,3,1.0,0),@("Enter",13,12.75,3,2.0,0),
        @("N4",100,18.5,3,1.0,0),@("N5",101,19.5,3,1.0,0),@("N6",102,20.5,3,1.0,0),
        @("Shift",16,0.0,4,2.25,0),
        @("Z",90,2.25,4,1.0,0),@("X",88,3.25,4,1.0,0),@("C",67,4.25,4,1.0,0),@("V",86,5.25,4,1.0,0),@("B",66,6.25,4,1.0,0),
        @("N",78,7.25,4,1.0,0),@("M",77,8.25,4,1.0,0),@(",",188,9.25,4,1.0,0),@(".",190,10.25,4,1.0,0),@("/",191,11.25,4,1.0,0),
        @("Shift",16,12.25,4,2.5,0),@("Up",38,16.25,4,1.0,0),
        @("N1",97,18.5,4,1.0,0),@("N2",98,19.5,4,1.0,0),@("N3",99,20.5,4,1.0,0),@("NEnt",13,21.5,4,1.0,78),
        @("Ctrl",17,0.0,5,1.25,0),@("Win",91,1.25,5,1.25,0),@("Alt",18,2.5,5,1.25,0),
        @("Space",32,3.75,5,5.75,0),
        @("Alt",18,9.5,5,1.25,0),@("Menu",93,10.75,5,1.25,0),@("Ctrl",17,12.0,5,1.75,0),
        @("Left",37,15.25,5,1.0,0),@("Down",40,16.25,5,1.0,0),@("Right",39,17.25,5,1.0,0),
        @("N0",96,18.5,5,2.0,0),@("N.",110,20.5,5,1.0,0)
    )

    foreach ($k in $keys) {
        $lbl=[string]$k[0]; $vk=[int]$k[1]; $col2=[double]$k[2]; $row=[int]$k[3]; $wm=[double]$k[4]; $ht=[int]$k[5]
        $px=[int]($col2*$CELL)+$OX; $py=[int]($row*$CELL)+$OY
        $pw=[int]($wm*$CELL-$KG); $ph=if($ht-gt 0){$ht}else{$KH}
        $b=New-Object System.Windows.Forms.Button
        $b.Location=New-Object System.Drawing.Point($px,$py); $b.Size=New-Object System.Drawing.Size($pw,$ph)
        $b.Text=$lbl; $b.Font=New-Object System.Drawing.Font("Consolas",7)
        $b.BackColor=$cbg2; $b.ForeColor=$ctxt; $b.FlatStyle="Flat"
        $b.FlatAppearance.BorderColor=$cline; $b.FlatAppearance.BorderSize=1; $b.TabStop=$false
        $kf.Controls.Add($b)
        $vkKey=[int]$vk
        if(!$kb.ContainsKey($vkKey)){$kb[$vkKey]=[System.Collections.Generic.List[System.Windows.Forms.Button]]::new()}
        $kb[$vkKey].Add($b)
        if ($vk-eq 145-or$vk-eq 19) {
            $captVk=$vk; $b.Add_Click({& $lightVk $captVk}.GetNewClosure())
        }
    }

    $kbPresses=@{}
    $lLK=New-Object System.Windows.Forms.Label; $lLK.Text="last key: --"; $lLK.ForeColor=$cdim
    $lLK.Font=New-Object System.Drawing.Font("Consolas",9,[System.Drawing.FontStyle]::Bold)
    $lLK.Location=New-Object System.Drawing.Point($OX,274); $lLK.Size=New-Object System.Drawing.Size(300,22)
    $kf.Controls.Add($lLK)

    $camber=[System.Drawing.Color]::FromArgb(251,191,36); $camberfg=[System.Drawing.Color]::FromArgb(30,20,5)

    $lightVk={
        param([int]$vk); $key=[int]$vk; if(!$kb.ContainsKey($key)){return}
        if(!$kbPresses.ContainsKey($key)){$kbPresses[$key]=0}
        $kbPresses[$key]++; $p=$kbPresses[$key]
        foreach ($b in $kb[$key]) {
            if($p-eq 1){$b.BackColor=$camber;$b.ForeColor=$camberfg}
            else{$b.BackColor=$cpass;$b.ForeColor=$cdg}
        }
        $kl=$kb[$key][0].Text; $sx=if($p-eq 1){" (press again)"}else{" (OK)"}
        $lLK.Text="last key: $kl$sx"; $lLK.ForeColor=if($p-eq 1){$camber}else{$cpass}
    }

    $kf.Add_KeyDown({param($s,$e)
        & $lightVk ([int]$e.KeyCode); $e.SuppressKeyPress=$true; $e.Handled=$true
    }.GetNewClosure())
    $kf.Add_KeyUp({param($s,$e)
        if([int]$e.KeyCode-eq 44){& $lightVk 44}
    }.GetNewClosure())

    foreach ($dc in @(14.75,18.0)) {
        $vl=New-Object System.Windows.Forms.Panel
        $vl.Location=New-Object System.Drawing.Point(([int]($dc*$CELL)+$OX),$OY)
        $vl.Size=New-Object System.Drawing.Size(1,(6*$CELL)); $vl.BackColor=$cline; $kf.Controls.Add($vl)
    }

    $bRst=New-Object System.Windows.Forms.Button; $bRst.Text="RESET"
    $bRst.Size=New-Object System.Drawing.Size(78,28); $bRst.Location=New-Object System.Drawing.Point(724,274)
    $bRst.Font=New-Object System.Drawing.Font("Consolas",8); $bRst.TabStop=$false
    $bRst.BackColor=$cbg3; $bRst.ForeColor=$ctxt; $bRst.FlatStyle="Flat"
    $bRst.FlatAppearance.BorderColor=$cline; $bRst.FlatAppearance.BorderSize=1
    $bRst.Add_Click({
        foreach($e in $kb.Values){foreach($b in $e){$b.BackColor=$cbg2;$b.ForeColor=$ctxt}}
        $kbPresses.Clear(); $lLK.Text="last key: --"; $lLK.ForeColor=$cdim; $kf.Focus()
    }.GetNewClosure()); $kf.Controls.Add($bRst)

    $bDn=New-Object System.Windows.Forms.Button; $bDn.Text="DONE"
    $bDn.Size=New-Object System.Drawing.Size(108,28); $bDn.Location=New-Object System.Drawing.Point(804,274)
    $bDn.Font=New-Object System.Drawing.Font("Consolas",9,[System.Drawing.FontStyle]::Bold); $bDn.TabStop=$false
    $bDn.BackColor=$cpass; $bDn.ForeColor=$cdg; $bDn.FlatStyle="Flat"; $bDn.FlatAppearance.BorderSize=0
    $bDn.Add_Click({$kf.Close()}); $kf.Controls.Add($bDn)

    $kf.Focus(); [void]$kf.ShowDialog()
}

#  EXTRAS PANEL
function Show-Extras {
    $ef=New-Object System.Windows.Forms.Form; $ef.Text="Extras & Optional Tools"
    $ef.Size=New-Object System.Drawing.Size(520,420); $ef.StartPosition="CenterScreen"
    $ef.BackColor=$Script:C.BG0; $ef.FormBorderStyle="FixedDialog"; $ef.MaximizeBox=$false

    $lt=New-Object System.Windows.Forms.Label; $lt.Text="EXTRAS & OPTIONAL TOOLS"; $lt.AutoSize=$true
    $lt.Font=New-Object System.Drawing.Font("Consolas",11,[System.Drawing.FontStyle]::Bold)
    $lt.ForeColor=$Script:C.HI; $lt.Location=New-Object System.Drawing.Point(14,12); $ef.Controls.Add($lt)

    $ls=New-Object System.Windows.Forms.Label; $ls.Text="Place driver/tool .exe files in the 'drivers' folder on the USB."; $ls.AutoSize=$true
    $ls.Font=New-Object System.Drawing.Font("Consolas",7); $ls.ForeColor=$Script:C.DIM
    $ls.Location=New-Object System.Drawing.Point(14,36); $ef.Controls.Add($ls)

    $dv=New-Object System.Windows.Forms.Panel; $dv.Location=New-Object System.Drawing.Point(14,56)
    $dv.Size=New-Object System.Drawing.Size(478,1); $dv.BackColor=$Script:C.LINE; $ef.Controls.Add($dv)

    $tools=@(
        @{Label="Keyboard Driver";   Desc="Install custom keyboard / hotkey driver";        File="keyboard_driver.exe";   Btn="INSTALL";Action=""}
        @{Label="Touchscreen Driver";Desc="Install touchscreen digitizer driver";           File="touchscreen_driver.exe";Btn="INSTALL";Action=""}
        @{Label="Touchscreen Test";  Desc="Open Windows touch calibration / diagnostic";    File="";                      Btn="OPEN";   Action="touchscreen"}
        @{Label="Unused Slot 1";     Desc="Add filename to drivers\ and update this entry"; File="unused_1.exe";          Btn="RUN";    Action=""}
        @{Label="Unused Slot 2";     Desc="Add filename to drivers\ and update this entry"; File="unused_2.exe";          Btn="RUN";    Action=""}
        @{Label="Unused Slot 3";     Desc="Add filename to drivers\ and update this entry"; File="unused_3.exe";          Btn="RUN";    Action=""}
    )
    $ey=68
    foreach ($tool in $tools) {
        $rb=New-Object System.Windows.Forms.Panel; $rb.Location=New-Object System.Drawing.Point(10,$ey)
        $rb.Size=New-Object System.Drawing.Size(484,48); $rb.BackColor=$Script:C.BG1; $ef.Controls.Add($rb)
        $ll=New-Object System.Windows.Forms.Label; $ll.Text=$tool.Label; $ll.AutoSize=$true
        $ll.Font=New-Object System.Drawing.Font("Consolas",9,[System.Drawing.FontStyle]::Bold)
        $ll.ForeColor=$Script:C.TEXT; $ll.Location=New-Object System.Drawing.Point(10,6); $rb.Controls.Add($ll)
        $ld=New-Object System.Windows.Forms.Label; $ld.Text=$tool.Desc; $ld.AutoSize=$true
        $ld.Font=New-Object System.Drawing.Font("Segoe UI",7); $ld.ForeColor=$Script:C.DIM
        $ld.Location=New-Object System.Drawing.Point(10,26); $rb.Controls.Add($ld)
        $sl=New-Object System.Windows.Forms.Label; $sl.Font=New-Object System.Drawing.Font("Consolas",7)
        $sl.ForeColor=$Script:C.DIM; $sl.Location=New-Object System.Drawing.Point(290,16); $sl.Size=New-Object System.Drawing.Size(110,16)
        $rb.Controls.Add($sl)
        $ct=$tool; $cs=$sl
        if ($ct.File-ne""){$fp=Join-Path $Script:RootDir "drivers\$($ct.File)";if(Test-Path $fp){$cs.Text="found on USB";$cs.ForeColor=$Script:C.PASS}else{$cs.Text="not found";$cs.ForeColor=$Script:C.DIM}}else{$cs.Text="built-in";$cs.ForeColor=$Script:C.RUN}
        $btn=New-Object System.Windows.Forms.Button; $btn.Text=$tool.Btn
        $btn.Size=New-Object System.Drawing.Size(72,28); $btn.Location=New-Object System.Drawing.Point(402,10)
        $btn.Font=New-Object System.Drawing.Font("Consolas",8,[System.Drawing.FontStyle]::Bold)
        $btn.BackColor=$Script:C.BG3; $btn.ForeColor=$Script:C.TEXT; $btn.FlatStyle="Flat"
        $btn.FlatAppearance.BorderColor=$Script:C.LINE; $btn.FlatAppearance.BorderSize=1
        $cr=$Script:RootDir
        $btn.Add_Click({
            if($ct.Action-eq"touchscreen"){Start-Process "tabcal.exe" -EA SilentlyContinue;$cs.Text="opened";$cs.ForeColor=$Script:C.RUN}
            elseif($ct.File-ne""){$fp2=Join-Path $cr "drivers\$($ct.File)";if(Test-Path $fp2){$cs.Text="running...";$cs.ForeColor=$Script:C.RUN;Start-Process $fp2 -Wait;$cs.Text="done";$cs.ForeColor=$Script:C.PASS}else{[System.Windows.Forms.MessageBox]::Show("File not found:`n$fp2","Not Found",[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning)|Out-Null}}
        }.GetNewClosure()); $rb.Controls.Add($btn); $ey+=52
    }
    $bc=New-Object System.Windows.Forms.Button; $bc.Text="CLOSE"
    $bc.Size=New-Object System.Drawing.Size(100,32); $bc.Location=New-Object System.Drawing.Point(400,374)
    $bc.Font=New-Object System.Drawing.Font("Consolas",9,[System.Drawing.FontStyle]::Bold)
    $bc.BackColor=$Script:C.BG2; $bc.ForeColor=$Script:C.TEXT; $bc.FlatStyle="Flat"
    $bc.FlatAppearance.BorderColor=$Script:C.LINE; $bc.FlatAppearance.BorderSize=1
    $bc.Add_Click({$ef.Close()}); $ef.Controls.Add($bc); [void]$ef.ShowDialog()
}

#  REPORT
function Export-Report {
    $ts  = Get-Date -Format "yyyy-MM-dd_HH-mm"
    $sn  = ($Script:HW.Serial -replace "[^a-zA-Z0-9_\-]","").Trim()
    if (!$sn -or $sn.Length -lt 2) { $sn = "UnknownSN" }
    $path = Join-Path $Script:RootDir "Report_${sn}_${ts}.txt"
    $pC=($Script:Checks.Values|Where-Object Status -eq "pass").Count
    $fC=($Script:Checks.Values|Where-Object Status -eq "fail").Count
    $wC=($Script:Checks.Values|Where-Object Status -eq "warn").Count
    $sC=($Script:Checks.Values|Where-Object Status -eq "pending").Count
    $lines=@(("="*66),"  LAPTOP REFURBISH TOOLKIT  v4.0  --  INSPECTION REPORT",
        "  Date     : $(Get-Date -Format 'dd-MM-yyyy HH:mm')",
        "  Model    : $($Script:HW.Model)","  S/N      : $($Script:HW.Serial)",
        "  Battery  : $($Script:HW.Battery)","  Computer : $env:COMPUTERNAME     User: $env:USERNAME",
        ("="*66),"","  PASSED: $pC   WARNINGS: $wC   FAILED: $fC   SKIPPED: $sC","",("-"*66),"")
    foreach ($id in $Script:Checks.Keys) {
        $ch=$Script:Checks[$id]
        $ico=switch($ch.Status){"pass"{"[PASS]"};"fail"{"[FAIL]"};"warn"{"[WARN]"};default{"[----]"}}
        $lines+="$ico  $($ch.Name.PadRight(28)) $($ch.Result)"
    }
    $lines+=@("",("="*66),"  END OF REPORT",("="*66))
    $lines|Out-File -FilePath $path -Encoding UTF8
    [System.Windows.Forms.MessageBox]::Show("Saved to:`n$path","Report Saved",
        [System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information)|Out-Null
}


# HARDWARE SNAPSHOT / MAIN FORM BUILD / INFO BAR / ROWS / FOOTER BUTTONS

# #  STARTUP HARDWARE SNAPSHOT
$Script:HW = @{ Model="Unknown"; Serial="N/A"; Battery="N/A" }
try {
    $cs  = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    $bio = Get-CimInstance Win32_BIOS           -ErrorAction SilentlyContinue
    $mfr = ($cs.Manufacturer -replace "(?i)(Hewlett-Packard)","HP").Trim()
    $mdl = $cs.Model.Trim()
    $Script:HW.Model = if ($mdl -like "*$mfr*") {$mdl} else {"$mfr $mdl".Trim()}
    $sn = $bio.SerialNumber
    if ($sn -and $sn -notmatch "(?i)(O\.E\.M\.|Default string|To be filled|Not Specified)") {
        $Script:HW.Serial = $sn.Trim()
    }
    $st=Get-CimInstance -Namespace root\wmi -ClassName BatteryStaticData          -EA SilentlyContinue
    $fc=Get-CimInstance -Namespace root\wmi -ClassName BatteryFullChargedCapacity -EA SilentlyContinue
    if ($st -and $fc -and [int]$st.DesignedCapacity -gt 0) {
        $pct=[math]::Round(([int]$fc.FullChargedCapacity/[int]$st.DesignedCapacity)*100,1)
        $Script:HW.Battery="$pct%"
    }
} catch {}

#  MAIN WINDOW
#  Layout: topBar(40) + infoBar(38) + colBar(22) + rows(11x38) + footer(48)
$ROW_H  = 38
$ROWS_H = $ROW_H * $Script:Checks.Count
$ROW_Y0 = 100
$FOOT_H = 48
$W      = 860
$H      = $ROW_Y0 + $ROWS_H + $FOOT_H

$Form=New-Object System.Windows.Forms.Form; $Form.Text="Laptop Refurbish Toolkit  v4.0"
$Form.ClientSize=New-Object System.Drawing.Size($W,$H); $Form.StartPosition="CenterScreen"
$Form.BackColor=$Script:C.BG0; $Form.ForeColor=$Script:C.TEXT
$Form.FormBorderStyle="FixedSingle"; $Form.MaximizeBox=$false

# Top bar
$topBar=New-Object System.Windows.Forms.Panel; $topBar.Location=New-Object System.Drawing.Point(0,0)
$topBar.Size=New-Object System.Drawing.Size($W,40); $topBar.BackColor=$Script:C.BG1; $Form.Controls.Add($topBar)
$lT=New-Object System.Windows.Forms.Label; $lT.Text="LAPTOP REFURBISH TOOLKIT"; $lT.AutoSize=$true
$lT.Font=New-Object System.Drawing.Font("Consolas",12,[System.Drawing.FontStyle]::Bold)
$lT.ForeColor=$Script:C.HI; $lT.Location=New-Object System.Drawing.Point(12,10); $topBar.Controls.Add($lT)
$lV=New-Object System.Windows.Forms.Label; $lV.Text="v4.0"; $lV.AutoSize=$true
$lV.Font=New-Object System.Drawing.Font("Consolas",8); $lV.ForeColor=$Script:C.DIM
$lV.Location=New-Object System.Drawing.Point(800,13); $topBar.Controls.Add($lV)

# Info bar
$infoBar=New-Object System.Windows.Forms.Panel; $infoBar.Location=New-Object System.Drawing.Point(0,40)
$infoBar.Size=New-Object System.Drawing.Size($W,38); $infoBar.BackColor=$Script:C.BG3; $Form.Controls.Add($infoBar)
$lMdl=New-Object System.Windows.Forms.Label; $lMdl.Text="  $($Script:HW.Model)"; $lMdl.AutoSize=$true
$lMdl.Font=New-Object System.Drawing.Font("Consolas",9,[System.Drawing.FontStyle]::Bold)
$lMdl.ForeColor=$Script:C.HI; $lMdl.Location=New-Object System.Drawing.Point(6,10)
$infoBar.Controls.Add($lMdl); $Script:HwLabels["model"]=$lMdl

$snRX=$W-44; $snLX=$W-196; $dvX=$W-212; $batRX=$W-248; $batLX=$W-320

$lBat=New-Object System.Windows.Forms.Label; $lBat.Text="Bat: $($Script:HW.Battery)"
$lBat.Font=New-Object System.Drawing.Font("Consolas",9,[System.Drawing.FontStyle]::Bold)
$lBat.ForeColor=$Script:C.TEXT; $lBat.Location=New-Object System.Drawing.Point($batLX,10)
$lBat.Size=New-Object System.Drawing.Size(80,18); $infoBar.Controls.Add($lBat); $Script:HwLabels["battery"]=$lBat

$bBR=New-Object System.Windows.Forms.Button; $bBR.Text="+"
$bBR.Size=New-Object System.Drawing.Size(26,20); $bBR.Location=New-Object System.Drawing.Point($batRX,8)
$bBR.Font=New-Object System.Drawing.Font("Consolas",7,[System.Drawing.FontStyle]::Bold)
$bBR.BackColor=$Script:C.BG2; $bBR.ForeColor=$Script:C.DIM; $bBR.FlatStyle="Flat"
$bBR.FlatAppearance.BorderColor=$Script:C.LINE; $bBR.FlatAppearance.BorderSize=1
$bBR.Add_Click({Check-Battery}); $infoBar.Controls.Add($bBR)

$lDv=New-Object System.Windows.Forms.Label; $lDv.Text="|"; $lDv.AutoSize=$true
$lDv.Font=New-Object System.Drawing.Font("Consolas",9); $lDv.ForeColor=$Script:C.LINE
$lDv.Location=New-Object System.Drawing.Point($dvX,10); $infoBar.Controls.Add($lDv)

$lSN=New-Object System.Windows.Forms.Label; $lSN.Text="S/N: $($Script:HW.Serial)"
$lSN.Font=New-Object System.Drawing.Font("Consolas",9); $lSN.ForeColor=$Script:C.TEXT
$lSN.Location=New-Object System.Drawing.Point($snLX,10); $lSN.Size=New-Object System.Drawing.Size(148,18)
$infoBar.Controls.Add($lSN); $Script:HwLabels["serial"]=$lSN

$bSNR=New-Object System.Windows.Forms.Button; $bSNR.Text="+"
$bSNR.Size=New-Object System.Drawing.Size(26,20); $bSNR.Location=New-Object System.Drawing.Point($snRX,8)
$bSNR.Font=New-Object System.Drawing.Font("Consolas",7,[System.Drawing.FontStyle]::Bold)
$bSNR.BackColor=$Script:C.BG2; $bSNR.ForeColor=$Script:C.DIM; $bSNR.FlatStyle="Flat"
$bSNR.FlatAppearance.BorderColor=$Script:C.LINE; $bSNR.FlatAppearance.BorderSize=1
$bSNR.Add_Click({Check-Serial}); $infoBar.Controls.Add($bSNR)

$lIS=New-Object System.Windows.Forms.Panel; $lIS.Location=New-Object System.Drawing.Point(0,37)
$lIS.Size=New-Object System.Drawing.Size($W,1); $lIS.BackColor=$Script:C.LINE; $infoBar.Controls.Add($lIS)

# Column header bar
$colBar=New-Object System.Windows.Forms.Panel; $colBar.Location=New-Object System.Drawing.Point(0,78)
$colBar.Size=New-Object System.Drawing.Size($W,22); $colBar.BackColor=$Script:C.BG1; $Form.Controls.Add($colBar)
foreach ($pair in @(@{T="";X=8},@{T="TAG";X=26},@{T="CHECK";X=74},@{T="STATUS";X=265},@{T="RESULT";X=345})) {
    $hl=New-Object System.Windows.Forms.Label; $hl.Text=$pair.T; $hl.AutoSize=$true
    $hl.Font=New-Object System.Drawing.Font("Consolas",7,[System.Drawing.FontStyle]::Bold)
    $hl.ForeColor=$Script:C.DIM; $hl.Location=New-Object System.Drawing.Point($pair.X,5); $colBar.Controls.Add($hl)
}

# Check rows
$rowsPanel=New-Object System.Windows.Forms.Panel; $rowsPanel.Location=New-Object System.Drawing.Point(0,$ROW_Y0)
$rowsPanel.Size=New-Object System.Drawing.Size($W,$ROWS_H); $rowsPanel.BackColor=$Script:C.BG0
$Form.Controls.Add($rowsPanel)

$rowIdx=0
foreach ($id in $Script:Checks.Keys) {
    $ch=$Script:Checks[$id]; $rY=$rowIdx*$ROW_H
    $bg=if($rowIdx%2-eq 0){$Script:C.BG0}else{$Script:C.BG1}
    $row=New-Object System.Windows.Forms.Panel; $row.Location=New-Object System.Drawing.Point(0,$rY)
    $row.Size=New-Object System.Drawing.Size($W,$ROW_H); $row.BackColor=$bg; $rowsPanel.Controls.Add($row)

    $dot=New-Object System.Windows.Forms.Panel; $dot.Size=New-Object System.Drawing.Size(9,9)
    $dot.Location=New-Object System.Drawing.Point(10,14); $dot.BackColor=$Script:C.PEND
    $row.Controls.Add($dot); $Script:DotCtrls[$id]=$dot

    $lTag=New-Object System.Windows.Forms.Label; $lTag.Text=$ch.Tag
    $lTag.Font=New-Object System.Drawing.Font("Consolas",8,[System.Drawing.FontStyle]::Bold)
    $lTag.ForeColor=$Script:C.DIM; $lTag.Location=New-Object System.Drawing.Point(26,11)
    $lTag.Size=New-Object System.Drawing.Size(42,16); $row.Controls.Add($lTag); $Script:TagCtrls[$id]=$lTag

    $lName=New-Object System.Windows.Forms.Label; $lName.Text=$ch.Name
    $lName.Font=New-Object System.Drawing.Font("Segoe UI",9,[System.Drawing.FontStyle]::Bold)
    $lName.ForeColor=$Script:C.TEXT; $lName.Location=New-Object System.Drawing.Point(74,4)
    $lName.Size=New-Object System.Drawing.Size(185,16); $row.Controls.Add($lName)

    $lSt=New-Object System.Windows.Forms.Label; $lSt.Text="----"
    $lSt.Font=New-Object System.Drawing.Font("Consolas",7,[System.Drawing.FontStyle]::Bold)
    $lSt.ForeColor=$Script:C.DIM; $lSt.Location=New-Object System.Drawing.Point(265,5)
    $lSt.Size=New-Object System.Drawing.Size(72,14); $row.Controls.Add($lSt); $Script:StCtrls[$id]=$lSt

    $lRes=New-Object System.Windows.Forms.Label; $lRes.Text="-"
    $lRes.Font=New-Object System.Drawing.Font("Consolas",8); $lRes.ForeColor=$Script:C.DIM
    $lRes.Location=New-Object System.Drawing.Point(345,3); $lRes.Size=New-Object System.Drawing.Size(450,32)
    $row.Controls.Add($lRes); $Script:ResCtrls[$id]=$lRes

    $bt=New-Object System.Windows.Forms.Button; $bt.Text="TEST"
    $bt.Size=New-Object System.Drawing.Size(52,24); $bt.Location=New-Object System.Drawing.Point(800,7)
    $bt.Font=New-Object System.Drawing.Font("Consolas",8,[System.Drawing.FontStyle]::Bold)
    $bt.BackColor=$Script:C.BG3; $bt.ForeColor=$Script:C.TEXT; $bt.FlatStyle="Flat"
    $bt.FlatAppearance.BorderColor=$Script:C.LINE; $bt.FlatAppearance.BorderSize=1
    $captId=$id; $bt.Add_Click({Invoke-Check $captId}.GetNewClosure()); $row.Controls.Add($bt)
    $rowIdx++
}

# Footer
$footY=$ROW_Y0+$ROWS_H
$footBar=New-Object System.Windows.Forms.Panel; $footBar.Location=New-Object System.Drawing.Point(0,$footY)
$footBar.Size=New-Object System.Drawing.Size($W,$FOOT_H); $footBar.BackColor=$Script:C.BG1; $Form.Controls.Add($footBar)
$fdv=New-Object System.Windows.Forms.Panel; $fdv.Location=New-Object System.Drawing.Point(0,0)
$fdv.Size=New-Object System.Drawing.Size($W,1); $fdv.BackColor=$Script:C.LINE; $footBar.Controls.Add($fdv)

function Make-Btn {
    param([string]$Txt,[int]$X,[int]$BW,$BG,$FG,[int]$Border=0)
    $b=New-Object System.Windows.Forms.Button; $b.Text=$Txt
    $b.Size=New-Object System.Drawing.Size($BW,32); $b.Location=New-Object System.Drawing.Point($X,8)
    $b.Font=New-Object System.Drawing.Font("Consolas",9,[System.Drawing.FontStyle]::Bold)
    $b.BackColor=$BG; $b.ForeColor=$FG; $b.FlatStyle="Flat"; $b.FlatAppearance.BorderSize=$Border
    if($Border-gt 0){$b.FlatAppearance.BorderColor=$Script:C.LINE}
    $footBar.Controls.Add($b); return $b
}
$bAll  = Make-Btn "RUN ALL"       10 130 $Script:C.PASS  $Script:C.DARK_GREEN
$bRep  = Make-Btn "EXPORT REPORT" 152 155 $Script:C.RUN  $Script:C.DARK_BLUE
$bRst  = Make-Btn "RESET"         319  90 $Script:C.BG3  $Script:C.TEXT 1
$bExt  = Make-Btn "EXTRAS/TOOLS"  421 140 $Script:C.BG2  $Script:C.TEXT 1

$bAll.Add_Click({ foreach ($id in $Script:Checks.Keys) { Invoke-Check $id } })
$bRep.Add_Click({ Export-Report })
$bRst.Add_Click({ foreach ($id in $Script:Checks.Keys) { Set-Status $id "pending" "-" } })
$bExt.Add_Click({ Show-Extras })

$lInf=New-Object System.Windows.Forms.Label; $lInf.Text="Reports saved to USB only"; $lInf.AutoSize=$true
$lInf.Font=New-Object System.Drawing.Font("Consolas",7); $lInf.ForeColor=$Script:C.DIM
$lInf.Location=New-Object System.Drawing.Point(600,18); $footBar.Controls.Add($lInf)

# DRAIN TIMER / STARTUP HOOKS / ShowDialog

#  RESULT QUEUE DRAIN TIMER
#  Polls the ConcurrentQueue every 100ms on the UI thread.
#  This is the ONLY place Set-Status is called for async results.
$drainTimer=New-Object System.Windows.Forms.Timer
$drainTimer.Interval=100
$drainTimer.Add_Tick({
    $item=$null
    while ($Script:ResultQueue.TryDequeue([ref]$item)) {
        $parts=$item -split '\|',3
        if ($parts.Count -ne 3) { continue }
        $id=$parts[0]; $st=$parts[1]; $res=$parts[2]
        if ($id -eq "header_serial") {
            if ($Script:HwLabels["serial"]) { $Script:HwLabels["serial"].Text = "S/N: $res" }
            $Script:HW.Serial = $res
        } elseif ($id -eq "header_battery") {
            if ($Script:HwLabels["battery"]) {
                $col = if ($st -eq "pass"){$Script:C.PASS} elseif ($st -eq "warn"){$Script:C.WARN} elseif ($st -eq "fail"){$Script:C.FAIL} else {$Script:C.DIM}
                $Script:HwLabels["battery"].Text = "Bat: $res"
                $Script:HwLabels["battery"].ForeColor = $col
            }
            $Script:HW.Battery = $res
        } else {
            Set-Status $id $st $res
        }
    }
})

#  STARTUP
$Form.Add_Shown({
    $drainTimer.Start()
    Check-Serial
    Check-Battery
})

$Form.Add_FormClosed({
    $drainTimer.Stop(); $drainTimer.Dispose()
})

[void]$Form.ShowDialog()

