from __future__ import annotations

from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader
import os
from pathlib import Path
import subprocess
import tempfile
from types import SimpleNamespace
import unittest
from unittest import mock

PROJECT_ROOT = Path(__file__).resolve().parent.parent
LAUNCHER_PATH = PROJECT_ROOT / "control_panel" / "launch_panel.pyw"


def load_launcher_module():
    loader = SourceFileLoader("fastbopomofo_launch_panel", str(LAUNCHER_PATH))
    spec = spec_from_loader(loader.name, loader)
    assert spec is not None
    module = module_from_spec(spec)
    loader.exec_module(module)
    return module


class PanelLauncherTest(unittest.TestCase):
    def setUp(self):
        self.launcher = load_launcher_module()
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.panel_dir = self.root / "control_panel"
        self.panel_dir.mkdir(parents=True)
        self.panel_script = self.panel_dir / "FastBopomofoControlPanel.ps1"
        self.desktop_script = self.panel_dir / "launch_fast_bopomofo.ps1"
        self.panel_script.write_text("# panel\n", encoding="utf-8")
        self.desktop_script.write_text("# desktop\n", encoding="utf-8")

        self.fake_windir = self.root / "Windows"
        self.fake_ps = (
            self.fake_windir
            / "System32"
            / "WindowsPowerShell"
            / "v1.0"
            / "powershell.exe"
        )
        self.fake_ps.parent.mkdir(parents=True)
        self.fake_ps.write_bytes(b"")
        self.env = {"WINDIR": str(self.fake_windir)}

    def test_wow64_keeps_native_panel_host(self):
        env = dict(self.env, PROCESSOR_ARCHITEW6432='AMD64')
        self.assertIn('Sysnative', self.launcher.resolve_system_powershell(env).parts)

    def test_resolve_system_powershell_prefers_windir(self):
        resolved = self.launcher.resolve_system_powershell(self.env)
        self.assertEqual(resolved, self.fake_ps)
        self.assertTrue(resolved.is_absolute())

    def test_build_powershell_args_uses_sta_and_hidden(self):
        args = self.launcher.build_powershell_args(
            self.fake_ps, self.panel_script, extra_args=["-NoPanel"]
        )
        self.assertEqual(
            args,
            [
                str(self.fake_ps),
                "-NoProfile",
                "-ExecutionPolicy",
                "Bypass",
                "-STA",
                "-WindowStyle",
                "Hidden",
                "-File",
                str(self.panel_script),
                "-NoPanel",
            ],
        )

    def test_panel_mode_spawns_control_panel_no_window_without_desktop_bootstrap(self):
        popen_calls = []
        run_calls = []

        def fake_popen(cmd, **kwargs):
            popen_calls.append((cmd, kwargs))
            return object()

        def fake_run(cmd, **kwargs):
            run_calls.append((cmd, kwargs))
            return SimpleNamespace(returncode=0)

        rc = self.launcher.launch(
            "panel",
            panel_dir=self.panel_dir,
            env=self.env,
            popen_fn=fake_popen,
            run_fn=fake_run,
        )

        self.assertEqual(rc, 0)
        self.assertEqual(len(run_calls), 0)
        self.assertEqual(len(popen_calls), 1)
        cmd, kwargs = popen_calls[0]
        self.assertEqual(cmd[0], str(self.fake_ps))
        self.assertIn("-STA", cmd)
        self.assertIn("-WindowStyle", cmd)
        self.assertIn("Hidden", cmd)
        self.assertEqual(cmd[-2:], ["-File", str(self.panel_script)])
        self.assertEqual(kwargs["cwd"], str(self.panel_dir))
        self.assertEqual(kwargs["stdin"], subprocess.DEVNULL)
        self.assertEqual(kwargs["stdout"], subprocess.DEVNULL)
        self.assertEqual(kwargs["stderr"], subprocess.DEVNULL)
        expected_flags = self.launcher.CREATE_NO_WINDOW if os.name == "nt" else 0
        self.assertEqual(kwargs["creationflags"], expected_flags)

    def test_desktop_mode_runs_bootstrap_with_nopanel_then_spawns_panel(self):
        events = []

        def fake_run(cmd, **kwargs):
            events.append(("run", cmd, kwargs))
            return SimpleNamespace(returncode=0)

        def fake_popen(cmd, **kwargs):
            events.append(("popen", cmd, kwargs))
            return object()

        rc = self.launcher.launch(
            "desktop",
            panel_dir=self.panel_dir,
            env=self.env,
            popen_fn=fake_popen,
            run_fn=fake_run,
        )

        self.assertEqual(rc, 0)
        self.assertEqual([e[0] for e in events], ["run", "popen"])

        _, run_cmd, run_kwargs = events[0]
        self.assertEqual(run_cmd[0], str(self.fake_ps))
        self.assertIn("-STA", run_cmd)
        self.assertEqual(run_cmd[-3:], ["-File", str(self.desktop_script), "-NoPanel"])
        self.assertEqual(run_kwargs["stdin"], subprocess.DEVNULL)
        self.assertEqual(run_kwargs["stdout"], subprocess.DEVNULL)
        self.assertEqual(run_kwargs["stderr"], subprocess.DEVNULL)
        self.assertFalse(run_kwargs["check"])
        expected_flags = self.launcher.CREATE_NO_WINDOW if os.name == "nt" else 0
        self.assertEqual(run_kwargs["creationflags"], expected_flags)

        _, popen_cmd, popen_kwargs = events[1]
        self.assertEqual(popen_cmd[0], str(self.fake_ps))
        self.assertIn("-STA", popen_cmd)
        self.assertEqual(popen_cmd[-2:], ["-File", str(self.panel_script)])
        self.assertEqual(popen_kwargs["creationflags"], expected_flags)

    def test_desktop_mode_with_no_panel_and_restart_skips_panel_spawn(self):
        run_calls = []
        popen_calls = []

        def fake_run(cmd, **kwargs):
            run_calls.append((cmd, kwargs))
            return SimpleNamespace(returncode=0)

        def fake_popen(cmd, **kwargs):
            popen_calls.append((cmd, kwargs))
            return object()

        rc = self.launcher.launch(
            "desktop",
            no_panel=True,
            restart=True,
            panel_dir=self.panel_dir,
            env=self.env,
            popen_fn=fake_popen,
            run_fn=fake_run,
        )

        self.assertEqual(rc, 0)
        self.assertEqual(len(popen_calls), 0)
        self.assertEqual(len(run_calls), 1)
        cmd, _ = run_calls[0]
        self.assertEqual(
            cmd[-4:], ["-File", str(self.desktop_script), "-NoPanel", "-Restart"]
        )

    def test_desktop_mode_still_opens_panel_when_bootstrap_times_out(self):
        popen_calls = []

        def fake_run(cmd, **kwargs):
            raise subprocess.TimeoutExpired(cmd=cmd, timeout=kwargs["timeout"])

        def fake_popen(cmd, **kwargs):
            popen_calls.append((cmd, kwargs))
            return object()

        rc = self.launcher.launch(
            "desktop",
            panel_dir=self.panel_dir,
            env=self.env,
            popen_fn=fake_popen,
            run_fn=fake_run,
        )

        self.assertEqual(rc, 0)
        self.assertEqual(len(popen_calls), 1)
        self.assertEqual(popen_calls[0][0][-2:], ["-File", str(self.panel_script)])

    def test_desktop_mode_with_no_panel_returns_nonzero_on_bootstrap_failure(self):
        def fake_run(cmd, **kwargs):
            return SimpleNamespace(returncode=3)

        rc = self.launcher.launch(
            "desktop",
            no_panel=True,
            panel_dir=self.panel_dir,
            env=self.env,
            popen_fn=lambda *a, **k: self.fail("panel must not be spawned"),
            run_fn=fake_run,
        )
        self.assertEqual(rc, 3)

    def test_missing_powershell_returns_nonzero(self):
        empty_env = {"WINDIR": str(self.root / "missing-windows")}
        rc = self.launcher.launch(
            "panel",
            panel_dir=self.panel_dir,
            env=empty_env,
            popen_fn=lambda *a, **k: self.fail("should not spawn"),
        )
        self.assertEqual(rc, 1)

    def test_missing_panel_script_returns_nonzero(self):
        self.panel_script.unlink()
        rc = self.launcher.launch(
            "panel",
            panel_dir=self.panel_dir,
            env=self.env,
            popen_fn=lambda *a, **k: self.fail("should not spawn"),
        )
        self.assertEqual(rc, 1)

    def test_invalid_mode_raises(self):
        with self.assertRaises(ValueError):
            self.launcher.launch("unknown", panel_dir=self.panel_dir, env=self.env)

    def test_parse_args_defaults_and_flags(self):
        default_args = self.launcher.parse_args([])
        self.assertEqual(default_args.mode, "panel")
        self.assertFalse(default_args.no_panel)
        self.assertFalse(default_args.restart)

        desktop_args = self.launcher.parse_args(["desktop", "--no-panel", "--restart"])
        self.assertEqual(desktop_args.mode, "desktop")
        self.assertTrue(desktop_args.no_panel)
        self.assertTrue(desktop_args.restart)

    @unittest.skipUnless(os.name == "nt", "Windows pythonw CREATE_NO_WINDOW integration test")
    def test_real_pythonw_create_no_window_sta_and_child_python_no_console(self):
        pythonw = Path(r"C:\Program Files (x86)\PIME\python\python3\pythonw.exe")
        python_exe = Path(r"C:\Program Files (x86)\PIME\python\python3\python.exe")
        if not pythonw.is_file() or not python_exe.is_file():
            self.skipTest("PIME embedded pythonw.exe/python.exe not installed")

        result_file = self.root / "probe-result.txt"
        pid_file = self.root / "probe.pid"
        pid_tmp = self.root / "probe.pid.tmp"
        iso_panel_dir = self.root / "目錄 含空白"
        iso_panel_dir.mkdir(parents=True)
        iso_launcher = iso_panel_dir / "launch_panel.pyw"
        iso_launcher.write_bytes(LAUNCHER_PATH.read_bytes())

        ps_quote = lambda value: str(value).replace("'", "''")
        probe_script = iso_panel_dir / "FastBopomofoControlPanel.ps1"
        probe_script.write_text(
            f"[IO.File]::WriteAllText('{ps_quote(pid_tmp)}', \"$PID\", [Text.Encoding]::ASCII)\n"
            f"[IO.File]::Move('{ps_quote(pid_tmp)}', '{ps_quote(pid_file)}')\n"
            "Add-Type -Namespace FbProbe -Name ConsoleWin -MemberDefinition '"
            "[DllImport(\"kernel32.dll\")] public static extern IntPtr GetConsoleWindow();"
            "[DllImport(\"user32.dll\")] public static extern bool IsWindowVisible(IntPtr h);'\n"
            "$apt = [Threading.Thread]::CurrentThread.GetApartmentState()\n"
            "$psHwnd = [FbProbe.ConsoleWin]::GetConsoleWindow()\n"
            "$psVis = [FbProbe.ConsoleWin]::IsWindowVisible($psHwnd)\n"
            f"$pyOut = (& '{ps_quote(python_exe)}' -c \"import ctypes; k=ctypes.windll.kernel32; u=ctypes.windll.user32; h=k.GetConsoleWindow(); print('%s|%s' % (h, bool(u.IsWindowVisible(h))))\" 2>&1 | Out-String).Trim()\n"
            f"[IO.File]::WriteAllText('{ps_quote(result_file)}', \"$apt|$psHwnd|$psVis|$pyOut\", [Text.UTF8Encoding]::new($false))\n",
            encoding="utf-8-sig",
        )

        # Invoke the real pythonw.exe launcher in an isolated directory with Unicode + spaces.
        proc = subprocess.run(
            [str(pythonw), str(iso_launcher), "panel"],
            timeout=15,
            check=True,
        )
        self.assertEqual(proc.returncode, 0)

        import ctypes
        from ctypes import wintypes
        import time

        deadline = time.monotonic() + 10.0
        while time.monotonic() < deadline and not pid_file.is_file():
            time.sleep(0.05)
        self.assertTrue(pid_file.is_file(), "isolated probe script did not record its PID")
        child_pid = int(pid_file.read_text(encoding="ascii").strip())

        SYNCHRONIZE = 0x00100000
        PROCESS_QUERY_LIMITED_INFORMATION = 0x00001000
        WAIT_OBJECT_0 = 0x00000000
        ERROR_INVALID_PARAMETER = 87

        kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
        kernel32.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
        kernel32.OpenProcess.restype = wintypes.HANDLE
        kernel32.WaitForSingleObject.argtypes = [wintypes.HANDLE, wintypes.DWORD]
        kernel32.WaitForSingleObject.restype = wintypes.DWORD
        kernel32.GetExitCodeProcess.argtypes = [wintypes.HANDLE, ctypes.POINTER(wintypes.DWORD)]
        kernel32.GetExitCodeProcess.restype = wintypes.BOOL
        kernel32.CloseHandle.argtypes = [wintypes.HANDLE]
        kernel32.CloseHandle.restype = wintypes.BOOL

        handle = kernel32.OpenProcess(
            SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION, False, child_pid
        )
        if not handle:
            err = ctypes.get_last_error()
            if err != ERROR_INVALID_PARAMETER:
                raise ctypes.WinError(err)
        else:
            try:
                wait_rc = kernel32.WaitForSingleObject(handle, 15000)
                self.assertEqual(
                    wait_rc,
                    WAIT_OBJECT_0,
                    f"timed out waiting for probe PowerShell PID {child_pid} (rc={wait_rc})",
                )
                exit_code = wintypes.DWORD()
                if not kernel32.GetExitCodeProcess(handle, ctypes.byref(exit_code)):
                    raise ctypes.WinError(ctypes.get_last_error())
                self.assertEqual(exit_code.value, 0, "probe PowerShell exited with non-zero code")
            finally:
                if not kernel32.CloseHandle(handle):
                    raise ctypes.WinError(ctypes.get_last_error())

        self.assertTrue(result_file.is_file(), "isolated probe script did not produce result file")
        parts = result_file.read_text(encoding="utf-8").strip().split("|")
        self.assertEqual(parts[0], "STA")
        self.assertEqual(parts[1], "0")
        self.assertEqual(parts[2], "False")
        self.assertEqual(parts[3], "0")
        self.assertEqual(parts[4], "False")

    def test_main_forwards_parsed_args(self):
        with mock.patch.object(self.launcher, "launch", return_value=0) as mocked:
            rc = self.launcher.main(["desktop", "--no-panel"])
        self.assertEqual(rc, 0)
        mocked.assert_called_once_with(mode="desktop", no_panel=True, restart=False)


if __name__ == "__main__":
    unittest.main()
