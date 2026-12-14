#include-once
; =============================================================================
; Commands.au3
; Hotkeys and user commands.
;
; Every hotkey from [Hotkeys] maps to an action name. The hotkey handler only
; enqueues the action name and the active window in the command queue;
; the main loop then calls the function "_Cmd_<Action>" via Call(). Adding a
; new command therefore means: add a _Cmd_ function and a default hotkey in
; $CFG_HOTKEY_DEFAULTS (Config.au3) - no dispatcher changes. Internal commands
; (tray menu, settings window) only need the _Cmd_ function.
; =============================================================================

Global $g_oHotkeyMap = 0   ; key string -> action name
Global $g_sHotkeyConflicts = "" ; readable list of duplicate key combinations ("" = none)

; Commands that still run while the tiling is paused (issue #13); all others
; (moving, focusing, layout changes) are ignored then. Retile also resumes.
Global Const $CMD_ALLOWED_WHILE_PAUSED = "|TogglePause|Retile|DumpState|Quit|OpenSettings|OpenHotkeySettings|ReloadConfig|EnableAutostart|DisableAutostart|"

; -----------------------------------------------------------------------------
; Registers all configured hotkeys.
; A key combination that is assigned to more than one action (also when it is
; written differently, e.g. "^!f" and "!^f", issue #22) is only registered
; for the first action in the order of $CFG_HOTKEY_DEFAULTS; the conflicts
; are described in $g_sHotkeyConflicts.
; Returns a text listing the hotkeys that another program already uses
; ("" = all OK).
; -----------------------------------------------------------------------------
Func _Commands_RegisterHotkeys()
    $g_oHotkeyMap = ObjCreate("Scripting.Dictionary")
    $g_oHotkeyMap.CompareMode = 1
    $g_sHotkeyConflicts = _Hotkey_DuplicatesText($g_aHotkeys)
    Local $aFirst = _Hotkey_FindDuplicates($g_aHotkeys)
    Local $sAction, $sKey, $sFailed = ""
    For $i = 0 To UBound($g_aHotkeys) - 1
        $sAction = $g_aHotkeys[$i][0]
        $sKey = $g_aHotkeys[$i][1]
        If $sKey = "" Then
            _LogInfo("Hotkey for " & $sAction & " is disabled.")
            ContinueLoop
        EndIf
        If $aFirst[$i] <> -1 Then
            _LogWarn("Hotkey " & $sKey & " (" & _Hotkey_ToText($sKey) & ") for " & $sAction & " is already assigned to " & _
                    $g_aHotkeys[$aFirst[$i]][0] & "; ignoring it for " & $sAction & ".")
            ContinueLoop
        EndIf
        If HotKeySet($sKey, "_Commands_OnHotkey") Then
            $g_oHotkeyMap.Item($sKey) = $sAction
            _LogDebug("Hotkey " & $sKey & " -> " & $sAction)
        Else
            _LogWarn("Could not register hotkey " & $sKey & " for " & $sAction & " (already used by another program?).")
            $sFailed &= $sKey & " (" & $sAction & "): used by another program" & @CRLF
        EndIf
    Next
    Return $sFailed
EndFunc   ;==>_Commands_RegisterHotkeys

; Registers the hotkeys and tells the user about problems without the log:
; hotkeys that another program already uses get a tray notification, key
; combinations assigned to more than one action a message window (issue #22,
; non-modal, shown on every start and reload while the conflict exists).
; Must be called from the main loop, after the tray icon exists.
Func _Commands_RegisterHotkeysAndNotify()
    Local $sFailed = _Commands_RegisterHotkeys()
    If $sFailed <> "" Then
        TrayTip("TilingWM: hotkeys not available", $sFailed & _
                "Choose other keys in the settings (double click the tray icon).", 10, 2)
    EndIf
    If $g_sHotkeyConflicts <> "" Then
        _Settings_ShowHotkeyConflicts($g_sHotkeyConflicts)
    Else
        _Settings_CloseHotkeyConflicts() ; fixed in the meantime
    EndIf
EndFunc   ;==>_Commands_RegisterHotkeysAndNotify

Func _Commands_UnregisterHotkeys()
    If Not IsObj($g_oHotkeyMap) Then Return
    Local $aKeys = $g_oHotkeyMap.Keys()
    For $sKey In $aKeys
        HotKeySet($sKey)
    Next
    $g_oHotkeyMap.RemoveAll()
EndFunc   ;==>_Commands_UnregisterHotkeys

; Hotkey handler: enqueue only, the work is done in the main loop.
Func _Commands_OnHotkey()
    If Not IsObj($g_oHotkeyMap) Or Not $g_oHotkeyMap.Exists(@HotKeyPressed) Then Return
    _Queue_PushCommand(_W32_GetForegroundWindow(), $g_oHotkeyMap.Item(@HotKeyPressed))
EndFunc   ;==>_Commands_OnHotkey

; Executes a command by name (called from the main loop).
Func _Commands_Execute($sAction, $hWnd)
    If $g_bPaused And Not StringInStr($CMD_ALLOWED_WHILE_PAUSED, "|" & $sAction & "|") Then
        _LogDebug("Command " & $sAction & " ignored: tiling is paused.")
        Return
    EndIf
    Call("_Cmd_" & $sAction, $hWnd)
    If @error = 0xDEAD And @extended = 0xBEEF Then _LogError("Unknown command: " & $sAction)
EndFunc   ;==>_Commands_Execute

; =============================================================================
; Commands. Signature: _Cmd_<Action>($hWnd) where $hWnd is the window that was
; active when the hotkey was pressed.
; =============================================================================

Func _Cmd_FocusLeft($hWnd)
    _Core_FocusDirection($hWnd, "left")
EndFunc   ;==>_Cmd_FocusLeft

Func _Cmd_FocusRight($hWnd)
    _Core_FocusDirection($hWnd, "right")
EndFunc   ;==>_Cmd_FocusRight

Func _Cmd_FocusUp($hWnd)
    _Core_FocusDirection($hWnd, "up")
EndFunc   ;==>_Cmd_FocusUp

Func _Cmd_FocusDown($hWnd)
    _Core_FocusDirection($hWnd, "down")
EndFunc   ;==>_Cmd_FocusDown

Func _Cmd_MoveLeft($hWnd)
    _Core_MoveDirection($hWnd, "left")
EndFunc   ;==>_Cmd_MoveLeft

Func _Cmd_MoveRight($hWnd)
    _Core_MoveDirection($hWnd, "right")
EndFunc   ;==>_Cmd_MoveRight

Func _Cmd_MoveUp($hWnd)
    _Core_MoveDirection($hWnd, "up")
EndFunc   ;==>_Cmd_MoveUp

Func _Cmd_MoveDown($hWnd)
    _Core_MoveDirection($hWnd, "down")
EndFunc   ;==>_Cmd_MoveDown

Func _Cmd_ToggleFloat($hWnd)
    _Core_ToggleFloat($hWnd)
EndFunc   ;==>_Cmd_ToggleFloat

; Scratchpad (issue #24)
Func _Cmd_MoveToScratchpad($hWnd)
    _Core_MoveToScratchpad($hWnd)
EndFunc   ;==>_Cmd_MoveToScratchpad

Func _Cmd_ToggleScratchpad($hWnd)
    _Core_ToggleScratchpad($hWnd)
EndFunc   ;==>_Cmd_ToggleScratchpad

Func _Cmd_NextLayout($hWnd)
    _Core_NextLayout()
    _Core_ShowLayoutHint($hWnd)
    _Core_Relayout()
EndFunc   ;==>_Cmd_NextLayout

Func _Cmd_PrevLayout($hWnd)
    _Core_PrevLayout()
    _Core_ShowLayoutHint($hWnd)
    _Core_Relayout()
EndFunc   ;==>_Cmd_PrevLayout

Func _Cmd_GrowMaster($hWnd)
    _Core_AdjustRatio($hWnd, $CORE_RATIO_STEP)
EndFunc   ;==>_Cmd_GrowMaster

Func _Cmd_ShrinkMaster($hWnd)
    _Core_AdjustRatio($hWnd, -$CORE_RATIO_STEP)
EndFunc   ;==>_Cmd_ShrinkMaster

Func _Cmd_IncMasters($hWnd)
    _Core_AdjustMasters($hWnd, 1)
EndFunc   ;==>_Cmd_IncMasters

Func _Cmd_DecMasters($hWnd)
    _Core_AdjustMasters($hWnd, -1)
EndFunc   ;==>_Cmd_DecMasters

Func _Cmd_ResetLayout($hWnd)
    _Core_ResetLayoutParams($hWnd)
EndFunc   ;==>_Cmd_ResetLayout

; Manual layout (issue #7)
Func _Cmd_PreselectRight($hWnd)
    _Core_Preselect($hWnd, "right")
EndFunc   ;==>_Cmd_PreselectRight

Func _Cmd_PreselectDown($hWnd)
    _Core_Preselect($hWnd, "down")
EndFunc   ;==>_Cmd_PreselectDown

Func _Cmd_CancelPreselect($hWnd)
    #forceref $hWnd
    If $g_sPreselKey = "" Then Return
    _Core_ClearPreselect()
    _LogInfo("Preselection cancelled.")
EndFunc   ;==>_Cmd_CancelPreselect

Func _Cmd_MoveToPreselection($hWnd)
    If _Core_MoveToPreselection($hWnd) Then _Core_Relayout()
EndFunc   ;==>_Cmd_MoveToPreselection

Func _Cmd_ToggleSplit($hWnd)
    _Core_ToggleSplit($hWnd)
EndFunc   ;==>_Cmd_ToggleSplit

Func _Cmd_Retile($hWnd)
    #forceref $hWnd
    _LogInfo("Manual retile requested.")
    _Core_SetPaused(False) ; Retile also resumes a paused tiling
    _Core_RetryUnmovable()
    _Core_FullRescan()
    _Core_Relayout()
EndFunc   ;==>_Cmd_Retile

; Pauses or resumes the tiling (hotkey and tray menu, issue #13).
Func _Cmd_TogglePause($hWnd)
    #forceref $hWnd
    _Core_SetPaused(Not $g_bPaused)
EndFunc   ;==>_Cmd_TogglePause

Func _Cmd_DumpState($hWnd)
    #forceref $hWnd
    _Core_DumpState()
EndFunc   ;==>_Cmd_DumpState

; Opens the settings window (tray double click / tray menu).
Func _Cmd_OpenSettings($hWnd)
    #forceref $hWnd
    _Settings_Open()
EndFunc   ;==>_Cmd_OpenSettings

; Opens the settings window on the Hotkeys tab (OK in the message about
; duplicate hotkeys, issue #22). Internal command, not a hotkey action.
Func _Cmd_OpenHotkeySettings($hWnd)
    #forceref $hWnd
    _Settings_OpenHotkeysTab()
EndFunc   ;==>_Cmd_OpenHotkeySettings

; -----------------------------------------------------------------------------
; Re-reads TilingWM.ini and applies it without restart: logging, layout, gaps,
; hotkeys and rules (rules are re-evaluated for open windows as well).
; Sent by the settings window after saving and by the tray menu.
; -----------------------------------------------------------------------------
Func _Cmd_ReloadConfig($hWnd)
    #forceref $hWnd
    _LogInfo("Reloading settings.")
    Local $sOldStartLayout = $g_sLayoutName
    _Commands_UnregisterHotkeys()
    _Config_Load()
    _Commands_RegisterHotkeysAndNotify()
    _Core_InitLayoutParams() ; keeps the user's adjustments unless the defaults changed
    ; Switch only if the startup layout was changed, so a layout chosen with
    ; the hotkeys survives saving the settings.
    If $g_sLayoutName <> $sOldStartLayout Then
        _Core_SelectLayout($g_sLayoutName)
        _Core_ShowLayoutHint(_W32_GetForegroundWindow())
    EndIf
    If Not $g_bShowLayoutHint Then _Osd_Hide()
    _Core_ReapplyRules()
    _Core_FullRescan() ; windows that a changed rule now allows
    _Core_Relayout()
    _Core_RefreshAllBorders() ; border colours may have changed
EndFunc   ;==>_Cmd_ReloadConfig

; Start TilingWM with Windows (settings window, first-start question; issue #11).
Func _Cmd_EnableAutostart($hWnd)
    #forceref $hWnd
    If Not _Autostart_Enable() Then TrayTip("TilingWM", "Could not create the autostart shortcut. See the log for details.", 10, 2)
EndFunc   ;==>_Cmd_EnableAutostart

Func _Cmd_DisableAutostart($hWnd)
    #forceref $hWnd
    If Not _Autostart_Disable() Then TrayTip("TilingWM", "Could not delete the autostart shortcut. See the log for details.", 10, 2)
EndFunc   ;==>_Cmd_DisableAutostart

Func _Cmd_Quit($hWnd)
    #forceref $hWnd
    _LogInfo("Quit requested.")
    $g_bRunning = False
EndFunc   ;==>_Cmd_Quit
