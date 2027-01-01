# FastBopomofo native candidate UI

This directory contains the out-of-process candidate window helper for
FastBopomofo (極速注音). The helper is opt-in. By default PIME renders candidates.

## Architecture

- **`helper/` — out-of-process candidate window.** A standalone executable
  (`FastBopomofoCandidateUI.exe`) that draws the vertical-first candidate grid
  in its own process and never loads into another application. Every process,
  games included, keeps only PIME's original signed `PIMETextService.dll`.
- Window class: `FastBopomofoCandidateWindow`
- Named pipe: `\\.\pipe\FastBopomofo.CandidateUI`
- Single-instance mutex: `Local\FastBopomofo.CandidateUI`
- Control panel entry: `control_panel/FastBopomofoControlPanel.ps1`
- If the helper is absent, blocked by foreground policy, or exits, PIME's own
  signed candidate window remains usable.

The legacy in-process `PIMETextService.dll` build (`src/`, `bin/`,
`build_native_ui.ps1`) has been removed from the overlay and repository build
path. Unsigned text-service DLLs are not built or packaged.

## Building from source

`FastBopomofoCandidateUI.exe` is built automatically from source during overlay
assembly (`build_pime_overlay.ps1`) and is not tracked as a prebuilt binary.

To build it manually on Windows with Visual Studio 2022 (or Build Tools 2022)
C++ desktop tools and CMake:

```powershell
.\native_ui\helper\build_helper.ps1 -Architecture x64 -Configuration Release
```

`build_helper.ps1` discovers Visual Studio installations via `vswhere.exe`
(including Build Tools) and supports bundled CMake as well as `cmake.exe` on
`PATH` / `CMAKE_BIN` for CI environments.

## Upstream & License

The candidate renderer derives from PIME's libIME2 `CandidateWindow`:

- Upstream PIME commit: `26fcf6ac8874e76b8f75f6826811b03bfdfc2e89`
  (`v1.3.0-stable`, matching the bundled PIME runtime)
- Upstream libIME2 commit: `8ad3c9b433d930ce5614c483461dfa78cedb5efd`
- Upstream: https://github.com/EasyIME/PIME
- License: LGPL-2.0-or-later; see `LGPL-2.0.txt`.
