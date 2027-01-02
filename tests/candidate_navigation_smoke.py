"""Dedicated smoke tests for unified row-major candidate layout & navigation.

Run with PIME's bundled 32-bit Python (not named ``test_*.py`` because it
loads the 32-bit libchewing DLL through ``fast_bopomofo_ime``).
"""

from __future__ import annotations

import os
import sys
import tempfile
from pathlib import Path


PROJECT_ROOT = Path(__file__).resolve().parents[1]
PIME_ROOT = Path(os.environ.get("PIME_ROOT", r"C:\Program Files (x86)\PIME"))
sys.path.insert(0, str(PIME_ROOT / "python"))
overlay_override = os.environ.get("FAST_BOPOMOFO_OVERLAY_DIR")
if overlay_override:
    sys.path.insert(0, overlay_override)
else:
    sys.path.insert(
        0, str(PROJECT_ROOT / "dist" / "PIME-overlay" / "python" / "input_methods")
    )

from fast_bopomofo import fast_bopomofo_ime as _ime_module
from fast_bopomofo.fast_bopomofo_ime import (
    BufferedSyllable,
    CANDIDATES_PER_ROW,
    FastBopomofoTextService,
    NATIVE_CANDIDATE_SELECTION_LABELS,
)


VK_LEFT = 0x25
VK_UP = 0x26
VK_RIGHT = 0x27
VK_DOWN = 0x28
VK_RETURN = 0x0D
VK_ESCAPE = 0x1B
VK_PRIOR = 0x21
VK_NEXT = 0x22
VK_SPACE = 0x20
VK_NUMPAD0 = 0x60


class DummyClient:
    pass


class RecordingMirror:
    def __init__(self, beacon_ready: bool = False) -> None:
        self._beacon_ready = beacon_ready
        self.events: list[tuple[str, object]] = []

    @property
    def beacon_ready(self) -> bool:
        return self._beacon_ready

    def show(self, candidates, selection) -> None:
        self.events.append(("show", (list(candidates), selection)))

    def hide(self) -> None:
        self.events.append(("hide", None))

    def show_hint(self, text) -> None:
        self.events.append(("hint", text))

    def warm_up(self) -> None:
        pass


def send_key(
    service: FastBopomofoTextService,
    key_code: int,
    seq: int,
    char_code: int = 0,
):
    msg = {
        "keyCode": key_code,
        "charCode": char_code,
        "keyStates": [0] * 256,
        "repeatCount": 1,
        "scanCode": 0,
        "isExtended": False,
        "seqNum": seq,
    }
    filtered = service.handleRequest({**msg, "method": "filterKeyDown"})
    if not filtered.get("return"):
        return filtered
    return service.handleRequest({**msg, "method": "onKeyDown"})


def send_char(service: FastBopomofoTextService, ch: str, seq: int):
    key_code = ord(ch.upper()) if ch.isalpha() else ord(ch)
    return send_key(service, key_code, seq, char_code=ord(ch))


SAMPLE_CANDIDATES = list("甲乙丙丁戊己庚辛壬癸子丑寅卯辰巳午未申酉戌亥天地玄黃宇宙洪荒")


def make_service_with_candidates(
    total_candidates: int, *, beacon_ready: bool = False
) -> tuple[FastBopomofoTextService, RecordingMirror]:
    service = FastBopomofoTextService(DummyClient())
    mirror = RecordingMirror(beacon_ready=beacon_ready)
    service.candidate_ui = mirror
    service.session.max_candidates = max(service.session.max_candidates, total_candidates)
    service.handleRequest(
        {"method": "onActivate", "seqNum": 0, "isKeyboardOpen": False}
    )
    items = SAMPLE_CANDIDATES[:total_candidates]
    service.segments = [BufferedSyllable(reading="ㄕˋ", candidates=items, selected=0)]
    service.focus_index = 0
    return service, mirror


def check_native_layout_math() -> None:
    layout = FastBopomofoTextService._native_candidate_layout
    assert CANDIDATES_PER_ROW == 5
    assert NATIVE_CANDIDATE_SELECTION_LABELS == "1234567890"
    assert layout([], 0) == ([], "", 0, 5)

    # All page sizes (short <5, 6-9, full 10, expanded 11-25) use candPerRow=5,
    # row-major order, zero padding, and labels capped at 1-9, 0.
    for count in range(1, 26):
        logical = [f"c{i}" for i in range(count)]
        expected_labels = "1234567890"[: min(count, 10)]
        for cursor in range(count):
            wire, keys, wire_cursor, per_row = layout(logical, cursor)
            assert per_row == 5, (count, per_row)
            assert wire == logical, (count, wire)
            assert keys == expected_labels, (count, keys)
            assert wire_cursor == cursor, (count, cursor, wire_cursor)
            assert wire[wire_cursor] == logical[cursor]

    # Out-of-bounds cursors clamp safely.
    wire, keys, wire_cursor, per_row = layout([f"c{i}" for i in range(7)], 99)
    assert per_row == 5
    assert wire_cursor == 6
    assert wire[wire_cursor] == "c6"
    assert keys[wire_cursor] == "7"


def check_compact_expand_and_reopen() -> None:
    # 27 items -> compact page 0 (10 = 2x5); Right once expands to 5x5 (25),
    # page 1 has the remaining 2 items (still candPerRow=5, labels "12").
    items = SAMPLE_CANDIDATES[:27]
    service, mirror = make_service_with_candidates(27)
    seq = 1
    reply = send_key(service, VK_DOWN, seq)
    seq += 1
    assert reply["showCandidates"] is True
    assert service.candidate_expanded is False
    assert reply["setSelKeys"] == "1234567890"
    assert reply["customizeUI"]["candPerRow"] == 5
    assert reply["candidateList"] == items[:10]
    assert reply["candidateCursor"] == 0
    assert service.compositionString == items[0]
    last_show = [e[1] for e in mirror.events if e[0] == "show"][-1]
    assert last_show == (items[:10], 0)

    # Down moves row 0 col 0 -> row 1 col 0 (index 5).
    reply = send_key(service, VK_DOWN, seq)
    seq += 1
    assert service.candidateCursor == 5
    assert reply["candidateCursor"] == 5
    assert service.compositionString == items[5]

    # Right once expands to 5x5 (25 items) without jumping off item 5.
    reply = send_key(service, VK_RIGHT, seq)
    seq += 1
    assert service.candidate_expanded is True
    assert service.candidate_page == 0
    assert service.candidateCursor == 5
    assert reply["candidateList"] == items[:25]
    assert reply["setSelKeys"] == "1234567890"
    assert reply["customizeUI"]["candPerRow"] == 5
    assert reply["candidateCursor"] == 5
    assert service.compositionString == items[5]
    last_show = [e[1] for e in mirror.events if e[0] == "show"][-1]
    assert last_show == (items[:25], 5)

    # Expanded row-major nav matches helper click synthesis:
    # From 5 -> Up to 0, Right x2 to 2, Down x2 to 12.
    for key, expected in (
        (VK_UP, 0),
        (VK_RIGHT, 1),
        (VK_RIGHT, 2),
        (VK_DOWN, 7),
        (VK_DOWN, 12),
    ):
        reply = send_key(service, key, seq)
        seq += 1
        assert service.candidateCursor == expected
        assert reply["candidateCursor"] == expected
        assert service.compositionString == items[expected]

    # PageDown jumps to expanded page 1 (items[25:27]), candPerRow=5, labels "12".
    reply = send_key(service, VK_NEXT, seq)
    seq += 1
    assert service.candidate_page == 1
    assert service.candidateCursor == 0
    assert reply["candidateList"] == items[25:27]
    assert reply["setSelKeys"] == "12"
    assert reply["customizeUI"]["candPerRow"] == 5
    assert reply["candidateCursor"] == 0
    assert service.compositionString == items[25]
    last_show = [e[1] for e in mirror.events if e[0] == "show"][-1]
    assert last_show == (items[25:27], 0)

    # Left/Right on short page 1 stay row-major; Down/Up return across pages.
    reply = send_key(service, VK_RIGHT, seq)
    seq += 1
    assert service.candidateCursor == 1
    assert service.compositionString == items[26]
    reply = send_key(service, VK_UP, seq)
    seq += 1
    assert service.candidate_page == 0
    assert service.candidateCursor == 21  # last row (row 4), col 1
    assert reply["candidateList"] == items[:25]
    assert reply["setSelKeys"] == "1234567890"
    assert reply["customizeUI"]["candPerRow"] == 5
    assert service.compositionString == items[21]

    # Escape closes and reopening resets to compact 2x5 (10 items).
    reply = send_key(service, VK_ESCAPE, seq)
    seq += 1
    assert reply["showCandidates"] is False
    assert service.candidate_expanded is False
    reply = send_key(service, VK_DOWN, seq)
    seq += 1
    assert service.candidate_expanded is False
    assert service.candidate_page == 0
    assert reply["candidateList"] == items[:10]
    assert reply["customizeUI"]["candPerRow"] == 5

    # Expanding from compact page 1 keeps the highlighted candidate on screen.
    send_key(service, VK_NEXT, seq)
    seq += 1
    send_key(service, VK_RIGHT, seq)  # compact page 1 cursor 0 (items[10]) -> expand
    seq += 1
    assert service.candidate_expanded is True
    assert service.candidate_page == 0
    assert service.candidateCursor == 10
    assert service.compositionString == items[10]

    # Enter picks expanded item 12 after moving right x2 (no digit shortcut past 9).
    send_key(service, VK_RIGHT, seq)
    seq += 1
    send_key(service, VK_RIGHT, seq)
    seq += 1
    assert service.candidateCursor == 12
    reply = send_key(service, VK_RETURN, seq)
    assert reply["showCandidates"] is False
    assert service.candidate_expanded is False
    assert service.compositionString == items[12]


def check_short_compact_and_numpad() -> None:
    # 7 items -> stays compact (cannot expand), row-major with candPerRow=5.
    items = SAMPLE_CANDIDATES[:7]
    service, mirror = make_service_with_candidates(7)
    seq = 1
    reply = send_key(service, VK_DOWN, seq)
    seq += 1
    assert reply["candidateList"] == items
    assert reply["setSelKeys"] == "1234567"
    assert reply["customizeUI"]["candPerRow"] == 5
    last_show = [e[1] for e in mirror.events if e[0] == "show"][-1]
    assert last_show == (items, 0)

    # Right moves within row 0 without expanding.
    reply = send_key(service, VK_RIGHT, seq)
    seq += 1
    assert service.candidate_expanded is False
    assert service.candidateCursor == 1
    assert reply["candidateCursor"] == 1

    # Numpad 7 selects index 6 (items[6]) while menu is open.
    reply = send_key(service, VK_NUMPAD0 + 7, seq, char_code=ord("7"))
    seq += 1
    assert reply["showCandidates"] is False
    assert service.compositionString == items[6]

    # Numpad 0 selects index 9 on a 10-item compact page.
    items10 = SAMPLE_CANDIDATES[:10]
    service10, _ = make_service_with_candidates(10)
    send_key(service10, VK_DOWN, seq)
    seq += 1
    reply = send_key(service10, VK_NUMPAD0, seq, char_code=ord("0"))
    seq += 1
    assert reply["showCandidates"] is False
    assert service10.compositionString == items10[9]

    # Numpad 1-0 with menu closed still commits numeric text directly.
    closed_service = FastBopomofoTextService(DummyClient())
    closed_service.handleRequest(
        {"method": "onActivate", "seqNum": 0, "isKeyboardOpen": False}
    )
    reply = send_key(closed_service, VK_NUMPAD0 + 5, seq, char_code=ord("5"))
    assert reply["commitString"] == "5"


def check_partial_row_helper_click_path() -> None:
    # Simulate main.cpp selectCandidateByClick on an 18-item expanded page:
    # current = 17 (row 3 col 2), target = 14 (row 2 col 4) -> U, R, R, Enter.
    items = SAMPLE_CANDIDATES[:18]
    service, _ = make_service_with_candidates(18)
    seq = 1
    send_key(service, VK_DOWN, seq)
    seq += 1
    send_key(service, VK_RIGHT, seq)  # expand to 18 items (4x5)
    seq += 1
    assert service.candidate_expanded is True
    assert len(service.candidateList) == 18
    for key in (VK_DOWN, VK_DOWN, VK_DOWN, VK_RIGHT, VK_RIGHT):
        send_key(service, key, seq)
        seq += 1
    assert service.candidateCursor == 17
    # Click path from 17 to 14: dy=-1, dx=+2 -> VK_UP, VK_RIGHT, VK_RIGHT, VK_RETURN.
    for key in (VK_UP, VK_RIGHT, VK_RIGHT):
        send_key(service, key, seq)
        seq += 1
    assert service.candidateCursor == 14
    reply = send_key(service, VK_RETURN, seq)
    assert reply["showCandidates"] is False
    assert service.compositionString == items[14]


def check_out_of_order_literal_digits() -> None:
    # ㄋˇㄚ -> 那 (8=ㄚ passes through literal-only reading_open menu)
    s = FastBopomofoTextService(DummyClient())
    s.handleRequest({"method": "onActivate", "seqNum": 0, "isKeyboardOpen": False})
    send_char(s, "s", 1)  # ㄋ
    r = send_char(s, "3", 2)  # ˇ -> literal-only menu ['ㄋˇ']
    assert r["showCandidates"] is True
    assert r["candidateList"] == ["ㄋˇ"]
    r = send_char(s, "8", 3)  # ㄚ -> completes ㄋㄚˇ
    assert s.session.preedit == ""
    assert s.compositionString == "那", r
    assert r["showCandidates"] is False

    # ㄋˇˋ -> ㄋˋ (4=ˋ replaces tone)
    s2 = FastBopomofoTextService(DummyClient())
    s2.handleRequest({"method": "onActivate", "seqNum": 0, "isKeyboardOpen": False})
    send_char(s2, "s", 1)
    send_char(s2, "3", 2)
    r = send_char(s2, "4", 3)
    assert s2.session.preedit == "ㄋˋ"
    assert r["candidateList"] == ["ㄋˋ"]

    # ㄋˇ + main-keyboard '1' selects displayed item 1 ('ㄋˇ'), matching ㄢ˙ + 1.
    s3 = FastBopomofoTextService(DummyClient())
    s3.handleRequest({"method": "onActivate", "seqNum": 0, "isKeyboardOpen": False})
    send_char(s3, "s", 1)
    send_char(s3, "3", 2)
    r = send_char(s3, "1", 3)
    assert r.get("commitString") == "ㄋˇ", r
    assert s3.session.preedit == ""

    # ㄋˇ + Space still commits literal 'ㄋˇ'.
    s4 = FastBopomofoTextService(DummyClient())
    s4.handleRequest({"method": "onActivate", "seqNum": 0, "isKeyboardOpen": False})
    send_char(s4, "s", 1)
    send_char(s4, "3", 2)
    r = send_key(s4, VK_SPACE, 3, char_code=ord(" "))
    assert r.get("commitString") == "ㄋˇ", r

    # ㄋˇ + numpad 8 stays on candidate selection (never maps to ㄚ).
    s5 = FastBopomofoTextService(DummyClient())
    s5.handleRequest({"method": "onActivate", "seqNum": 0, "isKeyboardOpen": False})
    send_char(s5, "s", 1)
    send_char(s5, "3", 2)
    r = send_key(s5, VK_NUMPAD0 + 8, 3, char_code=ord("8"))
    assert s5.session.preedit == "ㄋˇ"
    assert s5.showCandidates is True
    assert r.get("showCandidates") is not False, r

    # ㄋˇ + numpad 1 selects displayed item 1 ('ㄋˇ').
    r = send_key(s5, VK_NUMPAD0 + 1, 4, char_code=ord("1"))
    assert r.get("commitString") == "ㄋˇ", r


def check_closed_menu_left_right_and_beacon() -> None:
    service, _ = make_service_with_candidates(12)
    service.segments = [
        BufferedSyllable(reading="ㄋㄧˇ", candidates=["你"], selected=0),
        BufferedSyllable(reading="ㄏㄠˇ", candidates=["好"], selected=0),
    ]
    service.focus_index = 1
    send_key(service, VK_LEFT, 1)
    assert service.showCandidates is False
    assert service.focus_index == 0
    send_key(service, VK_RIGHT, 2)
    assert service.showCandidates is False
    assert service.focus_index == 1

    # Beacon mode collapses wire list/cursor while keeping logical state intact.
    items = SAMPLE_CANDIDATES[:12]
    beacon_service, mirror = make_service_with_candidates(12, beacon_ready=True)
    reply = send_key(beacon_service, VK_DOWN, 1)
    assert reply["candidateList"] == [" "]
    assert reply["candidateCursor"] == 0
    assert beacon_service.candidateList == items[:10]
    last_show = [e[1] for e in mirror.events if e[0] == "show"][-1]
    assert last_show == (items[:10], 0)

    # Cursor-only update in beacon mode stays clamped at 0 on the wire.
    beacon_service.currentReply = {}
    beacon_service.setCandidateCursor(6)
    beacon_service._apply_beacon_mode(beacon_service.currentReply)
    assert beacon_service.currentReply["candidateCursor"] == 0


def main() -> None:
    old_appdata = os.environ.get("APPDATA")
    with tempfile.TemporaryDirectory() as tmp:
        os.environ["APPDATA"] = tmp
        try:
            check_native_layout_math()
            check_compact_expand_and_reopen()
            check_short_compact_and_numpad()
            check_partial_row_helper_click_path()
            check_out_of_order_literal_digits()
            check_closed_menu_left_right_and_beacon()
        finally:
            if old_appdata is None:
                os.environ.pop("APPDATA", None)
            else:
                os.environ["APPDATA"] = old_appdata
    print(f"candidate_navigation_smoke: OK ({_ime_module.__file__})")


if __name__ == "__main__":
    main()
