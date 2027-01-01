Unicode True
RequestExecutionLevel admin
SetCompressor /SOLID lzma

!define PRODUCT_NAME "極速注音"
!ifndef PRODUCT_VERSION
!tempfile VER_INC
!system "powershell.exe -NoProfile -NonInteractive -Command $\"$ErrorActionPreference='Stop'; $v=[string](([IO.File]::ReadAllText('${__FILEDIR__}\..\pime_module\ime.json',[Text.Encoding]::UTF8)|ConvertFrom-Json).version); if ($v -notmatch '^\d+\.\d+\.\d+$') { throw 'Invalid version' }; [IO.File]::WriteAllText('${VER_INC}', ('!define PRODUCT_VERSION ' + [char]34 + $v + [char]34 + [Environment]::NewLine + '!define PRODUCT_VI_VERSION ' + [char]34 + $v + '.0' + [char]34 + [Environment]::NewLine), [Text.Encoding]::ASCII)$\"" = 0
!include "${VER_INC}"
!delfile "${VER_INC}"
!endif
!define PRODUCT_PUBLISHER "FastBopomofo contributors"
!define PRODUCT_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\FastBopomofo"

Name "${PRODUCT_NAME} ${PRODUCT_VERSION}"
OutFile "..\release\FastBopomofo-Setup-${PRODUCT_VERSION}.exe"
InstallDir "$PROGRAMFILES32\FastBopomofo"
InstallDirRegKey HKLM "${PRODUCT_KEY}" "InstallLocation"
ShowInstDetails show
ShowUninstDetails show

VIProductVersion "${PRODUCT_VERSION}.0"
VIAddVersionKey /LANG=1028 "ProductName" "${PRODUCT_NAME}"
VIAddVersionKey /LANG=1028 "CompanyName" "${PRODUCT_PUBLISHER}"
VIAddVersionKey /LANG=1028 "FileDescription" "${PRODUCT_NAME} 安裝程式"
VIAddVersionKey /LANG=1028 "FileVersion" "${PRODUCT_VERSION}"
VIAddVersionKey /LANG=1028 "ProductVersion" "${PRODUCT_VERSION}"
VIAddVersionKey /LANG=1028 "LegalCopyright" "Copyright (c) 2026-2027 FastBopomofo contributors"

!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "x64.nsh"
!include "nsDialogs.nsh"

Var SetAsDefaultInputMethod
Var DefaultImeDialog
Var DefaultImeCheckbox

!define MUI_ABORTWARNING
!define MUI_ICON "..\pime_module\icon.ico"
!define MUI_UNICON "..\pime_module\icon.ico"
!define MUI_FINISHPAGE_NOAUTOCLOSE

!define MUI_DIRECTORYPAGE_TEXT_TOP "選擇存放解除安裝程式與安裝腳本的資料夾。$\r$\n$\r$\n注意：輸入法本體會安裝到 PIME 所在的位置（由 PIME 自行決定），不會安裝到這裡。這個選擇不會改變輸入法的安裝位置。"

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_LICENSE "..\release-staging\THIRD_PARTY_NOTICES.txt"
!insertmacro MUI_PAGE_DIRECTORY
Page custom FastBopomofoOptionsPageCreate FastBopomofoOptionsPageLeave
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_UNPAGE_FINISH

!insertmacro MUI_LANGUAGE "TradChinese"

Function .onInit
    ${If} ${Silent}
        StrCpy $SetAsDefaultInputMethod ${BST_UNCHECKED}
    ${Else}
        StrCpy $SetAsDefaultInputMethod ${BST_CHECKED}
    ${EndIf}
    ReadRegStr $R0 HKLM "${PRODUCT_KEY}" "UninstallString"
    StrCmp $R0 "" FastBopomofoFresh
    ReadRegStr $R1 HKLM "${PRODUCT_KEY}" "DisplayVersion"
    ReadRegStr $R2 HKLM "${PRODUCT_KEY}" "InstallLocation"
    ReadRegStr $R3 HKLM "${PRODUCT_KEY}" "DisplayName"
    StrCmp $R3 "" 0 +2
        StrCpy $R3 "${PRODUCT_NAME}"
    MessageBox MB_OKCANCEL|MB_ICONQUESTION \
        "已安裝「$R3 $R1」。要更新或重新安裝為 ${PRODUCT_VERSION} 嗎？$\r$\n會保留 %APPDATA%\FastBopomofo 的個人資料。取消會保留現有版本。$\r$\n若要解除安裝，請使用 Windows 的「已安裝的應用程式」。" \
        /SD IDOK IDOK FastBopomofoFresh
    Abort

FastBopomofoFresh:
FunctionEnd

Function FastBopomofoOptionsPageCreate
    ${If} ${Silent}
        Abort
    ${EndIf}
    !insertmacro MUI_HEADER_TEXT "預設輸入法設定" "選擇是否將${PRODUCT_NAME}設為 Windows 預設輸入法"
    nsDialogs::Create 1018
    Pop $DefaultImeDialog
    ${If} $DefaultImeDialog == error
        Abort
    ${EndIf}

    ${NSD_CreateLabel} 0 0 100% 36u "安裝並註冊完成後，可依下列選項決定是否將${PRODUCT_NAME}設為 Windows 預設輸入法。此選項不會移除其他輸入法或變更其排序；靜默安裝／更新不會變更預設輸入法。"
    Pop $0

    ${NSD_CreateCheckbox} 0 42u 100% 14u "將極速注音設為 Windows 預設輸入法"
    Pop $DefaultImeCheckbox
    ${NSD_SetState} $DefaultImeCheckbox $SetAsDefaultInputMethod
    ${NSD_OnClick} $DefaultImeCheckbox FastBopomofoOnDefaultImeToggle

    ${NSD_CreateLabel} 0 62u 100% 36u "若取消勾選，安裝完成後仍會保留目前預設輸入法。若透過不同系統管理員帳號提權執行或自動設定失敗，安裝不會回滾，可於 Windows 設定中手動調整。"
    Pop $0

    nsDialogs::Show
FunctionEnd

Function FastBopomofoOnDefaultImeToggle
    Pop $0
    ${NSD_GetState} $DefaultImeCheckbox $SetAsDefaultInputMethod
FunctionEnd

Function FastBopomofoOptionsPageLeave
    ${NSD_GetState} $DefaultImeCheckbox $SetAsDefaultInputMethod
FunctionEnd

Section "安裝極速注音" SEC_MAIN
    SetShellVarContext all
    SetOutPath "$INSTDIR"
    File "install.ps1"
    File "module_transaction.ps1"
    File "..\control_panel\update_tasks.ps1"
    File "uninstall.ps1"
    File "..\release-staging\THIRD_PARTY_NOTICES.txt"
    File "..\release-staging\PIME-LICENSE.txt"
    File "..\release-staging\libchewing-COPYING.txt"
    File "..\release-staging\rime-essay-LICENSE.txt"
    File "..\release-staging\MOE-OPEN-DATA-NOTICE.txt"
    File "..\release-staging\McBopomofo-LICENSE.txt"
    File "..\release-staging\libchewing-data-CC-BY-4.0.txt"

    InitPluginsDir
    SetOutPath "$PLUGINSDIR\payload"
    File /oname=PIME-2.0.0-beta6-setup.exe "..\vendor\PIME-2.0.0-beta6-setup.exe"
    SetOutPath "$PLUGINSDIR\payload\overlay"
    File /r "..\dist\PIME-overlay\*"

    ${If} ${RunningX64}
        StrCpy $1 "$WINDIR\SysNative\WindowsPowerShell\v1.0\powershell.exe"
    ${Else}
        StrCpy $1 "$WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe"
    ${EndIf}
    StrCpy $2 ""
    StrCpy $3 "$PLUGINSDIR\default_ime_result.txt"
    Delete "$3"
    ${IfNot} ${Silent}
        ${If} $SetAsDefaultInputMethod == ${BST_CHECKED}
            StrCpy $2 ' -SetAsDefaultInputMethod -DefaultInputMethodResultFile "$3"'
        ${EndIf}
    ${EndIf}
    nsExec::ExecToLog '"$1" -NoProfile -ExecutionPolicy Bypass -File "$INSTDIR\install.ps1" -PayloadRoot "$PLUGINSDIR\payload"$2'
    Pop $0
    ${If} $0 != 0
        MessageBox MB_ICONSTOP|MB_OK "安裝失敗（結束碼 $0）。詳細記錄：%ProgramData%\FastBopomofo\install.log"
        Abort
    ${EndIf}
    ${IfNot} ${Silent}
        ${If} $2 != ""
            StrCpy $4 ""
            ClearErrors
            FileOpen $5 "$3" r
            ${IfNot} ${Errors}
                FileRead $5 $4
                FileClose $5
            ${EndIf}
            ${If} $4 == "DIFFERENT_ACCOUNT"
                MessageBox MB_ICONEXCLAMATION|MB_OK "極速注音已完成安裝，但偵測到安裝程式以不同的系統管理員帳號提權執行。為避免改錯帳號，未自動變更 Windows 預設輸入法。$\r$\n$\r$\n請於桌面帳號手動開啟：$\r$\nWindows 設定 → 時間與語言 → 輸入 → 進階鍵盤設定 → 預設輸入法的覆寫 → 選擇「極速注音」。$\r$\n$\r$\n詳細記錄：%ProgramData%\FastBopomofo\install.log"
            ${ElseIf} $4 == "UNKNOWN_INTERACTIVE_USER"
                MessageBox MB_ICONEXCLAMATION|MB_OK "極速注音已完成安裝，但無法唯一確認目前桌面登入帳號。為避免改錯帳號，未自動變更 Windows 預設輸入法。$\r$\n$\r$\n請手動開啟：$\r$\nWindows 設定 → 時間與語言 → 輸入 → 進階鍵盤設定 → 預設輸入法的覆寫 → 選擇「極速注音」。$\r$\n$\r$\n詳細記錄：%ProgramData%\FastBopomofo\install.log"
            ${ElseIf} $4 == "NOT_REGISTERED"
                MessageBox MB_ICONEXCLAMATION|MB_OK "極速注音已完成安裝，但尚未確認輸入法設定檔已註冊完成，因此未變更 Windows 預設輸入法。$\r$\n$\r$\n請手動開啟：$\r$\nWindows 設定 → 時間與語言 → 輸入 → 進階鍵盤設定 → 預設輸入法的覆寫 → 選擇「極速注音」。$\r$\n$\r$\n詳細記錄：%ProgramData%\FastBopomofo\install.log"
            ${ElseIf} $4 == "FAILED"
                MessageBox MB_ICONEXCLAMATION|MB_OK "極速注音已完成安裝，但自動設定 Windows 預設輸入法失敗（安裝不會回滾）。$\r$\n$\r$\n請手動開啟：$\r$\nWindows 設定 → 時間與語言 → 輸入 → 進階鍵盤設定 → 預設輸入法的覆寫 → 選擇「極速注音」。$\r$\n$\r$\n詳細記錄：%ProgramData%\FastBopomofo\install.log"
            ${ElseIf} $4 != "APPLIED"
                MessageBox MB_ICONEXCLAMATION|MB_OK "極速注音已完成安裝，但未取得自動設定 Windows 預設輸入法的結果（安裝不會回滾）。$\r$\n$\r$\n請手動開啟：$\r$\nWindows 設定 → 時間與語言 → 輸入 → 進階鍵盤設定 → 預設輸入法的覆寫 → 選擇「極速注音」。$\r$\n$\r$\n詳細記錄：%ProgramData%\FastBopomofo\install.log"
            ${EndIf}
        ${EndIf}
    ${EndIf}

    WriteUninstaller "$INSTDIR\Uninstall.exe"
    SetOutPath "$INSTDIR"

    CreateDirectory "$SMPROGRAMS\${PRODUCT_NAME}"
    CreateShortcut "$SMPROGRAMS\${PRODUCT_NAME}\解除安裝${PRODUCT_NAME}.lnk" \
        "$INSTDIR\Uninstall.exe" "" "$INSTDIR\Uninstall.exe" 0 \
        SW_SHOWNORMAL "" "移除極速注音，保留個人學習資料"

    WriteRegStr HKLM "${PRODUCT_KEY}" "DisplayName" "${PRODUCT_NAME}"
    WriteRegStr HKLM "${PRODUCT_KEY}" "DisplayIcon" "$INSTDIR\Uninstall.exe,0"
    WriteRegStr HKLM "${PRODUCT_KEY}" "DisplayVersion" "${PRODUCT_VERSION}"
    WriteRegStr HKLM "${PRODUCT_KEY}" "Publisher" "${PRODUCT_PUBLISHER}"
    WriteRegStr HKLM "${PRODUCT_KEY}" "InstallLocation" "$INSTDIR"
    WriteRegStr HKLM "${PRODUCT_KEY}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
    WriteRegDWORD HKLM "${PRODUCT_KEY}" "NoModify" 1
    WriteRegDWORD HKLM "${PRODUCT_KEY}" "NoRepair" 1
SectionEnd

Section "Uninstall"
    SetShellVarContext all
    ${If} ${RunningX64}
        StrCpy $1 "$WINDIR\SysNative\WindowsPowerShell\v1.0\powershell.exe"
    ${Else}
        StrCpy $1 "$WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe"
    ${EndIf}
    nsExec::ExecToLog '"$1" -NoProfile -ExecutionPolicy Bypass -File "$INSTDIR\uninstall.ps1"'
    Pop $0
    ${If} $0 != 0
        MessageBox MB_ICONSTOP|MB_OK "解除安裝未完成（結束碼 $0）。詳細記錄：%ProgramData%\FastBopomofo\uninstall.log"
        Abort
    ${EndIf}
    Delete "$SMPROGRAMS\${PRODUCT_NAME}\解除安裝${PRODUCT_NAME}.lnk"
    RMDir "$SMPROGRAMS\${PRODUCT_NAME}"
    DeleteRegKey HKLM "${PRODUCT_KEY}"
    Delete "$INSTDIR\install.ps1"
    Delete "$INSTDIR\module_transaction.ps1"
    Delete "$INSTDIR\update_tasks.ps1"
    Delete "$INSTDIR\uninstall.ps1"
    Delete "$INSTDIR\THIRD_PARTY_NOTICES.txt"
    Delete "$INSTDIR\PIME-LICENSE.txt"
    Delete "$INSTDIR\libchewing-COPYING.txt"
    Delete "$INSTDIR\rime-essay-LICENSE.txt"
    Delete "$INSTDIR\MOE-OPEN-DATA-NOTICE.txt"
    Delete "$INSTDIR\McBopomofo-LICENSE.txt"
    Delete "$INSTDIR\libchewing-data-CC-BY-4.0.txt"
    Delete "$INSTDIR\Uninstall.exe"
    RMDir "$INSTDIR"
SectionEnd
