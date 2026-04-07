# ========================================================================
# CHUNK 5 of 6  |  Lines 1286-1458
# HARDWARE SNAPSHOT / MAIN FORM BUILD / INFO BAR / ROWS / FOOTER BUTTONS
# ========================================================================
# ================================================================

# #  STARTUP HARDWARE SNAPSHOT
# ================================================================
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

# ================================================================
#  MAIN WINDOW
#  Layout: topBar(40) + infoBar(38) + colBar(22) + rows(11x38) + footer(48)
# ================================================================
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

# ========================================================================
# END CHUNK 5 of 6
# ========================================================================