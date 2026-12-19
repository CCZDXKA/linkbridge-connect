; SPDX-License-Identifier: AGPL-3.0-only
; The installer only owns these two files, its shortcuts, and its HKCU uninstall entry.
Unicode true
!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "FileFunc.nsh"
!include "x64.nsh"
!include "WordFunc.nsh"
!include "Sections.nsh"
!define APP "LinkBridge Connect"
!define BIN "${APP}.exe"
!define UNINST "Uninstall LinkBridge Connect.exe"
!define ARP "Software\Microsoft\Windows\CurrentVersion\Uninstall\LinkBridgeConnect"
!define MUI_ICON "..\..\..\apps\codex-plus-manager\src-tauri\icons\icon.ico"
!define MUI_UNICON "${MUI_ICON}"
Name "${APP} ${VERSION}"
OutFile "${SETUP}"
RequestExecutionLevel user
SetCompressor /SOLID lzma
CRCCheck force
ShowInstDetails nevershow
ShowUninstDetails nevershow
ManifestDPIAware true
VIProductVersion "${VERSION}.0"
VIFileVersion "${VERSION}.0"
VIAddVersionKey "ProductName" "${APP}"
VIAddVersionKey "FileDescription" "${APP} Setup (${ARCH})"
VIAddVersionKey "CompanyName" "LinkBridge Cloud"
VIAddVersionKey "LegalCopyright" "LinkBridge Cloud and Codex++ contributors"
VIAddVersionKey "ProductVersion" "${VERSION}"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "OriginalFilename" "LinkBridge-Connect-${VERSION}-win-${ARCH}.exe"

!ifdef TEST_ROOT
  ; Test builds never register with Windows or call the packaged application.
  !define MENU "${TEST_ROOT}\menu"
  !define DESK "${TEST_ROOT}\desktop"
  !define TEST_REG "${TEST_ROOT}\registry.ini"
  InstallDir "${TEST_ROOT}\default"
!else
  !define MENU "$SMPROGRAMS"
  !define DESK "$DESKTOP"
  InstallDir "$LOCALAPPDATA\Programs\${APP}"
!endif
!macro ReadEntry out key
  !ifdef TEST_ROOT
    ReadINIStr ${out} "${TEST_REG}" "Install" "${key}"
  !else
    ReadRegStr ${out} HKCU "${ARP}" "${key}"
  !endif
!macroend
!macro SetEntry key value
  !ifdef TEST_ROOT
    WriteINIStr "${TEST_REG}" "Install" "${key}" '${value}'
  !else
    WriteRegStr HKCU "${ARP}" "${key}" '${value}'
  !endif
!macroend

!define MUI_ABORTWARNING
!insertmacro MUI_PAGE_WELCOME
!define MUI_COMPONENTSPAGE_NODESC
!insertmacro MUI_PAGE_COMPONENTS
!define MUI_PAGE_CUSTOMFUNCTION_LEAVE CheckLocation
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_RUN
!define MUI_FINISHPAGE_RUN_TEXT "$(EnableImport)"
!define MUI_FINISHPAGE_RUN_FUNCTION EnableWeb
!define MUI_FINISHPAGE_SHOWREADME
!define MUI_FINISHPAGE_SHOWREADME_TEXT "$(OpenConnect)"
!define MUI_FINISHPAGE_SHOWREADME_FUNCTION LaunchConnect
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "SimpChinese"
!insertmacro MUI_LANGUAGE "English"

!macro Text id zh en
  LangString ${id} ${LANG_SIMPCHINESE} "${zh}"
  LangString ${id} ${LANG_ENGLISH} "${en}"
!macroend
!insertmacro Text Core "主程序及开始菜单快捷方式" "Application and Start menu shortcut"
!insertmacro Text DesktopLink "创建桌面快捷方式" "Create a desktop shortcut"
!insertmacro Text EnableImport "启用网页导入" "Enable browser import"
!insertmacro Text OpenConnect "启动 LinkBridge Connect" "Launch LinkBridge Connect"
!insertmacro Text WrongArch "此安装包仅适用于 Windows ${ARCH}，请下载与本机匹配的版本。" "This installer requires Windows ${ARCH}. Download the matching package for this PC."
!insertmacro Text Newer "已经安装了更新版本。请使用已安装版本，或先卸载再试。" "A newer version is installed. Uninstall it before downgrading."
!insertmacro Text Location "请使用可写的本机专用目录。更改已有安装位置前，请先卸载旧版。" "Choose a writable local folder. Uninstall the previous version before changing its location."
!insertmacro Text Conflict "该文件夹中已有同名文件。请选择其他文件夹。" "The selected folder contains conflicting files. Choose a different folder."
!insertmacro Text Locked "请完全退出 Connect，包括系统托盘中的程序，然后重试。" "Quit Connect, including the system tray app, and try again."
!insertmacro Text Running "另一个安装或卸载程序正在运行。请先完成该操作。" "Another setup or uninstall is running. Finish it before trying again."
!insertmacro Text Failed "安装失败。请检查文件夹的写入权限及磁盘空间。" "Setup failed. Check folder permissions and available disk space."
!insertmacro Text EnableFailed "安装已完成。请打开 Connect，在「一键导入」中启用网页导入并检查系统关联。" "Setup is complete. Open Connect and enable browser import in One-click Import to check the system association."
!insertmacro Text Missing "无法确认此版本的安装位置。请在 Windows 的「已安装的应用」中卸载当前版本。" "Cannot verify the installation. Uninstall the current version from Windows Settings."
!insertmacro Text DisableFailed "无法停用网页导入。请打开 Connect 检查关联后重试。" "Could not disable browser import. Check the association in Connect and retry."

Var Previous
Var UpdatePid
Var OldVersion
!macro StopWith id
  !ifdef TEST_ROOT
    WriteINIStr "${TEST_REG}" "Error" "Reason" "${id}"
  !endif
  MessageBox MB_ICONSTOP|MB_OK "$(${id})" /SD IDOK
  Abort
!macroend

; The process owns the handle until exit, including upgrade and rollback.
!macro SingleSetup
  !ifndef TEST_ROOT
    System::Call 'kernel32::CreateMutexW(p 0, i 0, w "Local\LinkBridgeCloud-Connect-Setup") p.r0 ?e'
    Pop $1
    ${If} $0 == 0
    ${OrIf} $1 == 183
      !insertmacro StopWith Running
    ${EndIf}
  !endif
!macroend

Function InitSetup
  !insertmacro SingleSetup
  SetShellVarContext current
  SetRegView 64
  !if "${ARCH}" == "arm64"
    ${IfNot} ${IsNativeARM64}
      !insertmacro StopWith WrongArch
    ${EndIf}
  !else
    ${IfNot} ${IsNativeAMD64}
      !insertmacro StopWith WrongArch
    ${EndIf}
  !endif
  !insertmacro ReadEntry $Previous InstallLocation
  ${If} $Previous != ""
    StrCpy $INSTDIR "$Previous"
    !insertmacro ReadEntry $0 DisplayVersion
    ${VersionCompare} "$0" "${VERSION}" $1
    ${If} $1 == 1
      !insertmacro StopWith Newer
    ${EndIf}
  ${EndIf}
FunctionEnd

Function CheckLocation
  ; NSIS GetFullPathName may return an empty string for a brand-new directory.
  System::Call 'kernel32::GetFullPathNameW(w "$INSTDIR", i ${NSIS_MAX_STRLEN}, w .r0, p 0)i.r1'
  ${If} $1 == 0
  ${OrIf} $1 >= ${NSIS_MAX_STRLEN}
    !insertmacro StopWith Location
  ${EndIf}
  StrCpy $INSTDIR "$0"
  StrLen $0 "$INSTDIR"
  StrCpy $1 "$INSTDIR" 2 1
  ${If} $0 <= 3
  ${OrIf} $0 > 200
  ${OrIf} $1 != ":\"
    !insertmacro StopWith Location
  ${EndIf}
  !ifdef TEST_ROOT
    StrLen $0 "${TEST_ROOT}\"
    StrCpy $1 "$INSTDIR" $0
    ${If} $1 != "${TEST_ROOT}\"
      !insertmacro StopWith Location
    ${EndIf}
  !endif
  StrCpy $0 "$INSTDIR" 3
  System::Call 'kernel32::GetDriveTypeW(w r0)i.r1'
  ${If} $1 != 3
  ${AndIf} $1 != 2
    !insertmacro StopWith Location
  ${EndIf}
  ${If} $Previous == ""
    ${If} ${FileExists} "$INSTDIR\${BIN}"
    ${OrIf} ${FileExists} "$INSTDIR\${UNINST}"
      !insertmacro StopWith Conflict
    ${EndIf}
  ${ElseIf} $Previous != $INSTDIR
    !insertmacro StopWith Location
  ${EndIf}
  ${If} ${FileExists} "$INSTDIR\${BIN}.new"
  ${OrIf} ${FileExists} "$INSTDIR\${BIN}.old"
  ${OrIf} ${FileExists} "$INSTDIR\${UNINST}.new"
    !insertmacro StopWith Conflict
  ${EndIf}
FunctionEnd

; Do not terminate running sessions. An in-use executable cannot be replaced safely.
!macro RequireClosed
  ${If} ${FileExists} "$INSTDIR\${BIN}"
    retry_open:
    System::Call 'kernel32::CreateFileW(w "$INSTDIR\${BIN}",i 0x40000000,i 0,p 0,i 3,i 0,p 0)p.r0'
    ${If} $0 == -1
      MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "$(Locked)" /SD IDCANCEL IDRETRY retry_open
      Abort
    ${EndIf}
    System::Call 'kernel32::CloseHandle(p r0)'
  ${EndIf}
!macroend

; A pre-existing shortcut might belong to a portable copy. Do not replace it.
; A changed shortcut should also survive an upgrade or uninstall.
!macro CreateLink folder key
  ${IfNot} ${FileExists} "${folder}\${APP}.lnk"
    CreateDirectory "${folder}"
    ClearErrors
    CreateShortcut "${folder}\${APP}.lnk" "$INSTDIR\${BIN}"
    ${IfNot} ${Errors}
      GetFileTime "${folder}\${APP}.lnk" $0 $1
      !insertmacro SetEntry "${key}" "$0-$1"
    ${EndIf}
  ${EndIf}
!macroend
!macro DeleteLink folder key
  !insertmacro ReadEntry $2 "${key}"
  ${If} $2 != ""
  ${AndIf} ${FileExists} "${folder}\${APP}.lnk"
    GetFileTime "${folder}\${APP}.lnk" $0 $1
    ${If} $2 == "$0-$1"
      Delete "${folder}\${APP}.lnk"
    ${EndIf}
  ${EndIf}
!macroend


; 应用内升级只接受旧版 Connect 的数字 PID。路径仅从安装注册表读取，并与进程映像比对。
Function UpdateInstalled
  !insertmacro ReadEntry $OldVersion DisplayVersion
  ${VersionCompare} "$OldVersion" "${VERSION}" $0
  StrCmp $0 2 0 rejected
  StrCmp $Previous "" rejected
  IfFileExists "$INSTDIR\${BIN}" 0 rejected
  IfFileExists "$INSTDIR\${UNINST}" 0 rejected
  IfFileExists "$INSTDIR\${UNINST}.old" rejected
  ; SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION
  StrCpy $1 "$UpdatePid"
  System::Call 'kernel32::OpenProcess(i 0x101000,i 0,i r1)p.r5'
  StrCmp $5 0 rejected
  System::Call 'kernel32::QueryFullProcessImageNameW(p r5,i 0,w .r1,*i ${NSIS_MAX_STRLEN})i.r0'
  StrCmp $0 0 rejected
  !ifdef TEST_ROOT
    StrCmp $1 "${TEST_ROOT}\parent.exe" 0 rejected
  !else
    StrCmp $1 "$INSTDIR\${BIN}" 0 rejected
  !endif
  System::Call 'kernel32::OpenEventW(i 2,i 0,w "Local\LinkBridgeCloud-Connect-Update-$UpdatePid")p.r4'
  StrCmp $4 0 rejected
  System::Call 'kernel32::SetEvent(p r4)i.r0'
  StrCmp $0 0 rejected
  ; 等待发起更新的那个进程真正退出，超时不强行终止程序。
  System::Call 'kernel32::WaitForSingleObject(p r5,i 150000)i.r0'
  System::Call 'kernel32::CloseHandle(p r4)'
  System::Call 'kernel32::CloseHandle(p r5)'
  StrCmp $0 0 0 failed
  !insertmacro ReadEntry $1 InstallLocation
  StrCmp $1 $INSTDIR 0 failed
  !insertmacro ReadEntry $1 DisplayVersion
  StrCmp $1 $OldVersion 0 failed
  ClearErrors
  Rename "$INSTDIR\${BIN}" "$INSTDIR\${BIN}.old"
  IfErrors failed
  Rename "$INSTDIR\${UNINST}" "$INSTDIR\${UNINST}.old"
  IfErrors restore_app
  Rename "$INSTDIR\${BIN}.new" "$INSTDIR\${BIN}"
  IfErrors restore_both
  Rename "$INSTDIR\${UNINST}.new" "$INSTDIR\${UNINST}"
  IfErrors remove_app
  !insertmacro SetEntry DisplayVersion "${VERSION}"
  IfErrors undo
  ; 只有本安装包刚刚解出的新程序才可以启动。失败时不执行原目录中的任何程序。
  !ifdef TEST_ROOT
    ReadINIStr $0 "${TEST_REG}" "Update" "FailStart"
    StrCmp $0 1 undo
    WriteINIStr "${TEST_REG}" "Update" "Started" "${VERSION}"
  !else
    Exec '"$INSTDIR\${BIN}"'
    IfErrors undo
  !endif
  Delete "$INSTDIR\${BIN}.old"
  Delete "$INSTDIR\${UNINST}.old"
  ; 只有上版拥有网页关联时才迁移。新组件还会检查原命令、文件和正式发布的哈希。
  !ifdef TEST_ROOT
    ReadINIStr $0 "${TEST_REG}" "Update" "Owner"
  !else
    ReadRegStr $0 HKCU "Software\Classes\linkbridgeconnect" "LinkBridgeCloud.Owner"
  !endif
  ${If} $0 == "LinkBridgeCloud.Connect/$OldVersion"
    !ifdef TEST_ROOT
      WriteINIStr "${TEST_REG}" "Update" "Owner" "LinkBridgeCloud.Connect/${VERSION}"
    !else
      StrCpy $0 -1
      ExecWait '"$INSTDIR\${BIN}" --enable-import-only' $0
      ${If} $0 != 0
        MessageBox MB_ICONEXCLAMATION|MB_OK "$(EnableFailed)"
      ${EndIf}
    !endif
  ${EndIf}
  Return
  undo:
    !insertmacro SetEntry DisplayVersion "$OldVersion"
    Delete "$INSTDIR\${UNINST}"
  remove_app:
    Delete "$INSTDIR\${BIN}"
  restore_both:
    Rename "$INSTDIR\${UNINST}.old" "$INSTDIR\${UNINST}"
  restore_app:
    Rename "$INSTDIR\${BIN}.old" "$INSTDIR\${BIN}"
  failed:
    !ifndef TEST_ROOT
      MessageBox MB_ICONEXCLAMATION|MB_OK "$(Failed)"
    !endif
  rejected:
    Delete "$INSTDIR\${BIN}.new"
    Delete "$INSTDIR\${UNINST}.new"
    SetErrorLevel 2
    Abort
FunctionEnd

Section "$(Core)" CoreSection
  SectionIn RO
  Call CheckLocation
  ${If} $UpdatePid == ""
    !insertmacro RequireClosed
  ${EndIf}
  ClearErrors
  SetOutPath "$INSTDIR"
  IfErrors fail
  SetOverwrite off
  File "/oname=${BIN}.new" "${PORTABLE}"
  IfErrors fail
  WriteUninstaller "$INSTDIR\${UNINST}.new"
  IfErrors fail
  ${If} $UpdatePid != ""
    Call UpdateInstalled
    Goto finished
  ${EndIf}
  ${If} ${FileExists} "$INSTDIR\${BIN}"
    Rename "$INSTDIR\${BIN}" "$INSTDIR\${BIN}.old"
    IfErrors fail
  ${EndIf}
  Rename "$INSTDIR\${BIN}.new" "$INSTDIR\${BIN}"
  IfErrors restore
  System::Call 'kernel32::MoveFileExW(w "$INSTDIR\${UNINST}.new",w "$INSTDIR\${UNINST}",i 1)i.r0'
  ${If} $0 == 0
    Delete "$INSTDIR\${BIN}"
    Goto restore
  ${EndIf}
  Delete "$INSTDIR\${BIN}.old"
  ClearErrors
  !insertmacro SetEntry InstallLocation "$INSTDIR"
  !insertmacro SetEntry DisplayName "${APP}"
  !insertmacro SetEntry DisplayVersion "${VERSION}"
  !insertmacro SetEntry Publisher "LinkBridge Cloud"
  !insertmacro SetEntry DisplayIcon "$INSTDIR\${BIN}"
  !insertmacro SetEntry UninstallString '"$INSTDIR\${UNINST}"'
  !insertmacro SetEntry QuietUninstallString '"$INSTDIR\${UNINST}" /S'
  !ifndef TEST_ROOT
    WriteRegDWORD HKCU "${ARP}" "NoModify" 1
    WriteRegDWORD HKCU "${ARP}" "NoRepair" 1
  !endif
  IfErrors registration_failed
  !insertmacro CreateLink "${MENU}" MenuLink
  IfErrors registration_failed
  Goto finished
  restore:
    ${If} ${FileExists} "$INSTDIR\${BIN}.old"
      Rename "$INSTDIR\${BIN}.old" "$INSTDIR\${BIN}"
    ${EndIf}
  fail:
    Delete "$INSTDIR\${BIN}.new"
    Delete "$INSTDIR\${UNINST}.new"
  registration_failed:
    !insertmacro StopWith Failed
  finished:
SectionEnd

Section "$(DesktopLink)" DesktopSection
  ${If} $UpdatePid == ""
    !insertmacro CreateLink "${DESK}" DesktopLink
  ${EndIf}
SectionEnd

Section -Preferences
  ${If} $UpdatePid != ""
    Return
  ${EndIf}
  SectionGetFlags ${DesktopSection} $0
  IntOp $0 $0 & ${SF_SELECTED}
  ${If} $0 == 0
    !insertmacro DeleteLink "${DESK}" DesktopLink
    !insertmacro SetEntry DesktopLink ""
  ${EndIf}
SectionEnd

Function .onInit
  Call InitSetup
  ${GetParameters} $0
  ${GetOptions} $0 "/LBCUPDATE=" $UpdatePid
  ${IfNot} ${Errors}
    ${If} $UpdatePid == ""
    ${OrIf} $Previous == ""
    ${OrIf} $0 != "/S /LBCUPDATE=$UpdatePid"
      !insertmacro StopWith Missing
    ${EndIf}
  ${Else}
    StrCpy $UpdatePid ""
    ClearErrors
  ${EndIf}
  ${If} $Previous != ""
  ${AndIfNot} ${FileExists} "${DESK}\${APP}.lnk"
    !insertmacro UnselectSection ${DesktopSection}
  ${EndIf}
FunctionEnd

Function EnableWeb
  IfSilent done
  !ifndef TEST_ROOT
    StrCpy $0 -1
    ExecWait '"$INSTDIR\${BIN}" --enable-import-only' $0
    ${If} $0 != 0
      MessageBox MB_ICONEXCLAMATION|MB_OK "$(EnableFailed)"
    ${EndIf}
  !endif
  done:
FunctionEnd

Function LaunchConnect
  IfSilent done
  !ifndef TEST_ROOT
    Exec '"$INSTDIR\${BIN}"'
  !endif
  done:
FunctionEnd

Function un.onInit
  !insertmacro SingleSetup
  SetShellVarContext current
  SetRegView 64
  !insertmacro ReadEntry $Previous InstallLocation
  !insertmacro ReadEntry $0 DisplayVersion
  ${If} $Previous != $INSTDIR
  ${OrIf} $0 != "${VERSION}"
    !insertmacro StopWith Missing
  ${EndIf}
FunctionEnd

Section "Uninstall"
  !insertmacro RequireClosed
  !ifndef TEST_ROOT
    ${If} ${FileExists} "$INSTDIR\${BIN}"
      StrCpy $0 -1
      ExecWait '"$INSTDIR\${BIN}" --disable-import-only' $0
      ${If} $0 != 0
        !insertmacro StopWith DisableFailed
      ${EndIf}
    ${EndIf}
  !endif
  ClearErrors
  Delete "$INSTDIR\${BIN}"
  IfErrors 0 +3
  MessageBox MB_ICONSTOP|MB_OK "$(Locked)" /SD IDOK
  Abort
  !insertmacro DeleteLink "${MENU}" MenuLink
  !insertmacro DeleteLink "${DESK}" DesktopLink
  !ifdef TEST_ROOT
    DeleteINISec "${TEST_REG}" Install
  !else
    DeleteRegKey HKCU "${ARP}"
  !endif
  Delete "$INSTDIR\${UNINST}"
  RMDir "$INSTDIR"
SectionEnd
