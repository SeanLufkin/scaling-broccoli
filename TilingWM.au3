#AutoIt3Wrapper_UseX64=y
#AutoIt3Wrapper_Au3Check_Parameters=-d -w 1 -w 2 -w 3 -w 4 -w 6
; =============================================================================
; TilingWM - a dynamic tiling window manager for Windows 11, written in AutoIt.
; Tiles every monitor separately, event driven (no polling).
;
; Architecture (three strictly separated layers):
;   1. Detection  : Hooks.au3 (events), Filter.au3 (filter + rules),
;                   WindowModel.au3 (window dictionary + order array)
;   2. Layout     : Layouts.au3 - pure functions: work area + count -> rectangles
;   3. Applying   : Apply.au3   - moves windows (incl. Windows 11 frame correction)
;   Core.au3 connects the layers, Commands.au3 handles hotkeys,
;   Config.au3 reads TilingWM.ini, EventQueue.au3 decouples callbacks.
;
; Main loop: drain event queue -> (debounced) re-layout -> Sleep.
; =============================================================================

Opt("MustDeclareVars", 1)
Opt("TrayAutoPause", 0)
Opt("TrayMenuMode", 3)     ; own tray menu only (no default Pause/Exit items)
Opt("TrayOnEventMode", 1)  ; tray handlers are called as events
Opt("GUIOnEventMode", 1)   ; settings window runs in event mode (non-modal)

; Declared before the includes, as the settings window shows the version.
Global Const $APP_NAME = "TilingWM"
Global Const $APP_VERSION = "0.27.1"

#include <Misc.au3>
#include "lib\Log.au3"
#include "lib\Win32.au3"
#include "lib\EventQueue.au3"
#include "lib\WindowModel.au3"
#include "lib\Filter.au3"
#include "lib\HotkeyText.au3"
#include "lib\Config.au3"
#include "lib\Layouts.au3"
#include "lib\LayoutManual.au3"
#include "lib\WorkArea.au3"
#include "lib\Apply.au3"
#include "lib\Border.au3"
#include "lib\Osd.au3"
#include "lib\Drop.au3"
#include "lib\Scratchpad.au3"
#include "lib\Core.au3"
#include "lib\Commands.au3"
#include "lib\Hooks.au3"
#include "lib\Autostart.au3"
#include "lib\SettingsGui.au3"
#include "lib\Tray.au3"

_Main()

Func _Main()
    If Not _Singleton($APP_NAME & ".SingleInstance", 1) Then
        MsgBox(48, $APP_NAME, $APP_NAME & " is already running.")
        Exit 1
    EndIf

    ; Physical pixel coordinates everywhere - must happen before any GUI exists.
    Local $bDpiAware = _W32_EnableDpiAwareness()

    ; No TilingWM.ini yet = first start: ask once about autostart (issue #11).
    Local $bFirstStart = Not FileExists($g_sConfigFile)
    _Config_Load()
    _LogInfo($APP_NAME & " " & $APP_VERSION & " starting (" & (@AutoItX64 ? "64" : "32") & "-bit AutoIt " & @AutoItVersion & ").")
    If Not @AutoItX64 Then _LogWarn("Running as 32-bit process; 64-bit AutoIt is recommended.")
    If Not $bDpiAware Then _LogWarn("Could not enable DPI awareness. " & _
            "With display scaling other than 100% tiles may be misplaced.")

    ; From here on every exit path (Quit hotkey, tray menu, errors) cleans up.
    OnAutoItExitRegister("_Main_Shutdown")

    If Not _Model_Init() Then _Main_Fatal("Scripting.Dictionary is not available.")

    _Layout_RegisterBuiltins()
    _Core_InitLayoutParams(True)
    _Core_InitBorders()
    _Osd_Init() ; on-screen hint; like the border windows before the settings window can exist
    _Core_SelectLayout($g_sLayoutName)

    If Not _Hooks_Init() Then _Main_Fatal("Could not install the window hooks. See the log for details.")
    _Tray_Init()
    _Commands_RegisterHotkeysAndNotify() ; after the tray icon exists (notifications)

    ; Capture the current state once, then react to events only.
    _Core_FullRescan()
    _Core_Relayout()
    If _Autostart_IsEnabled() Then
        If _Autostart_PointsHere() Then
            _LogInfo("Autostart is enabled (" & _Autostart_ShortcutPath() & ").")
        Else
            _LogWarn("The autostart shortcut starts another copy: " & _Autostart_Target() & _
                    ". Check 'Start TilingWM with Windows' again in the settings window to start this copy.")
        EndIf
    EndIf
    If $bFirstStart And Not _Autostart_IsEnabled() Then _Settings_AskAutostart() ; non-modal, tiling goes on
    _LogInfo("Running. Double click the tray icon for settings; quit with the Quit hotkey or the tray menu.")

    While $g_bRunning
        _Core_ProcessEvents()
        If _Core_IsLayoutDue() Then _Core_Relayout()
        _Core_UpdateDropPreview() ; follows the mouse while a tiled window is dragged
        _Core_TargetTick() ; a click on the desktop of an empty monitor (issue #28)
        _Osd_Tick() ; fades out and hides the on-screen hint
        _Settings_Tick() ; finishes recording a hotkey in the settings window
        Sleep(10) ; idle; also pumps the messages that deliver hook events
    WEnd
    Exit 0
EndFunc   ;==>_Main

; Unhooks everything. Registered with OnAutoItExitRegister.
Func _Main_Shutdown()
    _LogInfo("Shutting down.")
    _Settings_Close()
    _Commands_UnregisterHotkeys()
    _Hooks_Shutdown()
    If IsObj($g_oWindows) Then _Core_ResetAllBorders() ; give windows their normal border back
    _Core_ShowAllScratchpad() ; hidden scratchpad windows must not get lost
    _Osd_Shutdown()
    If $g_bRestoreOnExit And IsObj($g_oWindows) Then
        _LogInfo("Restoring original window positions.")
        _Core_RestoreAllWindows()
    EndIf
EndFunc   ;==>_Main_Shutdown

Func _Main_Fatal($sMessage)
    _LogError($sMessage)
    MsgBox(16, $APP_NAME, $sMessage)
    Exit 1
EndFunc   ;==>_Main_Fatal
