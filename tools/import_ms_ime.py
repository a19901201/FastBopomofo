#! python3
"""Import Microsoft Bopomofo user-defined phrases into FastBopomofo.

Runs both from the source tree (``tools/import_ms_ime.py``) and when deployed
to the PIME module root (``import_ms_ime.py``, matching ``prune_phrases.py``),
including under PIME's embedded x86 Python where ``._pth`` omits the script
directory from ``sys.path``.

Usage::

    python import_ms_ime.py <file> [--apply] [--state-root <path>]

The GUI is responsible for stopping PIME before invoking ``--apply``.
Outputs exactly one line of ASCII JSON (``ensure_ascii=True``).
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

_SCRIPT_DIR = Path(__file__).resolve().parent
for _candidate in (_SCRIPT_DIR, _SCRIPT_DIR.parent):
    if (_candidate / "bopomofo_core").is_dir():
        _candidate_text = str(_candidate)
        if _candidate_text not in sys.path:
            sys.path.insert(0, _candidate_text)
        break

from bopomofo_core.ms_ime import (  # noqa: E402
    ImportReport,
    MsImeImportError,
    default_state_root,
    import_ms_ime_file,
)


def _emit(report: ImportReport) -> None:
    print(json.dumps(report.to_payload(), ensure_ascii=True))


class _JsonArgumentParser(argparse.ArgumentParser):
    def error(self, message: str) -> None:
        raise ValueError(message)


def build_parser() -> argparse.ArgumentParser:
    parser = _JsonArgumentParser(
        description="匯入微軟注音使用者造詞到 FastBopomofo phrases.json"
    )
    parser.add_argument("file", help="微軟注音匯出的純文字檔路徑")
    parser.add_argument(
        "--apply",
        action="store_true",
        help="實際寫入詞庫（預設僅預覽，不改任何檔案）",
    )
    parser.add_argument(
        "--state-root",
        default=None,
        help="個人資料夾路徑（預設 %%APPDATA%%\\FastBopomofo）",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    try:
        args = parser.parse_args(argv)
    except ValueError as exc:
        _emit(ImportReport(error=f"參數錯誤：{exc}"))
        return 2

    state_root = Path(args.state_root) if args.state_root else default_state_root()
    try:
        report = import_ms_ime_file(
            args.file,
            state_root=state_root,
            apply=bool(args.apply),
        )
    except MsImeImportError as exc:
        _emit(ImportReport(error=str(exc)))
        return 1
    except OSError as exc:
        _emit(ImportReport(error=f"檔案操作失敗：{exc}"))
        return 1

    _emit(report)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
