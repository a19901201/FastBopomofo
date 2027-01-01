# 使用 AI 維護極速注音（FastBopomofo）

安裝程式本身不是 AI，也不會從網路自動改寫程式；它只會從使用者實際選字中維護
個人優先字與詞語。若要使用自己的 AI 修改功能，必須提供這份原始碼專案，而不只是
安裝用的 EXE。本專案源自 [sakiwatashi/keyinput123](https://github.com/sakiwatashi/keyinput123)（智慧優先注音，MIT License），保留原有完整授權與來源標示。

> 本倉庫由 1.0.0 開始記錄版本。變更請查閱 `git log` 與 GitHub Releases。

## 建議給 AI 的工作方式

可以先要求 AI：

> 請先閱讀 README.md 與 AI_MAINTENANCE.md，檢查目前測試，再修改指定功能。
> 不要直接改 Program Files 裡已安裝的檔案；修改專案來源、補測試，全部通過後再
> 執行 build_release.ps1 產生新版安裝程式。

主要檔案位置：

- `fast_bopomofo/fast_bopomofo_ime.py`（原始碼位於 `pime_module/`）：按鍵、游標、候選視窗及 PIME 行為，匯出 `FastBopomofoTextService` 並從同一套件載入 `fast_libchewing`。
  由 `pime_module/ime.json` 提供產品名稱、版本與獨立 Profile GUID（`{C9EEDE52-A445-489B-ABEA-A58A16CB90EE}`）；PIME 文字服務 CLSID 維持共用。
  2026-11-19 起拆成主模組加三個檔，方法原封不動搬過去，靠 mixin 組回同一個類別：
  - `pime_module/ime_ranking.py`（`PhraseRankingMixin`）：詞網格、個人詞、詞頻、
    整句修正，以及自動組字與候選視窗共用的 `_ranked_phrase_options`。
  - `pime_module/ime_completion.py`（`CompletionMixin`）：自動完成提示與 Tab 接上。
  - `pime_module/ime_types.py`：`BufferedSyllable`、`CandidateChoice`、`BOPOMOFO_TEXT`。
  新增 `pime_module/ime_*.py` 會被 `build_pime_overlay.ps1` 自動帶進安裝包；
  取別的檔名就要自己加進 overlay，否則 PIME 載入時 ImportError、輸入法整個消失。
  `VK_*` 常數與 `CTRL_PUNCTUATION` 必須留在主模組：`tests/control_panel_smoke.ps1`
  直接解析主模組原始碼比對控制台的標點表。
- `bopomofo_core/libchewing_provider.py`：libchewing 候選、詞語上下文與保守的常用詞規則。
- `bopomofo_core/pinned_store.py`：單一讀音的個人優先字。
- `bopomofo_core/phrase_store.py`：使用者確認過的 2–12 字詞語。
- `bopomofo_core/frequency_lexicon.py`：離線高頻詞索引查詢；資料位於 `bopomofo_core/data/`。
- `bopomofo_core/reading_phrase_lexicon.py`：查詢帶完整注音與權重的單字／詞語索引。
- `bopomofo_core/phrase_decoder.py`：以動態規劃把整句切成多個精確注音詞，不要求字典含有整句。
- `bopomofo_core/autocorrect.py`：產生可見完整句候選的離線高可信錯字修正；規則位於 `bopomofo_core/data/common_typos.json`。
- `bopomofo_core/phonetic_corrector.py`：以每個字保留的注音、候選欄與常用詞庫重新解碼；同一讀音或保守的注音槽位混淆不應展開成大量表面錯字規則。
- `tools/build_frequency_lexicon.py`：從固定版本 Rime Essay 重建臺灣正體高頻詞索引。生成的 JSON 不應手工修改。
- `tools/build_reading_phrase_lexicon.py`：合併固定版本 McBopomofo、libchewing-data 與 Rime Essay 權重，重建 `reading_phrases.json.gz`；生成檔不應手工修改。
- `bopomofo_core/bigram_model.py`：詞的雙詞語言模型（libchewing-data，CC BY 4.0），
  整句選字用它判斷前後文。資料 `data/bigram_model.bin.gz` 由
  `tools/build_bigram_model.py` 從釘死版本與 SHA-256 的 `bigram_p50.arpa` 產生，
  不可手改；授權全文 `licenses/libchewing-data-CC-BY-4.0.txt`，出處寫在
  `THIRD_PARTY_NOTICES.txt` 第 6 項。讀不到模型時整句選字退回只看詞頻。
- `bopomofo_core/pair_store.py`：連字習慣。送出文字裡每一對相鄰漢字的次數
  （`pairs.json`），詞網格用它判斷上下文；第一次啟動時由 `usage.json` 預先學一輪。
- `bopomofo_core/completion_store.py`：自動完成。記錄送出的每一段中文與讀音
  （`completions.json`），打到一半時提示後半段；開關 `autocomplete.json`，預設開啟。
- `bopomofo_core/candidate_ui_client.py`：把候選清單鏡像給行程外候選視窗，**預設
  關閉**。只有 `%APPDATA%\FastBopomofo\candidate-ui.json` 明確含 JSON 布林值 `true`
  的 `enabled` 才啟用；缺檔、壞檔、缺鍵或非布林值（例如字串 `"true"`、數字 `1`）
  一律關閉，PIME 原廠候選框接手。射後不理，絕不可阻塞 —— 出貨版 DLL 呼叫
  `TransactNamedPipe` 沒有客戶端逾時，且 PIME 的 `server.py` 是單執行緒服務所有
  應用程式，一次阻塞會凍結全系統打字。
- `tests/`：核心與 PIME 整合測試。
- `installer/`：正式安裝與解除安裝流程。
- `native_ui/`：候選框的 LGPL 授權與說明。**舊的行程內 DLL(`src/`、`bin/`、
  `build_native_ui.ps1`)已不再納入版控**,發布的安裝程式一律不含它;開發者若要
  使用 `-EnableUnsignedNativeUi` 可自行在本機重建,`build_pime_overlay.ps1` 有就
  收、沒有就略過。二進位與原始碼必須同進退(LGPL),建置會拒絕只有其中一邊的組合。
- `native_ui/helper/`：**行程外**候選視窗（C++／Win32／GDI，不含 TSF 或 COM），從原始碼建置為 `FastBopomofoCandidateUI.exe`。
  與 Python 模組透過命名管道 `\\.\pipe\FastBopomofo.CandidateUI` 通訊，單一執行個體互斥鎖為 `Local\FastBopomofo.CandidateUI`。
  輔助程式失效時，PIME 必須仍可正常選字。桌面入口與原始碼安裝不得無條件啟動它，
  必須先確認候選視窗偏好明確為 JSON 布林值 `true`；控制台入口仍照常保留。
- `native_ui/diagnostics/`：定位策略探測、候選視窗監看、假信標與開關工具。

控制台入口為 `control_panel/FastBopomofoControlPanel.ps1`，桌面入口為 `control_panel/launch_fast_bopomofo.ps1`。
使用者設定與學習資料置於 `%APPDATA%\FastBopomofo`，安裝紀錄置於 `%ProgramData%\FastBopomofo`。
早期 0.9.0 曾與上游共用識別碼及資料；無法判定歸屬時保留原檔與登錄，不自動搬移或解除安裝。
更新獨立版時，僅對本產品安裝路徑下的舊輔助程式與控制台進行關閉處理。
已淘汰的行程內未簽章 DLL 偏好與簽章還原煙霧測試（`native_ui_preference_smoke.ps1`、`restore_signed_text_service_smoke.ps1`）已從 CI 移除。

候選窗每頁固定 10 個、分成兩個直欄：左欄由上而下 `1–5`，右欄由上而下 `6–0`；`→` 直接翻到下一頁，`↓` 依數字順序逐項移動並在
本頁末端翻頁。完整讀音的原始注音須留在前四個候選。單獨注音按空白時一律先向
字典查詢補上一聲後的候選，不可單靠 initial／medial／rime 分類判定，因為 `ㄙ`、
`ㄓ` 等聲母本身也是完整音節。字典候選零是中文字時直接採用；候選零仍是原注音
時必須開啟原符號第一的選單，不可讓尾端生僻字自動勝出。原注音仍須保留在前四項。
沒有作用中的音節時，大千聲調鍵直接輸出符號（3=ˇ、6=ˊ、4=ˋ、7=˙）；已有未提交
文字時，聲調與候選中的原始注音須以受保護片段插入同一組字區，不得提交其他片段。
右側數字鍵盤的數字、小數點與 `/ * - +` 必須直接輸出原字元，不可進入注音映射。

精確注音、保守模糊讀音與補充錯字規則都必須先產生可見的完整句候選，並即時更新
未鎖定的組字內容；Enter 不得在送出瞬間暗中改字。原始精確讀音句要保留為後續候選。
規則必須等長、精確、高可信且附來源。當次親自選字與個人詞彙所涵蓋的字元須設為保護範圍；
已儲存的單字優先只控制單一讀音排序，不得鎖死整句脈絡。`的／得／地`、`在／再`、合法異形詞等需要語境的
項目不可加入無條件規則。執行期間不得傳送文字到網路，也不得把自動修正當成個人學習。

完整句預設與候選視窗必須共用 `_ranked_phrase_options()`；開啟候選及任何送出動作前
都要先執行 `_apply_phrase_ranking()`。禁止新增只在候選視窗可見、但不會同步到組字區
的另一套第一候選邏輯，也禁止在 Enter 路徑另外做不可見修正。方向鍵是改選功能，
不是取得系統已知正解的必要步驟。

Rime Essay 與台灣字頻本身只有文字／權重，沒有完整詞語讀音；權重只能套用到
`reading_phrases.json.gz` 已由 McBopomofo 或 libchewing-data 證明完整讀音的拼法。
整句預設必須由 `phrase_decoder.py` 的全域詞網格決定，不能再用逐字貪婪修正覆蓋結果。
任何高頻詞或模糊音修正也必須再經精確讀音索引驗證。游標在句中時，候選零必須是游標右側的單字候選，選擇後只鎖定涵蓋的
音節並前進；詞語與完整句候選保留在同一頁。游標在句尾時才可把完整句／詞語排在前面。

## 修改後必須驗證

一行跑完全部（含 CI 以外的按鍵行為測試與全讀音稽核）：`tools/run_all_tests.ps1`。

**改選字排序、權重或學習規則時，另外跑 `tools/replay_typing.py`**（PIME 的 32 位元
Python，先建 overlay）：它從空白個人資料依序重打使用者確認過的句子，數要手動選幾次
字。改動前後各跑一次、前後兩半（`--half 1`／`--half 2`）各跑一次，總選字數沒有下降就
不收。單一例子會騙人——改單字預設看似是「洗來洗去」的原因，這把尺證實選字數完全不變。
它只讀使用者資料、只輸出統計；`--self-test` 已接進 `run_all_tests.ps1`。
下面是個別指令：

```powershell
python -m unittest discover -s tests -v
.\tests\release_consistency_smoke.ps1
.\tests\control_panel_smoke.ps1
.\tests\installer_payload_smoke.ps1
.\tests\installer_resilience_smoke.ps1
.\tests\candidate_ui_policy_smoke.ps1
.\build_pime_overlay.ps1
.\tests\verify_overlay.ps1
& 'C:\Program Files (x86)\PIME\python\python3\python.exe' .\tests\pime_adapter_smoke.py
& 'C:\Program Files (x86)\PIME\python\python3\python.exe' .\tests\pime_all_readings_audit.py
.\native_ui\helper\build_helper.ps1
.\build_release.ps1
```

上面這些 PowerShell 煙霧測試與 `./tests/verify_overlay.ps1` 守的是**只在成品安裝包或覆蓋層才會顯現**的缺陷：
單元測試全綠、從原始碼安裝也正常，但下載 EXE 的使用者第一步就失敗。不要因為「看起來與程式邏輯無關」而略過。

### 版本號位置

修改正式版本時，下列**六處**必須同步一致，`release_consistency_smoke.ps1` 會
逐一核對：

- `pime_module/ime.json`（版本號唯一來源，CI 發布流程動態讀取）
- `installer/FastBopomofo.nsi`（`PRODUCT_VERSION` 與 `VIProductVersion`）
- `build_release.ps1`（產物檔名 `FastBopomofo-Setup-<版本>.exe`）
- `.github/workflows/windows.yml`（發布清單使用動態 `${{ steps.version.outputs.version }}`）
- `README.md`（安裝說明中的 `FastBopomofo-Setup-<版本>.exe`）
- `THIRD_PARTY_NOTICES.txt`（授權頁標題）

最後一項曾被連續三個版本遺漏，因為當時的搜尋只涵蓋 `.ps1/.nsi/.json/.md/.yml`
而沒有 `.txt`，使用者在授權頁看到的版本與實際安裝的不符。

不要沿用舊安裝包的 SHA-256；每次建置都會產生新的雜湊。

### 發布流程（同倉 `main` → `release` 合併發布）

正式發布儲存庫為 `a19901201/FastBopomofo`，只接受**同倉 `main` 合併至 `release`** 觸發發布；
拒絕其他來源分支、分叉儲存庫、直接標籤（`v*`）發布、force-push、手動觸發發布，以及覆寫既有版本：

1. 在工作分支完成修改、跑完驗證清單（含 `.\build_pime_overlay.ps1` 後執行 `.\tests\verify_overlay.ps1`），更新上述版本位置並合併至 `main`。
2. 從同倉 `main` 開立目標為 `release` 的 Pull Request。`verify-release-source` 會檢查來源必須為同倉的 `main`（比對 `head.repo.full_name` 與 `github.repository` 及 `head_ref == main`）。
3. 合併 PR（保留雙親 merge commit，不使用 squash 或 rebase 合併）至 `release`。
4. CI（`.github/workflows/windows.yml`）在 `push` 到 `refs/heads/release` 時：
   - 執行 `test`（含建置 overlay 後執行 `./tests/verify_overlay.ps1`）與 `keys`（32 位元 Python 按鍵與全讀音稽核）。
   - `release` 工作確認非 force-push、`HEAD` 為雙親 merge commit、第一親等於 `github.event.before`、第二親位於 `origin/main` 祖先鏈，且合併後樹內容與第二親完全一致。
   - 由 `pime_module/ime.json` 動態讀取版本與 tag（`v<版本>`），並核對本機 tag、遠端 tag 與 GitHub Release 均尚未存在，禁止覆寫舊版。
   - 安裝 NSIS 3.12、執行 `./build_release.ps1` 建置 `release/FastBopomofo-Setup-<版本>.exe` 與 `release/SHA256SUMS.txt`，建置後執行 `./tests/verify_overlay.ps1`，再發布 GitHub Release。
5. 管理員免審核不得略過發布來源及成品檢查。發布後至 GitHub Releases 確認 exe 與 `SHA256SUMS.txt` 都在。

### UTF-8 BOM：兩條方向相反的規則

**這是本專案最容易造成災難的一件事。** 有些檔案沒有 BOM 就壞，有些檔案有了
BOM 就壞，而兩者都不會給出有用的錯誤訊息。批次改檔的腳本尤其危險：一個
「全部補上 BOM」的迴圈會同時修好一半、毀掉另一半。

**必須有 BOM：**

| 檔案 | 沒有 BOM 的後果 |
|---|---|
| 含中文的 `.ps1` | Windows PowerShell 5.1 解析錯誤，腳本無法執行 |
| NSIS 授權檔（`THIRD_PARTY_NOTICES.txt` 等） | `Unicode True` 下以系統 ANSI 讀取，整頁亂碼 |

**絕對不能有 BOM：**

| 檔案 | 有 BOM 的後果 |
|---|---|
| **所有 `.json`**，尤其 `pime_module/ime.json` | PIMELauncher 以 jsoncpp 解析，**jsoncpp 不接受 BOM**：第 1 行第 1 欄丟出 `Json::RuntimeError`，沒有人接住，行程以 `__fastfail` 中止（`0xC0000409`）。**不產生當機傾印、不寫事件記錄。** 使用者只看到「輸入法不見了、只能打英文」，而登錄檔、檔案、版本全部顯示正常 |

2026-08-04 就是這樣把使用者的輸入法弄到數小時完全不能用：升版腳本替每個
目標檔補 BOM，`ime.json` 也被補了。當時往七個方向猜過原因（按鍵事件、TSF
保留鍵、殘留狀態、防作弊、安裝損壞、AppInit 注入、`__pycache__`）全都是錯的；
真正定案是用 Sysinternals `procdump` 抓下例外型別
`E06D7363.?AVRuntimeError@Json@@`，一次就到位。

**教訓：症狀是「行程立刻消失且系統毫無記錄」時，不要靠讀程式碼推論，直接抓
例外。** `procdump -ma -t -x <資料夾> <執行檔>` 會在行程終止時傾印並印出例外
型別。

`tests/json_encoding_smoke.ps1` 現在會擋住 JSON 帶 BOM，
`tests/release_consistency_smoke.ps1` 擋住授權檔缺 BOM，
`tests/control_panel_smoke.ps1` 擋住控制台的 `.ps1` 缺 BOM。三者都已接入 CI。

C++ 原始碼另外需要 `/utf-8` 編譯選項。

## 尚未解決：解除安裝後重新安裝，輸入法不出現

發生過一次，原因未查明：EXE 安裝 → 解除安裝 → 重新安裝（含重開機）之後，輸入法不在
Win+Space 清單裡、也無法使用；最後由使用者再安裝一次才恢復。

當時逐項確認都**正確**、因此不是原因的：模組檔與 `ime.json`、PIME 的 Python 能建立
輸入法實例、COM 與 TSF 類別註冊（32/64 兩個檢視）、語言清單第一順位、預設輸入法
覆寫、CTF Assemblies 與 SortOrder、PIMELauncher 開機啟動。決定性的反證是在記事本打
`su3` 再按 `↓`：PIME 的 `LibImeWindow` 不出現、PIME 的 python 伺服器也從未啟動——
沒有任何應用程式載入這個文字服務。

試過無效：重新套用語言清單、移除再加回 TIP、設為預設、重開機。尚未試過：以
`regsvr32 /u` 反註冊再重新註冊 PIME 文字服務，強迫重建 TSF 登錄；移除並重裝 PIME
本身；比對乾淨安裝與「解除後重裝」兩種狀態的完整 CTF 登錄差異。

**診斷時唯一可信的判準**是打字後 `LibImeWindow` 會不會出現、PIME 的 python 伺服器
會不會啟動。登錄檔全部正確不代表輸入法能用——當時就是只看登錄檔而兩度誤判。
控制台「狀態」分頁因此只顯示行程與檔案這類事實。

## 踩過的坑（會再咬人）

- **量使用者實際在跑的那一份。** 反覆出現的錯誤都是拿代理指標當結果：登錄檔齊全
  不等於輸入法被載入；`dist/` 測過不等於已安裝的版本修好了；讀程式碼推斷的分支
  不等於實際走的分支。改任何東西之前，先確認量的是已安裝的檔案、真的出現的視窗、
  真的被呼叫的回呼。
- **輔助程式會鎖住自己的檔案。** `FastBopomofoCandidateUI.exe` 安裝在模組目錄內，
  執行中會鎖住 `dist` 與安裝時要替換的模組目錄，造成安裝回報成功但檔案沒更新。
  overlay 建置、安裝、解除安裝只應停止本產品安裝路徑下的輔助程式與控制台，不要拿掉。
- **EXE 與原始碼安裝在同一個位置。** 輸入法必須位於 PIME 底下才會被載入，所以電腦上
  只有一份；解除安裝 EXE 會移除那唯一一份，包含從原始碼安裝的版本，個人資料不受
  影響。如果機器上有 EXE 留下的「應用程式」紀錄，`install.ps1` 會一併更新
  它的版本號與它執行的解除安裝腳本（`tools/sync_uninstall_entry.ps1`；NSIS 寫在
  `WOW6432Node`，兩個登錄檢視都要找）。純原始碼安裝不會建立紀錄。
- **Python 讀 PowerShell 寫的 JSON 要用 `utf-8-sig`。** Windows PowerShell 寫檔會帶
  BOM，用純 `utf-8` 讀會失敗並被靜默吞掉，偏好開關就永遠停在預設值。
  候選視窗偏好是嚴格 opt-in：只有 `enabled` 為 JSON 布林值 `true` 才開啟，不要用
  真值判斷 `bool(...)`，否則字串 `"true"` 或數字 `1` 會被誤當成啟用。
- **Bash heredoc 會吃掉反斜線。** 用 heredoc 餵腳本寫檔時，Windows 路徑裡的 `\t`、`\f`、
  `\b` 會變成控制字元，檔案看起來完全正常——控制台的備份資料夾路徑就這樣壞過。
  `tests/installer_payload_smoke.ps1` 會掃控制字元。

## WinForms 控制台陷阱（每一條都曾經出貨過缺陷）

**`GetNewClosure()` copies variables, not functions, and only the immediate
scope.** A named `function` declared inside `Build` is gone by the time a button
is clicked -- `Build`'s scope has returned. The status page's Refresh button
silently cleared its own table this way for several releases. Helpers that a
handler needs must be scriptblock *variables*, and the handler must be
`.GetNewClosure()`d. The same applies to a handler created inside a nested `function`
such as `New-LexiconPage`: `Build`'s `$Context` parameter is not a local there,
so the closure sees `$null`. Copy it to a local (`$ctx = $Context`) next to the
other localised helpers -- the lexicon tab's Save button shipped broken this way.

**A closure captures a snapshot, so a scalar cannot be written back.** Assigning
`$floor = 7` inside one handler does not change what another closure sees; each
holds its own copy. Share mutable state through a hashtable or a real object --
`$saved = @{ Floor = 0 }` -- because the reference is what gets copied.

**`Button.PerformClick()` does nothing unless every parent in the chain is
visible.** It checks `CanSelect`, which walks the parent chain and fails on any
container that was never shown -- not only a hidden `Form`. Buttons inside a
`TabControl` page stayed unselectable with no Form parent at all: 26 of 41
buttons, the whole personal-lexicon tab, were never clicked while the smoke test
reported PASS. `control_panel_buttons_smoke.ps1` now raises `Click` by invoking
the protected `OnClick` through reflection, and its probe button sits inside a
`Panel`, because an orphan button happens to be selectable and proves nothing.
`TabControl.Controls` *is* its `TabPages`; walking both counts every button twice.

**A modal `MessageBox` will hang a test forever.** Nobody is there to press OK.
`control_panel_buttons_smoke.ps1` arms a watchdog that closes the dialog and
records its caption; a caption containing failure wording counts as a failure,
which is exactly the defect a user once reported by hand.

**Errors inside a click handler never reach `$Error`.** Measured: a
non-terminating error, an explicit `throw`, and an invalid path all leave
`$Error.Count` unchanged; the handler simply stops at the failing line. Do not
use `$Error` as a test signal. The button test checks observable results
instead: a folder button must launch `explorer` or leave a message on screen.

**Never name a local `$input`** (or `$args`, `$error`, `$host`...). Inside a
handler dispatched from a message loop, PowerShell's automatic variable shadows
it and the local reads as `$null`. Static check lives in
`control_panel_buttons_smoke.ps1`.

## 受保護的互動契約（Protected interaction contracts）

以下保留自已移除的 `AGENTS.md` 原文。沒有使用者明確要求，不得更動這些行為。

- Tapping Shift toggles persistent Chinese/English mode.
- Holding Shift and pressing A-Z emits one temporary uppercase English letter
  without changing modes. Pending Chinese must be committed before the letter.
- Chinese punctuation lives on **Ctrl**, following Microsoft Bopomofo, and
  **Shift is reserved for plain ASCII**. Binding punctuation to Shift made one
  physical key mean two things depending on mode, which is why it was changed;
  do not move it back. `Ctrl+,` `Ctrl+.` `Ctrl+'` `Ctrl+;` and their
  `Ctrl+Shift` variants must keep working in **both** Chinese and English mode,
  so the check has to precede the English-mode passthrough in both
  `filterKeyDown` and `onKeyDown`. `「」` sits on `Ctrl+[` / `Ctrl+]` and `『』`
  on `Ctrl+Shift+[` / `Ctrl+Shift+]`; this deliberately differs from Microsoft,
  which puts the rarer `【】` there.
- A shifted non-letter key must never reach the Bopomofo table. These keys
  carry Bopomofo unshifted (`,`=ㄝ `.`=ㄡ `/`=ㄥ `;`=ㄤ), so a gap inserts a
  Bopomofo symbol where a symbol belongs. Prefer the host's `charCode` so the
  active keyboard layout wins, and keep the fallback table for hosts that send
  none.
- Ten-item two-column candidate pages, Right/Down pagination,
  and right-side character editing are core behaviors. The left column must
  contain 1-5 from top to bottom and the right column 6-0; never bind A-J as
  candidate labels. Do not replace or
  remove these behaviors without an explicit user request.
- The two-column **vertical-first** grid and Japanese-inspired candidate chrome
  live only in `native_ui/` (`CandidateWindow.cpp` + built `PIMETextService.dll`).
  Stock signed PIME treats `candPerRow=2` as row-major horizontal pairs
  (`1 2 / 3 4 / …`), which is a regression. Once the user has opted in
  (`native-ui-preference.json` `enabled: true`), **never** restore signed
  DLLs, never run `-DisableUnsignedNativeUi`, and never “fix Chinese input”
  by forcing `Valid` Authenticode on `PIMETextService.dll`. Emergency recovery
  may only fix language list / tip Enable / launcher — not candidate UI.
- Candidate editing must offer and atomically apply common/personal phrases
  spanning 2-12 syllables while keeping high-frequency single-character and
  literal-Zhuyin choices available on the first ten-item page. At the end of
  the composition, phrase/sentence choices lead. After the caret moves inside
  the composition, the single character to its right must lead, so candidate
  1 locks only that syllable and advances instead of confirming the sentence.
- Automatic composition and the candidate editor share
  `_ranked_phrase_options()`. Conservative fuzzy-reading and exact typo
  corrections must enter that function as visible whole-sentence candidates;
  Enter must never perform a hidden final rewrite. Before opening Down or
  committing through any path, `_apply_phrase_ranking()` must synchronize the
  editable buffer. A better whole-buffer candidate must never be hidden behind
  Down; arrows are for overriding the default, not obtaining a default the
  engine already knew.
  Fuzzy-reading correction is **off by default** (`phonetic-correction.json`
  must say `enabled: true`); exact typo rules from `common_typos.json` always
  apply.
- Ranking order is a core contract: an explicit user candidate selection is
  first. Bundled candidates compare exact reading-span coverage before source
  weight through the global phrase lattice, so a shorter suffix cannot
  overwrite a longer complete conversion; equal spans prefer the pinned
  Rime/McBopomofo occurrence weights before the legacy engine.
  Between segmentations of equal coverage, span length is **not** a rank of
  its own above frequency: each dictionary span pays `SPAN_COST` in log
  frequency units instead. Ranking length first let any two-character word
  beat two very common single characters (現在是用 -> 現在適用, 是能 -> 勢能).
  `SPAN_COST` was chosen by replaying the user's confirmed sentences and
  counting manual selections; retune it the same way, never by one example.
  The user's own adjacent-character pairs (`pair_store.py`) add to that score,
  including the pair across a span boundary. They are counted from every
  commit, like `word_usage.json`: a statistic that only adds weight, never a
  pin or a lock, so it is the one sanctioned exception to "automatic commits
  must not teach".
  When the bundled bigram model loads, the lattice decodes with it instead
  (`_decode_with_language_model`): each position keeps the best
  `LANGUAGE_MODEL_BEAM` paths, one per distinct last word, scored by
  ln P(word) plus `CONTEXT_WEIGHT` x the stored bigram's lift over that
  word's unigram. Three rules keep the existing contracts and must stay:
  (1) a word's model frequency is multiplied by its **reading share** from
  our reading-aware lexicon (`ReadingPhraseLexicon.reading_share`) -- the
  model does not split 說 by reading, and without the share 我睡 becomes 我說
  and 我快 becomes 我會. The all-readings audit does **not** catch this -- it
  checks single-reading candidates, and a lone syllable never goes through the
  lattice; `pime_adapter_smoke.py` pins those two sentences instead; (2) a personal
  phrase is floored just above the best lexicon split of its span under the
  same context; (3) the result is regrouped into lexicon words
  (`_rechunk`), because the model decodes a word it lacks (層數) as 層|數 and
  the ranking layer only trusts multi-character spans -- without it an
  unrelated engine guess (曾恕較高) replaced the right text. Stored bigrams
  are not mixed with the unigram (no lambda floor): the floor erased the
  model's evidence that 是了 is rare. `CONTEXT_WEIGHT` 0.8 rather than 1.0
  keeps the README sentence 每遇到一句新句子 (1.0 gives 一具; 0.6 loses
  我試了一下). Retune only with the replay simulator, never by one example.
  A stored single-character pin stays candidate zero for isolated input but
  is not a context lock; a reliable word or whole-buffer conversion may
  override it. Only a choice made explicitly in the current composition
  locks its covered segments. A personal phrase the lattice matched on its
  own is only `auto_locked`: protected from autocorrection and whole-buffer
  rewrites, but re-decoded on every keystroke, or a learned 下一 keeps the
  next ㄅㄨˋ from ever joining into 下一步.
- A learned personal phrase wins its own span and nothing wider. In the
  lattice it is scored just above the strongest bundled option for the same
  readings, and personal origin is the last tiebreaker rather than the first.
  Ranking personal origin first made any learned pair unbeatable, so a phrase
  learned in one sentence dismantled a far stronger word in another: 電話
  (weight 50001) lost to a learned 化一 (weight 0) and 電話一 came out as
  店化一. Never give a personal phrase an unbounded weight or restore it to
  the front of the score tuple. With a cost per span it must still beat any
  bundled split of its own span (`_best_bundled_split`), by a hair and no
  more, or a learned 因該 falls apart into 因+該.
  Automatic commits must not silently teach the personal stores.
- Single-character ranking preserves libchewing's reading-aware dictionary
  default, then uses global Taiwan frequency for the remaining tail. Global
  frequency has no pronunciation information and must never promote a common
  alternate-reading character such as 員 over 運 for ㄩㄣˋ.
- Text/weight-only frequency indexes are search aids, not pronunciation
  evidence. Before a corpus phrase or fuzzy-reading correction changes live
  text, validate the complete span through `phrase_candidates(readings)`.
  Character-column membership alone must never let an alternate reading
  borrow an unrelated word (for example 貝殼 for ㄅㄟˋ ㄑㄩㄝˋ).
- Autocorrection is conservative, offline, and visible before commit. Apply
  only exact, same-length high-confidence rules from `data/common_typos.json`
  as whole-sentence candidates. A currently selected candidate or a learned
  personal phrase is protected and must outrank every autocorrection rule; a
  stored single-character pin alone is not a context lock. Do not add
  context-dependent pairs such as 的/得/地 or
  在/再 as unconditional replacements, and never upload text for correction.
- Unlocked spans are re-ranked live from their retained Bopomofo readings by
  `phrase_decoder.py` and the exact-reading index. Do not run a second greedy
  exact-phrase pass after the lattice; it can destroy a globally coherent
  result. `phonetic_corrector.py`, reviewed fuzzy phonetic-slot confusions,
  and fallback typo rules must become visible
  whole-sentence candidates before Enter. Surface variants such as 音該/英該
  must not be enumerated as separate rules, and a valid exact-reading phrase
  must be preserved as an alternate candidate.
- Activation and forced focus termination reset only the profile's internal
  Shift toggle. Respect the TSF keyboard-open state supplied by the host;
  never reopen a compartment after an app closes it. This prevents games and
  secure/custom controls from entering an open/close feedback loop.
- Autocomplete only **suggests**. `completion_store.py` never feeds ranking,
  phrases, pins, contexts or word usage; the hint is shown with PIME's
  `showMessage` and nothing changes until the user presses Tab. Claim Tab only
  while a hint is on screen -- without one, Tab belongs to the application
  (form fields, code indentation). Never claim Ctrl+Tab. Shift+Tab is reserved
  for manual phrase learning only during a completed multi-character composition.
  Shift+Left/Right marks the span; Enter remembers it and sends the sentence.
  The message must never disappear while the hint is still live: an invisible
  hint accepted by Tab is a silent rewrite. Accepted characters are appended to
  the editable composition, not committed; they are `locked` so the lattice
  cannot rewrite what the user just accepted, and **not** `user_corrected`,
  because accepting a suggestion is not a correction and must not teach
  `phrases.json` at commit. While a hint is showing, Esc dismisses the hint
  only; it must not throw away the half-typed sentence.
  The hint is drawn by the out-of-process helper in the candidate window's own
  chrome (`HINT` pipe message, `CandidateRenderer::setHint`). PIME's message
  window is shown as a blank `" "` purely as the position beacon the helper
  covers -- the signed DLL places it under the caret. When the helper is not
  connected (`beacon_ready` false, e.g. it refuses the pipe while a game is in
  front) the message window must carry the full `Tab ▸ ...` text instead, and a
  hint that is already showing must switch over, or a blank box is all that is
  left while Tab still accepts. True inline ghost text is not possible on the
  signed PIME: its protocol has one display attribute for the whole
  composition, and putting the hint into the composition would hand it to the
  application as typed text.
- Numpad 0-9, decimal, divide, multiply, subtract, and add always emit their
  literal ASCII characters and never Bopomofo or candidate numbers.
  Shift+A-Z, shifted ASCII symbols, and Ctrl punctuation replace only an
  unfinished active syllable, preserve completed Chinese, and emit at the
  active caret. They are emitted by the service rather than passed through to
  the application, because a pending composition has to commit first.
- Literal Bopomofo is a core behavior. For any lone initial, medial, or rime,
  Space first asks the dictionary for the corresponding first-tone Chinese
  syllable; do not classify every initial as invalid because ㄙ and ㄓ,
  and similar syllabic initials are real readings. When candidate zero is
  Chinese, it is auto-selected and raw Zhuyin stays within the first four
  candidates. When candidate zero is literal Zhuyin, open the literal-first
  menu even if libchewing appended obscure Han characters to the tail.
  Completed readings also offer their literal spelling within the
  first four candidates, including sentence editing. With no active syllable,
  bare DaQian tone keys emit their
  tone marks (3=ˇ, 6=ˊ, 4=ˋ, 7=˙). Shift+Space no longer emits ˉ: Shift is
  reserved for plain ASCII, so it emits a space like any shifted non-letter
  key. The first-tone mark has no standalone binding. Numpad digits
  and operators remain literal text. When completed segments already exist,
  raw Zhuyin and bare tone marks stay as protected segments in the editable
  composition; they must not commit the surrounding text like Enter.
- Feedback collection records only explicit conversion corrections. Never add
  surrounding text, application identity, automatic upload, or a network call
  to the IME runtime. The user must review records before opening a report.
- `bopomofo_core/data/high_frequency_phrases.json` is a generated LGPL-3.0
  derivative of pinned Rime Essay data. Never hand-edit it; preserve its
  attribution, generator, source hashes, and bundled license.
- `bopomofo_core/data/reading_phrases.json.gz` is a generated exact-reading
  index from pinned McBopomofo and libchewing-data rows, ranked with pinned
  Rime Essay occurrences. Never hand-edit it; preserve the generator, source
  hashes, MIT/LGPL notices, and the alternate-reading regression.
- `bopomofo_core/data/taiwan_frequency.json` is generated from the Ministry of
  Education's official open-data character and word tables. Never hand-edit
  it; preserve attribution, source hashes, generator, and data notice.
- `bopomofo_core/data/common_typos.json` is a reviewed source-attributed rule
  list. Keep source identifiers and URLs, require equal-length replacements,
  and add regression tests for every policy change.
- Add a regression assertion to `tests/pime_adapter_smoke.py` whenever a core
  interaction is fixed.
- Single-character ranking changes must also pass
  `tests/pime_all_readings_audit.py`, which enumerates every Bopomofo slot and
  tone combination accepted by libchewing. Never replace this with a handful
  of reported syllable examples.
- Candidate font, grid width, labels, and navigation can be changed through
  PIME's Python protocol. The authorized native style lives under `native_ui/`
  and is built from the exact bundled PIME `v1.3.0-stable` source. Install it
  only through the explicit `-EnableUnsignedNativeUi` opt-in, only when PIME
  has no unrelated modules, preserve the original DLLs, and restore them only
  when the installed hashes still match our build. Fresh installs keep the
  signed DLLs for game compatibility. Once opted in, persist that preference
  across normal and EXE updates; never silently restore the signed UI during
  a Python-layer update. `-DisableUnsignedNativeUi` is the explicit rollback.

Run `./build_release.ps1` for a distributable installer. Update all version
locations together when cutting a new version.

## 個人資料與隱私

`%APPDATA%\FastBopomofo` 可能包含使用者實際輸入或選過的字詞。除非使用者明確
同意，請勿把 `pins.json`、`phrases.json`、`feedback.json` 上傳給外部 AI、
公開儲存庫或其他人。
一般功能開發不需要這兩個檔案，測試應使用暫存資料。

只提交這個 repo 裡的檔案：外層工作區還有其他不相干的專案與未提交的變更。

## Clone 後直接安裝

AI 不需要猜測專案的絕對路徑。Windows PowerShell 使用：

```powershell
.\install.ps1
```

Git Bash 使用：

```bash
./install.sh
```

腳本會以自己的所在目錄為根目錄建立 overlay、要求 UAC、驗證包內 PIME 簽章並
完成註冊。不要把路徑寫死成開發者的使用者名稱或 Documents 資料夾。

## 台灣排序與錯誤回報

- `tools/build_taiwan_frequency.py` 從教育部字頻／詞頻 CSV 重建台灣預設排序；
  `bopomofo_core/data/taiwan_frequency.json` 是產物，不可手改。
- 單字候選必須保留 libchewing 讀音字典的第一項，再用全域台灣字頻整理其餘候選；
  全域字頻不含讀音資訊，不得讓多音字（例如 `員`）覆蓋 `ㄩㄣˋ→運` 等讀音首選。
- 當次使用者明確選擇永遠最高；儲存的單字優先在孤立讀音中列為候選零，但可靠的
  整詞／整句脈絡可覆蓋它。內建候選先比較詞彙涵蓋的音節數，較短後綴不可
  覆蓋較長完整轉換，涵蓋相同時再依台灣官方字詞頻、其他內建詞庫排序。
  一般送出文字不可自動強化個人權重。
- `bopomofo_core/feedback_store.py` 與 `feedback-report.ps1` 只保存明確改選
  差異並讓使用者審查。輸入法執行期間不得自動上傳，也不得蒐集前後句或
  應用程式身分。
