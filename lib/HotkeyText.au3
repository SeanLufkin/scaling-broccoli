#include-once
; =============================================================================
; HotkeyText.au3
; Conversion between AutoIt HotKeySet strings (as stored in TilingWM.ini,
; e.g. "^!{LEFT}") and readable text ("Ctrl+Alt+Left"), and building a
; HotKeySet string from a recorded key press (issue #3).
;
; Everything here is PURE: no Win32 calls. Layout-dependent characters of
; punctuation keys are looked up by the caller (_W32_VkToChar) and passed in.
; =============================================================================

; Virtual-key codes -> HotKeySet name and readable name, for the keys that
; have a {NAME} in HotKeySet syntax (letters, digits, F-keys, numpad digits
; and punctuation are handled in code).
Global Const $HOTKEY_NAMED_KEYS[23][3] = [ _
        [0x25, "LEFT", "Left"], [0x27, "RIGHT", "Right"], [0x26, "UP", "Up"], [0x28, "DOWN", "Down"], _
        [0x08, "BACKSPACE", "Backspace"], [0x09, "TAB", "Tab"], [0x0D, "ENTER", "Enter"], [0x1B, "ESC", "Esc"], _
        [0x20, "SPACE", "Space"], [0x2D, "INS", "Ins"], [0x2E, "DEL", "Del"], [0x24, "HOME", "Home"], _
        [0x23, "END", "End"], [0x21, "PGUP", "PgUp"], [0x22, "PGDN", "PgDn"], [0x13, "PAUSE", "Pause"], _
        [0x2C, "PRINTSCREEN", "PrintScreen"], [0x91, "SCROLLLOCK", "ScrollLock"], _
        [0x6A, "NUMPADMULT", "Num *"], [0x6B, "NUMPADADD", "Num +"], [0x6D, "NUMPADSUB", "Num -"], _
        [0x6E, "NUMPADDOT", "Num ."], [0x6F, "NUMPADDIV", "Num /"]]

; Other spellings HotKeySet accepts for the same keys.
Global Const $HOTKEY_ALIASES[4][2] = [["BS", "BACKSPACE"], ["ESCAPE", "ESC"], ["DELETE", "DEL"], ["INSERT", "INS"]]

; Combinations that Windows itself uses. Readable form -> what it does.
Global Const $HOTKEY_RESERVED[8][2] = [["Alt+Tab", "switches windows"], ["Alt+Shift+Tab", "switches windows"], _
        ["Alt+F4", "closes the window"], ["Alt+Esc", "switches windows"], ["Ctrl+Esc", "opens the start menu"], _
        ["Ctrl+Shift+Esc", "opens the Task Manager"], ["Win+L", "locks the computer"], ["Alt+Space", "opens the window menu"]]

; -----------------------------------------------------------------------------
; Splits a HotKeySet string into its modifiers and the key part ("{LEFT}",
; "f", ","). Returns False if it has no key.
; -----------------------------------------------------------------------------
Func __Hotkey_Parse($sHotkey, ByRef $bCtrl, ByRef $bAlt, ByRef $bShift, ByRef $bWin, ByRef $sKey)
    $bCtrl = False
    $bAlt = False
    $bShift = False
    $bWin = False
    $sKey = ""
    Local $iLen = StringLen($sHotkey), $i = 1
    ; The last character is always (part of) the key, even if it is ^ ! + #.
    While $i < $iLen
        Switch StringMid($sHotkey, $i, 1)
            Case "^"
                $bCtrl = True
            Case "!"
                $bAlt = True
            Case "+"
                $bShift = True
            Case "#"
                $bWin = True
            Case Else
                ExitLoop
        EndSwitch
        $i += 1
    WEnd
    $sKey = StringMid($sHotkey, $i)
    Return $sKey <> ""
EndFunc   ;==>__Hotkey_Parse

; Readable name of the key part of a HotKeySet string, or "" if unknown.
Func __Hotkey_KeyText($sKey)
    If StringLen($sKey) = 1 Then Return StringUpper($sKey)
    If StringLeft($sKey, 1) <> "{" Or StringRight($sKey, 1) <> "}" Or StringLen($sKey) < 3 Then Return ""
    Local $sName = StringUpper(StringMid($sKey, 2, StringLen($sKey) - 2))
    If StringLen($sName) = 1 Then Return $sName ; escaped character, e.g. {+}
    For $i = 0 To UBound($HOTKEY_ALIASES) - 1
        If $sName = $HOTKEY_ALIASES[$i][0] Then $sName = $HOTKEY_ALIASES[$i][1]
    Next
    For $i = 0 To UBound($HOTKEY_NAMED_KEYS) - 1
        If $sName = $HOTKEY_NAMED_KEYS[$i][1] Then Return $HOTKEY_NAMED_KEYS[$i][2]
    Next
    If StringRegExp($sName, "^F([1-9]|1[0-9]|2[0-4])$") Then Return $sName
    If StringRegExp($sName, "^NUMPAD[0-9]$") Then Return "Num " & StringRight($sName, 1)
    If $sName = "APPSKEY" Then Return "Menu"
    Return ""
EndFunc   ;==>__Hotkey_KeyText

; -----------------------------------------------------------------------------
; Readable text of a HotKeySet string: "^!{LEFT}" -> "Ctrl+Alt+Left",
; "^!+," -> "Ctrl+Alt+Shift+,". The modifiers always come in the order
; Ctrl, Alt, Shift, Win, so the text can be compared. "" stays "" (disabled);
; a string that cannot be read is returned unchanged.
; -----------------------------------------------------------------------------
Func _Hotkey_ToText($sHotkey)
    $sHotkey = StringStripWS($sHotkey, 3)
    If $sHotkey = "" Then Return ""
    Local $bCtrl, $bAlt, $bShift, $bWin, $sKey
    If Not __Hotkey_Parse($sHotkey, $bCtrl, $bAlt, $bShift, $bWin, $sKey) Then Return $sHotkey
    Local $sKeyText = __Hotkey_KeyText($sKey)
    If $sKeyText = "" Then Return $sHotkey
    Return ($bCtrl ? "Ctrl+" : "") & ($bAlt ? "Alt+" : "") & ($bShift ? "Shift+" : "") & ($bWin ? "Win+" : "") & $sKeyText
EndFunc   ;==>_Hotkey_ToText

; -----------------------------------------------------------------------------
; HotKeySet string for a recorded key press: virtual-key code $iVk with the
; modifiers. $sChar is the character of a punctuation key on the current
; keyboard layout (from _W32_VkToChar), "" for other keys. Returns "" for
; keys that cannot be used (modifier keys alone, unknown keys).
; -----------------------------------------------------------------------------
Func _Hotkey_FromKey($iVk, $bCtrl, $bAlt, $bShift, $bWin, $sChar = "")
    Local $sKey = ""
    If ($iVk >= 0x41 And $iVk <= 0x5A) Or ($iVk >= 0x30 And $iVk <= 0x39) Then
        $sKey = StringLower(Chr($iVk))
    ElseIf $iVk >= 0x70 And $iVk <= 0x87 Then
        $sKey = "{F" & ($iVk - 0x6F) & "}"
    ElseIf $iVk >= 0x60 And $iVk <= 0x69 Then
        $sKey = "{NUMPAD" & ($iVk - 0x60) & "}"
    ElseIf $iVk = 0x5D Then
        $sKey = "{APPSKEY}"
    Else
        For $i = 0 To UBound($HOTKEY_NAMED_KEYS) - 1
            If $iVk = $HOTKEY_NAMED_KEYS[$i][0] Then
                $sKey = "{" & $HOTKEY_NAMED_KEYS[$i][1] & "}"
                ExitLoop
            EndIf
        Next
        If $sKey = "" And StringLen($sChar) = 1 And Not _Hotkey_IsModifierKey($iVk) Then
            ; Punctuation: HotKeySet takes the character; its own special
            ; characters must be escaped.
            $sKey = (StringInStr("^!+#{}", $sChar) ? "{" & $sChar & "}" : StringLower($sChar))
        EndIf
    EndIf
    If $sKey = "" Then Return ""
    Return ($bCtrl ? "^" : "") & ($bAlt ? "!" : "") & ($bShift ? "+" : "") & ($bWin ? "#" : "") & $sKey
EndFunc   ;==>_Hotkey_FromKey

; True for Shift, Ctrl, Alt and Win (left, right and generic codes).
Func _Hotkey_IsModifierKey($iVk)
    Switch $iVk
        Case 0x10, 0x11, 0x12, 0x5B, 0x5C, 0xA0 To 0xA5
            Return True
    EndSwitch
    Return False
EndFunc   ;==>_Hotkey_IsModifierKey

; -----------------------------------------------------------------------------
; Returns a text if a HotKeySet string must not be used as a global hotkey,
; "" if it is fine: a key without Ctrl, Alt or Win would catch normal typing
; (F-keys and other keys that do not type are allowed alone).
; -----------------------------------------------------------------------------
Func _Hotkey_CheckUsable($sHotkey)
    Local $bCtrl, $bAlt, $bShift, $bWin, $sKey
    If Not __Hotkey_Parse($sHotkey, $bCtrl, $bAlt, $bShift, $bWin, $sKey) Then Return "No key."
    If $bCtrl Or $bAlt Or $bWin Then Return ""
    If StringRegExp($sKey, "(?i)^\{(F[0-9]+|PAUSE|PRINTSCREEN|SCROLLLOCK|INS|HOME|END|PGUP|PGDN)\}$") Then Return ""
    Return "Use Ctrl, Alt or Win with this key, otherwise it can no longer be typed."
EndFunc   ;==>_Hotkey_CheckUsable

; -----------------------------------------------------------------------------
; Warning for combinations that Windows uses itself, "" if none is known.
; -----------------------------------------------------------------------------
Func _Hotkey_ReservedWarning($sHotkey)
    Local $sText = _Hotkey_ToText($sHotkey)
    For $i = 0 To UBound($HOTKEY_RESERVED) - 1
        If $sText = $HOTKEY_RESERVED[$i][0] Then Return $sText & " " & $HOTKEY_RESERVED[$i][1] & " in Windows."
    Next
    If StringInStr($sText, "Win+") Then Return "Windows uses many Win shortcuts; if " & $sText & _
            " is taken, TilingWM reports it after saving."
    Return ""
EndFunc   ;==>_Hotkey_ReservedWarning

; -----------------------------------------------------------------------------
; Finds key combinations that are assigned to more than one action (issue
; #22). $aHotkeys has the layout of $g_aHotkeys: [n][>=2] with the action in
; column 0 and the HotKeySet string in column 1. Combinations are compared in
; readable form (_Hotkey_ToText), like the settings window does, so "^!f",
; "!^f" and "^!F" are the same.
; Returns an array [n]: -1 for an entry that may be registered (first use of
; its combination, or disabled), otherwise the index of the earlier entry
; that already uses the combination.
; -----------------------------------------------------------------------------
Func _Hotkey_FindDuplicates($aHotkeys)
    Local $iCount = UBound($aHotkeys)
    Local $aFirst[_Hotkey_MaxInt(1, $iCount)], $aText[_Hotkey_MaxInt(1, $iCount)]
    For $i = 0 To $iCount - 1
        $aFirst[$i] = -1
        $aText[$i] = _Hotkey_ToText($aHotkeys[$i][1])
        If $aText[$i] = "" Then ContinueLoop
        For $j = 0 To $i - 1
            If $aFirst[$j] = -1 And $aText[$j] = $aText[$i] Then
                $aFirst[$i] = $j
                ExitLoop
            EndIf
        Next
    Next
    Return $aFirst
EndFunc   ;==>_Hotkey_FindDuplicates

; -----------------------------------------------------------------------------
; Readable description of all duplicate combinations, one paragraph per
; combination, "" if there are none. $aHotkeys as in _Hotkey_FindDuplicates,
; with the readable action name in column 2, e.g.:
;   Ctrl+Alt+F is assigned to "Focus window to the left" and "Toggle
;   floating". Only "Focus window to the left" works.
; -----------------------------------------------------------------------------
Func _Hotkey_DuplicatesText($aHotkeys)
    Local $aFirst = _Hotkey_FindDuplicates($aHotkeys)
    Local $sResult = "", $sNames, $iOthers
    For $i = 0 To UBound($aHotkeys) - 1
        If $aFirst[$i] <> -1 Or $aHotkeys[$i][1] = "" Then ContinueLoop
        $sNames = """" & $aHotkeys[$i][2] & """"
        $iOthers = 0
        For $j = $i + 1 To UBound($aHotkeys) - 1
            If $aFirst[$j] <> $i Then ContinueLoop
            $iOthers += 1
            ; "A" and "B"; "A", "B" and "C"
            If $iOthers > 1 Then $sNames = StringReplace($sNames, """ and """, """, """)
            $sNames &= " and """ & $aHotkeys[$j][2] & """"
        Next
        If $iOthers = 0 Then ContinueLoop
        $sResult &= ($sResult = "" ? "" : @CRLF & @CRLF) & _Hotkey_ToText($aHotkeys[$i][1]) & " is assigned to " & $sNames & _
                ". Only """ & $aHotkeys[$i][2] & """ works."
    Next
    Return $sResult
EndFunc   ;==>_Hotkey_DuplicatesText

Func _Hotkey_MaxInt($iA, $iB)
    Return ($iA > $iB ? $iA : $iB)
EndFunc   ;==>_Hotkey_MaxInt

; -----------------------------------------------------------------------------
; Search on the Hotkeys tab of the settings window (issue #23): True if every
; word of $sSearch occurs (case-insensitive, anywhere) in the readable action
; name $sName, the INI action name $sAction, the readable key combination
; of $sHotkey or the group heading $sGroup (issue #26, so searching for a
; heading shows the whole group). An empty search matches every row.
; -----------------------------------------------------------------------------
Func _Hotkey_MatchesSearch($sSearch, $sAction, $sName, $sHotkey, $sGroup = "")
    $sSearch = StringStripWS($sSearch, 7)
    If $sSearch = "" Then Return True
    Local $sHaystack = $sName & @LF & $sAction & @LF & _Hotkey_ToText($sHotkey) & @LF & $sGroup
    Local $aWords = StringSplit($sSearch, " ", 2)
    For $sWord In $aWords
        If Not StringInStr($sHaystack, $sWord) Then Return False
    Next
    Return True
EndFunc   ;==>_Hotkey_MatchesSearch

; -----------------------------------------------------------------------------
; Splits the hotkey groups of the settings window into two columns of about
; the same height (issue #26). $aHotkeys has the layout of
; $CFG_HOTKEY_DEFAULTS; column 3 is the group, rows of a group follow each
; other. A group is never split. Every row is $iRowHeight high, every group
; heading $iHeadHeight. Returns the first row of the second column (the
; number of rows if everything fits in one column, i.e. one group or none).
; -----------------------------------------------------------------------------
Func _Hotkey_SecondColumnStart($aHotkeys, $iRowHeight, $iHeadHeight)
    Local $iRows = UBound($aHotkeys)
    If $iRows = 0 Then Return 0
    Local $iTotal = $iRows * $iRowHeight + _Hotkey_GroupCount($aHotkeys, 0, $iRows) * $iHeadHeight
    Local $iBest = $iRows, $iBestHeight = $iTotal, $iLeft, $iHeight
    For $i = 1 To $iRows - 1
        If $aHotkeys[$i][3] = $aHotkeys[$i - 1][3] Then ContinueLoop ; not the start of a group
        $iLeft = $i * $iRowHeight + _Hotkey_GroupCount($aHotkeys, 0, $i) * $iHeadHeight
        $iHeight = ($iLeft > $iTotal - $iLeft ? $iLeft : $iTotal - $iLeft)
        ; "<=": on a tie the left column gets more (reads top to bottom first).
        If $iHeight <= $iBestHeight Then
            $iBest = $i
            $iBestHeight = $iHeight
        EndIf
    Next
    Return $iBest
EndFunc   ;==>_Hotkey_SecondColumnStart

; Number of groups that start in rows $iFrom .. $iTo - 1.
Func _Hotkey_GroupCount($aHotkeys, $iFrom, $iTo)
    Local $iCount = 0
    For $i = $iFrom To $iTo - 1
        If $i = $iFrom Or $aHotkeys[$i][3] <> $aHotkeys[$i - 1][3] Then $iCount += 1
    Next
    Return $iCount
EndFunc   ;==>_Hotkey_GroupCount
