#include-once
; =============================================================================
; Tray.au3
; Tray icon and menu.
;
;   Double click on the icon -> settings window
;   Right click             -> menu: Settings..., Reload settings, Retile,
;                              Pause tiling, Exit
;
; Like hotkeys, the tray handlers only push a command into the command queue;
; the main loop executes it (see Commands.au3).
; Requires Opt("TrayMenuMode", 3) and Opt("TrayOnEventMode", 1) (main script).
; =============================================================================

#include <TrayConstants.au3>

Global $g_idTrayPause = 0 ; "Pause tiling" (checked while paused, issue #13)

Func _Tray_Init()
    TraySetClick(8) ; menu on right click only, so a left double click is free

    Local $idSettings = TrayCreateItem("Settings...")
    TrayItemSetOnEvent($idSettings, "_Tray_OnSettings")
    TrayItemSetState($idSettings, $TRAY_DEFAULT) ; bold: the double click action
    TrayItemSetOnEvent(TrayCreateItem("Reload settings"), "_Tray_OnReload")
    TrayItemSetOnEvent(TrayCreateItem("Retile"), "_Tray_OnRetile")
    ; TrayMenuMode 2 (main script): the check mark is set by _Tray_ShowPaused
    ; only, so it always shows the real state.
    $g_idTrayPause = TrayCreateItem("Pause tiling")
    TrayItemSetOnEvent($g_idTrayPause, "_Tray_OnPause")
    TrayCreateItem("")
    TrayItemSetOnEvent(TrayCreateItem("Exit"), "_Tray_OnExit")

    TraySetOnEvent($TRAY_EVENT_PRIMARYDOUBLE, "_Tray_OnSettings")
EndFunc   ;==>_Tray_Init

Func _Tray_OnSettings()
    _Queue_PushCommand(0, "OpenSettings")
EndFunc   ;==>_Tray_OnSettings

Func _Tray_OnReload()
    _Queue_PushCommand(0, "ReloadConfig")
EndFunc   ;==>_Tray_OnReload

Func _Tray_OnRetile()
    _Queue_PushCommand(0, "Retile")
EndFunc   ;==>_Tray_OnRetile

Func _Tray_OnPause()
    _Queue_PushCommand(0, "TogglePause")
EndFunc   ;==>_Tray_OnPause

; Shows the pause state: check mark in the menu and another tray icon
; (the stock warning icon) while paused. Called by _Core_SetPaused.
Func _Tray_ShowPaused($bPaused)
    If $g_idTrayPause Then TrayItemSetState($g_idTrayPause, ($bPaused ? $TRAY_CHECKED : $TRAY_UNCHECKED))
    If $bPaused Then
        TraySetIcon("warning")
    Else
        TraySetIcon() ; default icon
    EndIf
EndFunc   ;==>_Tray_ShowPaused

Func _Tray_OnExit()
    _Queue_PushCommand(0, "Quit")
EndFunc   ;==>_Tray_OnExit
