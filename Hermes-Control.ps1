<#
.SYNOPSIS
Starts or stops Hermes, llama-server, and the Hermes gateway.

.DESCRIPTION
This STA-safe Windows Forms utility starts or stops the Hermes gateway and
desktop app, terminates matching llama processes during shutdown, and verifies
port 18434. It writes a timestamped control log to the current user's profile
and a crash log if startup fails.

.PARAMETER DebugKeepOpen
Keeps the relaunch window visible and prevents console hiding so startup errors
and debug output remain accessible.

.PARAMETER Action
Optional direct operation: Start or Stop. Omit to open the interactive GUI.

.NOTES
Run in STA mode. The script relaunches itself in STA mode when necessary.
#>

param(
    [switch]$DebugKeepOpen,
    [ValidateSet("Start", "Stop")]
    [string]$Action
)

# --- Debug toggle: set $true to always keep the host window open & capture errors ---
# $DebugKeepOpen = $true

# Hermes-Control.ps1 — STA-safe GUI start/stop utility with optional debug capture
# Logs to: %USERPROFILE%\hermes-control-YYYYMMDD-HHmmss.log
# Crash log: %USERPROFILE%\hermes-shutdown-crash.log

$scriptPath = $PSCommandPath
$debugMode = $DebugKeepOpen.IsPresent -or ($DebugKeepOpen -eq $true)

# --- Self-relaunch in STA mode if needed (preserves -DebugKeepOpen) ---
if ([System.Threading.Thread]::CurrentThread.ApartmentState -ne [System.Threading.ApartmentState]::STA) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "powershell.exe"
    $dbgArg = if ($debugMode) { " -DebugKeepOpen" } else { "" }
    $actionArg = if (-not [string]::IsNullOrWhiteSpace($Action)) { " -Action $Action" } else { "" }

    if ($debugMode) {
        # In debug mode, relaunch in a VISIBLE window so errors stay on screen.
        $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -NoExit -File `"$scriptPath`"$dbgArg$actionArg"
        $psi.UseShellExecute = $true
        $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Normal
    } else {
        # Normal mode: hide console, GUI only.
        $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$scriptPath`"$dbgArg$actionArg"
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
    }

    [System.Diagnostics.Process]::Start($psi) | Out-Null
    exit
}

$timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$baseDir = $env:USERPROFILE
if ([string]::IsNullOrWhiteSpace($baseDir)) { $baseDir = "C:\Users\Public" }
$logPath = Join-Path $baseDir "hermes-control-$timestamp.log"
$displayLogPath = "%USERPROFILE%\hermes-control-$timestamp.log"
$crashLogPath = Join-Path $baseDir "hermes-shutdown-crash.log"
$debugErrorPath = Join-Path $baseDir "hermes-stop-debug-error.log"

try {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    # Hide relaunched console window only in normal mode
    if (-not $debugMode) {
        try {
            if (-not ("Win32Hide" -as [type])) {
                Add-Type @"
using System;
using System.Runtime.InteropServices;

public class Win32Hide {
    [DllImport("kernel32.dll")]
    public static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
}
"@
            }
            $hwnd = [Win32Hide]::GetConsoleWindow()
            if ($hwnd -ne [IntPtr]::Zero) {
                [Win32Hide]::ShowWindow($hwnd, 0) | Out-Null
            }
        } catch { }
    }

    $logLines = New-Object System.Collections.Generic.List[string]
    $script:DidWork = $false
    $script:ShutdownCompleted = $false

    function Write-Log {
        param([string]$Message, [string]$Level = "INFO")
        try {
            $line = "[{0}] [{1}] {2}" -f (Get-Date -Format "HH:mm:ss"), $Level, $Message
            $logLines.Add($line) | Out-Null
            if ($script:LogBox -and -not $script:LogBox.IsDisposed) {
                $script:LogBox.AppendText($line + "`r`n")
                $script:LogBox.SelectionStart = $script:LogBox.Text.Length
                $script:LogBox.ScrollToCaret()
            }
            [System.Windows.Forms.Application]::DoEvents()
        } catch { }
    }

    function Write-Simple {
        param([string]$Message, [string]$Color = "LightGreen")
        try {
            $line = "[{0}] {1}" -f (Get-Date -Format "HH:mm:ss"), $Message
            $logLines.Add($line) | Out-Null
            if ($script:LogBox -and -not $script:LogBox.IsDisposed) {
                $script:LogBox.SelectionColor = [System.Drawing.Color]::FromName($Color)
                $script:LogBox.AppendText($Message + "`r`n")
                $script:LogBox.SelectionColor = $script:LogBox.ForeColor
                $script:LogBox.SelectionStart = $script:LogBox.Text.Length
                $script:LogBox.ScrollToCaret()
            }
            [System.Windows.Forms.Application]::DoEvents()
        } catch { }
    }

    function Test-HermesRunning {
        try {
            $procs = Get-Process -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match "^(hermes|llama-server|llama-cli)" }
            $port = $null
            try {
                $port = netstat -ano 2>$null | Select-String ":18434\s+.*LISTENING"
            } catch { }
            return [bool]($procs -or $port)
        } catch {
            return $false
        }
    }

    function Start-HermesControl {
        param([System.Windows.Forms.Button]$StartButton, [System.Windows.Forms.Button]$StopButton)
        $StartButton.Enabled = $false
        $StopButton.Enabled = $false
        $script:OperationInProgress = $true
        $script:DidWork = $true
        $progress.Value = 10

        try {
            Write-Log "Starting Hermes gateway..." "INFO"
            $hermesCmd = Get-Command hermes -ErrorAction SilentlyContinue
            if ($hermesCmd) {
                $gatewayOut = & hermes gateway start 2>&1
                foreach ($gatewayLine in $gatewayOut) {
                    Write-Log -Message ([string]$gatewayLine) -Level "INFO"
                }
            } else {
                Write-Log "Hermes CLI not found on PATH." "ERROR"
            }
            $progress.Value = 55
            [System.Windows.Forms.Application]::DoEvents()

            Write-Log "Starting Hermes Agent desktop app..." "INFO"
            try {
                Start-Process "explorer.exe" "shell:AppsFolder\NousResearchInc.HermesAgent_sznbd6dv1j3v4!HermesBundled"
            } catch {
                Write-Log "Could not launch the Hermes Agent desktop app: $($_.Exception.Message)" "WARN"
            }

            Start-Sleep -Seconds 3
            $progress.Value = 85
            [System.Windows.Forms.Application]::DoEvents()

            Write-Log "Verifying start state..." "INFO"
            if (Test-HermesRunning) {
                Write-Log "Hermes start completed. Gateway or Hermes processes are running." "INFO"
            } else {
                Write-Log "Hermes start command completed, but no expected process or port was detected yet." "WARN"
            }
            $progress.Value = 100
        } catch {
            Write-Log "START failed: $($_.Exception.Message)" "ERROR"
        } finally {
            $script:OperationInProgress = $false
            $script:ShutdownCompleted = $true
            $StartButton.Enabled = $true
            $StopButton.Enabled = $true
            $closeBtn.Enabled = $true
            try {
                $logLines | Set-Content -Path $logPath -Encoding UTF8
                Write-Log "Log saved to: $displayLogPath" "INFO"
            } catch { }
        }
    }

    function Stop-HermesControl {
        param([System.Windows.Forms.Button]$StartButton, [System.Windows.Forms.Button]$StopButton)
        $StartButton.Enabled = $false
        $StopButton.Enabled = $false
        $script:OperationInProgress = $true
        $script:DidWork = $true
        $progress.Value = 10

        try {
            if (-not (Test-HermesRunning)) {
                Write-Simple "Nothing to stop - Hermes is not running."
                $progress.Value = 100
                return
            }

            Write-Log "Starting Hermes clean shutdown..." "INFO"
            Write-Log "Stopping Hermes gateway service..." "INFO"
            $hermesCmd = Get-Command hermes -ErrorAction SilentlyContinue
            if ($hermesCmd) {
                $gatewayOut = & hermes gateway stop 2>&1
                foreach ($gatewayLine in $gatewayOut) {
                    Write-Log -Message ([string]$gatewayLine) -Level "INFO"
                }
            } else {
                Write-Log "Hermes CLI not found on PATH; skipping gateway stop." "WARN"
            }
            $progress.Value = 30
            [System.Windows.Forms.Application]::DoEvents()

            Write-Log "Killing Hermes / llama processes..." "INFO"
            $procs = Get-Process -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match "^(hermes|llama-server|llama-cli)" }
            foreach ($p in $procs) {
                Write-Log "  Killing $($p.Name) (PID $($p.Id))" "INFO"
                try { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } catch { }
            }
            $progress.Value = 55
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Seconds 2

            Write-Log "Checking port 18434..." "INFO"
            $portLines = $null
            try {
                $portLines = netstat -ano 2>$null | Select-String ":18434\s+.*LISTENING"
            } catch { }
            if ($portLines) {
                Write-Log "  Port 18434 still in use. Attempting to kill holder..." "WARN"
                $pids = $portLines | ForEach-Object { ($_.Line -split '\s+')[-1] } | Select-Object -Unique
                foreach ($p in $pids) {
                    if ($p -match '^\d+$' -and $p -ne '0') {
                        Write-Log "  Killing PID $p holding port 18434..." "INFO"
                        try { Stop-Process -Id ([int]$p) -Force -ErrorAction SilentlyContinue } catch { }
                    }
                }
            } else {
                Write-Log "  Port 18434 is free." "INFO"
            }

            Start-Sleep -Seconds 1
            $progress.Value = 85
            [System.Windows.Forms.Application]::DoEvents()

            Write-Log "Final process check..." "INFO"
            $remaining = Get-Process -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match "^(hermes|llama-server|llama-cli)" }
            if ($remaining) {
                foreach ($p in $remaining) {
                    Write-Log "  Remaining: $($p.Name) (PID $($p.Id))" "WARN"
                }
            } else {
                Write-Log "All Hermes/llama processes are closed." "INFO"
            }

            $progress.Value = 100
            Write-Log "Shutdown complete." "INFO"
        } catch {
            Write-Log "STOP failed: $($_.Exception.Message)" "ERROR"
        } finally {
            $script:OperationInProgress = $false
            $script:ShutdownCompleted = $true
            $StartButton.Enabled = $true
            $StopButton.Enabled = $true
            $closeBtn.Enabled = $true
            try {
                $logLines | Set-Content -Path $logPath -Encoding UTF8
                Write-Log "Log saved to: $displayLogPath" "INFO"
            } catch { }
        }
    }

    $form = New-Object System.Windows.Forms.Form
    $form.Text = "Hermes Start/Stop Utility"
    $form.Size = New-Object System.Drawing.Size(700, 500)
    $form.StartPosition = "CenterScreen"
    $form.BackColor = [System.Drawing.Color]::FromArgb(24, 24, 32)
    $form.ForeColor = [System.Drawing.Color]::White
    $form.Font = New-Object System.Drawing.Font("Segoe UI", 10)
    $form.FormBorderStyle = "FixedDialog"
    $form.MaximizeBox = $false
    $form.MinimizeBox = $true

    $title = New-Object System.Windows.Forms.Label
    $title.Text = "Hermes Start / Stop"
    $title.Font = New-Object System.Drawing.Font("Segoe UI", 15, [System.Drawing.FontStyle]::Bold)
    $title.ForeColor = [System.Drawing.Color]::FromArgb(255, 200, 80)
    $title.Location = New-Object System.Drawing.Point(20, 15)
    $title.AutoSize = $true
    $form.Controls.Add($title)

    $subtitle = New-Object System.Windows.Forms.Label
    $subtitle.Text = "Start or stop the gateway, Hermes desktop app, and llama processes."
    $subtitle.ForeColor = [System.Drawing.Color]::LightGray
    $subtitle.Location = New-Object System.Drawing.Point(20, 48)
    $subtitle.AutoSize = $true
    $form.Controls.Add($subtitle)

    $script:LogBox = New-Object System.Windows.Forms.RichTextBox
    $script:LogBox.Location = New-Object System.Drawing.Point(20, 80)
    $script:LogBox.Size = New-Object System.Drawing.Size(645, 315)
    $script:LogBox.BackColor = [System.Drawing.Color]::FromArgb(12, 12, 18)
    $script:LogBox.ForeColor = [System.Drawing.Color]::FromArgb(180, 255, 180)
    $script:LogBox.Font = New-Object System.Drawing.Font("Consolas", 9)
    $script:LogBox.ReadOnly = $true
    $script:LogBox.BorderStyle = "FixedSingle"
    $script:LogBox.WordWrap = $true
    $form.Controls.Add($script:LogBox)

    $progress = New-Object System.Windows.Forms.ProgressBar
    $progress.Location = New-Object System.Drawing.Point(20, 410)
    $progress.Size = New-Object System.Drawing.Size(350, 22)
    $progress.Style = "Continuous"
    $progress.Minimum = 0
    $progress.Maximum = 100
    $progress.Value = 0
    $form.Controls.Add($progress)

    $startBtn = New-Object System.Windows.Forms.Button
    $startBtn.Text = "Start"
    $startBtn.Location = New-Object System.Drawing.Point(375, 408)
    $startBtn.Size = New-Object System.Drawing.Size(90, 28)
    $startBtn.BackColor = [System.Drawing.Color]::FromArgb(46, 130, 74)
    $startBtn.ForeColor = [System.Drawing.Color]::White
    $startBtn.FlatStyle = "Flat"
    $startBtn.Enabled = $true
    $startBtn.Add_Click({ Start-HermesControl -StartButton $startBtn -StopButton $stopBtn })
    $form.Controls.Add($startBtn)

    $stopBtn = New-Object System.Windows.Forms.Button
    $stopBtn.Text = "Stop"
    $stopBtn.Location = New-Object System.Drawing.Point(470, 408)
    $stopBtn.Size = New-Object System.Drawing.Size(90, 28)
    $stopBtn.BackColor = [System.Drawing.Color]::FromArgb(160, 70, 70)
    $stopBtn.ForeColor = [System.Drawing.Color]::White
    $stopBtn.FlatStyle = "Flat"
    $stopBtn.Enabled = $true
    $stopBtn.Add_Click({ Stop-HermesControl -StartButton $startBtn -StopButton $stopBtn })
    $form.Controls.Add($stopBtn)

    $closeBtn = New-Object System.Windows.Forms.Button
    $closeBtn.Text = "Close"
    $closeBtn.Location = New-Object System.Drawing.Point(565, 408)
    $closeBtn.Size = New-Object System.Drawing.Size(100, 28)
    $closeBtn.BackColor = [System.Drawing.Color]::FromArgb(60, 60, 80)
    $closeBtn.ForeColor = [System.Drawing.Color]::White
    $closeBtn.FlatStyle = "Flat"
    $closeBtn.Enabled = $true
    $closeBtn.Add_Click({ $form.Close() })
    $form.Controls.Add($closeBtn)

    $logPathLabel = New-Object System.Windows.Forms.Label
    $logPathLabel.Text = "Log: $displayLogPath"
    $logPathLabel.ForeColor = [System.Drawing.Color]::Gray
    $logPathLabel.Location = New-Object System.Drawing.Point(20, 445)
    $logPathLabel.AutoSize = $true
    $form.Controls.Add($logPathLabel)

    $form.Add_FormClosing({
        try {
            if ($script:OperationInProgress) {
                $result = [System.Windows.Forms.MessageBox]::Show(
                    "A Hermes start or stop operation is still in progress. Close anyway?",
                    "Hermes Start/Stop Utility",
                    [System.Windows.Forms.MessageBoxButtons]::YesNo,
                    [System.Windows.Forms.MessageBoxIcon]::Warning
                )
                if ($result -ne [System.Windows.Forms.DialogResult]::Yes) {
                    $_.Cancel = $true
                }
            }
        } catch { }
    })

    $form.Add_Shown({
        $script:ShutdownCompleted = $true
        $script:OperationInProgress = $false
        if ($Action -eq "Start") {
            Start-HermesControl -StartButton $startBtn -StopButton $stopBtn
        } elseif ($Action -eq "Stop") {
            Stop-HermesControl -StartButton $startBtn -StopButton $stopBtn
        } else {
            Write-Simple "Ready. Choose Start or Stop."
            $closeBtn.Enabled = $true
        }
    })

    [void]$form.ShowDialog()
}
catch {
    $errText = @(
        "Hermes Start/Stop Utility failed to start.",
        "Time: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')",
        "Error: $($_.Exception.Message)",
        "Line: $($_.InvocationInfo.ScriptLineNumber)",
        "Command: $($_.InvocationInfo.Line.Trim())",
        "Position: $($_.InvocationInfo.PositionMessage)",
        "StackTrace:",
        $_.ScriptStackTrace
    ) -join "`r`n"

    try { $errText | Set-Content -Path $crashLogPath -Encoding UTF8 } catch { }
    try { $errText | Set-Content -Path $debugErrorPath -Encoding UTF8 } catch { }

    if ($debugMode) {
        Write-Host "`n=== SCRIPT ERROR ===" -ForegroundColor Red
        Write-Host $errText -ForegroundColor Yellow
        Read-Host "`nPress Enter to close"
    } else {
        try {
            [System.Windows.Forms.MessageBox]::Show(
                $errText,
                "Hermes Start/Stop Utility — Startup Error",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Error
            ) | Out-Null
        } catch {
            Write-Host $errText
        }
    }
    exit 1
}