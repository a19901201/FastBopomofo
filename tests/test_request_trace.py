"""The trace must record which callbacks arrive and nothing about what was typed."""

from __future__ import annotations

from datetime import datetime, timedelta
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from unittest import mock

from bopomofo_core import request_trace
from bopomofo_core.request_trace import (
    RequestTrace,
    TRACE_NAME,
    current_log_path,
    is_daily_log_name,
    logs_dir,
    prune_old_logs,
)


class RequestTraceTest(unittest.TestCase):
    def setUp(self) -> None:
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        previous = os.environ.get("APPDATA")
        os.environ["APPDATA"] = self.directory.name
        self.addCleanup(
            lambda: os.environ.__setitem__("APPDATA", previous)
            if previous is not None
            else os.environ.pop("APPDATA", None)
        )
        self.state_root = os.path.join(self.directory.name, "FastBopomofo")
        os.makedirs(self.state_root, exist_ok=True)

    def _switch_on(self, *, bom: bool = False) -> None:
        encoding = "utf-8-sig" if bom else "utf-8"
        with open(
            os.path.join(self.state_root, TRACE_NAME), "w", encoding=encoding
        ) as handle:
            json.dump({"enabled": True}, handle)

    def _log(self) -> str:
        path = current_log_path()
        if not os.path.exists(path):
            return ""
        with open(path, "r", encoding="utf-8") as handle:
            return handle.read()

    def test_prunes_expired_daily_logs_only(self) -> None:
        target = logs_dir()
        os.makedirs(target, exist_ok=True)
        now = datetime(2027, 1, 15, 12, 0, 0)
        old_file = os.path.join(target, "keyevent-trace-2026-12-20.log")
        recent_file = os.path.join(target, "keyevent-trace-2027-01-10.log")
        unrelated_file = os.path.join(target, "fastbopomofo-2026-12-01.log")
        note_file = os.path.join(target, "keyevent-trace-notes.log")
        invalid_date_file = os.path.join(target, "keyevent-trace-2026-99-99.log")
        for path, age_days in (
            (old_file, 26),
            (recent_file, 5),
            (unrelated_file, 45),
            (note_file, 45),
            (invalid_date_file, 45),
        ):
            with open(path, "w", encoding="utf-8") as handle:
                handle.write("x\n")
            stamp = (now - timedelta(days=age_days)).timestamp()
            os.utime(path, (stamp, stamp))
        self.assertTrue(is_daily_log_name("keyevent-trace-2026-12-20.log"))
        self.assertFalse(is_daily_log_name("keyevent-trace-notes.log"))
        self.assertFalse(is_daily_log_name("keyevent-trace-2026-99-99.log"))
        removed = prune_old_logs(target, retention_days=14, now=now)
        self.assertEqual(1, removed)
        self.assertFalse(os.path.exists(old_file))
        self.assertTrue(os.path.exists(recent_file))
        self.assertTrue(os.path.exists(unrelated_file))
        self.assertTrue(os.path.exists(note_file))
        self.assertTrue(os.path.exists(invalid_date_file))

    def test_resets_line_limit_on_next_day(self) -> None:
        self._switch_on()
        trace = RequestTrace()
        day1 = datetime(2027, 1, 15, 23, 59, 0)
        day2 = datetime(2027, 1, 16, 0, 1, 0)
        msg = {"method": "filterKeyDown", "keyCode": 0x10}
        reply = {"return": True}

        with mock.patch.object(request_trace, "MAX_LINES", 3), mock.patch.object(
            request_trace, "datetime"
        ) as mock_dt:
            mock_dt.now.return_value = day1
            mock_dt.strptime.side_effect = datetime.strptime
            for _ in range(5):
                trace.record(msg, reply)

            day1_path = current_log_path(day1)
            with open(day1_path, "r", encoding="utf-8") as handle:
                day1_lines = handle.read().splitlines()
            self.assertEqual(3, len(day1_lines))

            mock_dt.now.return_value = day2
            for _ in range(4):
                trace.record(msg, reply)

            day2_path = current_log_path(day2)
            with open(day2_path, "r", encoding="utf-8") as handle:
                day2_lines = handle.read().splitlines()
            self.assertEqual(3, len(day2_lines))

    def test_trace_script_show_and_clear_only_touch_daily_logs(self) -> None:
        shell = shutil.which("pwsh") or shutil.which("powershell")
        if not shell:
            self.skipTest("PowerShell is not available")
        script = os.path.abspath(
            os.path.join(
                os.path.dirname(__file__),
                "..",
                "native_ui",
                "diagnostics",
                "trace_key_events.ps1",
            )
        )
        target = logs_dir()
        os.makedirs(target, exist_ok=True)
        day1 = os.path.join(target, "keyevent-trace-2027-01-01.log")
        day2 = os.path.join(target, "keyevent-trace-2027-01-02.log")
        legacy = os.path.join(self.state_root, "keyevent-trace.log")
        inside_legacy = os.path.join(target, "keyevent-trace.log")
        note = os.path.join(target, "keyevent-trace-notes.log")
        bad_date = os.path.join(target, "keyevent-trace-2026-99-99.log")
        other_log = os.path.join(target, "other.log")
        other_app_dir = os.path.join(self.directory.name, "OtherApp", "logs")
        os.makedirs(other_app_dir, exist_ok=True)
        other_app_log = os.path.join(other_app_dir, "keyevent-trace-2027-01-01.log")

        samples = {
            day1: "DAY1_MARKER\n",
            day2: "DAY2_MARKER\n",
            legacy: "LEGACY_ROOT_MARKER\n",
            inside_legacy: "INSIDE_LEGACY_MARKER\n",
            note: "NOTE_MARKER\n",
            bad_date: "BAD_DATE_MARKER\n",
            other_log: "OTHER_LOG_MARKER\n",
            other_app_log: "OTHER_APP_MARKER\n",
        }
        for path, content in samples.items():
            with open(path, "w", encoding="utf-8") as handle:
                handle.write(content)

        env = dict(os.environ)
        env["APPDATA"] = self.directory.name
        show_result = subprocess.run(
            [shell, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script, "-Show"],
            env=env,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=30,
        )
        self.assertEqual(0, show_result.returncode, show_result.stderr + show_result.stdout)
        self.assertIn("DAY1_MARKER", show_result.stdout)
        self.assertIn("DAY2_MARKER", show_result.stdout)
        for marker in (
            "LEGACY_ROOT_MARKER",
            "INSIDE_LEGACY_MARKER",
            "NOTE_MARKER",
            "BAD_DATE_MARKER",
            "OTHER_LOG_MARKER",
            "OTHER_APP_MARKER",
        ):
            self.assertNotIn(marker, show_result.stdout)

        clear_result = subprocess.run(
            [shell, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script, "-Clear"],
            env=env,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=30,
        )
        self.assertEqual(0, clear_result.returncode, clear_result.stderr + clear_result.stdout)
        self.assertFalse(os.path.exists(day1))
        self.assertFalse(os.path.exists(day2))
        for kept in (legacy, inside_legacy, note, bad_date, other_log, other_app_log):
            self.assertTrue(os.path.exists(kept), f"unexpectedly removed {kept}")

    def test_off_by_default(self) -> None:
        trace = RequestTrace()
        trace.record({"method": "filterKeyDown", "keyCode": 0x10}, {"return": True})
        self.assertEqual("", self._log())

    def test_records_shift_key_events_when_enabled(self) -> None:
        self._switch_on()
        trace = RequestTrace()
        trace.record({"method": "filterKeyDown", "keyCode": 0x10}, {"return": False})
        trace.record({"method": "filterKeyUp", "keyCode": 0x10}, {"return": True})
        log = self._log()
        self.assertIn("filterKeyDown", log)
        self.assertIn("filterKeyUp", log)
        self.assertIn("Shift", log)
        self.assertIn("passed", log)
        self.assertIn("handled", log)

    def test_never_records_what_was_typed(self) -> None:
        """A key code identifies a character, so only modifiers may be named."""
        self._switch_on()
        trace = RequestTrace()
        trace.record(
            {"method": "filterKeyDown", "keyCode": 0x41, "charCode": ord("a")},
            {"return": True},
        )
        trace.record(
            {"method": "onKeyDown", "keyCode": 0x43, "charCode": ord("c")},
            {"return": True, "compositionString": "ㄏ", "commitString": "好"},
        )
        # Checking a bare letter against the whole line is meaningless -- "a"
        # occurs inside "handled". Check the recorded fields instead.
        rows = [line.split("\t") for line in self._log().splitlines()]
        self.assertEqual(2, len(rows))
        for row in rows:
            self.assertEqual("other", row[2], row)
        log = self._log()
        for secret in ("0x41", "65", "0x43", "67", "ㄏ", "好"):
            self.assertNotIn(secret, log, f"the trace leaked {secret!r}")

    def test_ignores_composition_traffic(self) -> None:
        self._switch_on()
        trace = RequestTrace()
        trace.record({"method": "onCompositionTerminated"}, {"return": True})
        self.assertEqual("", self._log())

    def test_switch_survives_a_bom(self) -> None:
        """PowerShell writes a BOM; json.load fails on it and fails silently."""
        self._switch_on(bom=True)
        trace = RequestTrace()
        trace.record({"method": "onPreservedKey", "guid": "f02200cc"}, {"return": True})
        self.assertIn("onPreservedKey", self._log())

    def test_a_broken_switch_means_off(self) -> None:
        with open(
            os.path.join(self.state_root, TRACE_NAME), "w", encoding="utf-8"
        ) as handle:
            handle.write("{ not json")
        trace = RequestTrace()
        trace.record({"method": "filterKeyDown", "keyCode": 0x10}, {"return": True})
        self.assertEqual("", self._log())


if __name__ == "__main__":
    unittest.main()
