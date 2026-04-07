# ========================================================================
# CHUNK 6 of 6  |  Lines 1459-1502
# DRAIN TIMER / STARTUP HOOKS / ShowDialog
# ========================================================================

# ================================================================
#  RESULT QUEUE DRAIN TIMER
#  Polls the ConcurrentQueue every 100ms on the UI thread.
#  This is the ONLY place Set-Status is called for async results.
# ================================================================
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

# ================================================================
#  STARTUP
# ================================================================
$Form.Add_Shown({
    $drainTimer.Start()
    Check-Serial
    Check-Battery
})

$Form.Add_FormClosed({
    $drainTimer.Stop(); $drainTimer.Dispose()
})

[void]$Form.ShowDialog()

# ========================================================================
# END CHUNK 6 of 6
# ========================================================================