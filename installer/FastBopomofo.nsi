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

!define MUI_ABORTWARNING
!define MUI_ICON "..\pime_module\icon.ico"
!define MUI_UNICON "..\pime_module\icon.ico"
!define MUI_FINISHPAGE_NOAUTOCLOSE

!define MUI_DIRECTORYPAGE_TEXT_TOP "選擇存放解除安裝程式與安裝腳本的資料夾。$\r$\n$\r$\n注意：輸入法本體會安裝到 PIME 所在的位置（由 PIME 自行決定），不會安裝到這裡。這個選擇不會改變輸入法的安裝位置。"

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_LICENSE "..\release-staging\THIRD_PARTY_NOTICES.txt"
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_UNPAGE_FINISH

!insertmacro MUI_LANGUAGE "TradChinese"

Function .onInit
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
    File /oname=PIME-1.3.0-stable-setup.exe "..\vendor\PIME-1.3.0-stable-setup.exe"
    SetOutPath "$PLUGINSDIR\payload\overlay"
    File /r "..\dist\PIME-overlay\*"

    ${If} ${RunningX64}
        StrCpy $1 "$WINDIR\SysNative\WindowsPowerShell\v1.0\powershell.exe"
    ${Else}
        StrCpy $1 "$WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe"
    ${EndIf}
    nsExec::ExecToLog '"$1" -NoProfile -ExecutionPolicy Bypass -File "$INSTDIR\install.ps1" -PayloadRoot "$PLUGINSDIR\payload"'
    Pop $0
    ${If} $0 != 0
        MessageBox MB_ICONSTOP|MB_OK "安裝失敗（結束碼 $0）。詳細記錄：%ProgramData%\FastBopomofo\install.log"
        Abort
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
