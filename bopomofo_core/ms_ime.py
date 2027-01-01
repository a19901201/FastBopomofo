"""Parse and safely import Microsoft Bopomofo user-defined phrases.

Microsoft Bopomofo exports text lines containing a phrase followed by fixed-slot
Zhuyin syllables padded with full-width spaces (U+3000), for example::

    異步  　ㄧ　ˋ ㄅㄨ　ˋ
    真煩  ㄓ　ㄣˉ ㄈ　ㄢˊ
    字幕框  ㄗ　　ˋ ㄇㄨ　ˋ ㄎㄨㄤˉ

FastBopomofo's live stores (``PhraseStore``, ``BopomofoEditor``,
``ReadingPhraseLexicon``, and ``tools/build_reading_phrase_lexicon.py``)
represent every complete syllable with an explicit trailing tone in
``ˉˊˇˋ˙`` (``SLOT_ORDER = ("initial", "medial", "rime", "tone")``).
Therefore first tone keeps/normalizes to trailing ``ˉ`` and neutral tone
normalizes to trailing ``˙`` so imported entries actually match live typing.
"""

from __future__ import annotations

import codecs
import json
import os
import re
import shutil
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path

from .phrase_store import MAX_ENTRIES, MAX_PHRASE_LENGTH, MIN_PHRASE_LENGTH
from .state import INITIALS, MEDIALS, RIMES, TONES
from .storage import save_json_object

PHRASES_FILENAME = "phrases.json"
MAX_SAMPLES = 5
MAX_INVALID_LINES = 1000
MAX_INPUT_BYTES = 10 * 1024 * 1024

_FIRST_TONE = "ˉ"
_NEUTRAL_TONE = "˙"
_FULLWIDTH_SPACE = "\u3000"
_LINE_RE = re.compile(r"^([^ \t\u3000]+)[ \t\u3000]+(.+)$")
_HALFWIDTH_SPLIT_RE = re.compile(r"[ \t]+")
_FULLWIDTH_SPLIT_RE = re.compile(r"\u3000+")

_SLOT_INDEX: dict[str, int] = {
    **{symbol: 0 for symbol in INITIALS},
    **{symbol: 1 for symbol in MEDIALS},
    **{symbol: 2 for symbol in RIMES},
}
_VALID_SYMBOLS = frozenset(_SLOT_INDEX) | TONES


class MsImeImportError(Exception):
    """Raised when input decoding or existing store validation fails."""


@dataclass(frozen=True)
class ImportReport:
    added: int = 0
    duplicates: int = 0
    conflicts: int = 0
    invalid: int = 0
    samples: list[str] = field(default_factory=list)
    invalid_lines: list[int] = field(default_factory=list)
    backup: str = ""
    applied: bool = False
    skipped_capacity: int = 0
    error: str = ""

    def to_payload(self) -> dict[str, object]:
        return {
            "added": int(self.added),
            "duplicates": int(self.duplicates),
            "conflicts": int(self.conflicts),
            "invalid": int(self.invalid),
            "samples": list(self.samples[:MAX_SAMPLES]),
            "invalid_lines": list(self.invalid_lines[:MAX_INVALID_LINES]),
            "backup": self.backup,
            "error": self.error,
            "applied": bool(self.applied),
            "skipped_capacity": int(self.skipped_capacity),
        }


def default_state_root() -> Path:
    appdata = os.environ.get("APPDATA") or os.path.expanduser("~")
    return Path(appdata) / "FastBopomofo"


def decode_ms_ime_bytes(raw: bytes) -> str:
    """Decode UTF-8, UTF-8-BOM, UTF-16LE/BE (BOM), or CP950 bytes strictly."""
    if len(raw) > MAX_INPUT_BYTES:
        raise MsImeImportError(f"匯入檔案過大（超過 {MAX_INPUT_BYTES} 位元組）。")

    if raw.startswith(codecs.BOM_UTF8):
        try:
            return raw.decode("utf-8-sig")
        except UnicodeDecodeError as exc:
            raise MsImeImportError(f"無法以 UTF-8 BOM 解碼：{exc}") from exc

    if raw.startswith((codecs.BOM_UTF32_LE, codecs.BOM_UTF32_BE)):
        raise MsImeImportError("不支援 UTF-32 編碼，請改存 UTF-8、UTF-16 或 CP950。")

    if raw.startswith(codecs.BOM_UTF16_LE):
        try:
            return raw[len(codecs.BOM_UTF16_LE) :].decode("utf-16-le")
        except UnicodeDecodeError as exc:
            raise MsImeImportError(f"無法以 UTF-16LE 解碼：{exc}") from exc

    if raw.startswith(codecs.BOM_UTF16_BE):
        try:
            return raw[len(codecs.BOM_UTF16_BE) :].decode("utf-16-be")
        except UnicodeDecodeError as exc:
            raise MsImeImportError(f"無法以 UTF-16BE 解碼：{exc}") from exc

    if b"\x00" in raw:
        raise MsImeImportError("偵測到未含 BOM 的二進位或 UTF-16 內容，無法安全解碼。")

    for encoding in ("utf-8", "cp950"):
        try:
            return raw.decode(encoding)
        except UnicodeDecodeError:
            continue
    raise MsImeImportError("無法以 UTF-8 或 CP950 解碼匯入檔案。")


def normalize_syllable(raw: str) -> str | None:
    """Normalize one Bopomofo syllable to FastBopomofo's canonical form.

    Strips full-width padding spaces, moves prefix neutral tone ``˙`` to the
    trailing tone slot, keeps or appends explicit first tone ``ˉ``, and checks
    strict ``initial -> medial -> rime -> tone`` ordering.
    """
    cleaned = raw.replace(_FULLWIDTH_SPACE, "").strip(" \t")
    if not cleaned:
        return None
    if any(ch not in _VALID_SYMBOLS for ch in cleaned):
        return None

    tone_indices = [index for index, ch in enumerate(cleaned) if ch in TONES]
    if len(tone_indices) > 1:
        return None

    if len(tone_indices) == 1:
        tone_index = tone_indices[0]
        tone = cleaned[tone_index]
        if tone == _NEUTRAL_TONE:
            if tone_index not in (0, len(cleaned) - 1):
                return None
        elif tone_index != len(cleaned) - 1:
            return None
        body = cleaned[:tone_index] + cleaned[tone_index + 1 :]
    else:
        tone = _FIRST_TONE
        body = cleaned

    if not body:
        return None

    previous_slot = -1
    for ch in body:
        slot = _SLOT_INDEX[ch]
        if slot <= previous_slot:
            return None
        previous_slot = slot

    return body + tone


def _is_valid_phrase_text(phrase: str) -> bool:
    if not MIN_PHRASE_LENGTH <= len(phrase) <= MAX_PHRASE_LENGTH:
        return False
    for ch in phrase:
        code = ord(ch)
        if code < 0x20 or code == 0x7F or code == 0xFFFD:
            return False
        if ch.isspace() or ch == _FULLWIDTH_SPACE:
            return False
    return True


def _split_reading_tokens(reading_part: str) -> list[str] | None:
    chunks = [chunk for chunk in _HALFWIDTH_SPLIT_RE.split(reading_part) if chunk]
    if not chunks:
        return None

    syllables: list[str] = []
    for chunk in chunks:
        direct = normalize_syllable(chunk)
        if direct is not None:
            syllables.append(direct)
            continue

        if _FULLWIDTH_SPACE not in chunk:
            return None
        parts = [part for part in _FULLWIDTH_SPLIT_RE.split(chunk) if part]
        if len(parts) <= 1:
            return None
        for part in parts:
            normalized = normalize_syllable(part)
            if normalized is None:
                return None
            syllables.append(normalized)
    return syllables


def parse_ms_ime_line(line: str) -> tuple[str, str] | None:
    """Parse one non-empty MS Bopomofo line into ``(reading_key, phrase)``."""
    stripped = line.strip(" \t\u3000")
    match = _LINE_RE.match(stripped)
    if match is None:
        return None

    phrase, reading_part = match.group(1), match.group(2)
    if not _is_valid_phrase_text(phrase):
        return None

    syllables = _split_reading_tokens(reading_part)
    if syllables is None or len(syllables) != len(phrase):
        return None

    return " ".join(syllables), phrase


def load_existing_phrases(path: Path) -> dict[str, str]:
    """Strictly load ``phrases.json`` without renaming or modifying it.

    Unlike ``bopomofo_core.storage.load_json_object`` (which moves corrupt
    files aside so the IME can keep starting), importing must refuse to write
    over or move a damaged store.
    """
    if not path.exists():
        return {}
    try:
        raw_text = path.read_text(encoding="utf-8")
        data = json.loads(raw_text)
    except (OSError, UnicodeError, json.JSONDecodeError, ValueError) as exc:
        raise MsImeImportError(f"現有詞庫讀取失敗或已損壞，已拒絕寫入：{exc}") from exc

    if not isinstance(data, dict):
        raise MsImeImportError("現有詞庫根節點不是 JSON 物件，已拒絕寫入。")

    entries: dict[str, str] = {}
    for key, value in data.items():
        if not isinstance(key, str) or not isinstance(value, str):
            raise MsImeImportError("現有詞庫含有非字串欄位，已拒絕寫入。")
        entries[key] = value
    return entries


def _create_backup(path: Path) -> str:
    stamp = datetime.now().strftime("%Y%m%d-%H%M%S-%f")
    candidate = path.with_name(f"{path.name}.before-import-{stamp}")
    counter = 1
    while candidate.exists():
        candidate = path.with_name(f"{path.name}.before-import-{stamp}-{counter}")
        counter += 1
    shutil.copy2(path, candidate)
    return str(candidate)


def import_ms_ime_file(
    input_path: str | Path,
    state_root: str | Path | None = None,
    *,
    apply: bool = False,
) -> ImportReport:
    """Preview or apply an import of Microsoft Bopomofo phrases."""
    source = Path(input_path)
    if not source.is_file():
        raise MsImeImportError(f"找不到匯入檔案：{source}")

    try:
        raw_bytes = source.read_bytes()
    except OSError as exc:
        raise MsImeImportError(f"無法讀取匯入檔案：{exc}") from exc

    text = decode_ms_ime_bytes(raw_bytes)
    root = Path(state_root) if state_root is not None else default_state_root()
    phrases_path = root / PHRASES_FILENAME
    merged = load_existing_phrases(phrases_path)

    added = 0
    duplicates = 0
    conflicts = 0
    invalid = 0
    skipped_capacity = 0
    samples: list[str] = []
    invalid_lines: list[int] = []

    for line_number, line in enumerate(text.splitlines(), start=1):
        if not line.strip(" \t\u3000"):
            continue
        parsed = parse_ms_ime_line(line)
        if parsed is None:
            invalid += 1
            if len(invalid_lines) < MAX_INVALID_LINES:
                invalid_lines.append(line_number)
            continue

        key, phrase = parsed
        existing_phrase = merged.get(key)
        if existing_phrase is not None:
            if existing_phrase == phrase:
                duplicates += 1
            else:
                conflicts += 1
            continue

        if len(merged) >= MAX_ENTRIES:
            skipped_capacity += 1
            continue

        merged[key] = phrase
        added += 1
        if len(samples) < MAX_SAMPLES:
            samples.append(f"{phrase} ({key})")

    backup = ""
    applied = False
    if apply and added > 0:
        try:
            root.mkdir(parents=True, exist_ok=True)
            if phrases_path.exists():
                backup = _create_backup(phrases_path)
        except OSError as exc:
            raise MsImeImportError(f"建立備份失敗，未修改現有詞庫：{exc}") from exc

        try:
            save_json_object(phrases_path, merged, sort_keys=False)
        except OSError as exc:
            raise MsImeImportError(f"寫入詞庫失敗：{exc}") from exc
        applied = True

    return ImportReport(
        added=added,
        duplicates=duplicates,
        conflicts=conflicts,
        invalid=invalid,
        samples=samples,
        invalid_lines=invalid_lines,
        backup=backup,
        applied=applied,
        skipped_capacity=skipped_capacity,
        error="",
    )
