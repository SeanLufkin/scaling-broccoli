#include-once
; =============================================================================
; Autostart.au3
; Starts TilingWM with Windows (issue #11) by a shortcut TilingWM.lnk in the
; current user's Startup folder (shell:startup). No registry entries and no
; admin rights; the user can see and delete the shortcut in Explorer.
;
; The state is the shortcut itself, not a value in TilingWM.ini.
; Enabling / disabling is done by the main loop (commands EnableAutostart /
; DisableAutostart), never directly in a GUI handler.
;
; Public functions:
;   _Autostart_ShortcutPath()  -> full path of the shortcut
;   _Autostart_IsEnabled()     -> True if the shortcut exists
;   _Autostart_Target()        -> shortcut target of an existing shortcut or ""
;   _Autostart_PointsHere()    -> True if the shortcut starts this copy
;   _Autostart_Enable()        -> (re)creates the shortcut for this copy
;   _Autostart_Disable()       -> deletes the shortcut
;   _Autostart_Command(...)    -> pure: program + arguments for the shortcut
; =============================================================================

Global Const $AUTOSTART_LINK_NAME = "TilingWM.lnk"

Func _Autostart_ShortcutPath()
    Return @StartupDir & "\" & $AUTOSTART_LINK_NAME
EndFunc   ;==>_Autostart_ShortcutPath

Func _Autostart_IsEnabled()
    Return FileExists(_Autostart_ShortcutPath()) = 1
EndFunc   ;==>_Autostart_IsEnabled

; -----------------------------------------------------------------------------
; Program and arguments that start this copy of TilingWM. Pure function.
; Compiled: the exe itself. As a script: AutoIt3.exe with the quoted script
; path as argument. Returns [program, arguments].
; -----------------------------------------------------------------------------
Func _Autostart_Command($bCompiled, $sAutoItExe, $sScriptPath)
    Local $aCommand[2]
    If $bCompiled Then
        $aCommand[0] = $sScriptPath
        $aCommand[1] = ""
    Else
        $aCommand[0] = $sAutoItExe
        $aCommand[1] = '"' & $sScriptPath & '"'
    EndIf
    Return $aCommand
EndFunc   ;==>_Autostart_Command

; Program + arguments of the existing shortcut as one text, or "".
Func _Autostart_Target()
    If Not _Autostart_IsEnabled() Then Return ""
    Local $aLink = FileGetShortcut(_Autostart_ShortcutPath())
    If @error Then Return ""
    Return StringStripWS($aLink[0] & " " & $aLink[2], 3)
EndFunc   ;==>_Autostart_Target

; True if the shortcut exists and starts exactly this copy.
Func _Autostart_PointsHere()
    If Not _Autostart_IsEnabled() Then Return False
    Local $aCommand = _Autostart_Command(@Compiled = 1, @AutoItExe, @ScriptFullPath)
    Return _Autostart_Target() = StringStripWS($aCommand[0] & " " & $aCommand[1], 3)
EndFunc   ;==>_Autostart_PointsHere

; Creates (or overwrites) the shortcut so that it starts this copy.
Func _Autostart_Enable()
    Local $aCommand = _Autostart_Command(@Compiled = 1, @AutoItExe, @ScriptFullPath)
    Local $sLink = _Autostart_ShortcutPath()
    If Not FileCreateShortcut($aCommand[0], $sLink, @ScriptDir, $aCommand[1], "TilingWM - tiling window manager") Then
        _LogError("Could not create the autostart shortcut " & $sLink)
        Return False
    EndIf
    _LogInfo("Autostart enabled: " & $sLink & " -> " & _Autostart_Target())
    Return True
EndFunc   ;==>_Autostart_Enable

; Deletes the shortcut (nothing to do if it does not exist).
Func _Autostart_Disable()
    Local $sLink = _Autostart_ShortcutPath()
    If Not FileExists($sLink) Then Return True
    If Not FileDelete($sLink) Then
        _LogError("Could not delete the autostart shortcut " & $sLink)
        Return False
    EndIf
    _LogInfo("Autostart disabled: " & $sLink & " deleted.")
    Return True
EndFunc   ;==>_Autostart_Disable
