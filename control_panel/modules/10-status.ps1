# 分頁：狀態總覽與常用設定
#
# 「輸入法到底有沒有在跑」這個問題，先前只能靠登錄檔快照回答，而那正是
# 兩度誤判的原因（見 AI_MAINTENANCE.md「尚未解決」一節）。這裡採用那一節的結論：可信的
# 判準是行程有沒有起來、檔案在不在，所以顯示的全是這類事實。
@{
    Name  = "狀態"
    Order = 10
    Build = {
        param($Context)

        # ---- 主題與字體（與外殼共用；獨立執行測試時退回內建預設） ----
        $hasTheme = ($null -ne $Context.PSObject.Properties["Theme"] -and $null -ne $Context.Theme)
        $theme = if ($hasTheme) { $Context.Theme } else {
            @{
                ContentBg     = [System.Drawing.Color]::FromArgb(250, 248, 244)
                CardBg        = [System.Drawing.Color]::FromArgb(255, 255, 255)
                SubtleBg      = [System.Drawing.Color]::FromArgb(243, 239, 232)
                Border        = [System.Drawing.Color]::FromArgb(226, 220, 209)
                GridLine      = [System.Drawing.Color]::FromArgb(236, 231, 221)
                GridSelectBg  = [System.Drawing.Color]::FromArgb(227, 240, 236)
                TextPrimary   = [System.Drawing.Color]::FromArgb(30, 38, 35)
                TextSecondary = [System.Drawing.Color]::FromArgb(91, 101, 97)
                TextMuted     = [System.Drawing.Color]::FromArgb(118, 126, 122)
                Accent        = [System.Drawing.Color]::FromArgb(30, 92, 78)
                AccentHover   = [System.Drawing.Color]::FromArgb(23, 75, 63)
                AccentDown    = [System.Drawing.Color]::FromArgb(18, 60, 50)
                AccentText    = [System.Drawing.Color]::FromArgb(255, 255, 255)
                ButtonBg      = [System.Drawing.Color]::FromArgb(255, 255, 255)
                ButtonHover   = [System.Drawing.Color]::FromArgb(239, 234, 225)
                ButtonDown    = [System.Drawing.Color]::FromArgb(229, 222, 211)
                ButtonBorder  = [System.Drawing.Color]::FromArgb(207, 199, 185)
                DangerText    = [System.Drawing.Color]::FromArgb(143, 45, 30)
                DangerBorder  = [System.Drawing.Color]::FromArgb(222, 195, 188)
                DangerHover   = [System.Drawing.Color]::FromArgb(251, 238, 236)
                DangerDown    = [System.Drawing.Color]::FromArgb(245, 222, 218)
                StatusOk      = [System.Drawing.Color]::FromArgb(20, 108, 67)
                StatusOkBg    = [System.Drawing.Color]::FromArgb(231, 244, 237)
                StatusWarn    = [System.Drawing.Color]::FromArgb(138, 90, 0)
                StatusWarnBg  = [System.Drawing.Color]::FromArgb(251, 242, 223)
                StatusError   = [System.Drawing.Color]::FromArgb(161, 38, 34)
                StatusErrorBg = [System.Drawing.Color]::FromArgb(252, 236, 235)
            }
        }

        $ownedFonts = New-Object System.Collections.Generic.List[System.Drawing.Font]
        $hasFonts = ($null -ne $Context.PSObject.Properties["Fonts"] -and $null -ne $Context.Fonts)
        if ($hasFonts) {
            $fonts = $Context.Fonts
        }
        else {
            $bodyFont = New-Object System.Drawing.Font("Microsoft JhengHei UI", 9.5, [System.Drawing.FontStyle]::Regular)
            $bodyBoldFont = New-Object System.Drawing.Font("Microsoft JhengHei UI", 9.5, [System.Drawing.FontStyle]::Bold)
            $sectionFont = New-Object System.Drawing.Font("Microsoft JhengHei UI", 10.5, [System.Drawing.FontStyle]::Bold)
            $captionFont = New-Object System.Drawing.Font("Microsoft JhengHei UI", 8.75, [System.Drawing.FontStyle]::Regular)
            $metricFont = New-Object System.Drawing.Font("Microsoft JhengHei UI", 10.5, [System.Drawing.FontStyle]::Bold)
            foreach ($f in @($bodyFont, $bodyBoldFont, $sectionFont, $captionFont, $metricFont)) {
                $ownedFonts.Add($f)
            }
            $fonts = @{
                Body        = $bodyFont
                BodyBold    = $bodyBoldFont
                Section     = $sectionFont
                Caption     = $captionFont
                MetricValue = $metricFont
            }
        }

        $applyCardBorder = {
            param($cardControl)
            $borderColor = $theme.Border
            $cardControl.Add_Paint(({
                param($sender, $eventArgs)
                $pen = New-Object System.Drawing.Pen($borderColor, 1)
                try {
                    $eventArgs.Graphics.DrawRectangle($pen, 0, 0, $sender.Width - 1, $sender.Height - 1)
                }
                finally { $pen.Dispose() }
            }).GetNewClosure())
        }

        $styleButton = {
            param([string]$text, [string]$variant, [int]$minWidth, [int]$tabIdx)
            $button = New-Object System.Windows.Forms.Button
            $button.Text = $text
            $button.AutoSize = $true
            $button.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
            $button.Padding = New-Object System.Windows.Forms.Padding(12, 0, 12, 0)
            $button.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 6)
            $button.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
            $button.Cursor = [System.Windows.Forms.Cursors]::Hand
            $button.UseMnemonic = $false
            $button.TabStop = $true
            $button.TabIndex = $tabIdx

            if ($variant -eq "primary") {
                $button.Font = $fonts.BodyBold
                $button.BackColor = $theme.Accent
                $button.ForeColor = $theme.AccentText
                $button.FlatAppearance.BorderSize = 1
                $button.FlatAppearance.BorderColor = $theme.Accent
                $button.FlatAppearance.MouseOverBackColor = $theme.AccentHover
                $button.FlatAppearance.MouseDownBackColor = $theme.AccentDown
                $focusBorder = $theme.StatusOkBg
                $restBorder = $theme.Accent
            }
            elseif ($variant -eq "danger") {
                $button.Font = $fonts.Body
                $button.BackColor = $theme.ButtonBg
                $button.ForeColor = $theme.DangerText
                $button.FlatAppearance.BorderSize = 1
                $button.FlatAppearance.BorderColor = $theme.DangerBorder
                $button.FlatAppearance.MouseOverBackColor = $theme.DangerHover
                $button.FlatAppearance.MouseDownBackColor = $theme.DangerDown
                $focusBorder = $theme.DangerText
                $restBorder = $theme.DangerBorder
            }
            else {
                $button.Font = $fonts.Body
                $button.BackColor = $theme.ButtonBg
                $button.ForeColor = $theme.TextPrimary
                $button.FlatAppearance.BorderSize = 1
                $button.FlatAppearance.BorderColor = $theme.ButtonBorder
                $button.FlatAppearance.MouseOverBackColor = $theme.ButtonHover
                $button.FlatAppearance.MouseDownBackColor = $theme.ButtonDown
                $focusBorder = $theme.Accent
                $restBorder = $theme.ButtonBorder
            }

            $btnMinH = [Math]::Max(34, [int][Math]::Ceiling($button.Font.Height + 16))
            $button.MinimumSize = New-Object System.Drawing.Size($minWidth, $btnMinH)

            $button.Add_GotFocus(({
                param($sender, $eventArgs)
                $sender.FlatAppearance.BorderColor = $focusBorder
                $sender.FlatAppearance.BorderSize = 2
            }).GetNewClosure())
            $button.Add_LostFocus(({
                param($sender, $eventArgs)
                $sender.FlatAppearance.BorderColor = $restBorder
                $sender.FlatAppearance.BorderSize = 1
            }).GetNewClosure())
            $button
        }

        # ---- 外層版面：可捲動內容 + 固定底部操作列 ----
        $panel = New-Object System.Windows.Forms.TableLayoutPanel
        $panel.Dock = "Fill"
        $panel.ColumnCount = 1
        $panel.RowCount = 2
        $panel.BackColor = $theme.ContentBg
        $panel.Margin = New-Object System.Windows.Forms.Padding(0)
        $panel.Padding = New-Object System.Windows.Forms.Padding(0)
        [void]$panel.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100)))
        [void]$panel.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("Percent", 100)))
        [void]$panel.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("Absolute", 52)))

        if ($ownedFonts.Count -gt 0) {
            $panel.Add_Disposed(({
                foreach ($f in $ownedFonts) {
                    try { $f.Dispose() } catch { }
                }
            }).GetNewClosure())
        }

        $scrollHost = New-Object System.Windows.Forms.Panel
        $scrollHost.Dock = "Fill"
        $scrollHost.AutoScroll = $true
        $scrollHost.BackColor = $theme.ContentBg
        $scrollHost.Margin = New-Object System.Windows.Forms.Padding(0)
        $scrollHost.Padding = New-Object System.Windows.Forms.Padding(0, 0, 4, 8)

        $contentStack = New-Object System.Windows.Forms.TableLayoutPanel
        $contentStack.Dock = "None"
        $contentStack.Location = New-Object System.Drawing.Point(0, 0)
        $contentStack.AutoSize = $true
        $contentStack.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
        $contentStack.ColumnCount = 1
        $contentStack.RowCount = 4
        $contentStack.BackColor = $theme.ContentBg
        $contentStack.Margin = New-Object System.Windows.Forms.Padding(0)
        $contentStack.Padding = New-Object System.Windows.Forms.Padding(0)
        [void]$contentStack.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100)))
        [void]$contentStack.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))
        [void]$contentStack.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))
        [void]$contentStack.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))
        [void]$contentStack.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))
        $scrollHost.Controls.Add($contentStack)

        # ---- 1. 精簡運作狀態摘要卡（次要層次，一眼掌握健康度） ----
        $summaryCard = New-Object System.Windows.Forms.TableLayoutPanel
        $summaryCard.Dock = "Fill"
        $summaryCard.AutoSize = $true
        $summaryCard.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
        $summaryCard.ColumnCount = 4
        $summaryCard.RowCount = 1
        $summaryCard.BackColor = $theme.CardBg
        $summaryCard.Padding = New-Object System.Windows.Forms.Padding(16, 12, 16, 12)
        $summaryCard.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 14)
        for ($col = 0; $col -lt 4; $col++) {
            [void]$summaryCard.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 25)))
        }
        [void]$summaryCard.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))
        & $applyCardBorder $summaryCard

        $metricCells = New-Object System.Collections.Generic.List[System.Windows.Forms.Control]
        $metricLabels = New-Object System.Collections.Generic.List[System.Windows.Forms.Label]
        $newMetricCell = {
            param([string]$labelText, [int]$colIdx)
            $cell = New-Object System.Windows.Forms.TableLayoutPanel
            $cell.Dock = "Fill"
            $cell.AutoSize = $true
            $cell.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
            $cell.ColumnCount = 1
            $cell.RowCount = 2
            $cell.Margin = New-Object System.Windows.Forms.Padding(0, 2, 8, 2)
            $cell.Padding = New-Object System.Windows.Forms.Padding(0)
            [void]$cell.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100)))
            [void]$cell.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))
            [void]$cell.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))

            $cap = New-Object System.Windows.Forms.Label
            $cap.Text = $labelText
            $cap.Font = $fonts.Caption
            $cap.ForeColor = $theme.TextMuted
            $cap.AutoSize = $true
            $cap.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 2)

            $val = New-Object System.Windows.Forms.Label
            $val.Text = "檢查中…"
            $val.Font = $fonts.MetricValue
            $val.ForeColor = $theme.TextPrimary
            $val.AutoSize = $true
            $val.Margin = New-Object System.Windows.Forms.Padding(0)

            $cell.Controls.Add($cap, 0, 0)
            $cell.Controls.Add($val, 0, 1)
            $summaryCard.Controls.Add($cell, $colIdx, 0)
            $metricCells.Add($cell)
            $metricLabels.Add($cap)
            $metricLabels.Add($val)
            return $val
        }

        $metricLauncher = & $newMetricCell "PIMELauncher" 0
        $metricPython   = & $newMetricCell "Python 伺服器" 1
        $metricModule   = & $newMetricCell "輸入法模組" 2
        $metricModel    = & $newMetricCell "雙詞語言模型" 3

        # ---- 2. 常用設定主卡（首頁視覺焦點） ----
        $settingsCard = New-Object System.Windows.Forms.TableLayoutPanel
        $settingsCard.Dock = "Fill"
        $settingsCard.AutoSize = $true
        $settingsCard.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
        $settingsCard.ColumnCount = 1
        $settingsCard.RowCount = 6
        $settingsCard.BackColor = $theme.CardBg
        $settingsCard.Padding = New-Object System.Windows.Forms.Padding(20, 16, 20, 14)
        $settingsCard.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 14)
        [void]$settingsCard.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100)))
        for ($rowIdx = 0; $rowIdx -lt 6; $rowIdx++) {
            [void]$settingsCard.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))
        }
        & $applyCardBorder $settingsCard

        $settingsHeader = New-Object System.Windows.Forms.TableLayoutPanel
        $settingsHeader.Dock = "Fill"
        $settingsHeader.AutoSize = $true
        $settingsHeader.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
        $settingsHeader.ColumnCount = 2
        $settingsHeader.RowCount = 1
        $settingsHeader.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 10)
        $settingsHeader.Padding = New-Object System.Windows.Forms.Padding(0)
        [void]$settingsHeader.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100)))
        [void]$settingsHeader.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("AutoSize")))
        [void]$settingsHeader.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))

        $settingsTitle = New-Object System.Windows.Forms.Label
        $settingsTitle.Text = "常用設定"
        $settingsTitle.Font = $fonts.Section
        $settingsTitle.ForeColor = $theme.TextPrimary
        $settingsTitle.AutoSize = $true
        $settingsTitle.Margin = New-Object System.Windows.Forms.Padding(0)

        $settingsHint = New-Object System.Windows.Forms.Label
        $settingsHint.Text = "調整後請點「套用並重啟 PIME」生效"
        $settingsHint.Font = $fonts.Caption
        $settingsHint.ForeColor = $theme.TextMuted
        $settingsHint.AutoSize = $true
        $settingsHint.Anchor = "Right"
        $settingsHint.Margin = New-Object System.Windows.Forms.Padding(12, 2, 0, 0)

        $settingsHeader.Controls.Add($settingsTitle, 0, 0)
        $settingsHeader.Controls.Add($settingsHint, 1, 0)
        $settingsCard.Controls.Add($settingsHeader, 0, 0)

        $checkControls = New-Object System.Collections.Generic.List[System.Windows.Forms.CheckBox]
        $descLabels = New-Object System.Collections.Generic.List[System.Windows.Forms.Label]
        $settingBlocks = New-Object System.Collections.Generic.List[System.Windows.Forms.TableLayoutPanel]
        $newSettingRow = {
            param([string]$checkText, [string]$descText, [int]$rowIdx, [int]$tabIdx, [bool]$addDivider)
            $block = New-Object System.Windows.Forms.TableLayoutPanel
            $block.Dock = "Fill"
            $block.AutoSize = $true
            $block.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
            $block.ColumnCount = 1
            $block.RowCount = 2
            $block.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 0)
            $block.Padding = New-Object System.Windows.Forms.Padding(0, 6, 0, $(if ($addDivider) { 10 } else { 6 }))
            [void]$block.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100)))
            [void]$block.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))
            [void]$block.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))

            $cb = New-Object System.Windows.Forms.CheckBox
            $cb.Text = $checkText
            $cb.Font = $fonts.BodyBold
            $cb.ForeColor = $theme.TextPrimary
            $cb.AutoSize = $true
            $cb.UseMnemonic = $false
            $cb.TabStop = $true
            $cb.TabIndex = $tabIdx
            $cb.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 2)
            $checkControls.Add($cb)

            $desc = New-Object System.Windows.Forms.Label
            $desc.Text = $descText
            $desc.Font = $fonts.Caption
            $desc.ForeColor = $theme.TextSecondary
            $desc.AutoSize = $true
            $desc.Margin = New-Object System.Windows.Forms.Padding(20, 0, 0, 2)
            $descLabels.Add($desc)

            $block.Controls.Add($cb, 0, 0)
            $block.Controls.Add($desc, 0, 1)
            if ($addDivider) {
                # 以自繪底線取代子 Panel，避免 WinForms 在 DPI 縮放時記住舊寬度導致卡片無限膨脹。
                $dividerColor = $theme.GridLine
                $block.Add_Paint(({
                    param($sender, $eventArgs)
                    $pen = New-Object System.Drawing.Pen($dividerColor, 1)
                    try {
                        $y = $sender.Height - 1
                        $eventArgs.Graphics.DrawLine($pen, 0, $y, $sender.Width, $y)
                    }
                    finally { $pen.Dispose() }
                }).GetNewClosure())
            }

            $settingBlocks.Add($block)
            $settingsCard.Controls.Add($block, 0, $rowIdx)
            return $cb
        }

        # 行程外候選視窗：預設關閉（僅偏好檔明確為布林 true 時啟用）
        $toggle = & $newSettingRow `
            "啟用行程外候選視窗（日式直向候選框）" `
            "預設關閉；僅在 candidate-ui.json 明確設為布林值 true 時啟用。關閉時使用內建候選窗。" `
            1 1 $true

        # 自動完成：打過的句子打到一半時提示後半段，按 Tab 接上。預設開啟。
        $autocompleteToggle = & $newSettingRow `
            "自動完成（Tab 接續）" `
            "打過的句子打到一半時提示後半段，按 Tab 接上；不按 Tab 不會改動文字。預設開啟。" `
            2 2 $true

        # 自動檢查更新：改由 Windows 工作排程處理；設定沿用 update-check.json，預設開啟。
        $updateCheckToggle = & $newSettingRow `
            "開機登入後及每天中午自動檢查更新" `
            "由 Windows 工作排程於開機登入後與每天中午檢查新版本；設定沿用 update-check.json，預設開啟。" `
            3 3 $true

        # 讀音相近就替你改字（ㄓ／ㄗ、ㄔ／ㄘ、ㄕ／ㄙ、ㄣ／ㄥ）。預設關閉。
        $phoneticToggle = & $newSettingRow `
            "讀音相近時自動改字（ㄓㄗ、ㄔㄘ、ㄕㄙ、ㄣㄥ）" `
            "預設關閉，避免誤改本來打對的字。一般錯別字修正仍獨立運作。" `
            4 4 $false

        $note = New-Object System.Windows.Forms.Label
        $note.AutoSize = $true
        $note.Font = $fonts.Caption
        $note.ForeColor = $theme.TextMuted
        $note.BackColor = $theme.SubtleBg
        $note.Padding = New-Object System.Windows.Forms.Padding(12, 8, 12, 8)
        $note.Margin = New-Object System.Windows.Forms.Padding(0, 8, 0, 2)
        $note.Text = "偏好在輸入法啟動時讀取一次（避免在按鍵事件中讀檔卡住輸入執行緒），因此變更設定後需要重啟 PIME 才會生效。"
        $settingsCard.Controls.Add($note, 0, 5)

        # ---- 2b. Windows 輸入法管理卡（立即生效，僅限目前使用者） ----
        $imeCard = New-Object System.Windows.Forms.TableLayoutPanel
        $imeCard.Dock = "Fill"
        $imeCard.AutoSize = $true
        $imeCard.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
        $imeCard.ColumnCount = 1
        $imeCard.RowCount = 4
        $imeCard.BackColor = $theme.CardBg
        $imeCard.Padding = New-Object System.Windows.Forms.Padding(20, 14, 20, 14)
        $imeCard.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 14)
        [void]$imeCard.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100)))
        for ($imeRowIdx = 0; $imeRowIdx -lt 4; $imeRowIdx++) {
            [void]$imeCard.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))
        }
        & $applyCardBorder $imeCard

        $imeHeader = New-Object System.Windows.Forms.TableLayoutPanel
        $imeHeader.Dock = "Fill"
        $imeHeader.AutoSize = $true
        $imeHeader.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
        $imeHeader.ColumnCount = 2
        $imeHeader.RowCount = 1
        $imeHeader.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 8)
        $imeHeader.Padding = New-Object System.Windows.Forms.Padding(0)
        [void]$imeHeader.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100)))
        [void]$imeHeader.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("AutoSize")))
        [void]$imeHeader.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))

        $imeTitle = New-Object System.Windows.Forms.Label
        $imeTitle.Text = "Windows 輸入法"
        $imeTitle.Font = $fonts.Section
        $imeTitle.ForeColor = $theme.TextPrimary
        $imeTitle.AutoSize = $true
        $imeTitle.Margin = New-Object System.Windows.Forms.Padding(0)

        $imeHeaderHint = New-Object System.Windows.Forms.Label
        $imeHeaderHint.Text = "立即生效，僅限目前使用者（僅調整極速注音為預設）"
        $imeHeaderHint.Font = $fonts.Caption
        $imeHeaderHint.ForeColor = $theme.TextMuted
        $imeHeaderHint.AutoSize = $true
        $imeHeaderHint.Anchor = "Right"
        $imeHeaderHint.Margin = New-Object System.Windows.Forms.Padding(12, 2, 0, 0)

        $imeHeader.Controls.Add($imeTitle, 0, 0)
        $imeHeader.Controls.Add($imeHeaderHint, 1, 0)
        $imeCard.Controls.Add($imeHeader, 0, 0)

        $imeSummaryRow = New-Object System.Windows.Forms.TableLayoutPanel
        $imeSummaryRow.Dock = "Fill"
        $imeSummaryRow.AutoSize = $true
        $imeSummaryRow.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
        $imeSummaryRow.ColumnCount = 1
        $imeSummaryRow.RowCount = 1
        $imeSummaryRow.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 10)
        $imeSummaryRow.Padding = New-Object System.Windows.Forms.Padding(0)
        [void]$imeSummaryRow.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100)))
        [void]$imeSummaryRow.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))

        $imeDefaultCell = New-Object System.Windows.Forms.FlowLayoutPanel
        $imeDefaultCell.Dock = "Fill"
        $imeDefaultCell.AutoSize = $true
        $imeDefaultCell.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
        $imeDefaultCell.WrapContents = $true
        $imeDefaultCell.Margin = New-Object System.Windows.Forms.Padding(0)
        $imeDefaultCell.Padding = New-Object System.Windows.Forms.Padding(0)
        $imeDefaultCaption = New-Object System.Windows.Forms.Label
        $imeDefaultCaption.Text = "預設輸入法："
        $imeDefaultCaption.Font = $fonts.Body
        $imeDefaultCaption.ForeColor = $theme.TextSecondary
        $imeDefaultCaption.AutoSize = $true
        $imeDefaultCaption.Margin = New-Object System.Windows.Forms.Padding(0, 2, 2, 2)
        $imeDefaultValue = New-Object System.Windows.Forms.Label
        $imeDefaultValue.Text = "檢查中…"
        $imeDefaultValue.Font = $fonts.BodyBold
        $imeDefaultValue.ForeColor = $theme.TextPrimary
        $imeDefaultValue.AutoSize = $true
        $imeDefaultValue.Margin = New-Object System.Windows.Forms.Padding(0, 2, 0, 2)
        [void]$imeDefaultCell.Controls.Add($imeDefaultCaption)
        [void]$imeDefaultCell.Controls.Add($imeDefaultValue)

        $imeSummaryRow.Controls.Add($imeDefaultCell, 0, 0)
        $imeCard.Controls.Add($imeSummaryRow, 0, 1)

        $imeButtonsRow = New-Object System.Windows.Forms.FlowLayoutPanel
        $imeButtonsRow.Dock = "Fill"
        $imeButtonsRow.AutoSize = $true
        $imeButtonsRow.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
        $imeButtonsRow.WrapContents = $true
        $imeButtonsRow.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 6)
        $imeButtonsRow.Padding = New-Object System.Windows.Forms.Padding(0)

        $setDefaultImeButton = & $styleButton "設為預設" "primary" 112 7

        [void]$imeButtonsRow.Controls.Add($setDefaultImeButton)
        $imeCard.Controls.Add($imeButtonsRow, 0, 2)

        $imeNote = New-Object System.Windows.Forms.Label
        $imeNote.AutoSize = $true
        $imeNote.Font = $fonts.Caption
        $imeNote.ForeColor = $theme.TextMuted
        $imeNote.BackColor = $theme.SubtleBg
        $imeNote.Padding = New-Object System.Windows.Forms.Padding(12, 8, 12, 8)
        $imeNote.Margin = New-Object System.Windows.Forms.Padding(0, 2, 0, 2)
        $imeNote.Text = "正在檢查目前使用者的 Windows 輸入法設定…"
        $imeCard.Controls.Add($imeNote, 0, 3)

        # ---- 3. 診斷細節卡（次要資訊，預設收合，需要排錯時展開） ----
        $diagCard = New-Object System.Windows.Forms.TableLayoutPanel
        $diagCard.Dock = "Fill"
        $diagCard.AutoSize = $true
        $diagCard.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
        $diagCard.ColumnCount = 1
        $diagCard.RowCount = 2
        $diagCard.BackColor = $theme.CardBg
        $diagCard.Padding = New-Object System.Windows.Forms.Padding(20, 12, 20, 12)
        $diagCard.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 4)
        [void]$diagCard.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100)))
        [void]$diagCard.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))
        [void]$diagCard.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("Absolute", 0)))
        & $applyCardBorder $diagCard

        $diagHeader = New-Object System.Windows.Forms.TableLayoutPanel
        $diagHeader.Dock = "Fill"
        $diagHeader.AutoSize = $true
        $diagHeader.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
        $diagHeader.ColumnCount = 3
        $diagHeader.RowCount = 1
        $diagHeader.Margin = New-Object System.Windows.Forms.Padding(0)
        $diagHeader.Padding = New-Object System.Windows.Forms.Padding(0)
        [void]$diagHeader.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("AutoSize")))
        [void]$diagHeader.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100)))
        [void]$diagHeader.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("AutoSize")))
        [void]$diagHeader.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))

        $diagTitle = New-Object System.Windows.Forms.Label
        $diagTitle.Text = "診斷細節"
        $diagTitle.Font = $fonts.Section
        $diagTitle.ForeColor = $theme.TextPrimary
        $diagTitle.AutoSize = $true
        $diagTitle.Anchor = "Left"
        $diagTitle.Margin = New-Object System.Windows.Forms.Padding(0, 0, 10, 0)

        $diagHint = New-Object System.Windows.Forms.Label
        $diagHint.Text = "行程 PID、安裝路徑、偏好來源與語言模型中繼資料"
        $diagHint.Font = $fonts.Caption
        $diagHint.ForeColor = $theme.TextMuted
        $diagHint.AutoSize = $true
        $diagHint.Anchor = "Left"
        $diagHint.Margin = New-Object System.Windows.Forms.Padding(0, 1, 8, 0)

        $toggleDiagButton = & $styleButton "展開細節" "secondary" 96 5
        $toggleDiagButton.Margin = New-Object System.Windows.Forms.Padding(0)
        $toggleDiagButton.Anchor = "Right"

        $diagHeader.Controls.Add($diagTitle, 0, 0)
        $diagHeader.Controls.Add($diagHint, 1, 0)
        $diagHeader.Controls.Add($toggleDiagButton, 2, 0)
        $diagCard.Controls.Add($diagHeader, 0, 0)

        $diagBody = New-Object System.Windows.Forms.Panel
        $diagBody.Dock = "Fill"
        $diagBody.Height = 310
        $diagBody.Visible = $false
        $diagBody.Margin = New-Object System.Windows.Forms.Padding(0, 12, 0, 4)
        $diagBody.Padding = New-Object System.Windows.Forms.Padding(0)

        $grid = New-Object System.Windows.Forms.DataGridView
        $grid.Dock = "Fill"
        $grid.ReadOnly = $true
        $grid.AllowUserToAddRows = $false
        $grid.AllowUserToDeleteRows = $false
        $grid.AllowUserToResizeRows = $false
        $grid.RowHeadersVisible = $false
        $grid.SelectionMode = "FullRowSelect"
        $grid.MultiSelect = $false
        $grid.AutoSizeColumnsMode = "Fill"
        $grid.BackgroundColor = $theme.CardBg
        $grid.BorderStyle = [System.Windows.Forms.BorderStyle]::None
        $grid.CellBorderStyle = [System.Windows.Forms.DataGridViewCellBorderStyle]::SingleHorizontal
        $grid.GridColor = $theme.GridLine
        $grid.EnableHeadersVisualStyles = $false
        $grid.ColumnHeadersBorderStyle = [System.Windows.Forms.DataGridViewHeaderBorderStyle]::None
        $grid.ColumnHeadersHeightSizeMode = [System.Windows.Forms.DataGridViewColumnHeadersHeightSizeMode]::DisableResizing
        $grid.ColumnHeadersHeight = 32
        $grid.ColumnHeadersDefaultCellStyle.BackColor = $theme.SubtleBg
        $grid.ColumnHeadersDefaultCellStyle.ForeColor = $theme.TextPrimary
        $grid.ColumnHeadersDefaultCellStyle.Font = $fonts.BodyBold
        $grid.ColumnHeadersDefaultCellStyle.Padding = New-Object System.Windows.Forms.Padding(6, 0, 6, 0)
        $grid.DefaultCellStyle.BackColor = $theme.CardBg
        $grid.DefaultCellStyle.ForeColor = $theme.TextPrimary
        $grid.DefaultCellStyle.SelectionBackColor = $theme.GridSelectBg
        $grid.DefaultCellStyle.SelectionForeColor = $theme.TextPrimary
        $grid.DefaultCellStyle.Padding = New-Object System.Windows.Forms.Padding(6, 0, 6, 0)
        $grid.AlternatingRowsDefaultCellStyle.BackColor = $theme.ContentBg
        $grid.RowTemplate.Height = 28
        $grid.Font = $fonts.Body
        $grid.TabStop = $true
        $grid.TabIndex = 6
        [void]$grid.Columns.Add("item", "項目")
        [void]$grid.Columns.Add("state", "狀態")
        [void]$grid.Columns.Add("detail", "依據")
        $grid.Columns["item"].FillWeight = 26
        $grid.Columns["state"].FillWeight = 16
        $grid.Columns["detail"].FillWeight = 58
        $diagBody.Controls.Add($grid)
        $diagCard.Controls.Add($diagBody, 0, 1)

        $statusLayoutState = @{
            Updating    = $false
            SummaryCols = 4
            Sync        = $null
        }

        $contentStack.Controls.Add($summaryCard, 0, 0)
        $contentStack.Controls.Add($settingsCard, 0, 1)
        $contentStack.Controls.Add($imeCard, 0, 2)
        $contentStack.Controls.Add($diagCard, 0, 3)

        # ---- 底部固定操作列（統一按鈕高度、間距與動態列高，不裁切任何按鈕） ----
        $actionBar = New-Object System.Windows.Forms.Panel
        $actionBar.Dock = "Fill"
        $actionBar.BackColor = $theme.ContentBg
        $actionBar.Padding = New-Object System.Windows.Forms.Padding(0, 10, 0, 2)
        $actionBar.Margin = New-Object System.Windows.Forms.Padding(0)
        $actionBar.Add_Paint(({
            param($sender, $eventArgs)
            $pen = New-Object System.Drawing.Pen($theme.Border, 1)
            try {
                $eventArgs.Graphics.DrawLine($pen, 0, 0, $sender.Width, 0)
            }
            finally { $pen.Dispose() }
        }).GetNewClosure())

        $buttons = New-Object System.Windows.Forms.FlowLayoutPanel
        $buttons.Dock = "Fill"
        $buttons.WrapContents = $true
        $buttons.BackColor = $theme.ContentBg
        $buttons.Margin = New-Object System.Windows.Forms.Padding(0)
        $buttons.Padding = New-Object System.Windows.Forms.Padding(0, 2, 0, 0)

        $applyButton            = & $styleButton "套用並重啟 PIME" "primary"   152 10
        $refreshButton          = & $styleButton "重新整理"        "secondary"  96 11
        $healthButton           = & $styleButton "健康檢查"        "secondary"  96 12
        $checkUpdateButton      = & $styleButton "檢查更新"        "secondary"  96 13
        $folderButton           = & $styleButton "開啟資料夾"      "secondary" 108 14
        $logsFolderButton       = & $styleButton "開啟日誌資料夾"  "secondary" 132 15
        $clearCompletionsButton = & $styleButton "清除自動完成紀錄" "danger"   148 16

        [void]$buttons.Controls.Add($applyButton)
        [void]$buttons.Controls.Add($refreshButton)
        [void]$buttons.Controls.Add($healthButton)
        [void]$buttons.Controls.Add($checkUpdateButton)
        [void]$buttons.Controls.Add($folderButton)
        [void]$buttons.Controls.Add($logsFolderButton)
        [void]$buttons.Controls.Add($clearCompletionsButton)
        $actionBar.Controls.Add($buttons)

        # 視窗縮放、DPI 變更與展開／收合診斷細節時同步所有寬度、換行與動態高度
        $syncStatusLayout = {
            if ($statusLayoutState.Updating) { return }
            $statusLayoutState.Updating = $true
            try {
                # 1. 內容堆疊寬度緊貼 scrollHost 可用區域（同時鎖定 MinimumSize/MaximumSize，寬窗鋪滿、窄窗與縮放不溢出）
                $scrollClientW = $scrollHost.ClientSize.Width
                if ($scrollClientW -le 0) { $scrollClientW = $panel.ClientSize.Width }
                $avail = $scrollClientW - $scrollHost.Padding.Horizontal - 2
                if ($avail -lt 260) { $avail = 260 }
                if ($contentStack.MinimumSize.Width -ne $avail -or $contentStack.MinimumSize.Height -ne 0) {
                    $contentStack.MinimumSize = New-Object System.Drawing.Size($avail, 0)
                }
                if ($contentStack.MaximumSize.Width -ne $avail -or $contentStack.MaximumSize.Height -ne 0) {
                    $contentStack.MaximumSize = New-Object System.Drawing.Size($avail, 0)
                }
                if ($contentStack.Width -ne $avail) {
                    $contentStack.Width = $avail
                }

                # 2. 摘要卡在寬螢幕維持 4×1，窄窗或高 DPI 自動切換為 2×2，零截斷零重疊
                $summaryInnerW = $avail - $summaryCard.Padding.Horizontal - $summaryCard.Margin.Horizontal
                $minCellNeed = 80
                foreach ($cell in $metricCells) {
                    foreach ($lbl in $cell.Controls) {
                        if ($lbl -is [System.Windows.Forms.Label]) {
                            $mw = [System.Windows.Forms.TextRenderer]::MeasureText($lbl.Text, $lbl.Font).Width + $cell.Margin.Horizontal + 8
                            if ($mw -gt $minCellNeed) { $minCellNeed = $mw }
                        }
                    }
                }
                $wantCols = if ($summaryInnerW -ge ($minCellNeed * 4)) { 4 } else { 2 }
                if ($statusLayoutState.SummaryCols -ne $wantCols) {
                    $summaryCard.SuspendLayout()
                    try {
                        $summaryCard.ColumnStyles.Clear()
                        $summaryCard.RowStyles.Clear()
                        $summaryCard.ColumnCount = $wantCols
                        $summaryCard.RowCount = if ($wantCols -eq 4) { 1 } else { 2 }
                        $pct = [float](100.0 / $wantCols)
                        for ($ci = 0; $ci -lt $wantCols; $ci++) {
                            [void]$summaryCard.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", $pct)))
                        }
                        for ($ri = 0; $ri -lt $summaryCard.RowCount; $ri++) {
                            [void]$summaryCard.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))
                        }
                        for ($mi = 0; $mi -lt $metricCells.Count; $mi++) {
                            $cIdx = $mi % $wantCols
                            $rIdx = [int][Math]::Floor($mi / $wantCols)
                            $summaryCard.SetCellPosition($metricCells[$mi], (New-Object System.Windows.Forms.TableLayoutPanelCellPosition($cIdx, $rIdx)))
                        }
                        $statusLayoutState.SummaryCols = $wantCols
                    }
                    finally {
                        $summaryCard.ResumeLayout($false)
                    }
                }

                # 3. 常用設定卡：標題提示、核取方塊、說明文字與提示條全數以實際容器內距計算
                $settingsInnerW = $avail - $settingsCard.Padding.Horizontal - $settingsCard.Margin.Horizontal
                if ($settingsInnerW -lt 200) { $settingsInnerW = 200 }

                $settingsTitleW = [System.Windows.Forms.TextRenderer]::MeasureText($settingsTitle.Text, $settingsTitle.Font).Width + $settingsTitle.Margin.Horizontal
                $settingsHintAvail = $settingsInnerW - $settingsTitleW - $settingsHint.Margin.Horizontal - 8
                if ($settingsHintAvail -lt 100) { $settingsHintAvail = 100 }
                $settingsHint.MaximumSize = New-Object System.Drawing.Size($settingsHintAvail, 0)

                foreach ($cb in $checkControls) {
                    $cbMax = $settingsInnerW - $cb.Margin.Horizontal - 4
                    if ($cbMax -lt 160) { $cbMax = 160 }
                    $cb.MaximumSize = New-Object System.Drawing.Size($cbMax, 0)
                }
                foreach ($lbl in $descLabels) {
                    $lblMax = $settingsInnerW - $lbl.Margin.Horizontal - 4
                    if ($lblMax -lt 140) { $lblMax = 140 }
                    $lbl.MaximumSize = New-Object System.Drawing.Size($lblMax, 0)
                }
                $noteMax = $settingsInnerW - $note.Margin.Horizontal - 2
                if ($noteMax -lt 160) { $noteMax = 160 }
                $note.MaximumSize = New-Object System.Drawing.Size($noteMax, 0)

                # 3b. Windows 輸入法卡：標題提示與說明文字跟隨卡片內距換行，零截斷
                $imeInnerW = $avail - $imeCard.Padding.Horizontal - $imeCard.Margin.Horizontal
                if ($imeInnerW -lt 200) { $imeInnerW = 200 }
                $imeTitleW = [System.Windows.Forms.TextRenderer]::MeasureText($imeTitle.Text, $imeTitle.Font).Width + $imeTitle.Margin.Horizontal
                $imeHintAvail = $imeInnerW - $imeTitleW - $imeHeaderHint.Margin.Horizontal - 8
                if ($imeHintAvail -lt 100) { $imeHintAvail = 100 }
                $imeHeaderHint.MaximumSize = New-Object System.Drawing.Size($imeHintAvail, 0)
                $imeNoteMax = $imeInnerW - $imeNote.Margin.Horizontal - 2
                if ($imeNoteMax -lt 160) { $imeNoteMax = 160 }
                $imeNote.MaximumSize = New-Object System.Drawing.Size($imeNoteMax, 0)

                # 4. 診斷細節卡：確保展開按鈕永遠完整留在卡片內，資料表格隨字高保持可讀
                $diagInnerW = $avail - $diagCard.Padding.Horizontal - $diagCard.Margin.Horizontal
                if ($diagInnerW -lt 200) { $diagInnerW = 200 }
                $diagTitleW = [System.Windows.Forms.TextRenderer]::MeasureText($diagTitle.Text, $diagTitle.Font).Width + $diagTitle.Margin.Horizontal
                $toggleBtnW = [Math]::Max($toggleDiagButton.Width, $toggleDiagButton.PreferredSize.Width) + $toggleDiagButton.Margin.Horizontal
                $diagHintAvail = $diagInnerW - $diagTitleW - $toggleBtnW - $diagHint.Margin.Horizontal - 12
                if ($diagHintAvail -lt 80) { $diagHintAvail = 80 }
                $diagHint.MaximumSize = New-Object System.Drawing.Size($diagHintAvail, 0)

                $minHeaderH = [Math]::Max(32, [int][Math]::Ceiling($grid.Font.Height + 14))
                if ($grid.ColumnHeadersHeight -lt $minHeaderH) {
                    $grid.ColumnHeadersHeight = $minHeaderH
                }
                $minRowH = [Math]::Max(28, [int][Math]::Ceiling($grid.Font.Height + 10))
                if ($grid.RowTemplate.Height -lt $minRowH) {
                    $grid.RowTemplate.Height = $minRowH
                }
                $wantDiagH = 0
                if ($diagBody.Visible) {
                    $diagInnerH = [Math]::Max(310, [int][Math]::Ceiling($grid.ColumnHeadersHeight + ($grid.RowTemplate.Height * 9.5)))
                    $wantDiagH = $diagInnerH + $diagBody.Margin.Vertical
                }
                if ($diagCard.RowStyles.Count -gt 1) {
                    $diagRs = $diagCard.RowStyles[1]
                    if ($diagRs.SizeType -ne [System.Windows.Forms.SizeType]::Absolute -or [Math]::Abs($diagRs.Height - $wantDiagH) -gt 1) {
                        $diagRs.SizeType = [System.Windows.Forms.SizeType]::Absolute
                        $diagRs.Height = [float]$wantDiagH
                    }
                }

                # 5. 底部操作列：依實際寬度計算按鈕換行列數，動態設定列高，零裁切
                $barW = if ($actionBar.ClientSize.Width -gt 0) { $actionBar.ClientSize.Width } else { $panel.ClientSize.Width }
                $flowInnerW = $barW - $actionBar.Padding.Horizontal - $buttons.Padding.Horizontal
                if ($flowInnerW -lt 120) { $flowInnerW = 120 }
                $fx = 0
                $fy = 0
                $fRowH = 0
                foreach ($bCtrl in $buttons.Controls) {
                    if (-not $bCtrl.Visible) { continue }
                    $bw = [Math]::Max($bCtrl.Width, $bCtrl.PreferredSize.Width) + $bCtrl.Margin.Horizontal
                    $bh = [Math]::Max($bCtrl.Height, $bCtrl.PreferredSize.Height) + $bCtrl.Margin.Vertical
                    if ($fx -gt 0 -and ($fx + $bw) -gt $flowInnerW) {
                        $fy += $fRowH
                        $fx = 0
                        $fRowH = 0
                    }
                    $fx += $bw
                    if ($bh -gt $fRowH) { $fRowH = $bh }
                }
                $buttonsNeedH = $fy + $fRowH + $buttons.Padding.Vertical
                $wantBarH = [Math]::Max(52, $buttonsNeedH + $actionBar.Padding.Vertical + 2)
                if ($panel.RowStyles.Count -gt 1) {
                    $barRs = $panel.RowStyles[1]
                    if ($barRs.SizeType -ne [System.Windows.Forms.SizeType]::Absolute -or [Math]::Abs($barRs.Height - $wantBarH) -gt 1) {
                        $barRs.SizeType = [System.Windows.Forms.SizeType]::Absolute
                        $barRs.Height = [float]$wantBarH
                    }
                }

                $summaryCard.PerformLayout()
                $settingsCard.PerformLayout()
                $imeCard.PerformLayout()
                $diagCard.PerformLayout()
                $contentStack.PerformLayout()
                $panel.PerformLayout()
            }
            finally {
                $statusLayoutState.Updating = $false
            }
        }.GetNewClosure()

        $statusLayoutState.Sync = $syncStatusLayout

        $toggleDiagButton.Add_Click(({
            $showNow = -not $diagBody.Visible
            $diagBody.Visible = $showNow
            $toggleDiagButton.Text = if ($showNow) { "收合細節" } else { "展開細節" }
            if ($statusLayoutState.Sync) {
                & $statusLayoutState.Sync
            }
            $scrollHost.PerformLayout()
            if ($statusLayoutState.Sync) {
                & $statusLayoutState.Sync
            }
        }).GetNewClosure())

        $scrollHost.Add_SizeChanged($syncStatusLayout)
        $panel.Add_SizeChanged($syncStatusLayout)
        $panel.Add_VisibleChanged($syncStatusLayout)

        # ---- 偏好讀取助手（必須寫成變數，供 GetNewClosure 捕捉） ----
        #   候選視窗    預設關閉（僅明確布林 true 啟用）
        #   讀音改字    預設關閉（phonetic_preference.py）
        #   自動完成    預設開啟（completion_store.py）
        #   自動更新    預設開啟（update-check.json，由 Windows 工作排程讀取）
        $getEnabled = {
            param([string]$path, [bool]$fallback)
            if ([string]::IsNullOrWhiteSpace($path)) { return $fallback }
            if (-not (Test-Path -LiteralPath $path)) { return $fallback }
            try {
                $value = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($null -ne $value.enabled) { return [bool]$value.enabled }
                return $fallback
            }
            catch { return $fallback }
        }

        $getStrictBoolEnabled = {
            param([string]$path)
            if ([string]::IsNullOrWhiteSpace($path)) { return @{ Enabled = $false; Detail = "偏好檔不存在（預設關閉）" } }
            if (-not (Test-Path -LiteralPath $path)) { return @{ Enabled = $false; Detail = "偏好檔不存在（預設關閉）" } }
            try {
                $value = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($null -eq $value) { return @{ Enabled = $false; Detail = "$path（內容為空，視為關閉）" } }
                $prop = $value.PSObject.Properties["enabled"]
                if ($null -eq $prop) { return @{ Enabled = $false; Detail = "$path（缺少 enabled 布林欄位，視為關閉）" } }
                if ($prop.Value -is [bool]) {
                    return @{ Enabled = ($prop.Value -eq $true); Detail = $path }
                }
                return @{ Enabled = $false; Detail = "$path（enabled 非布林值 true，視為關閉）" }
            }
            catch {
                return @{ Enabled = $false; Detail = "$path（JSON 無法解析，視為關閉）" }
            }
        }

        $addRow = {
            param($state, $item, $detail)
            $index = $grid.Rows.Add($item, $state, $detail)
            $colour = switch ($state) {
                "執行中"     { $theme.StatusOk }
                "存在"       { $theme.StatusOk }
                "啟用"       { $theme.StatusOk }
                "已設為預設" { $theme.StatusOk }
                "關閉"       { $theme.StatusWarn }
                "未啟動"     { $theme.StatusWarn }
                "尚未建立"   { $theme.StatusWarn }
                "預設未鎖定" { $theme.StatusWarn }
                "其他輸入法" { $theme.StatusWarn }
                "未載入"     { $theme.StatusWarn }
                default      { $theme.StatusError }
            }
            $grid.Rows[$index].Cells["state"].Style.ForeColor = $colour
        }.GetNewClosure()

        $setMetric = {
            param([System.Windows.Forms.Label]$label, [string]$text, [string]$level)
            $label.Text = $text
            $label.ForeColor = switch ($level) {
                "ok"    { $theme.StatusOk }
                "warn"  { $theme.StatusWarn }
                "error" { $theme.StatusError }
                default { $theme.TextSecondary }
            }
        }.GetNewClosure()

        $imeUiState = @{
            LastMessage = ""
            LastLevel   = ""
            LastState   = $null
        }

        $imeService = if ($null -ne $Context.PSObject.Properties["InputMethods"] -and $null -ne $Context.InputMethods) {
            $Context.InputMethods
        } else { $null }

        $notifyIme = {
            param([string]$message, [string]$title, [string]$level)
            if ($null -ne $imeService -and $null -ne $imeService.Notify) {
                & $imeService.Notify $message $title $level
                return
            }
            $icon = if ($level -eq "info") {
                [System.Windows.Forms.MessageBoxIcon]::Information
            }
            else {
                [System.Windows.Forms.MessageBoxIcon]::Warning
            }
            [System.Windows.Forms.MessageBox]::Show(
                $message,
                $title,
                [System.Windows.Forms.MessageBoxButtons]::OK,
                $icon
            ) | Out-Null
        }.GetNewClosure()

        $setImeButtonAppearance = {
            param([System.Windows.Forms.Button]$button, [string]$variant, [bool]$isEnabled)
            $button.Enabled = $isEnabled
            if (-not $isEnabled) {
                $button.BackColor = $theme.SubtleBg
                $button.ForeColor = $theme.TextMuted
                $button.FlatAppearance.BorderColor = $theme.Border
                $button.FlatAppearance.MouseOverBackColor = $theme.SubtleBg
                $button.FlatAppearance.MouseDownBackColor = $theme.SubtleBg
                $button.Cursor = [System.Windows.Forms.Cursors]::Default
                return
            }
            $button.Cursor = [System.Windows.Forms.Cursors]::Hand
            if ($variant -eq "primary") {
                $button.Font = $fonts.BodyBold
                $button.BackColor = $theme.Accent
                $button.ForeColor = $theme.AccentText
                $button.FlatAppearance.BorderColor = $theme.Accent
                $button.FlatAppearance.MouseOverBackColor = $theme.AccentHover
                $button.FlatAppearance.MouseDownBackColor = $theme.AccentDown
            }
            else {
                $button.Font = $fonts.Body
                $button.BackColor = $theme.ButtonBg
                $button.ForeColor = $theme.TextPrimary
                $button.FlatAppearance.BorderColor = $theme.ButtonBorder
                $button.FlatAppearance.MouseOverBackColor = $theme.ButtonHover
                $button.FlatAppearance.MouseDownBackColor = $theme.ButtonDown
            }
        }.GetNewClosure()

        $updateImeCard = {
            param($imState)
            $imeUiState.LastState = $imState
            if ($null -eq $imeService -or $null -eq $imState) {
                $imeDefaultValue.Text = "未載入"
                $imeDefaultValue.ForeColor = $theme.TextMuted
                $setDefaultImeButton.Text = "設為預設"
                & $setImeButtonAppearance $setDefaultImeButton "secondary" $false
                $imeNote.Text = "此環境未載入 Windows 輸入法管理元件。"
                $imeNote.ForeColor = $theme.TextMuted
                return
            }

            $defaultLevel = if (-not $imState.ReadOk -or -not $imState.FastRegistered) {
                "error"
            }
            elseif ($imState.IsFastDefault -and $imState.FastPresent) {
                "ok"
            }
            else {
                "warn"
            }
            $imeDefaultValue.Text = [string]$imState.DefaultSummary
            $imeDefaultValue.ForeColor = switch ($defaultLevel) {
                "ok"    { $theme.StatusOk }
                "warn"  { $theme.StatusWarn }
                default { $theme.StatusError }
            }

            $alreadyDefault = ($imState.ReadOk -and $imState.IsFastDefault -and $imState.FastPresent)
            $canSetDefault = ($imState.ReadOk -and $imState.FastRegistered -and -not $alreadyDefault)
            $setDefaultImeButton.Text = if ($alreadyDefault) { "已是預設" } else { "設為預設" }
            & $setImeButtonAppearance $setDefaultImeButton $(if ($canSetDefault) { "primary" } else { "secondary" }) $canSetDefault

            if (-not [string]::IsNullOrWhiteSpace($imeUiState.LastMessage)) {
                $imeNote.Text = [string]$imeUiState.LastMessage
                $imeNote.ForeColor = switch ($imeUiState.LastLevel) {
                    "ok"    { $theme.StatusOk }
                    "warn"  { $theme.StatusWarn }
                    "error" { $theme.StatusError }
                    default { $theme.TextSecondary }
                }
            }
            elseif (-not $imState.ReadOk) {
                $imeNote.Text = "無法讀取目前的 Windows 輸入法設定：$($imState.Error)"
                $imeNote.ForeColor = $theme.StatusError
            }
            elseif (-not $imState.FastRegistered) {
                $imeNote.Text = "系統尚未註冊極速注音輸入法，請先重新執行安裝程式。"
                $imeNote.ForeColor = $theme.StatusError
            }
            elseif ($alreadyDefault) {
                $imeNote.Text = "極速注音目前已設為 Windows 預設輸入法，其他語言與鍵盤均未更動。"
                $imeNote.ForeColor = $theme.TextSecondary
            }
            else {
                $imeNote.Text = "按下「設為預設」會僅將極速注音設為目前使用者的預設輸入法，並回讀驗證其他語言、順序與鍵盤未被更動。"
                $imeNote.ForeColor = $theme.TextMuted
            }
        }.GetNewClosure()

        $refresh = {
            $grid.Rows.Clear()

            # -ErrorAction Ignore 而不是 SilentlyContinue：避免把「未執行」堆進 $Error。
            $launcher = Get-Process -Name "PIMELauncher" -ErrorAction Ignore
            & $addRow $(if ($launcher) { "執行中" } else { "未執行" }) "PIMELauncher" `
                $(if ($launcher) { "PID $($launcher.Id -join ', ')" } else { "輸入法不會被載入，先重啟 PIME" })
            & $setMetric $metricLauncher $(if ($launcher) { "● 執行中" } else { "● 未執行" }) $(if ($launcher) { "ok" } else { "error" })

            # PIME 的 python 伺服器要等第一次打字才會起來，所以「未啟動」屬正常。
            $server = Get-Process -Name "python" -ErrorAction Ignore
            & $addRow $(if ($server) { "執行中" } else { "未啟動" }) "PIME python 伺服器" `
                $(if ($server) { "PID $($server.Id -join ', ')" } else { "第一次打字才會啟動，尚未打字屬正常" })
            & $setMetric $metricPython $(if ($server) { "● 執行中" } else { "● 待命中" }) $(if ($server) { "ok" } else { "warn" })

            $helper = @(Get-Process -Name "FastBopomofoCandidateUI" -ErrorAction Ignore | Where-Object {
                if (-not $Context.ModuleRoot) { return $true }
                try {
                    if (-not $_.Path) { return $false }
                    $expectedHelper = [IO.Path]::GetFullPath((Join-Path $Context.ModuleRoot (Join-Path "helper" "FastBopomofoCandidateUI.exe")))
                    [string]::Equals([IO.Path]::GetFullPath($_.Path), $expectedHelper, [StringComparison]::OrdinalIgnoreCase)
                }
                catch { $false }
            })
            & $addRow $(if ($helper.Count -gt 0) { "執行中" } else { "未執行" }) "候選視窗輔助程式" `
                $(if ($helper.Count -gt 0) { "PID $($helper.Id -join ', ')" } else { "候選視窗關閉或尚未打字時不會執行" })

            if ($Context.ModuleRoot) {
                $imeJson = Join-Path $Context.ModuleRoot "ime.json"
                $version = "讀不到版本"
                if (Test-Path -LiteralPath $imeJson) {
                    try {
                        $version = [string](Get-Content -LiteralPath $imeJson -Raw -Encoding UTF8 |
                            ConvertFrom-Json).version
                    }
                    catch { $version = "ime.json 無法解析" }
                }
                & $addRow "存在" "輸入法模組 $version" $Context.ModuleRoot
                $shortVer = if ($version -match '^\d') { "v$version" } else { "已安裝" }
                & $setMetric $metricModule "● $shortVer" "ok"
            }
            else {
                & $addRow "找不到" "輸入法模組" "PIME 底下沒有 fast_bopomofo，輸入法不會出現在切換清單"
                & $setMetric $metricModule "● 找不到" "error"
            }

            & $addRow $(if ($Context.PimeRoot) { "存在" } else { "找不到" }) "PIME 安裝位置" `
                $(if ($Context.PimeRoot) { $Context.PimeRoot } else { "登錄檔沒有有效的 Software\PIME" })

            $candidateState = & $getStrictBoolEnabled $Context.CandidateUi
            $enabled = [bool]$candidateState.Enabled
            & $addRow $(if ($enabled) { "啟用" } else { "關閉" }) "行程外候選視窗" ([string]$candidateState.Detail)
            $toggle.Checked = $enabled

            $phonetic = & $getEnabled $Context.PhoneticFix $false
            $phoneticSource = if (
                -not [string]::IsNullOrWhiteSpace($Context.PhoneticFix) -and
                (Test-Path -LiteralPath $Context.PhoneticFix)
            ) { $Context.PhoneticFix } else { "偏好檔不存在（預設關閉）" }
            & $addRow $(if ($phonetic) { "啟用" } else { "關閉" }) `
                "讀音相近時自動改字" $phoneticSource
            $phoneticToggle.Checked = $phonetic

            $autocomplete = & $getEnabled $Context.Autocomplete $true
            $autocompleteSource = if (
                -not [string]::IsNullOrWhiteSpace($Context.Autocomplete) -and
                (Test-Path -LiteralPath $Context.Autocomplete)
            ) { $Context.Autocomplete } else { "偏好檔不存在（預設開啟）" }
            & $addRow $(if ($autocomplete) { "啟用" } else { "關閉" }) `
                "自動完成（Tab）" $autocompleteSource
            $autocompleteToggle.Checked = $autocomplete

            $updateCheck = & $getEnabled $Context.UpdateCheck $true
            $updateCheckSource = if (
                -not [string]::IsNullOrWhiteSpace($Context.UpdateCheck) -and
                (Test-Path -LiteralPath $Context.UpdateCheck)
            ) { $Context.UpdateCheck } else { "偏好檔不存在（預設開啟）" }
            & $addRow $(if ($updateCheck) { "啟用" } else { "關閉" }) `
                "自動檢查新版本（排程）" $updateCheckSource
            $updateCheckToggle.Checked = $updateCheck

            if ($Context.ModuleRoot) {
                $modelData = Join-Path $Context.ModuleRoot (Join-Path "bopomofo_core" "data")
                $modelMeta = Join-Path $modelData "bigram_model.json"
                $modelFile = Join-Path $modelData "bigram_model.bin.gz"
                if ((Test-Path -LiteralPath $modelMeta) -and (Test-Path -LiteralPath $modelFile)) {
                    try {
                        $meta = Get-Content -LiteralPath $modelMeta -Raw -Encoding UTF8 | ConvertFrom-Json
                        $sizeMb = [math]::Round((Get-Item -LiteralPath $modelFile).Length / 1MB, 1)
                        $commit = [string]$meta.source_commit
                        if ($commit.Length -gt 8) { $commit = $commit.Substring(0, 8) }
                        & $addRow "存在" "雙詞語言模型（整句選字看前後文）" `
                            ("{0:N0} 組雙詞、{1} MB；libchewing-data {2}，{3}" -f `
                                $meta.bigrams, $sizeMb, $commit, $meta.license)
                        & $setMetric $metricModel "● 已就緒" "ok"
                    }
                    catch {
                        & $addRow "無法讀取" "雙詞語言模型" "bigram_model.json 無法解析；選字會退回只看詞頻"
                        & $setMetric $metricModel "● 無法讀取" "error"
                    }
                }
                else {
                    & $addRow "找不到" "雙詞語言模型" "模型檔不在，選字會退回只看詞頻。請重新安裝。"
                    & $setMetric $metricModel "● 找不到" "error"
                }
            }
            else {
                & $setMetric $metricModel "● 未載入" "muted"
            }

            $completionFile = Join-Path $Context.StateRoot "completions.json"
            $completionCount = 0
            if (Test-Path -LiteralPath $completionFile) {
                try {
                    $completionCount = @((Get-Content -LiteralPath $completionFile -Raw -Encoding UTF8 |
                        ConvertFrom-Json).entries.PSObject.Properties).Count
                }
                catch { $completionCount = 0 }
            }
            & $addRow $(if ($completionCount -gt 0) { "存在" } else { "尚未建立" }) `
                "自動完成紀錄" $(if ($completionCount -gt 0) { "$completionCount 段你送出過的文字（$completionFile）" } else { "還沒有記錄" })

            & $addRow $(if (Test-Path -LiteralPath $Context.StateRoot) { "存在" } else { "尚未建立" }) `
                "個人資料夾" $Context.StateRoot

            $imState = if ($null -ne $imeService -and $null -ne $imeService.GetState) {
                try {
                    & $imeService.GetState -Ops $imeService.Ops
                }
                catch {
                    [pscustomobject]@{
                        ReadOk              = $false
                        Error               = $_.Exception.Message
                        FastRegistered      = $false
                        FastPresent         = $false
                        IsFastDefault       = $false
                        EffectiveDefaultTip = ""
                        DefaultSummary      = "無法讀取"
                    }
                }
            } else { $null }
            & $updateImeCard $imState

            if ($null -ne $imState) {
                $defaultDetail = if (-not $imState.ReadOk) {
                    [string]$imState.Error
                }
                elseif (-not [string]::IsNullOrWhiteSpace($imState.EffectiveDefaultTip)) {
                    [string]$imState.EffectiveDefaultTip
                }
                else {
                    "尚未設定預設輸入法覆寫"
                }
                & $addRow ([string]$imState.DefaultSummary) "Windows 預設輸入法" $defaultDetail
            }
            else {
                & $addRow "未載入" "Windows 預設輸入法" "此環境未載入輸入法管理元件"
            }

            if ($statusLayoutState.Sync) {
                & $statusLayoutState.Sync
            }
        }.GetNewClosure()

        $applyButton.Add_Click({
            try {
                New-Item -ItemType Directory -Path $Context.StateRoot -Force | Out-Null
                # 明確寫入 true/false 兩種布林值，且一律使用 UTF-8 無 BOM。
                if (-not [string]::IsNullOrWhiteSpace($Context.CandidateUi)) {
                    $json = @{ enabled = [bool]$toggle.Checked; version = 1 } | ConvertTo-Json
                    [IO.File]::WriteAllText($Context.CandidateUi, $json,
                        (New-Object Text.UTF8Encoding($false)))
                }

                if (-not [string]::IsNullOrWhiteSpace($Context.PhoneticFix)) {
                    $phoneticJson = @{
                        enabled = [bool]$phoneticToggle.Checked; version = 1
                    } | ConvertTo-Json
                    [IO.File]::WriteAllText($Context.PhoneticFix, $phoneticJson,
                        (New-Object Text.UTF8Encoding($false)))
                }

                if (-not [string]::IsNullOrWhiteSpace($Context.Autocomplete)) {
                    $autocompleteJson = @{
                        enabled = [bool]$autocompleteToggle.Checked; version = 1
                    } | ConvertTo-Json
                    [IO.File]::WriteAllText($Context.Autocomplete, $autocompleteJson,
                        (New-Object Text.UTF8Encoding($false)))
                }

                if (-not [string]::IsNullOrWhiteSpace($Context.UpdateCheck)) {
                    $updateCheckJson = @{
                        enabled = [bool]$updateCheckToggle.Checked; version = 1
                    } | ConvertTo-Json
                    [IO.File]::WriteAllText($Context.UpdateCheck, $updateCheckJson,
                        (New-Object Text.UTF8Encoding($false)))
                }

                $result = & $Context.RestartPime $Context.LauncherPath
                & $refresh
                [System.Windows.Forms.MessageBox]::Show(
                    "設定已寫入。$($result.Message)", "極速注音",
                    [System.Windows.Forms.MessageBoxButtons]::OK,
                    $(if ($result.Success) { [System.Windows.Forms.MessageBoxIcon]::Information }
                      else { [System.Windows.Forms.MessageBoxIcon]::Warning })) | Out-Null
            }
            catch {
                [System.Windows.Forms.MessageBox]::Show(
                    ($_ | Out-String), "套用失敗",
                    [System.Windows.Forms.MessageBoxButtons]::OK,
                    [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            }
        }.GetNewClosure())

        $refreshButton.Add_Click(({
            $imeUiState.LastMessage = ""
            $imeUiState.LastLevel = ""
            & $refresh
        }).GetNewClosure())

        $setDefaultImeButton.Add_Click(({
            if ($null -eq $imeService -or $null -eq $imeService.SetDefault) {
                & $notifyIme "此環境未載入 Windows 輸入法管理元件。" "設為預設" "warning"
                return
            }
            try {
                $imResult = & $imeService.SetDefault -Ops $imeService.Ops
                $imeUiState.LastMessage = [string]$imResult.Message
                $imeUiState.LastLevel = if ($imResult.Success) { "ok" } else { "warn" }
                & $refresh
                & $notifyIme ([string]$imResult.Message) "設為預設" $(if ($imResult.Success) { "info" } else { "warning" })
            }
            catch {
                $errMsg = "設定預設輸入法失敗：$($_.Exception.Message)"
                $imeUiState.LastMessage = $errMsg
                $imeUiState.LastLevel = "error"
                & $refresh
                & $notifyIme $errMsg "設為預設失敗" "warning"
            }
        }).GetNewClosure())

        $healthButton.Add_Click({
            $checker = if ($Context.ModuleRoot) {
                Join-Path $Context.ModuleRoot (Join-Path "tools" "health_check.ps1")
            } else { $null }
            if (-not $checker -or -not (Test-Path -LiteralPath $checker)) {
                [System.Windows.Forms.MessageBox]::Show(
                    "找不到 health_check.ps1，請重新安裝。", "健康檢查",
                    [System.Windows.Forms.MessageBoxButtons]::OK,
                    [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                return
            }
            try {
                # 只檢查，不修。修復要動到 Program Files，得提權，由使用者明確決定。
                $output = (& $checker 2>&1 | Out-String)
                [System.Windows.Forms.MessageBox]::Show(
                    $output, "健康檢查",
                    [System.Windows.Forms.MessageBoxButtons]::OK,
                    $(if ($output -match "\[失敗\]") { [System.Windows.Forms.MessageBoxIcon]::Warning }
                      else { [System.Windows.Forms.MessageBoxIcon]::Information })) | Out-Null
            }
            catch {
                [System.Windows.Forms.MessageBox]::Show(
                    ($_ | Out-String), "健康檢查失敗",
                    [System.Windows.Forms.MessageBoxButtons]::OK,
                    [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            }
        }.GetNewClosure())

        $clearCompletionsButton.Add_Click({
            $target = Join-Path $Context.StateRoot "completions.json"
            if (-not (Test-Path -LiteralPath $target)) {
                [System.Windows.Forms.MessageBox]::Show(
                    "目前沒有自動完成紀錄。", "自動完成",
                    [System.Windows.Forms.MessageBoxButtons]::OK,
                    [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                return
            }
            $answer = [System.Windows.Forms.MessageBox]::Show(
                ("會清掉自動完成記得的所有句子，提示要重新累積（同一段後續累計三次才會再出現）。" +
                 "`r`n`r`n個人詞庫、選字習慣都不受影響。輸入法會重啟一次。要清除嗎？"),
                "清除自動完成紀錄",
                [System.Windows.Forms.MessageBoxButtons]::YesNo,
                [System.Windows.Forms.MessageBoxIcon]::Question)
            if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { return }
            # 要在 PIME 停下之後才刪：輸入法收工時會把記憶體裡的紀錄寫回檔案。
            $removeTarget = { Remove-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue }.GetNewClosure()
            $result = & $Context.RestartPime $Context.LauncherPath $removeTarget
            & $refresh
            [System.Windows.Forms.MessageBox]::Show(
                "已清除自動完成紀錄。$($result.Message)", "自動完成",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                $(if ($result.Success) { [System.Windows.Forms.MessageBoxIcon]::Information }
                  else { [System.Windows.Forms.MessageBoxIcon]::Warning })) | Out-Null
        }.GetNewClosure())

        $folderButton.Add_Click({
            New-Item -ItemType Directory -Path $Context.StateRoot -Force | Out-Null
            Start-Process -FilePath "explorer.exe" -ArgumentList "`"$($Context.StateRoot)`"" | Out-Null
        }.GetNewClosure())

        $logsFolderButton.Add_Click({
            $targetLogsDir = if (-not [string]::IsNullOrWhiteSpace($Context.LogsDir)) {
                $Context.LogsDir
            }
            else {
                Join-Path $Context.StateRoot "logs"
            }
            New-Item -ItemType Directory -Path $targetLogsDir -Force | Out-Null
            Start-Process -FilePath "explorer.exe" -ArgumentList "`"$targetLogsDir`"" | Out-Null
        }.GetNewClosure())

        $checkUpdateButton.Add_Click({
            if (-not $Context.CheckUpdate) {
                [System.Windows.Forms.MessageBox]::Show(
                    "此環境未載入更新檢查元件。", "檢查更新",
                    [System.Windows.Forms.MessageBoxButtons]::OK,
                    [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                return
            }
            $currentVersion = "0.0.0"
            if ($Context.ModuleRoot) {
                $imeJson = Join-Path $Context.ModuleRoot "ime.json"
                if (Test-Path -LiteralPath $imeJson) {
                    try {
                        $currentVersion = [string](Get-Content -LiteralPath $imeJson -Raw -Encoding UTF8 | ConvertFrom-Json).version
                    }
                    catch { }
                }
            }
            $updateResult = & $Context.CheckUpdate -CurrentVersion $currentVersion -StateRoot $Context.StateRoot
            if ($updateResult.HasUpdate -and $updateResult.ReleaseUrl) {
                $answer = [System.Windows.Forms.MessageBox]::Show(
                    "$($updateResult.Message)`r`n`r`n是否立即開啟下載頁面？", "檢查更新",
                    [System.Windows.Forms.MessageBoxButtons]::YesNo,
                    [System.Windows.Forms.MessageBoxIcon]::Information)
                if ($answer -eq [System.Windows.Forms.DialogResult]::Yes) {
                    Start-Process -FilePath $updateResult.ReleaseUrl | Out-Null
                }
            }
            else {
                [System.Windows.Forms.MessageBox]::Show(
                    [string]$updateResult.Message, "檢查更新",
                    [System.Windows.Forms.MessageBoxButtons]::OK,
                    [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            }
        }.GetNewClosure())

        & $refresh

        $panel.Controls.Add($scrollHost, 0, 0)
        $panel.Controls.Add($actionBar, 0, 1)
        & $syncStatusLayout
        $panel
    }
}
