"""Dedicated smoke tests for native row-major candidate layout & 4-way navigation.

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
    FastBopomofoTextService,
    NATIVE_CANDIDATE_SELECTION_LABELS,
)


VK_LEFT = 0x25
VK_UP = 0x26
VK_RIGHT = 0x27
VK_DOWN = 0x28
VK_RETURN = 0x0D
VK_PRIOR = 0x21
VK_NEXT = 0x22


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


def send_key(service: FastBopomofoTextService, key_code: int, seq: int, char_code: int = 0):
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
    assert layout([], 0) == ([], "", 0, 2)

    # 1..5 candidates: single vertical column, no padding cells.
    for count in range(1, 6):
        logical = [f"c{i}" for i in range(count)]
        for cursor in range(count):
            wire, keys, wire_cursor, per_row = layout(logical, cursor)
            assert per_row == 1, (count, per_row)
            assert wire == logical, (count, wire)
            assert keys == "1234567890"[:count], (count, keys)
            assert wire_cursor == cursor, (count, cursor, wire_cursor)
            assert wire[wire_cursor] == logical[cursor]

    # 6..10 candidates: row-major 2-column projection keeping 1-5 left, 6-0 right.
    expected_keys = {
        6: "162 3 4 5",
        7: "16273 4 5",
        8: "1627384 5",
        9: "162738495",
        10: "1627384950",
    }
    for count in range(6, 11):
        logical = [f"c{i}" for i in range(count)]
        for cursor in range(count):
            wire, keys, wire_cursor, per_row = layout(logical, cursor)
            assert per_row == 2, (count, per_row)
            assert keys == expected_keys[count], (count, keys)
            assert len(wire) == len(keys) <= 10, (count, wire, keys)
            assert wire[wire_cursor] == logical[cursor], (count, cursor, wire, wire_cursor)
            assert keys[wire_cursor] == "1234567890"[cursor]
            # Verify column alignment row by row.
            for row in range(5):
                assert wire[row * 2] == logical[row]
                assert keys[row * 2] == "12345"[row]
                if row + 5 < count:
                    assert wire[row * 2 + 1] == logical[row + 5]
                    assert keys[row * 2 + 1] == "67890"[row]
                elif row < 4:
                    assert wire[row * 2 + 1] == ""
                    assert keys[row * 2 + 1] == " "

    # Out-of-bounds cursors clamp safely.
    wire, keys, wire_cursor, _ = layout([f"c{i}" for i in range(7)], 99)
    assert wire_cursor == 3
    assert wire[wire_cursor] == "c6"
    assert keys[wire_cursor] == "7"


def check_full_and_short_page_navigation() -> None:
    # 27 items -> page 0 (10), page 1 (10), page 2 (7 short two-column page).
    items = SAMPLE_CANDIDATES[:27]
    service, mirror = make_service_with_candidates(27)
    seq = 1
    reply = send_key(service, VK_DOWN, seq)
    seq += 1
    assert reply["showCandidates"] is True
    assert reply["setSelKeys"] == NATIVE_CANDIDATE_SELECTION_LABELS
    assert reply["customizeUI"]["candPerRow"] == 2
    assert reply["candidateList"] == [
        items[0], items[5],
        items[1], items[6],
        items[2], items[7],
        items[3], items[8],
        items[4], items[9],
    ]
    assert reply["candidateCursor"] == 0
    assert service.compositionString == items[0]
    # Helper receives vertical-first logical list & cursor.
    last_show = [e[1] for e in mirror.events if e[0] == "show"][-1]
    assert last_show == (items[:10], 0)

    # Walk down row 0 -> row 3 left column (logical 3, wire 6).
    for expected_logical, expected_wire in [(1, 2), (2, 4), (3, 6)]:
        reply = send_key(service, VK_DOWN, seq)
        seq += 1
        assert service.candidateCursor == expected_logical
        assert reply["candidateCursor"] == expected_wire
        assert service.compositionString == items[expected_logical]

    # Right keeps row 3: logical 3 -> 8, wire 6 -> 7.
    reply = send_key(service, VK_RIGHT, seq)
    seq += 1
    assert service.candidateCursor == 8
    assert reply["candidateCursor"] == 7
    assert service.compositionString == items[8]

    # Right crosses to page 1 keeping row 3: logical 8 -> 3 (items[13]), wire 6.
    reply = send_key(service, VK_RIGHT, seq)
    seq += 1
    assert service.candidate_page == 1
    assert service.candidateCursor == 3
    assert reply["candidateCursor"] == 6
    assert service.compositionString == items[13]

    # Right to right column (logical 8, items[18]), then Right to short page 2 (7 items).
    reply = send_key(service, VK_RIGHT, seq)
    seq += 1
    assert service.candidateCursor == 8
    assert reply["candidateCursor"] == 7

    reply = send_key(service, VK_RIGHT, seq)
    seq += 1
    assert service.candidate_page == 2
    assert service.candidateCursor == 3  # row 3 left column (items[23])
    assert reply["setSelKeys"] == "16273 4 5"
    assert reply["customizeUI"]["candPerRow"] == 2
    assert reply["candidateList"] == [
        items[20], items[25],
        items[21], items[26],
        items[22], "",
        items[23], "",
        items[24],
    ]
    assert reply["candidateCursor"] == 6
    assert service.compositionString == items[23]
    # Helper still receives the unpadded 7-item logical page.
    last_show = [e[1] for e in mirror.events if e[0] == "show"][-1]
    assert last_show == (items[20:27], 3)

    # Right from row 3 on short last page has no right neighbor and no next page.
    reply = send_key(service, VK_RIGHT, seq)
    seq += 1
    assert service.candidate_page == 2
    assert service.candidateCursor == 3
    assert reply["candidateCursor"] == 6

    # Left from row 3 returns to page 1 row 3 right column (items[18]).
    reply = send_key(service, VK_LEFT, seq)
    seq += 1
    assert service.candidate_page == 1
    assert service.candidateCursor == 8
    assert reply["setSelKeys"] == "1627384950"
    assert reply["candidateCursor"] == 7
    assert service.compositionString == items[18]

    # Up moves strictly up the column; PageDown/PageUp move across pages.
    reply = send_key(service, VK_UP, seq)
    seq += 1
    assert service.candidateCursor == 7
    assert reply["candidateCursor"] == 5

    # Navigate to short page 2, move to row 1 right column (key 7 -> items[26]), press Enter.
    send_key(service, VK_NEXT, seq)
    seq += 1
    reply = send_key(service, VK_RIGHT, seq)
    seq += 1
    assert service.candidateCursor == 5  # items[25]
    assert reply["candidateCursor"] == 1
    reply = send_key(service, VK_DOWN, seq)
    seq += 1
    assert service.candidateCursor == 6  # items[26]
    assert reply["candidateCursor"] == 3
    assert service.compositionString == items[26]
    reply = send_key(service, VK_RETURN, seq)
    assert reply["showCandidates"] is False
    assert service.compositionString == items[26]


def check_short_page_clamping_and_single_column() -> None:
    # 12 items -> page 0 (10), page 1 (2 items, single column).
    items = SAMPLE_CANDIDATES[:12]
    service, mirror = make_service_with_candidates(12)
    seq = 1
    send_key(service, VK_DOWN, seq)
    seq += 1
    # Row 4 left (4) -> row 4 right (9) -> Right to page 1 clamps to index 1.
    for key in (VK_DOWN, VK_DOWN, VK_DOWN, VK_DOWN, VK_RIGHT, VK_RIGHT):
        reply = send_key(service, key, seq)
        seq += 1
    assert service.candidate_page == 1
    assert service.candidateCursor == 1
    assert reply["setSelKeys"] == "12"
    assert reply["customizeUI"]["candPerRow"] == 1
    assert reply["candidateList"] == items[10:12]
    assert reply["candidateCursor"] == 1
    assert service.compositionString == items[11]
    last_show = [e[1] for e in mirror.events if e[0] == "show"][-1]
    assert last_show == (items[10:12], 1)

    # Returning to page 0 restores candPerRow=2.
    reply = send_key(service, VK_LEFT, seq)
    seq += 1
    assert service.candidate_page == 0
    assert service.candidateCursor == 6  # row 1 right column
    assert reply["customizeUI"]["candPerRow"] == 2
    assert reply["setSelKeys"] == "1627384950"
    assert reply["candidateCursor"] == 3

    # With digit selection on page 1: key '2' picks items[11].
    send_key(service, VK_NEXT, seq)
    seq += 1
    reply = send_key(service, ord("2"), seq, char_code=ord("2"))
    assert reply["showCandidates"] is False
    assert service.compositionString == items[11]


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
            check_full_and_short_page_navigation()
            check_short_page_clamping_and_single_column()
            check_closed_menu_left_right_and_beacon()
        finally:
            if old_appdata is None:
                os.environ.pop("APPDATA", None)
            else:
                os.environ["APPDATA"] = old_appdata
    print(f"candidate_navigation_smoke: OK ({_ime_module.__file__})")


if __name__ == "__main__":
    main()
