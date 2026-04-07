# ========================================================================
# CHUNK 2 of 6  |  Lines 199-712
# SCRIPTBLOCKS: SB_Username / SB_Activation / SB_Sleep / SB_Notifs / SB_WiFi / SB_Ethernet / SB_Serial / SB_Battery
# ========================================================================
#  BACKGROUND CHECK SCRIPTBLOCKS
#  Rules:
#   - NO $Script: variables (different runspace, they don't exist)
#   - NO WinForms control access
#   - Only call Send-Result to report back
#   - $Script:RootDir is injected and available as $Script:RootDir
# ================================================================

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

# ========================================================================
# END CHUNK 2 of 6
# ========================================================================