# 極速注音 1.0.0 驗收計畫

保留上游來源、授權、詞庫與既有選字行為。以下是交付條件，尚未代表測試結果。

## 元件契約

- 由 `pime_module/ime.json` 提供產品名稱、版本與 Profile GUID。沿用極速注音獨立的 `{C9EEDE52-A445-489B-ABEA-A58A16CB90EE}`；PIME 文字服務 CLSID 維持共用。
- `fast_bopomofo/fast_bopomofo_ime.py` 匯出 `FastBopomofoTextService`，從同一套件載入 `fast_libchewing`。
- Python 與從原始碼建置的 `FastBopomofoCandidateUI.exe` 使用 `\\.\pipe\FastBopomofo.CandidateUI`。輔助程式互斥鎖為 `Local\FastBopomofo.CandidateUI`。輔助程式失效時，PIME 必須仍可選字。
- 控制台入口為 `control_panel/FastBopomofoControlPanel.ps1`，桌面入口為 `control_panel/launch_fast_bopomofo.ps1`。使用者設定與學習資料置於 `%APPDATA%\FastBopomofo`，安裝紀錄置於 `%ProgramData%\FastBopomofo`。
- 早期 0.9.0 曾與上游共用識別碼及資料。無法判定歸屬時保留原檔與登錄，不自動搬移或解除安裝。更新獨立版時，僅對本產品安裝路徑下的舊輔助程式與控制台進行關閉處理。

## 驗收順序

1. 在無預編譯候選程式的乾淨工作目錄建置。核對實際輸出的模組、類別、管道、互斥鎖及捷徑目標，再以 PIME 的 Python 載入模組，執行按鍵與全讀音測試。
2. 在臨時目錄放入另一套輸入法、個人設定與未完成交易的測試檔。以產出的模組實測首次安裝、更新、中斷復原；逐項比對另一套資料與目錄均未變動。
3. 在可還原的 Windows 測試機執行正式 EXE，涵蓋未裝 PIME、已有 PIME 及智慧優先注音、已裝獨立版 0.9.0。確認切換選單、預設輸入法、候選窗、控制台喚起與退出、更新開關、移除及重開機後狀態。
4. 核對安裝檔解包內容與雜湊。記錄測試環境、提交、結果與未驗證項目。任一阻斷項尚未驗證時暫停發布。
5. 只接受同倉 `main` 合併至 `release` 觸發發布；拒絕其他來源、直接標籤發布與覆寫既有版本。管理員免審核不應略過發布來源及成品檢查。

## 重建期間的本機驗收紀錄

- Windows、VS 2022 Build Tools、Windows PowerShell 5.1、PIME 內建 x86 Python。舊版測試行程占用原工作樹的 `dist`，改用獨立副本從原始碼建置；原 `dist` 不可用於安裝。
- `tools/run_all_tests.ps1` 通過：候選窗編譯、overlay 驗收、Python 單元測試、15 支 PowerShell 煙霧測試、按鍵、全讀音及重播自測。追加目標 GUID 保護後，另跑 `verify_overlay.ps1`、`installer_resilience_smoke.ps1`、`installer_payload_smoke.ps1` 通過。
- 待驗：NSIS 封裝與 `tests/verify_installer.ps1`、可還原 Windows 環境中的實際安裝、升級、共存、移除及重開機、GitHub Actions 發布限制。未發布。
