# Hermes Control

A Windows PowerShell utility that starts or cleanly stops Hermes, the Hermes gateway, and llama processes.

![Hermes start completion](docs/images/start-complete.png)

![Hermes stop completion](docs/images/stop-complete.png)

## Features

- Stops the Hermes gateway through the Hermes CLI when available.
- Starts the Hermes gateway and Hermes Agent desktop app.
- Provides separate Start and Stop buttons in the GUI.
- Stops processes whose names begin with `Hermes`, `llama-server`, or `llama-cli`.
- Checks and clears port `18434` when it is still listening.
- Displays progress and detailed status in a Windows Forms window.
- Writes timestamped shutdown logs to the user's profile:
  - `%USERPROFILE%\hermes-shutdown-YYYYMMDD-HHmmss.log`
  - `%USERPROFILE%\hermes-shutdown-crash.log`
- Relaunches itself in STA mode when required.

## Requirements

- Windows
- Windows PowerShell 5.1 or PowerShell 7
- `.NET` support for `System.Windows.Forms`
- Optional: Hermes CLI on `PATH`

## Usage

From PowerShell:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File ".\Hermes-Control.ps1"
```

To keep the host window visible and capture startup errors:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File ".\Hermes-Control.ps1" -DebugKeepOpen
```

To run an action directly without choosing a button:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File ".\Hermes-Control.ps1" -Action Start
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File ".\Hermes-Control.ps1" -Action Stop
```

The utility is also suitable for double-clicking from File Explorer when its execution policy permits local scripts.

## What It Stops

The utility performs these checks in order:

1. Detects matching processes or a listening process on port `18434`.
2. Requests a clean gateway shutdown with `hermes gateway stop`.
3. Force-stops matching Hermes and llama processes.
4. Kills any remaining process holding port `18434`.
5. Verifies that matching processes are gone and that the port is free.

## What It Starts

In START mode, the utility runs `hermes gateway start` and launches the Hermes Agent Windows app through its installed Start menu App ID. It then verifies that Hermes processes or port `18434` are active.

> [!WARNING]
> This script terminates matching processes by PID with `Stop-Process -Force`. Review the running process names before use on systems that share names or PIDs outside your intended Hermes installation.

## Logs

Normal shutdown logs are saved under the user's profile with a timestamp. If startup itself fails, a crash log is written to `%USERPROFILE%\hermes-shutdown-crash.log`.

## AI Assistance Disclosure

This repository and parts of its implementation, documentation, and diagnostics were created with assistance from an AI coding assistant. AI-generated changes should be reviewed before use, especially because the script stops processes and may modify system state.

The script has been tested several times in a live environment and has been confirmed working on at least one live Windows machine. Live testing verified both START and STOP operations: START launched the gateway and Hermes Agent; STOP removed matching Hermes/llama processes and released port `18434`.

## License

Licensed under the MIT License. See [LICENSE](LICENSE).
