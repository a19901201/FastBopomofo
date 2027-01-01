"""Console-less launcher for FastBopomofo desktop and Start menu shortcuts.

Run via PIME's embedded ``pythonw.exe`` (GUI subsystem) so Windows never
allocates or flashes a console window before PowerShell starts. Child
PowerShell processes are launched with ``CREATE_NO_WINDOW`` and explicit
``-STA`` using the absolute system Windows PowerShell 5.1 path.

Usage:
    pythonw.exe launch_panel.pyw [panel|desktop] [--no-panel] [--restart]
"""

from __future__ import annotations

import argparse
import os
from pathlib import Path
import subprocess
from typing import Callable, List, Mapping, Optional, Sequence, Union

CREATE_NO_WINDOW = getattr(subprocess, "CREATE_NO_WINDOW", 0x08000000)
DESKTOP_PREFLIGHT_TIMEOUT_SECONDS = 30.0
DEFAULT_PANEL_SCRIPT = "FastBopomofoControlPanel.ps1"
DEFAULT_DESKTOP_SCRIPT = "launch_fast_bopomofo.ps1"


def resolve_system_powershell(env: Optional[Mapping[str, str]] = None) -> Path:
    """Return the absolute path to Windows PowerShell 5.1."""
    environ = os.environ if env is None else env
    windir = environ.get("WINDIR") or environ.get("SystemRoot") or r"C:\Windows"
    # PIME's 32-bit pythonw otherwise gets redirected to 32-bit PowerShell.
    system = "Sysnative" if environ.get("PROCESSOR_ARCHITEW6432") else "System32"
    return Path(windir) / system / "WindowsPowerShell" / "v1.0" / "powershell.exe"


def build_powershell_args(
    powershell_path: Union[str, Path],
    script_path: Union[str, Path],
    extra_args: Sequence[str] = (),
) -> List[str]:
    """Build argument list for launching a FastBopomofo script hidden in STA."""
    return [
        str(powershell_path),
        "-NoProfile",
        "-ExecutionPolicy",
        "Bypass",
        "-STA",
        "-WindowStyle",
        "Hidden",
        "-File",
        str(script_path),
        *extra_args,
    ]


def _creation_flags() -> int:
    return CREATE_NO_WINDOW if os.name == "nt" else 0


def _spawn_hidden(
    cmd: Sequence[str],
    cwd: Path,
    popen_fn: Callable[..., object],
) -> object:
    return popen_fn(
        list(cmd),
        cwd=str(cwd),
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        close_fds=True,
        creationflags=_creation_flags(),
    )


def _run_hidden(
    cmd: Sequence[str],
    cwd: Path,
    run_fn: Callable[..., object],
    timeout: float,
) -> int:
    result = run_fn(
        list(cmd),
        cwd=str(cwd),
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        close_fds=True,
        creationflags=_creation_flags(),
        timeout=timeout,
        check=False,
    )
    returncode = getattr(result, "returncode", 0)
    return int(returncode) if returncode is not None else 0


def launch(
    mode: str = "panel",
    *,
    no_panel: bool = False,
    restart: bool = False,
    panel_dir: Optional[Path] = None,
    env: Optional[Mapping[str, str]] = None,
    popen_fn: Optional[Callable[..., object]] = None,
    run_fn: Optional[Callable[..., object]] = None,
    preflight_timeout: float = DESKTOP_PREFLIGHT_TIMEOUT_SECONDS,
) -> int:
    """Launch FastBopomofo desktop bootstrap and/or control panel without a console."""
    if mode not in ("panel", "desktop"):
        raise ValueError(f"Unsupported launch mode: {mode!r}")

    resolved_panel_dir = Path(__file__).resolve().parent if panel_dir is None else Path(panel_dir)
    powershell = resolve_system_powershell(env)
    if not powershell.is_file():
        return 1

    spawn = subprocess.Popen if popen_fn is None else popen_fn
    runner = subprocess.run if run_fn is None else run_fn

    preflight_rc = 0
    if mode == "desktop":
        desktop_script = resolved_panel_dir / DEFAULT_DESKTOP_SCRIPT
        if desktop_script.is_file():
            extra: List[str] = ["-NoPanel"]
            if restart:
                extra.append("-Restart")
            desktop_cmd = build_powershell_args(powershell, desktop_script, extra)
            try:
                preflight_rc = _run_hidden(desktop_cmd, resolved_panel_dir, runner, preflight_timeout)
            except (OSError, subprocess.TimeoutExpired):
                preflight_rc = 1
        else:
            preflight_rc = 1

        if no_panel:
            return preflight_rc

    panel_script = resolved_panel_dir / DEFAULT_PANEL_SCRIPT
    if not panel_script.is_file():
        return 1

    panel_cmd = build_powershell_args(powershell, panel_script)
    _spawn_hidden(panel_cmd, resolved_panel_dir, spawn)
    return 0


def parse_args(argv: Optional[Sequence[str]] = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Console-less launcher for FastBopomofo."
    )
    parser.add_argument(
        "mode",
        nargs="?",
        default="panel",
        choices=("panel", "desktop"),
        help="Entry point to launch: panel (default) or desktop.",
    )
    parser.add_argument(
        "--no-panel",
        action="store_true",
        help="In desktop mode, run bootstrap only without opening the control panel.",
    )
    parser.add_argument(
        "--restart",
        action="store_true",
        help="In desktop mode, forward -Restart to launch_fast_bopomofo.ps1.",
    )
    return parser.parse_args(argv)


def main(argv: Optional[Sequence[str]] = None) -> int:
    args = parse_args(argv)
    return launch(
        mode=args.mode,
        no_panel=args.no_panel,
        restart=args.restart,
    )


if __name__ == "__main__":
    raise SystemExit(main())
