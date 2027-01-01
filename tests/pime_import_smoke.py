"""Exercise the packaged importer with PIME's embedded Python and a disposable profile."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

module = Path(__file__).resolve().parents[1] / 'dist/PIME-overlay/python/input_methods/fast_bopomofo'
sys.path.insert(0, str(module))
from bopomofo_core.phrase_store import PhraseStore


def main():
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        source = root / '微軟 詞庫.txt'
        source.write_text('字幕框  ㄗ　　ˋ ㄇㄨ　ˋ ㄎㄨㄤˉ  \n韓哥  ㄏ　ㄢˊ ㄍ　ㄜˉ\n', encoding='utf-16')
        state = root / '個人 詞庫'
        path = state / 'phrases.json'

        def run(*options):
            output = subprocess.check_output(
                [sys.executable, module / 'import_ms_ime.py', source, '--state-root', state, *options],
                cwd=root, env=dict(os.environ, APPDATA=folder), timeout=30,
            )
            return json.loads(output.decode('ascii'))

        preview = run()
        assert preview['added'] == 2 and not path.exists(), preview
        result = run('--apply')
        assert result['added'] == 2, result
        store = PhraseStore(path)
        assert store.exact(['ㄗˋ', 'ㄇㄨˋ', 'ㄎㄨㄤˉ']) == '字幕框'
        assert store.exact(['ㄏㄢˊ', 'ㄍㄜˉ']) == '韓哥'
        repeat = run()
        assert repeat['duplicates'] == 2 and not repeat['added'], repeat
        print('PASS: packaged import, preview, first-tone lookup and duplicate handling')


if __name__ == '__main__':
    main()
