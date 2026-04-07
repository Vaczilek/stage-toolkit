# ========================================================================
# CHUNK 4 of 6  |  Lines 858-1285
# Show-UpdatesWindow / Show-TouchpadTester / Show-KeyboardTester / Show-Extras / Export-Report
# ========================================================================
# ================================================================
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

# ================================================================
#  TOUCHPAD TESTER
# ================================================================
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

# ================================================================
#  KEYBOARD TESTER
# ================================================================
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

# ================================================================
#  EXTRAS PANEL
# ================================================================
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

# ================================================================
#  REPORT
# ================================================================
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


# ========================================================================
# END CHUNK 4 of 6
# ========================================================================