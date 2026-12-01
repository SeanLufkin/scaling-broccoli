#include-once
; =============================================================================
; Tray.au3
; Tray icon and menu.
;
;   Double click on the icon -> settings window
;   Right click             -> menu: Settings..., Reload settings, Retile, Exit
;
; Like hotkeys, the tray handlers only push a command into the command queue;
; the main loop executes it (see Commands.au3).
; Requires Opt("TrayMenuMode", 3) and Opt("TrayOnEventMode", 1) (main script).
; =============================================================================

#include <TrayConstants.au3>

Func _Tray_Init()
    TraySetClick(8) ; menu on right click only, so a left double click is free

    Local $idSettings = TrayCreateItem("Settings...")
    TrayItemSetOnEvent($idSettings, "_Tray_OnSettings")
    TrayItemSetState($idSettings, $TRAY_DEFAULT) ; bold: the double click action
    TrayItemSetOnEvent(TrayCreateItem("Reload settings"), "_Tray_OnReload")
    TrayItemSetOnEvent(TrayCreateItem("Retile"), "_Tray_OnRetile")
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

Func _Tray_OnExit()
    _Queue_PushCommand(0, "Quit")
EndFunc   ;==>_Tray_OnExit
