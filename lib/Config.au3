#include-once
; =============================================================================
; Config.au3
; Reads TilingWM.ini from the script directory. If the file does not exist it
; is created with default values; missing single values fall back to their
; defaults.
;
; Sections:
;   [General]   Layout, Gap, OuterGap, DebounceMs, DebounceMaxMs,
;               RestoreOnExit, NewWindowMonitor, Debug, LogFile, ActiveBorderColor,
;               InactiveBorderColor, BorderWidth, MasterRatio, MasterCount, DropPreview,
;               ShowLayoutHint, DropAddModifier, ScratchpadWidth, ScratchpadHeight
;   [Hotkeys]   <Action>=<AutoIt HotKeySet string>
;   [Rule.<n>]  Process, Class, Action (float | tile | ignore)
;
; The settings window (SettingsGui.au3) uses the same defaults and ranges and
; writes the file through _Config_Save(); the main loop then applies it with
; the ReloadConfig command.
; =============================================================================

Global $g_sConfigFile = @ScriptDir & "\TilingWM.ini"

; --- Defaults and valid ranges ([General]) -------------------------------------
Global Const $CFG_DEFAULT_LAYOUT = "fibonacci"
Global Const $CFG_DEFAULT_GAP = 8, $CFG_MIN_GAP = 0, $CFG_MAX_GAP = 200
Global Const $CFG_DEFAULT_OUTERGAP = 8, $CFG_MIN_OUTERGAP = 0, $CFG_MAX_OUTERGAP = 500
Global Const $CFG_DEFAULT_DEBOUNCE = 120, $CFG_MIN_DEBOUNCE = 0, $CFG_MAX_DEBOUNCE = 5000
Global Const $CFG_DEFAULT_DEBOUNCEMAX = 500, $CFG_MIN_DEBOUNCEMAX = 0, $CFG_MAX_DEBOUNCEMAX = 10000
Global Const $CFG_DEFAULT_RESTOREONEXIT = 0
; Monitor of new windows: "focused" = monitor of the last active tiled window,
; "application" = where the application opens them (issue #8).
Global Const $CFG_NEWWINDOW_FOCUSED = "focused", $CFG_NEWWINDOW_APPLICATION = "application"
Global Const $CFG_DEFAULT_NEWWINDOWMONITOR = $CFG_NEWWINDOW_FOCUSED
Global Const $CFG_DEFAULT_DEBUG = 0
Global Const $CFG_DEFAULT_LOGFILE = ""
Global Const $CFG_DEFAULT_ACTIVEBORDER = "#3B82F6"  ; "" = no coloured border
Global Const $CFG_DEFAULT_INACTIVEBORDER = ""       ; "" = system default border
Global Const $CFG_DEFAULT_BORDERWIDTH = 4, $CFG_MIN_BORDERWIDTH = 0, $CFG_MAX_BORDERWIDTH = 30
Global Const $CFG_DEFAULT_MASTERRATIO = 50, $CFG_MIN_MASTERRATIO = 10, $CFG_MAX_MASTERRATIO = 90 ; percent
Global Const $CFG_DEFAULT_MASTERCOUNT = 1, $CFG_MIN_MASTERCOUNT = 1, $CFG_MAX_MASTERCOUNT = 10
Global Const $CFG_DEFAULT_DROPPREVIEW = 1 ; highlight the drop target while dragging (issue #10)
Global Const $CFG_DEFAULT_SHOWLAYOUTHINT = 1 ; short on-screen hint when the layout changes (issue #15)
; Modifier key that, held while a window is released over a tile on another
; monitor, adds it to that monitor instead of swapping (issue #20). Only plain
; modifiers: releasing Win opens the Start menu. "off" switches the feature
; off: windows dropped over a tile on another monitor always swap.
Global Const $CFG_DROPMOD_CTRL = "ctrl", $CFG_DROPMOD_SHIFT = "shift", $CFG_DROPMOD_ALT = "alt", $CFG_DROPMOD_OFF = "off"
Global Const $CFG_DROPMOD_ALL = "ctrl|shift|alt|off" ; valid values, in the order of the settings combo box
; Texts shown in the settings combo box, in the same order as $CFG_DROPMOD_ALL.
Global Const $CFG_DROPMOD_LABELS = "Ctrl|Shift|Alt|Off (always swap)"
Global Const $CFG_DEFAULT_DROPADDMODIFIER = $CFG_DROPMOD_CTRL
; Size of a shown scratchpad window in percent of the work area (issue #24).
Global Const $CFG_DEFAULT_SCRATCHWIDTH = 50, $CFG_MIN_SCRATCHWIDTH = 20, $CFG_MAX_SCRATCHWIDTH = 100
Global Const $CFG_DEFAULT_SCRATCHHEIGHT = 60, $CFG_MIN_SCRATCHHEIGHT = 20, $CFG_MAX_SCRATCHHEIGHT = 100

; --- Current values ([General]) --------------------------------------------------
Global $g_sLayoutName = $CFG_DEFAULT_LAYOUT
Global $g_iGap = $CFG_DEFAULT_GAP
Global $g_iOuterGap = $CFG_DEFAULT_OUTERGAP
Global $g_iDebounceMs = $CFG_DEFAULT_DEBOUNCE
Global $g_iDebounceMaxMs = $CFG_DEFAULT_DEBOUNCEMAX
Global $g_bRestoreOnExit = False
Global $g_sNewWindowMonitor = $CFG_DEFAULT_NEWWINDOWMONITOR
Global $g_sLogFileSetting = ""   ; LogFile as written in the INI (before path resolution)
; Border colours: text as in the INI ("#RRGGBB" or "") and the RGB value
; (0xRRGGBB, -1 = not set).
Global $g_sActiveBorderColor = $CFG_DEFAULT_ACTIVEBORDER
Global $g_sInactiveBorderColor = $CFG_DEFAULT_INACTIVEBORDER
Global $g_iActiveBorderRgb = -1
Global $g_iInactiveBorderRgb = -1
Global $g_iBorderWidth = $CFG_DEFAULT_BORDERWIDTH  ; wide frame in px, 0 = thin native border only
Global $g_iMasterRatioPct = $CFG_DEFAULT_MASTERRATIO ; default share of the main area (%)
Global $g_iMasterCount = $CFG_DEFAULT_MASTERCOUNT    ; default number of windows in the main area
Global $g_bDropPreview = ($CFG_DEFAULT_DROPPREVIEW = 1)
Global $g_bShowLayoutHint = ($CFG_DEFAULT_SHOWLAYOUTHINT = 1)
Global $g_sDropAddModifier = $CFG_DEFAULT_DROPADDMODIFIER
Global $g_iScratchWidthPct = $CFG_DEFAULT_SCRATCHWIDTH   ; scratchpad window width (% of the work area)
Global $g_iScratchHeightPct = $CFG_DEFAULT_SCRATCHHEIGHT ; scratchpad window height (% of the work area)

; --- [Hotkeys] ----------------------------------------------------------------
; [i][0] = action name (resolved to the function _Cmd_<Action>)
; [i][1] = default key combination
; [i][2] = description (settings window)
; [i][3] = group heading in the Hotkeys tab of the settings window; rows of a
;          group must follow each other (issue #26)
; Modifiers: ^ = Ctrl, ! = Alt, + = Shift, # = Win
; Note: on many keyboard layouts (e.g. German) Ctrl+Alt is the same as AltGr.
; Ctrl+Alt+<key> must therefore not use keys that type a character with AltGr
; (German: Q = @, E = EUR, M = micro, 2 3 7 8 9 0 sharp-s + <), or that
; character can no longer be typed.
; Convention of tiling window managers: modifier + arrow moves the focus,
; modifier + Shift + arrow moves the window.
Global Const $CFG_HOTKEY_DEFAULTS[27][4] = [ _
        ["FocusLeft", "^!{LEFT}", "Focus window to the left", "Focus"], _
        ["FocusRight", "^!{RIGHT}", "Focus window to the right", "Focus"], _
        ["FocusUp", "^!{UP}", "Focus window above", "Focus"], _
        ["FocusDown", "^!{DOWN}", "Focus window below", "Focus"], _
        ["MoveLeft", "^!+{LEFT}", "Swap with window to the left", "Swap windows"], _
        ["MoveRight", "^!+{RIGHT}", "Swap with window to the right", "Swap windows"], _
        ["MoveUp", "^!+{UP}", "Swap with window above", "Swap windows"], _
        ["MoveDown", "^!+{DOWN}", "Swap with window below", "Swap windows"], _
        ["ToggleFloat", "^!f", "Toggle floating", "Windows"], _
        ["ToggleScratchpad", "^!s", "Show / hide the scratchpad", "Windows"], _
        ["MoveToScratchpad", "^!+s", "Move window to the scratchpad", "Windows"], _
        ["NextLayout", "^!l", "Next layout", "Layout and split"], _
        ["PrevLayout", "^!+l", "Previous layout", "Layout and split"], _
        ["ShrinkMaster", "^!,", "Smaller main area", "Layout and split"], _
        ["GrowMaster", "^!.", "Larger main area", "Layout and split"], _
        ["DecMasters", "^!+,", "Fewer windows in the main area", "Layout and split"], _
        ["IncMasters", "^!+.", "More windows in the main area", "Layout and split"], _
        ["ResetLayout", "^!{BACKSPACE}", "Reset the layout split", "Layout and split"], _
        ["PreselectRight", "^!h", "Manual: next window to the right", "Manual layout"], _
        ["PreselectDown", "^!v", "Manual: next window below", "Manual layout"], _
        ["CancelPreselect", "^!{ESC}", "Manual: cancel preselection", "Manual layout"], _
        ["MoveToPreselection", "^!p", "Manual: move window to preselection", "Manual layout"], _
        ["ToggleSplit", "^!t", "Manual: toggle split direction", "Manual layout"], _
        ["Retile", "^!r", "Rescan and re-tile", "Other"], _
        ["TogglePause", "^!+p", "Pause / resume tiling", "Other"], _
        ["DumpState", "^!d", "Write state to the log", "Other"], _
        ["Quit", "^!+q", "Quit TilingWM", "Other"]]
; Current hotkeys, same layout; column 1 is overwritten by the INI file.
Global $g_aHotkeys = $CFG_HOTKEY_DEFAULTS

; One-time migration of INI files written before the focus hotkeys existed
; (version < 0.5.0): there, Ctrl+Alt+Left/Right moved the window. If such a
; file still has these old defaults, they are changed to the new defaults
; (Ctrl+Alt+Shift+Left/Right) so that they do not collide with the focus
; hotkeys. Files that already contain FocusLeft are left alone.
; [i][0] = action, [i][1] = old default, [i][2] = new default
Global Const $CFG_HOTKEY_MIGRATIONS[2][3] = [ _
        ["MoveLeft", "^!{LEFT}", "^!+{LEFT}"], _
        ["MoveRight", "^!{RIGHT}", "^!+{RIGHT}"]]
Global Const $CFG_HOTKEY_MIGRATION_MARKER = "FocusLeft"

; -----------------------------------------------------------------------------
; Loads the whole configuration (creates the file with defaults if needed).
; -----------------------------------------------------------------------------
Func _Config_Load()
    If Not FileExists($g_sConfigFile) Then _Config_WriteDefault($g_sConfigFile)

    ; Logging first, so that the rest of the loading can be logged.
    $g_bDebug = _Config_ReadInt("General", "Debug", $CFG_DEFAULT_DEBUG, 0, 1) = 1
    $g_sLogFileSetting = StringStripWS(IniRead($g_sConfigFile, "General", "LogFile", $CFG_DEFAULT_LOGFILE), 3)
    Local $sLogFile = _Config_ResolveLogFile($g_sLogFileSetting, @ScriptDir)
    If @error Then _LogWarn("Config [General] LogFile='" & $g_sLogFileSetting & "' is not allowed (only a file name " & _
            "ending in .log or .txt, written to the TilingWM folder), no log file is written")
    ; The log file is only written with debug logging, so a file name left in
    ; the settings does not keep a log growing in normal use.
    _Log_SetFile($g_bDebug ? $sLogFile : "") ; also writes the messages logged so far

    $g_sLayoutName = StringLower(StringStripWS(IniRead($g_sConfigFile, "General", "Layout", $CFG_DEFAULT_LAYOUT), 3))
    $g_iGap = _Config_ReadInt("General", "Gap", $CFG_DEFAULT_GAP, $CFG_MIN_GAP, $CFG_MAX_GAP)
    $g_iOuterGap = _Config_ReadInt("General", "OuterGap", $CFG_DEFAULT_OUTERGAP, $CFG_MIN_OUTERGAP, $CFG_MAX_OUTERGAP)
    $g_iDebounceMs = _Config_ReadInt("General", "DebounceMs", $CFG_DEFAULT_DEBOUNCE, $CFG_MIN_DEBOUNCE, $CFG_MAX_DEBOUNCE)
    $g_iDebounceMaxMs = _Config_ReadInt("General", "DebounceMaxMs", $CFG_DEFAULT_DEBOUNCEMAX, $CFG_MIN_DEBOUNCEMAX, $CFG_MAX_DEBOUNCEMAX)
    $g_bRestoreOnExit = _Config_ReadInt("General", "RestoreOnExit", $CFG_DEFAULT_RESTOREONEXIT, 0, 1) = 1
    $g_sNewWindowMonitor = StringLower(StringStripWS(IniRead($g_sConfigFile, "General", "NewWindowMonitor", $CFG_DEFAULT_NEWWINDOWMONITOR), 3))
    If $g_sNewWindowMonitor <> $CFG_NEWWINDOW_FOCUSED And $g_sNewWindowMonitor <> $CFG_NEWWINDOW_APPLICATION Then
        _LogWarn("Config [General] NewWindowMonitor='" & $g_sNewWindowMonitor & "' is not '" & $CFG_NEWWINDOW_FOCUSED & "' or '" & _
                $CFG_NEWWINDOW_APPLICATION & "', using '" & $CFG_DEFAULT_NEWWINDOWMONITOR & "'")
        $g_sNewWindowMonitor = $CFG_DEFAULT_NEWWINDOWMONITOR
    EndIf
    $g_sActiveBorderColor = _Config_ReadColor("ActiveBorderColor", $CFG_DEFAULT_ACTIVEBORDER)
    $g_sInactiveBorderColor = _Config_ReadColor("InactiveBorderColor", $CFG_DEFAULT_INACTIVEBORDER)
    $g_iActiveBorderRgb = _Config_ColorToRgb($g_sActiveBorderColor)
    $g_iInactiveBorderRgb = _Config_ColorToRgb($g_sInactiveBorderColor)
    $g_iBorderWidth = _Config_ReadInt("General", "BorderWidth", $CFG_DEFAULT_BORDERWIDTH, $CFG_MIN_BORDERWIDTH, $CFG_MAX_BORDERWIDTH)
    $g_iMasterRatioPct = _Config_ReadInt("General", "MasterRatio", $CFG_DEFAULT_MASTERRATIO, $CFG_MIN_MASTERRATIO, $CFG_MAX_MASTERRATIO)
    $g_iMasterCount = _Config_ReadInt("General", "MasterCount", $CFG_DEFAULT_MASTERCOUNT, $CFG_MIN_MASTERCOUNT, $CFG_MAX_MASTERCOUNT)
    $g_bDropPreview = _Config_ReadInt("General", "DropPreview", $CFG_DEFAULT_DROPPREVIEW, 0, 1) = 1
    $g_bShowLayoutHint = _Config_ReadInt("General", "ShowLayoutHint", $CFG_DEFAULT_SHOWLAYOUTHINT, 0, 1) = 1
    $g_sDropAddModifier = StringLower(StringStripWS(IniRead($g_sConfigFile, "General", "DropAddModifier", $CFG_DEFAULT_DROPADDMODIFIER), 3))
    If Not _Config_IsValidDropModifier($g_sDropAddModifier) Then
        _LogWarn("Config [General] DropAddModifier='" & $g_sDropAddModifier & "' is not one of " & _
                StringReplace($CFG_DROPMOD_ALL, "|", ", ") & ", using '" & $CFG_DEFAULT_DROPADDMODIFIER & "'")
        $g_sDropAddModifier = $CFG_DEFAULT_DROPADDMODIFIER
    EndIf
    $g_iScratchWidthPct = _Config_ReadInt("General", "ScratchpadWidth", $CFG_DEFAULT_SCRATCHWIDTH, $CFG_MIN_SCRATCHWIDTH, $CFG_MAX_SCRATCHWIDTH)
    $g_iScratchHeightPct = _Config_ReadInt("General", "ScratchpadHeight", $CFG_DEFAULT_SCRATCHHEIGHT, $CFG_MIN_SCRATCHHEIGHT, $CFG_MAX_SCRATCHHEIGHT)

    _Config_MigrateHotkeys()
    For $i = 0 To UBound($g_aHotkeys) - 1
        $g_aHotkeys[$i][1] = StringStripWS(IniRead($g_sConfigFile, "Hotkeys", $g_aHotkeys[$i][0], $CFG_HOTKEY_DEFAULTS[$i][1]), 3)
    Next

    _Config_LoadRules()
    _LogInfo("Configuration loaded from " & $g_sConfigFile & " (layout=" & $g_sLayoutName & ", gap=" & $g_iGap & _
            ", outer gap=" & $g_iOuterGap & ", rules=" & $g_iRuleCount & ", debug=" & $g_bDebug & ")")
EndFunc   ;==>_Config_Load

; -----------------------------------------------------------------------------
; True if $sValue (already lower case and trimmed) is a valid DropAddModifier.
; -----------------------------------------------------------------------------
Func _Config_IsValidDropModifier($sValue)
    If $sValue = "" Then Return False
    Local $aValid = StringSplit($CFG_DROPMOD_ALL, "|", 2)
    For $sValid In $aValid
        If $sValue == $sValid Then Return True
    Next
    Return False
EndFunc   ;==>_Config_IsValidDropModifier

; -----------------------------------------------------------------------------
; Settings combo box text for a DropAddModifier value and back (same position
; in $CFG_DROPMOD_ALL and $CFG_DROPMOD_LABELS). Unknown input returns the
; default with @error = 1. Pure functions.
; -----------------------------------------------------------------------------
Func _Config_DropModifierLabel($sValue)
    ; A user function's @error does not survive its plain Return: pass it on.
    Local $sResult = __Config_MapItem($sValue, $CFG_DROPMOD_ALL, $CFG_DROPMOD_LABELS, $CFG_DEFAULT_DROPADDMODIFIER)
    Return SetError(@error, 0, $sResult)
EndFunc   ;==>_Config_DropModifierLabel

Func _Config_DropModifierFromLabel($sLabel)
    ; A user function's @error does not survive its plain Return: pass it on.
    Local $sResult = __Config_MapItem($sLabel, $CFG_DROPMOD_LABELS, $CFG_DROPMOD_ALL, $CFG_DEFAULT_DROPADDMODIFIER)
    Return SetError(@error, 0, $sResult)
EndFunc   ;==>_Config_DropModifierFromLabel

; Item of $sTo at the position of $sItem in $sFrom (both "|"-separated, same
; order as $CFG_DROPMOD_ALL). Not found: the item of $sTo at the position of
; the value $sDefault, with @error = 1.
Func __Config_MapItem($sItem, $sFrom, $sTo, $sDefault)
    Local $aFrom = StringSplit($sFrom, "|", 2), $aTo = StringSplit($sTo, "|", 2)
    For $i = 0 To UBound($aFrom) - 1
        If $aFrom[$i] = $sItem Then Return $aTo[$i]
    Next
    ; Not found: the entry for the default value.
    Local $aValues = StringSplit($CFG_DROPMOD_ALL, "|", 2)
    For $i = 0 To UBound($aValues) - 1
        If $aValues[$i] = $sDefault Then Return SetError(1, 0, $aTo[$i])
    Next
    Return SetError(1, 0, $sDefault)
EndFunc   ;==>__Config_MapItem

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
; See $CFG_HOTKEY_MIGRATIONS. Writes the migrated values (and the new focus
; hotkeys, as the marker) to the INI file so the migration happens only once.
; -----------------------------------------------------------------------------
Func _Config_MigrateHotkeys()
    Local Const $sMissing = "<missing>"
    If IniRead($g_sConfigFile, "Hotkeys", $CFG_HOTKEY_MIGRATION_MARKER, $sMissing) <> $sMissing Then Return
    Local $sValue
    For $i = 0 To UBound($CFG_HOTKEY_MIGRATIONS) - 1
        $sValue = StringStripWS(IniRead($g_sConfigFile, "Hotkeys", $CFG_HOTKEY_MIGRATIONS[$i][0], $sMissing), 3)
        If $sValue = $CFG_HOTKEY_MIGRATIONS[$i][1] Then
            IniWrite($g_sConfigFile, "Hotkeys", $CFG_HOTKEY_MIGRATIONS[$i][0], $CFG_HOTKEY_MIGRATIONS[$i][2])
            _LogInfo("Hotkey " & $CFG_HOTKEY_MIGRATIONS[$i][0] & " changed from " & $CFG_HOTKEY_MIGRATIONS[$i][1] & " to " & _
                    $CFG_HOTKEY_MIGRATIONS[$i][2] & " (Ctrl+Alt+arrow keys now move the focus).")
        EndIf
    Next
    ; Write the default of every action that is not in the file yet.
    For $i = 0 To UBound($CFG_HOTKEY_DEFAULTS) - 1
        If IniRead($g_sConfigFile, "Hotkeys", $CFG_HOTKEY_DEFAULTS[$i][0], $sMissing) = $sMissing Then
            IniWrite($g_sConfigFile, "Hotkeys", $CFG_HOTKEY_DEFAULTS[$i][0], $CFG_HOTKEY_DEFAULTS[$i][1])
        EndIf
    Next
EndFunc   ;==>_Config_MigrateHotkeys

; -----------------------------------------------------------------------------
; Normalises a colour value to "#RRGGBB". Accepts "#RRGGBB", "RRGGBB" and
; "0xRRGGBB" (case-insensitive). "" stays "" (= not set). Sets @error for
; invalid values. Pure function.
; -----------------------------------------------------------------------------
Func _Config_NormalizeColor($sValue)
    $sValue = StringStripWS($sValue, 8)
    If $sValue = "" Then Return ""
    Local $aMatch = StringRegExp($sValue, "(?i)^(?:#|0x)?([0-9a-f]{6})$", 1)
    If @error Then Return SetError(1, 0, "")
    Return "#" & StringUpper($aMatch[0])
EndFunc   ;==>_Config_NormalizeColor

; -----------------------------------------------------------------------------
; Turns the LogFile setting into the full path of the log file (issue #17).
; Only a plain file name ending in .log or .txt is accepted; the file is always
; put into $sBaseDir (the TilingWM folder). Directory parts, drive letters,
; UNC paths, ".." and reserved device names are rejected, so a changed INI file
; cannot make an elevated TilingWM write to or rename files elsewhere.
; Returns the full path, "" for an empty setting, or "" with @error = 1 if the
; value is not allowed. Pure function.
; -----------------------------------------------------------------------------
Func _Config_ResolveLogFile($sSetting, $sBaseDir)
    Local $sName = StringStripWS($sSetting, 3)
    If $sName = "" Then Return ""
    If StringInStr($sName, "..") Then Return SetError(1, 0, "")
    ; No path separators, drive/stream colons, wildcards or control characters.
    If StringRegExp($sName, '[\\/:*?"<>|\x00-\x1F]') Then Return SetError(1, 0, "")
    If Not StringRegExp($sName, "(?i)^.+\.(log|txt)$") Then Return SetError(1, 0, "")
    If StringRegExp($sName, "(?i)^(con|prn|aux|nul|com[0-9]|lpt[0-9])(\.|$)") Then Return SetError(1, 0, "")
    If StringRight($sBaseDir, 1) = "\" Then $sBaseDir = StringTrimRight($sBaseDir, 1)
    Return $sBaseDir & "\" & $sName
EndFunc   ;==>_Config_ResolveLogFile

; "#RRGGBB" -> 0xRRGGBB, "" -> -1. Pure function.
Func _Config_ColorToRgb($sColor)
    If $sColor = "" Then Return -1
    Return Dec(StringTrimLeft($sColor, 1))
EndFunc   ;==>_Config_ColorToRgb

; Reads a colour from [General]; invalid values fall back to the default.
Func _Config_ReadColor($sKey, $sDefault)
    Local $sValue = IniRead($g_sConfigFile, "General", $sKey, $sDefault)
    Local $sColor = _Config_NormalizeColor($sValue)
    If @error Then
        _LogWarn("Config [General] " & $sKey & "='" & $sValue & "' is not a colour (#RRGGBB), using '" & $sDefault & "'")
        Return $sDefault
    EndIf
    Return $sColor
EndFunc   ;==>_Config_ReadColor

; -----------------------------------------------------------------------------
; Checks a text value for an integer in [$iMin..$iMax] (used by the settings
; window before saving). Returns True if valid.
; -----------------------------------------------------------------------------
Func _Config_IsValidInt($sValue, $iMin, $iMax)
    $sValue = StringStripWS($sValue, 3)
    If Not StringIsInt($sValue) Then Return False
    Return Int($sValue) >= $iMin And Int($sValue) <= $iMax
EndFunc   ;==>_Config_IsValidInt

; -----------------------------------------------------------------------------
; Writes settings to the INI file (values must be validated by the caller).
;   $oGeneral   Scripting.Dictionary: key name in [General] -> value
;   $aHotkeys   [n][2+] array: action name, key combination
;   $aRules     [n][3] array: process, class, action; $iRuleCount valid rows
; Existing comments in the file are kept. All [Rule.*] sections are replaced
; by [Rule.1] .. [Rule.<n>] in the given order. Returns False on write errors.
; -----------------------------------------------------------------------------
Func _Config_Save($oGeneral, $aHotkeys, $aRules, $iRuleCount)
    If Not FileExists($g_sConfigFile) Then _Config_WriteDefault($g_sConfigFile)
    Local $bOk = True, $aKeys = $oGeneral.Keys()
    For $sKey In $aKeys
        If Not IniWrite($g_sConfigFile, "General", $sKey, $oGeneral.Item($sKey)) Then $bOk = False
    Next
    For $i = 0 To UBound($aHotkeys) - 1
        If Not IniWrite($g_sConfigFile, "Hotkeys", $aHotkeys[$i][0], $aHotkeys[$i][1]) Then $bOk = False
    Next

    ; Replace all rule sections.
    Local $aSections = IniReadSectionNames($g_sConfigFile)
    If Not @error Then
        For $i = 1 To $aSections[0]
            If StringRegExp($aSections[$i], "(?i)^Rule\..+$") Then IniDelete($g_sConfigFile, $aSections[$i])
        Next
    EndIf
    Local $sSection
    For $i = 0 To $iRuleCount - 1
        $sSection = "Rule." & ($i + 1)
        If Not IniWrite($g_sConfigFile, $sSection, "Process", $aRules[$i][0]) Then $bOk = False
        If Not IniWrite($g_sConfigFile, $sSection, "Class", $aRules[$i][1]) Then $bOk = False
        If Not IniWrite($g_sConfigFile, $sSection, "Action", $aRules[$i][2]) Then $bOk = False
    Next
    If $bOk Then
        _LogInfo("Settings saved to " & $g_sConfigFile)
    Else
        _LogError("Could not write all settings to " & $g_sConfigFile)
    EndIf
    Return $bOk
EndFunc   ;==>_Config_Save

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
    $s &= "; Easier: double click the TilingWM tray icon to open the settings window." & @CRLF
    $s &= "; After editing this file by hand, use 'Reload settings' in the tray menu." & @CRLF
    $s &= "; =============================================================================" & @CRLF
    $s &= @CRLF
    $s &= "[General]" & @CRLF
    $s &= "; Layout used at startup: fibonacci, master-stack, wide, centered-master, columns, rows, grid, monocle, manual" & @CRLF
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
    $s &= "; Monitor for windows that open while TilingWM runs: focused = the monitor of the" & @CRLF
    $s &= "; last active tiled window (or the empty monitor chosen with the focus hotkeys or a" & @CRLF
    $s &= "; click on its desktop), application = where the application opens them." & @CRLF
    $s &= "NewWindowMonitor=" & $CFG_DEFAULT_NEWWINDOWMONITOR & @CRLF
    $s &= "; 1 = write detailed DEBUG messages." & @CRLF
    $s &= "Debug=0" & @CRLF
    $s &= "; Log file name only (e.g. TilingWM.log, must end in .log or .txt), written to the" & @CRLF
    $s &= "; TilingWM folder. Only written with Debug=1." & @CRLF
    $s &= "; At 1 MB it is renamed to <name>.old and a new file is started." & @CRLF
    $s &= "LogFile=" & @CRLF
    $s &= "; Coloured border around the active window (Windows 11), as #RRGGBB. Empty = off." & @CRLF
    $s &= "ActiveBorderColor=" & $CFG_DEFAULT_ACTIVEBORDER & @CRLF
    $s &= "; Border colour of the other managed windows, as #RRGGBB. Empty = Windows default." & @CRLF
    $s &= "InactiveBorderColor=" & $CFG_DEFAULT_INACTIVEBORDER & @CRLF
    $s &= "; Thickness in pixels of the frame around the active window (drawn in the gap" & @CRLF
    $s &= "; between windows, so keep it <= Gap). 0 = only the thin Windows 11 border." & @CRLF
    $s &= "BorderWidth=" & $CFG_DEFAULT_BORDERWIDTH & @CRLF
    $s &= "; Default share of the main area in percent (master-stack, wide, centered-master," & @CRLF
    $s &= "; first split of fibonacci). Adjustable at runtime with hotkeys or the mouse." & @CRLF
    $s &= "MasterRatio=" & $CFG_DEFAULT_MASTERRATIO & @CRLF
    $s &= "; Default number of windows in the main area (master-stack, wide, centered-master)." & @CRLF
    $s &= "MasterCount=" & $CFG_DEFAULT_MASTERCOUNT & @CRLF
    $s &= "; 1 = while a tiled window is dragged, highlight the tile it would swap with" & @CRLF
    $s &= "; (or the monitor it would join) if the mouse is released there." & @CRLF
    $s &= "DropPreview=" & $CFG_DEFAULT_DROPPREVIEW & @CRLF
    $s &= "; 1 = show the layout name (or the new split) briefly in the middle of the monitor" & @CRLF
    $s &= "; when it is changed with a hotkey or in the settings." & @CRLF
    $s &= "ShowLayoutHint=" & $CFG_DEFAULT_SHOWLAYOUTHINT & @CRLF
    $s &= "; Key held while releasing a dragged window over a window on another monitor:" & @CRLF
    $s &= "; the dragged window is added to that monitor instead of swapping places." & @CRLF
    $s &= "; ctrl, shift, alt, or off (= always swap places)." & @CRLF
    $s &= "DropAddModifier=" & $CFG_DEFAULT_DROPADDMODIFIER & @CRLF
    $s &= "; Size of a scratchpad window in percent of the work area (" & $CFG_MIN_SCRATCHWIDTH & "-" & $CFG_MAX_SCRATCHWIDTH & ")." & @CRLF
    $s &= "; It is always shown centred on the monitor of the active window." & @CRLF
    $s &= "ScratchpadWidth=" & $CFG_DEFAULT_SCRATCHWIDTH & @CRLF
    $s &= "ScratchpadHeight=" & $CFG_DEFAULT_SCRATCHHEIGHT & @CRLF
    $s &= @CRLF
    $s &= "[Hotkeys]" & @CRLF
    $s &= "; AutoIt HotKeySet syntax: ^ = Ctrl, ! = Alt, + = Shift, # = Win, e.g. ^!{LEFT}" & @CRLF
    $s &= "; Leave a value empty to disable a hotkey." & @CRLF
    $s &= "; Ctrl+Alt is AltGr on many keyboards: avoid keys that type a character with AltGr" & @CRLF
    $s &= "; (German layout: Q = @, E, M, 2, 3, 7, 8, 9, 0, sharp-s, +, <)." & @CRLF
    For $i = 0 To UBound($CFG_HOTKEY_DEFAULTS) - 1
        $s &= $CFG_HOTKEY_DEFAULTS[$i][0] & "=" & $CFG_HOTKEY_DEFAULTS[$i][1] & @CRLF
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
