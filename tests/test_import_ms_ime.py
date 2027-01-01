import codecs
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from bopomofo_core import ms_ime
from bopomofo_core.ms_ime import (
    MsImeImportError,
    decode_ms_ime_bytes,
    import_ms_ime_file,
    load_existing_phrases,
    normalize_syllable,
    parse_ms_ime_line,
)
from bopomofo_core.phrase_store import MAX_ENTRIES, PhraseStore


REPO_ROOT = Path(__file__).resolve().parent.parent
CLI_SCRIPT = REPO_ROOT / "tools" / "import_ms_ime.py"

USER_SAMPLES = (
    "異步  \u3000ㄧ\u3000ˋ ㄅㄨ\u3000ˋ  \n"
    "真煩  ㄓ\u3000ㄣˉ ㄈ\u3000ㄢˊ  \n"
    "報錯  ㄅ\u3000ㄠˋ ㄘㄨㄛˋ  \n"
    "字幕框  ㄗ\u3000\u3000ˋ ㄇㄨ\u3000ˋ ㄎㄨㄤˉ  \n"
    "韓哥  ㄏ\u3000ㄢˊ ㄍ\u3000ㄜˉ"
)

EXPECTED_USER_ENTRIES = {
    "ㄧˋ ㄅㄨˋ": "異步",
    "ㄓㄣˉ ㄈㄢˊ": "真煩",
    "ㄅㄠˋ ㄘㄨㄛˋ": "報錯",
    "ㄗˋ ㄇㄨˋ ㄎㄨㄤˉ": "字幕框",
    "ㄏㄢˊ ㄍㄜˉ": "韓哥",
}


class MsImeParsingTests(unittest.TestCase):
    def test_parses_real_user_examples(self) -> None:
        parsed = {}
        for line in USER_SAMPLES.splitlines():
            result = parse_ms_ime_line(line)
            self.assertIsNotNone(result, f"should parse: {line!r}")
            key, phrase = result
            parsed[key] = phrase
        self.assertEqual(EXPECTED_USER_ENTRIES, parsed)

    def test_normalizes_first_and_neutral_tones_for_fast_bopomofo(self) -> None:
        self.assertEqual("ㄓㄣˉ", normalize_syllable("ㄓ\u3000ㄣˉ"))
        self.assertEqual("ㄓㄣˉ", normalize_syllable("ㄓㄣ"))
        self.assertEqual("ㄇㄣ˙", normalize_syllable("˙ㄇ\u3000ㄣ"))
        self.assertEqual("ㄉㄜ˙", normalize_syllable("˙ㄉㄜ"))
        self.assertEqual("ㄉㄜ˙", normalize_syllable("ㄉㄜ˙"))
        self.assertEqual("ㄇㄣ˙", normalize_syllable("ㄇ\u3000ㄣ˙"))

    def test_rejects_invalid_syllables_and_lines(self) -> None:
        invalid_syllables = (
            "",
            "\u3000",
            "ˋ",
            "ˊㄈㄢ",
            "ㄉ˙ㄜ",
            "ㄅˊˋ",
            "ㄧㄅˋ",
            "ㄅㄆˋ",
            "abc",
            "ㄅㄨˋㄧ",
        )
        for raw in invalid_syllables:
            with self.subTest(raw=raw):
                self.assertIsNone(normalize_syllable(raw))

        invalid_lines = (
            "單 ㄉㄢˉ",
            "一二三四五六七八九十百千萬 " + " ".join(["ㄧˉ"] * 13),
            "異步 ㄧˋ",
            "異步 ㄧˋ ㄅㄨˋ ㄙㄢˉ",
            "沒有注音",
            "壞掉 ㄧㄅˋ ㄅㄨˋ",
            "控字\x01詞 ㄧˋ ㄅㄨˋ",
        )
        for line in invalid_lines:
            with self.subTest(line=line):
                self.assertIsNone(parse_ms_ime_line(line))

    def test_handles_fullwidth_separator_between_syllables(self) -> None:
        self.assertEqual(
            ("ㄧˋ ㄅㄨˋ", "異步"),
            parse_ms_ime_line("異步\u3000ㄧˋ\u3000ㄅㄨˋ"),
        )


class MsImeEncodingTests(unittest.TestCase):
    def test_decodes_utf8_boms_utf16_and_cp950(self) -> None:
        payloads = (
            ("utf-8", USER_SAMPLES.encode("utf-8")),
            ("utf-8-bom", codecs.BOM_UTF8 + USER_SAMPLES.encode("utf-8")),
            ("utf-16le", codecs.BOM_UTF16_LE + USER_SAMPLES.encode("utf-16-le")),
            ("utf-16be", codecs.BOM_UTF16_BE + USER_SAMPLES.encode("utf-16-be")),
            ("cp950", USER_SAMPLES.encode("cp950")),
        )
        for label, raw in payloads:
            with self.subTest(encoding=label):
                self.assertEqual(USER_SAMPLES, decode_ms_ime_bytes(raw))

    def test_rejects_corrupt_or_bomless_binary_encoding(self) -> None:
        with self.assertRaises(MsImeImportError):
            decode_ms_ime_bytes(codecs.BOM_UTF8 + b"\xff\xfe")
        with self.assertRaises(MsImeImportError):
            decode_ms_ime_bytes(USER_SAMPLES.encode("utf-16-le"))
        with self.assertRaises(MsImeImportError):
            decode_ms_ime_bytes(codecs.BOM_UTF32_LE + USER_SAMPLES.encode("utf-32-le"))
        with self.assertRaises(MsImeImportError):
            decode_ms_ime_bytes(b"\x80\x81\xfe\xff")


class MsImeImportBehaviorTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.state = self.root / "state"
        self.input_file = self.root / "ms_ime.txt"

    def test_preview_does_not_create_or_modify_files(self) -> None:
        self.input_file.write_text(USER_SAMPLES + "\n壞行\n", encoding="utf-8")

        report = import_ms_ime_file(self.input_file, self.state, apply=False)

        self.assertEqual(5, report.added)
        self.assertEqual(0, report.duplicates)
        self.assertEqual(0, report.conflicts)
        self.assertEqual(1, report.invalid)
        self.assertEqual([6], report.invalid_lines)
        self.assertEqual(5, len(report.samples))
        self.assertEqual("", report.backup)
        self.assertFalse(report.applied)
        self.assertFalse(self.state.exists())

    def test_apply_writes_phrases_and_backs_up_existing_store(self) -> None:
        self.state.mkdir(parents=True, exist_ok=True)
        phrases_path = self.state / "phrases.json"
        original = {
            "ㄧˋ ㄅㄨˋ": "異步",
            "ㄓㄣˉ ㄈㄢˊ": "真繁",
        }
        phrases_path.write_text(
            json.dumps(original, ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )
        content = (
            USER_SAMPLES
            + "\n"
            + "韓哥  ㄏ\u3000ㄢˊ ㄍ\u3000ㄜˉ\n"
            + "寒歌  ㄏ\u3000ㄢˊ ㄍ\u3000ㄜˉ\n"
            + "壞行 ㄧˋ\n"
        )
        self.input_file.write_text(content, encoding="utf-8")

        report = import_ms_ime_file(self.input_file, self.state, apply=True)

        self.assertTrue(report.applied)
        self.assertEqual(3, report.added)
        self.assertEqual(2, report.duplicates)
        self.assertEqual(2, report.conflicts)
        self.assertEqual(1, report.invalid)
        self.assertEqual([8], report.invalid_lines)
        self.assertTrue(report.backup)
        backup_path = Path(report.backup)
        self.assertTrue(backup_path.is_file())
        self.assertEqual(original, json.loads(backup_path.read_text(encoding="utf-8")))

        raw_bytes = phrases_path.read_bytes()
        self.assertFalse(raw_bytes.startswith(codecs.BOM_UTF8))
        saved = json.loads(raw_bytes.decode("utf-8"))
        self.assertEqual("真繁", saved["ㄓㄣˉ ㄈㄢˊ"])
        self.assertEqual("韓哥", saved["ㄏㄢˊ ㄍㄜˉ"])
        self.assertEqual("報錯", saved["ㄅㄠˋ ㄘㄨㄛˋ"])
        self.assertEqual("字幕框", saved["ㄗˋ ㄇㄨˋ ㄎㄨㄤˉ"])
        self.assertEqual([], list(self.state.glob("*.tmp")))

        loaded = PhraseStore(phrases_path)
        self.assertEqual("報錯", loaded.exact(["ㄅㄠˋ", "ㄘㄨㄛˋ"]))
        self.assertEqual("字幕框", loaded.exact(["ㄗˋ", "ㄇㄨˋ", "ㄎㄨㄤˉ"]))
        self.assertEqual("韓哥", loaded.exact(["ㄏㄢˊ", "ㄍㄜˉ"]))
        self.assertEqual((3, "字幕框"), loaded.best_suffix(["ㄗˋ", "ㄇㄨˋ", "ㄎㄨㄤˉ"]))

    def test_fresh_import_is_discoverable_by_phrase_store(self) -> None:
        self.input_file.write_text(USER_SAMPLES, encoding="utf-8")
        report = import_ms_ime_file(self.input_file, self.state, apply=True)
        self.assertEqual(5, report.added)
        self.assertEqual("", report.backup)
        store = PhraseStore(self.state / "phrases.json")
        for key, phrase in EXPECTED_USER_ENTRIES.items():
            readings = key.split(" ")
            with self.subTest(phrase=phrase, key=key):
                self.assertEqual(phrase, store.exact(readings))
                self.assertEqual((len(readings), phrase), store.best_suffix(readings))

    def test_apply_with_zero_additions_does_not_backup_or_rewrite(self) -> None:
        self.state.mkdir(parents=True, exist_ok=True)
        phrases_path = self.state / "phrases.json"
        original_text = json.dumps(EXPECTED_USER_ENTRIES, ensure_ascii=False) + "\n"
        phrases_path.write_text(original_text, encoding="utf-8")
        self.input_file.write_text(USER_SAMPLES, encoding="utf-8")

        report = import_ms_ime_file(self.input_file, self.state, apply=True)

        self.assertEqual(0, report.added)
        self.assertEqual(5, report.duplicates)
        self.assertEqual("", report.backup)
        self.assertFalse(report.applied)
        self.assertEqual(original_text, phrases_path.read_text(encoding="utf-8"))
        self.assertEqual([], list(self.state.glob("phrases.json.before-import-*")))

    def test_corrupt_store_is_refused_without_modifying_or_renaming(self) -> None:
        self.state.mkdir(parents=True, exist_ok=True)
        phrases_path = self.state / "phrases.json"
        corrupt_cases = (
            "{incomplete",
            '["not", "an", "object"]',
            '{"ㄧˋ ㄅㄨˋ": 123}',
        )
        self.input_file.write_text(USER_SAMPLES, encoding="utf-8")
        for payload in corrupt_cases:
            with self.subTest(payload=payload):
                phrases_path.write_text(payload, encoding="utf-8")
                with self.assertRaises(MsImeImportError):
                    import_ms_ime_file(self.input_file, self.state, apply=True)
                self.assertEqual(payload, phrases_path.read_text(encoding="utf-8"))
                self.assertEqual([], list(self.state.glob("phrases.corrupt-*")))
                self.assertEqual([], list(self.state.glob("*.before-import-*")))

    def test_respects_capacity_limit_without_evicting_existing_entries(self) -> None:
        self.state.mkdir(parents=True, exist_ok=True)
        phrases_path = self.state / "phrases.json"
        existing = {f"r{i} r{i}": "既存" for i in range(MAX_ENTRIES - 1)}
        phrases_path.write_text(
            json.dumps(existing, ensure_ascii=False),
            encoding="utf-8",
        )
        self.input_file.write_text(USER_SAMPLES, encoding="utf-8")

        report = import_ms_ime_file(self.input_file, self.state, apply=True)

        self.assertEqual(1, report.added)
        self.assertEqual(4, report.skipped_capacity)
        saved = load_existing_phrases(phrases_path)
        self.assertEqual(MAX_ENTRIES, len(saved))
        self.assertIn("r0 r0", saved)
        self.assertEqual("異步", saved["ㄧˋ ㄅㄨˋ"])

    def test_samples_are_capped_at_five(self) -> None:
        entries = [
            "甲甲 ㄐㄧㄚˇ ㄐㄧㄚˇ",
            "乙乙 ㄧˇ ㄧˇ",
            "丙丙 ㄅㄧㄥˇ ㄅㄧㄥˇ",
            "丁丁 ㄉㄧㄥˉ ㄉㄧㄥˉ",
            "戊戊 ㄨˋ ㄨˋ",
            "己己 ㄐㄧˇ ㄐㄧˇ",
            "庚庚 ㄍㄥˉ ㄍㄥˉ",
        ]
        self.input_file.write_text("\n".join(entries), encoding="utf-8")
        report = import_ms_ime_file(self.input_file, self.state, apply=False)
        self.assertEqual(7, report.added)
        self.assertEqual(5, len(report.samples))

    def test_write_failure_preserves_existing_file(self) -> None:
        self.state.mkdir(parents=True, exist_ok=True)
        phrases_path = self.state / "phrases.json"
        original_text = '{"ㄧˋ ㄅㄨˋ": "異步"}\n'
        phrases_path.write_text(original_text, encoding="utf-8")
        self.input_file.write_text(USER_SAMPLES, encoding="utf-8")

        with patch.object(ms_ime, "save_json_object", side_effect=OSError("disk full")):
            with self.assertRaises(MsImeImportError):
                import_ms_ime_file(self.input_file, self.state, apply=True)

        self.assertEqual(original_text, phrases_path.read_text(encoding="utf-8"))

    def test_backup_failure_does_not_write_store(self) -> None:
        self.state.mkdir(parents=True, exist_ok=True)
        phrases_path = self.state / "phrases.json"
        original_text = '{"ㄧˋ ㄅㄨˋ": "異步"}\n'
        phrases_path.write_text(original_text, encoding="utf-8")
        self.input_file.write_text(USER_SAMPLES, encoding="utf-8")

        with patch.object(ms_ime.shutil, "copy2", side_effect=OSError("readonly")):
            with self.assertRaises(MsImeImportError):
                import_ms_ime_file(self.input_file, self.state, apply=True)

        self.assertEqual(original_text, phrases_path.read_text(encoding="utf-8"))


class MsImeCliTests(unittest.TestCase):
    REQUIRED_KEYS = {
        "added",
        "duplicates",
        "conflicts",
        "invalid",
        "samples",
        "invalid_lines",
        "backup",
        "error",
    }

    def _run_cli(
        self, script: Path, args: list[str], env: dict[str, str] | None = None
    ) -> tuple[subprocess.CompletedProcess[bytes], dict[str, object]]:
        merged_env = os.environ.copy()
        if env:
            merged_env.update(env)
        proc = subprocess.run(
            [sys.executable, str(script), *args],
            capture_output=True,
            env=merged_env,
            timeout=15,
        )
        stdout = proc.stdout.decode("ascii")
        lines = stdout.splitlines()
        self.assertEqual(1, len(lines), f"expected 1 JSON line, got: {stdout!r}")
        payload = json.loads(lines[0])
        self.assertTrue(self.REQUIRED_KEYS.issubset(payload))
        return proc, payload

    def test_cli_preview_and_apply_and_default_appdata(self) -> None:
        with tempfile.TemporaryDirectory() as temp_dir:
            root = Path(temp_dir)
            input_file = root / "export.txt"
            input_file.write_bytes(codecs.BOM_UTF16_LE + USER_SAMPLES.encode("utf-16-le"))
            appdata = root / "appdata"
            env = {"APPDATA": str(appdata)}

            proc, preview = self._run_cli(CLI_SCRIPT, [str(input_file)], env=env)
            self.assertEqual(0, proc.returncode)
            self.assertEqual(5, preview["added"])
            self.assertEqual("", preview["error"])
            self.assertEqual("", preview["backup"])
            self.assertFalse((appdata / "FastBopomofo" / "phrases.json").exists())

            proc, applied = self._run_cli(
                CLI_SCRIPT, [str(input_file), "--apply"], env=env
            )
            self.assertEqual(0, proc.returncode)
            self.assertEqual(5, applied["added"])
            self.assertEqual("", applied["error"])
            self.assertTrue((appdata / "FastBopomofo" / "phrases.json").is_file())

    def test_cli_errors_return_nonzero_and_json_error(self) -> None:
        with tempfile.TemporaryDirectory() as temp_dir:
            root = Path(temp_dir)
            state = root / "state"
            missing = root / "missing.txt"
            proc, payload = self._run_cli(
                CLI_SCRIPT, [str(missing), "--state-root", str(state)]
            )
            self.assertNotEqual(0, proc.returncode)
            self.assertTrue(payload["error"])

            proc_bad_args, payload_bad_args = self._run_cli(CLI_SCRIPT, [])
            self.assertNotEqual(0, proc_bad_args.returncode)
            self.assertTrue(payload_bad_args["error"])

            state.mkdir()
            (state / "phrases.json").write_text("{broken", encoding="utf-8")
            good = root / "good.txt"
            good.write_text(USER_SAMPLES, encoding="utf-8")
            proc_corrupt, payload_corrupt = self._run_cli(
                CLI_SCRIPT, [str(good), "--apply", "--state-root", str(state)]
            )
            self.assertNotEqual(0, proc_corrupt.returncode)
            self.assertTrue(payload_corrupt["error"])
            self.assertEqual("{broken", (state / "phrases.json").read_text(encoding="utf-8"))

    def test_deployed_module_root_layout_works_without_script_dir_in_syspath(self) -> None:
        with tempfile.TemporaryDirectory() as temp_dir:
            root = Path(temp_dir)
            module_root = root / "fast_bopomofo"
            shutil.copytree(REPO_ROOT / "bopomofo_core", module_root / "bopomofo_core")
            deployed_script = module_root / "import_ms_ime.py"
            shutil.copy2(CLI_SCRIPT, deployed_script)

            input_file = root / "export.txt"
            input_file.write_text(USER_SAMPLES, encoding="utf-8")
            state = root / "state"

            proc, payload = self._run_cli(
                deployed_script,
                [str(input_file), "--state-root", str(state)],
            )
            self.assertEqual(0, proc.returncode)
            self.assertEqual(5, payload["added"])
            self.assertEqual("", payload["error"])


if __name__ == "__main__":
    unittest.main()
