#include-once
; =============================================================================
; Config.au3
; Reads TilingWM.ini from the script directory. If the file does not exist it
; is created with default values; missing single values fall back to their
; defaults.
;
; Sections:
;   [General]   Layout, Gap, OuterGap, DebounceMs, DebounceMaxMs,
;               RestoreOnExit, Debug, LogFile
;   [Hotkeys]   <Action>=<AutoIt HotKeySet string>
;   [Rule.<n>]  Process, Class, Action (float | tile | ignore)
; =============================================================================

Global $g_sConfigFile = @ScriptDir & "\TilingWM.ini"

; --- [General] ----------------------------------------------------------------
Global $g_sLayoutName = "fibonacci"
Global $g_iGap = 8
Global $g_iOuterGap = 8
Global $g_iDebounceMs = 120
Global $g_iDebounceMaxMs = 500
Global $g_bRestoreOnExit = False

; --- [Hotkeys] ----------------------------------------------------------------
; [i][0] = action name (resolved to the function _Cmd_<Action>)
; [i][1] = key combination, initialised with the default and overwritten by the INI.
; Modifiers: ^ = Ctrl, ! = Alt, + = Shift, # = Win
Global $g_aHotkeys[7][2] = [ _
        ["MoveLeft", "^!{LEFT}"], _
        ["MoveRight", "^!{RIGHT}"], _
        ["ToggleFloat", "^!f"], _
        ["NextLayout", "^!{SPACE}"], _
        ["Retile", "^!r"], _
        ["DumpState", "^!d"], _
        ["Quit", "^!q"]]

; -----------------------------------------------------------------------------
; Loads the whole configuration (creates the file with defaults if needed).
; -----------------------------------------------------------------------------
Func _Config_Load()
    If Not FileExists($g_sConfigFile) Then _Config_WriteDefault($g_sConfigFile)

    ; Logging first, so that the rest of the loading can be logged.
    $g_bDebug = _Config_ReadInt("General", "Debug", 0, 0, 1) = 1
    Local $sLogFile = StringStripWS(IniRead($g_sConfigFile, "General", "LogFile", ""), 3)
    If $sLogFile <> "" And Not StringInStr($sLogFile, ":") And StringLeft($sLogFile, 2) <> "\\" Then
        $sLogFile = @ScriptDir & "\" & $sLogFile
    EndIf
    _Log_SetFile($sLogFile) ; also writes the messages logged so far

    $g_sLayoutName = StringLower(StringStripWS(IniRead($g_sConfigFile, "General", "Layout", "fibonacci"), 3))
    $g_iGap = _Config_ReadInt("General", "Gap", 8, 0, 200)
    $g_iOuterGap = _Config_ReadInt("General", "OuterGap", 8, 0, 500)
    $g_iDebounceMs = _Config_ReadInt("General", "DebounceMs", 120, 0, 5000)
    $g_iDebounceMaxMs = _Config_ReadInt("General", "DebounceMaxMs", 500, 0, 10000)
    $g_bRestoreOnExit = _Config_ReadInt("General", "RestoreOnExit", 0, 0, 1) = 1

    For $i = 0 To UBound($g_aHotkeys) - 1
        $g_aHotkeys[$i][1] = StringStripWS(IniRead($g_sConfigFile, "Hotkeys", $g_aHotkeys[$i][0], $g_aHotkeys[$i][1]), 3)
    Next

    _Config_LoadRules()
    _LogInfo("Configuration loaded from " & $g_sConfigFile & " (layout=" & $g_sLayoutName & ", gap=" & $g_iGap & _
            ", outer gap=" & $g_iOuterGap & ", rules=" & $g_iRuleCount & ", debug=" & $g_bDebug & ")")
EndFunc   ;==>_Config_Load

; -----------------------------------------------------------------------------
; Reads an integer value, validates it and falls back to the default.
; -----------------------------------------------------------------------------
Func _Config_ReadInt($sSection, $sKey, $iDefault, $iMin, $iMax)
    Local $sValue = StringStripWS(IniRead($g_sConfigFile, $sSection, $sKey, String($iDefault)), 3)
    If Not StringIsInt($sValue) Then
        _LogWarn("Config [" & $sSection & "] " & $sKey & "='" & $sValue & "' is not a number, using " & $iDefault)
        Return $iDefault
    EndIf
    Local $iValue = Int($sValue)
    If $iValue < $iMin Or $iValue > $iMax Then
        _LogWarn("Config [" & $sSection & "] " & $sKey & "=" & $iValue & " is out of range [" & $iMin & ".." & $iMax & "], using " & $iDefault)
        Return $iDefault
    EndIf
    Return $iValue
EndFunc   ;==>_Config_ReadInt

; -----------------------------------------------------------------------------
; Loads all sections named "Rule.<something>" in file order.
; The first matching rule wins.
; -----------------------------------------------------------------------------
Func _Config_LoadRules()
    _Rules_Clear()
    Local $aSections = IniReadSectionNames($g_sConfigFile)
    If @error Then Return
    Local $sProcess, $sClass, $sAction
    For $i = 1 To $aSections[0]
        If Not StringRegExp($aSections[$i], "(?i)^Rule\..+$") Then ContinueLoop
        $sProcess = StringStripWS(IniRead($g_sConfigFile, $aSections[$i], "Process", ""), 3)
        $sClass = StringStripWS(IniRead($g_sConfigFile, $aSections[$i], "Class", ""), 3)
        $sAction = StringStripWS(IniRead($g_sConfigFile, $aSections[$i], "Action", ""), 3)
        If _Rules_Add($sProcess, $sClass, $sAction) Then
            _LogDebug("Rule [" & $aSections[$i] & "] process='" & $sProcess & "' class='" & $sClass & "' -> " & $sAction)
        Else
            _LogWarn("Ignoring invalid rule [" & $aSections[$i] & "]: needs Process and/or Class and Action=float|tile|ignore")
        EndIf
    Next
EndFunc   ;==>_Config_LoadRules

; -----------------------------------------------------------------------------
; Writes a commented default configuration file.
; -----------------------------------------------------------------------------
Func _Config_WriteDefault($sFile)
    Local $hFile = FileOpen($sFile, 2) ; 2 = overwrite
    If $hFile = -1 Then
        _LogWarn("Could not create default configuration file " & $sFile)
        Return False
    EndIf
    FileWrite($hFile, _Config_DefaultText())
    FileClose($hFile)
    _LogInfo("Created default configuration file " & $sFile)
    Return True
EndFunc   ;==>_Config_WriteDefault

Func _Config_DefaultText()
    Local $s = ""
    $s &= "; =============================================================================" & @CRLF
    $s &= "; TilingWM configuration" & @CRLF
    $s &= "; Lines starting with ; are comments. Missing values fall back to defaults." & @CRLF
    $s &= "; Restart TilingWM after changing this file." & @CRLF
    $s &= "; =============================================================================" & @CRLF
    $s &= @CRLF
    $s &= "[General]" & @CRLF
    $s &= "; Layout used at startup. Available in version 1: fibonacci" & @CRLF
    $s &= "Layout=fibonacci" & @CRLF
    $s &= "; Gap in pixels between two adjacent tiles." & @CRLF
    $s &= "Gap=8" & @CRLF
    $s &= "; Gap in pixels between the tiles and the edge of the work area." & @CRLF
    $s &= "OuterGap=8" & @CRLF
    $s &= "; Quiet time in milliseconds before several window events are merged into one re-layout." & @CRLF
    $s &= "DebounceMs=120" & @CRLF
    $s &= "; Maximum delay in milliseconds for a re-layout while events keep arriving." & @CRLF
    $s &= "DebounceMaxMs=500" & @CRLF
    $s &= "; 1 = move all tiled windows back to their original position when TilingWM exits." & @CRLF
    $s &= "RestoreOnExit=0" & @CRLF
    $s &= "; 1 = write detailed DEBUG messages." & @CRLF
    $s &= "Debug=0" & @CRLF
    $s &= "; Log file (relative to the script directory). Empty = console output only." & @CRLF
    $s &= "LogFile=" & @CRLF
    $s &= @CRLF
    $s &= "[Hotkeys]" & @CRLF
    $s &= "; AutoIt HotKeySet syntax: ^ = Ctrl, ! = Alt, + = Shift, # = Win, e.g. ^!{LEFT}" & @CRLF
    $s &= "; Leave a value empty to disable a hotkey." & @CRLF
    For $i = 0 To UBound($g_aHotkeys) - 1
        $s &= $g_aHotkeys[$i][0] & "=" & $g_aHotkeys[$i][1] & @CRLF
    Next
    $s &= @CRLF
    $s &= "; -----------------------------------------------------------------------------" & @CRLF
    $s &= "; Rules: one section per rule, named [Rule.<something>], evaluated top to bottom." & @CRLF
    $s &= ";   Process = executable name, e.g. firefox.exe" & @CRLF
    $s &= ";   Class   = window class name, e.g. MozillaWindowClass" & @CRLF
    $s &= ";   Action  = float  : never tile this window (it stays where you put it)" & @CRLF
    $s &= ";             tile   : tile it even if it looks like a tool window or dialog" & @CRLF
    $s &= ";             ignore : do not manage this window at all" & @CRLF
    $s &= "; Matching is case-insensitive; * and ? are wildcards; an empty field matches" & @CRLF
    $s &= "; everything (but at least one of Process/Class must be set)." & @CRLF
    $s &= "; Window titles are deliberately not used because they change all the time." & @CRLF
    $s &= "; -----------------------------------------------------------------------------" & @CRLF
    $s &= @CRLF
    $s &= "[Rule.1]" & @CRLF
    $s &= "Process=Taskmgr.exe" & @CRLF
    $s &= "Class=" & @CRLF
    $s &= "Action=float" & @CRLF
    $s &= @CRLF
    $s &= "; Example: always keep Firefox floating (remove the ; to enable)." & @CRLF
    $s &= ";[Rule.2]" & @CRLF
    $s &= ";Process=firefox.exe" & @CRLF
    $s &= ";Class=MozillaWindowClass" & @CRLF
    $s &= ";Action=float" & @CRLF
    Return $s
EndFunc   ;==>_Config_DefaultText
