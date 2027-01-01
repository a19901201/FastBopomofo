"""Opt-in record of which PIME callbacks actually arrive.

Two attempts to fix the Chinese/English toggle inside console windows and
remote desktop clients were built on assumptions about which callbacks TSF
delivers there. Both were wrong. This exists so the next attempt starts from a
measurement taken in the failing environment instead.

Privacy: this records callback names, whether a key was a modifier, and
whether it was pressed or released. It never records what was typed -- no
character codes, no composition text, no application identity -- and it
never leaves the machine. It is off unless the user turns it on.
"""

from __future__ import annotations

import json
import os
import time
from datetime import datetime, timedelta

TRACE_NAME = "keyevent-trace.json"
LOG_NAME = "keyevent-trace.log"
LOG_DIR_NAME = "logs"
LOG_PREFIX = "keyevent-trace-"
LOG_SUFFIX = ".log"
RETENTION_DAYS = 14
MAX_FILE_BYTES = 2 * 1024 * 1024
MAX_LINES = 50000

VK_SHIFT = 0x10
VK_LSHIFT = 0xA0
VK_RSHIFT = 0xA1
VK_CONTROL = 0x11
VK_MENU = 0x12
VK_CAPITAL = 0x14

# Only these are named. Anything else is reported as "other" so a stray key
# code -- which is input content -- never reaches the file.
NAMED_KEYS = {
    VK_SHIFT: "Shift",
    VK_LSHIFT: "LShift",
    VK_RSHIFT: "RShift",
    VK_CONTROL: "Ctrl",
    VK_MENU: "Alt",
    VK_CAPITAL: "CapsLock",
}

# Methods worth recording. Composition traffic is deliberately excluded: it is
# noise for this question and the closest thing here to user text.
TRACKED_METHODS = {
    "filterKeyDown",
    "onKeyDown",
    "filterKeyUp",
    "onKeyUp",
    "onPreservedKey",
    "onKeyboardStatusChanged",
    "onCompartmentChanged",
    "onActivate",
    "onDeactivate",
    "onSetFocus",
    "onKillFocus",
}


def _state_root() -> str:
    appdata = os.environ.get("APPDATA") or os.path.expanduser("~")
    return os.path.join(appdata, "FastBopomofo")


def logs_dir() -> str:
    return os.path.join(_state_root(), LOG_DIR_NAME)


def current_log_path(now: datetime | None = None) -> str:
    stamp = (now or datetime.now()).strftime("%Y-%m-%d")
    return os.path.join(logs_dir(), f"{LOG_PREFIX}{stamp}{LOG_SUFFIX}")


def is_daily_log_name(name: str) -> bool:
    """Return True only for keyevent-trace-YYYY-MM-DD.log with a valid date."""
    if not (name.startswith(LOG_PREFIX) and name.endswith(LOG_SUFFIX)):
        return False
    stamp = name[len(LOG_PREFIX) : -len(LOG_SUFFIX)]
    if len(stamp) != 10:
        return False
    try:
        datetime.strptime(stamp, "%Y-%m-%d")
    except ValueError:
        return False
    return True


def prune_old_logs(
    directory: str | None = None,
    retention_days: int = RETENTION_DAYS,
    now: datetime | None = None,
) -> int:
    """Remove keyevent-trace log files older than retention_days. Never raises."""
    removed = 0
    try:
        target_dir = directory if directory is not None else logs_dir()
        if not os.path.isdir(target_dir):
            return 0
        cutoff = (now or datetime.now()) - timedelta(days=retention_days)
        for name in os.listdir(target_dir):
            if not is_daily_log_name(name):
                continue
            path = os.path.join(target_dir, name)
            try:
                if os.path.getmtime(path) < cutoff.timestamp():
                    os.remove(path)
                    removed += 1
            except OSError:
                pass
    except Exception:
        pass
    return removed


class RequestTrace:
    def __init__(self) -> None:
        self._enabled: bool | None = None
        self._lines = 0
        self._active_date: str | None = None

    @property
    def enabled(self) -> bool:
        if self._enabled is None:
            self._enabled = self._read_switch()
        return self._enabled

    def _read_switch(self) -> bool:
        path = os.path.join(_state_root(), TRACE_NAME)
        try:
            # utf-8-sig: PowerShell writes a BOM, and json.load chokes on it.
            with open(path, "r", encoding="utf-8-sig") as handle:
                return bool(json.load(handle).get("enabled", False))
        except Exception:
            # Absent or damaged means off. Tracing must never be something a
            # user ends up running without choosing to.
            return False

    def _prepare_log_path(self, now: datetime) -> str | None:
        today = now.strftime("%Y-%m-%d")
        if self._active_date != today:
            self._active_date = today
            self._lines = 0
            target_dir = logs_dir()
            os.makedirs(target_dir, exist_ok=True)
            prune_old_logs(target_dir, RETENTION_DAYS, now)
        if self._lines >= MAX_LINES:
            return None
        target_dir = logs_dir()
        os.makedirs(target_dir, exist_ok=True)
        path = current_log_path(now)
        try:
            if os.path.exists(path) and os.path.getsize(path) >= MAX_FILE_BYTES:
                return None
        except OSError:
            pass
        return path

    def record(self, msg, reply, state=None) -> None:
        """Append one line for a tracked callback. Never raises.

        ``state`` carries the input method's own mode flags. Without them a
        "passed" line is ambiguous: it looks identical whether English mode
        let the key through or the key simply was not ours, and that ambiguity
        cost a whole diagnosis round.
        """
        try:
            if not self.enabled:
                return
            method = msg.get("method")
            if method not in TRACKED_METHODS:
                return

            now = datetime.now()
            path = self._prepare_log_path(now)
            if path is None:
                return

            parts = [now.strftime("%Y-%m-%d %H:%M:%S"), method]
            key_code = msg.get("keyCode")
            if key_code is not None:
                parts.append(NAMED_KEYS.get(key_code, "other"))
            if method == "onPreservedKey":
                parts.append(str(msg.get("guid", ""))[:8])
            if isinstance(reply, dict) and "return" in reply:
                parts.append("handled" if reply["return"] else "passed")
            if state:
                # Mode flags only -- never anything about what was typed.
                parts.append("英" if state.get("english_mode") else "中")
                parts.append("鍵盤開" if state.get("keyboard_open") else "鍵盤關")

            with open(path, "a", encoding="utf-8") as handle:
                handle.write("\t".join(parts) + "\n")
            self._lines += 1
        except Exception:
            # This runs inside every key event. A diagnostic must never be
            # able to break typing.
            pass


shared_trace = RequestTrace()
