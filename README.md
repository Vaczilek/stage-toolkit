# Stage Toolkit

A PowerShell-based laptop refurbishment toolkit for testing hardware and system configuration.

## Features

- **Hardware Testing**: Touchpad, keyboard, camera, volume/audio
- **System Checks**: Windows activation, updates, WiFi, Ethernet
- **Network Speed Test**: Bandwidth measurement via Cloudflare
- **Configuration**: Disable sleep, hibernate, notifications, suggestions
- **Reporting**: Results displayed with pass/warn/fail status

## Requirements

- Windows 10/11
- PowerShell 5.1+
- Administrator rights

## Usage

### Build from Chunks

```powershell
.\Build.ps1
```

This assembles all `Toolkit_chunk*.ps1` files into `Toolkit.ps1`.

### Run with Build

```powershell
.\Build.ps1 -Run
```

### Launch Directly

```powershell
.\Launch.bat
```

## Project Structure

```
├── Build.ps1           # Build script - merges chunks into Toolkit.ps1
├── Toolkit.ps1         # Compiled toolkit (generated)
├── Toolkit_chunk*.ps1  # Source code in separate chunks
└── Launch.bat          # Launcher script
```

## Architecture

The code is split into chunks to reduce token usage when working with AI. The `Build.ps1` script concatenates all chunks into a single `Toolkit.ps1` file for execution.

### Chunk Organization

- **Chunk 1**: Imports, palette, constants, async infrastructure
- **Chunks 2-6**: UI components, check functions, windows

## Notes

- Reports are saved to USB (nothing written to the laptop)
- All background checks run in isolated PowerShell runspaces
- UI updates via WinForms Timer on main thread
