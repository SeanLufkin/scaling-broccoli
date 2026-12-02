#include-once
; =============================================================================
; Filter.au3
; Detection layer: decides which windows are tileable, and evaluates the
; rules from the INI file.
;
; Public functions:
;   _Filter_Check($hWnd)       -> "" if the window is a tiling candidate,
;                                 otherwise a human readable reason.
;   _Filter_IsCandidate($hWnd) -> True/False wrapper around _Filter_Check.
;   _IsTileable($hWnd)         -> candidate AND not floating (manual or rule).
;   _Filter_IsPresent($hWnd)   -> window currently occupies screen space
;                                 (exists, visible, not minimized, not cloaked).
;   _Rules_Match($sProcess, $sClass) -> action of the first matching rule or "".
;   _Filter_ListRuleTargets()  -> open windows a rule can apply to (settings).
;
; All functions are side-effect free and can be tested individually.
; =============================================================================

; --- Rule actions ---------------------------------------------------------------
Global Const $RULE_ACTION_FLOAT = "float"   ; never tile, leave where it is
Global Const $RULE_ACTION_TILE = "tile"     ; tile even if it looks like a tool window / dialog
Global Const $RULE_ACTION_IGNORE = "ignore" ; do not manage at all

; Rules: [i][0] = process pattern, [i][1] = class pattern, [i][2] = action
Global $g_aRules[1][3]
Global $g_iRuleCount = 0

; Window classes that belong to the Windows shell and are never managed.
; Delimited by "|" so that a simple StringInStr lookup works (case-insensitive).
Global Const $FILTER_SHELL_CLASSES = "|Shell_TrayWnd|Shell_SecondaryTrayWnd|Progman|WorkerW|" & _
        "Windows.UI.Core.CoreWindow|tooltips_class32|#32768|NotifyIconOverflowWindow|" & _
        "TopLevelWindowForOverflowXamlIsland|XamlExplorerHostIslandWindow|MultitaskingViewFrame|" & _
        "ForegroundStaging|Shell_InputSwitchTopLevelWindow|Xaml_WindowedPopupClass|SysShadow|" & _
        "TaskListThumbnailWnd|DV2ControlHost|Windows.Internal.Shell.TabProxyWindow|" & _
        "Ghost|" ; "Not Responding" stand-in that DWM shows for hung applications

; Dialog box class (excluded unless a "tile" rule matches).
Global Const $FILTER_DIALOG_CLASS = "#32770"

; =============================================================================
; Filter
; =============================================================================

; -----------------------------------------------------------------------------
; Checks all structural conditions for tiling. Returns "" if the window is a
; candidate, otherwise the reason why it is not (useful for debug logs).
; Floating status is NOT checked here (see _IsTileable).
; -----------------------------------------------------------------------------
Func _Filter_Check($hWnd)
    If Not IsHWnd($hWnd) Or Not _W32_IsWindow($hWnd) Then Return "not a window"
    If Not _W32_IsWindowVisible($hWnd) Then Return "not visible"
    If _W32_IsIconic($hWnd) Then Return "minimized"

    Local $iStyle = _W32_GetWindowLong($hWnd, $W32_GWL_STYLE)
    Local $iExStyle = _W32_GetWindowLong($hWnd, $W32_GWL_EXSTYLE)
    If BitAND($iStyle, $W32_WS_CHILD) Then Return "child window"
    If _W32_HasOwner($hWnd) Then Return "has an owner window"
    If WinGetTitle($hWnd) = "" Then Return "no title"
    If WinGetProcess($hWnd) = @AutoItPID Then Return "own process"

    Local $sClass = _W32_GetClassName($hWnd)
    If _Filter_IsShellClass($sClass) Then Return "shell window (" & $sClass & ")"
    If _W32_IsCloaked($hWnd) Then Return "cloaked"

    ; Rules can exclude windows completely or force tiling of windows that
    ; would otherwise be rejected below.
    Local $sAction = _Rules_Match(_W32_GetProcessName($hWnd), $sClass)
    If $sAction = $RULE_ACTION_IGNORE Then Return "ignored by rule"
    If $sAction <> $RULE_ACTION_TILE Then
        If BitAND($iExStyle, $W32_WS_EX_TOOLWINDOW) Then Return "tool window"
        If BitAND($iExStyle, $W32_WS_EX_NOACTIVATE) Then Return "no-activate window"
        If $sClass = $FILTER_DIALOG_CLASS Then Return "dialog"
        If BitAND($iStyle, $W32_WS_POPUP) And BitAND($iStyle, $W32_WS_CAPTION) <> $W32_WS_CAPTION _
                And Not BitAND($iStyle, $W32_WS_THICKFRAME) Then Return "popup"
    EndIf
    Return ""
EndFunc   ;==>_Filter_Check

Func _Filter_IsCandidate($hWnd)
    Return _Filter_Check($hWnd) = ""
EndFunc   ;==>_Filter_IsCandidate

; -----------------------------------------------------------------------------
; Full tileability test: structural filter + floating status.
; For known windows the stored status decides (it already includes the rule
; result and any manual toggle); for unknown windows the rules decide.
; -----------------------------------------------------------------------------
Func _IsTileable($hWnd)
    If Not _Filter_IsCandidate($hWnd) Then Return False
    If _Model_Has($hWnd) Then Return _Model_IsTiled($hWnd)
    Return _Rules_Match(_W32_GetProcessName($hWnd), _W32_GetClassName($hWnd)) <> $RULE_ACTION_FLOAT
EndFunc   ;==>_IsTileable

; -----------------------------------------------------------------------------
; True if the window currently takes part in the layout (a tiled window that
; is minimized, hidden or cloaked - e.g. on another virtual desktop - keeps its
; place in the order but gets no rectangle until it is present again).
; -----------------------------------------------------------------------------
Func _Filter_IsPresent($hWnd)
    If Not _W32_IsWindow($hWnd) Then Return False
    If Not _W32_IsWindowVisible($hWnd) Then Return False
    If _W32_IsIconic($hWnd) Then Return False
    If _W32_IsCloaked($hWnd) Then Return False
    Return True
EndFunc   ;==>_Filter_IsPresent

; -----------------------------------------------------------------------------
; True if a rule can affect the window: a visible top-level window with a
; title and without owner that is not a shell window, not cloaked and not one
; of TilingWM's own windows. Unlike _Filter_Check, minimized windows, tool
; windows, dialogs and popups count too (a "tile" rule can force those) and
; the rules themselves are not evaluated.
; -----------------------------------------------------------------------------
Func _Filter_IsRuleTarget($hWnd)
    If Not IsHWnd($hWnd) Or Not _W32_IsWindow($hWnd) Then Return False
    If Not _W32_IsWindowVisible($hWnd) Then Return False
    If BitAND(_W32_GetWindowLong($hWnd, $W32_GWL_STYLE), $W32_WS_CHILD) Then Return False
    If _W32_HasOwner($hWnd) Then Return False
    If WinGetTitle($hWnd) = "" Then Return False
    If WinGetProcess($hWnd) = @AutoItPID Then Return False
    If _Filter_IsShellClass(_W32_GetClassName($hWnd)) Then Return False
    If _W32_IsCloaked($hWnd) Then Return False
    Return True
EndFunc   ;==>_Filter_IsRuleTarget

; -----------------------------------------------------------------------------
; Lists the open windows a rule can be created for (settings window, issue #9).
; Returns [n+1][3]: [0][0] = n, then per row title, process name, class.
; Windows with the same process and class are listed once (with the title of
; the topmost one); the order is the Z-order, so recently used windows come
; first. Only reads window properties, changes nothing.
; -----------------------------------------------------------------------------
Func _Filter_ListRuleTargets()
    Local $aWindows[1][3]
    $aWindows[0][0] = 0
    Local $aList = WinList()
    For $i = 1 To $aList[0][0]
        If Not _Filter_IsRuleTarget($aList[$i][1]) Then ContinueLoop
        _Rules_AddWindowEntry($aWindows, $aList[$i][0], _W32_GetProcessName($aList[$i][1]), _W32_GetClassName($aList[$i][1]))
    Next
    Return $aWindows
EndFunc   ;==>_Filter_ListRuleTargets

Func _Filter_IsShellClass($sClass)
    If $sClass = "" Then Return False
    Return StringInStr($FILTER_SHELL_CLASSES, "|" & $sClass & "|") > 0
EndFunc   ;==>_Filter_IsShellClass

; =============================================================================
; Rules
; =============================================================================

; Removes all rules (used when the configuration is (re)loaded).
Func _Rules_Clear()
    $g_iRuleCount = 0
    ReDim $g_aRules[1][3]
EndFunc   ;==>_Rules_Clear

; -----------------------------------------------------------------------------
; Adds a rule. Empty patterns match everything, but at least one pattern must
; be set. Returns False for invalid rules.
; -----------------------------------------------------------------------------
Func _Rules_Add($sProcess, $sClass, $sAction)
    $sAction = StringLower(StringStripWS($sAction, 3))
    If $sProcess = "" And $sClass = "" Then Return SetError(1, 0, False)
    If $sAction <> $RULE_ACTION_FLOAT And $sAction <> $RULE_ACTION_TILE And $sAction <> $RULE_ACTION_IGNORE Then
        Return SetError(2, 0, False)
    EndIf
    If $g_iRuleCount >= UBound($g_aRules, 1) Then ReDim $g_aRules[UBound($g_aRules, 1) * 2][3]
    $g_aRules[$g_iRuleCount][0] = $sProcess
    $g_aRules[$g_iRuleCount][1] = $sClass
    $g_aRules[$g_iRuleCount][2] = $sAction
    $g_iRuleCount += 1
    Return True
EndFunc   ;==>_Rules_Add

; -----------------------------------------------------------------------------
; Returns the action of the first rule matching process name AND class, or "".
; The window title is deliberately not used because it changes constantly.
; -----------------------------------------------------------------------------
Func _Rules_Match($sProcess, $sClass)
    For $i = 0 To $g_iRuleCount - 1
        If _Rules_WildcardMatch($sProcess, $g_aRules[$i][0]) And _Rules_WildcardMatch($sClass, $g_aRules[$i][1]) Then
            Return $g_aRules[$i][2]
        EndIf
    Next
    Return ""
EndFunc   ;==>_Rules_Match

; -----------------------------------------------------------------------------
; Case-insensitive match with the wildcards * (any sequence) and ? (one char).
; An empty pattern matches everything; without wildcards it is an exact match.
; -----------------------------------------------------------------------------
Func _Rules_WildcardMatch($sText, $sPattern)
    If $sPattern = "" Or $sPattern = "*" Then Return True
    Local $sRegex = "", $sChar
    For $i = 1 To StringLen($sPattern)
        $sChar = StringMid($sPattern, $i, 1)
        Switch $sChar
            Case "*"
                $sRegex &= ".*"
            Case "?"
                $sRegex &= "."
            Case Else
                ; Escape characters that have a meaning in PCRE.
                If StringInStr("\.^$|()[]{}+", $sChar, 1) Then $sRegex &= "\"
                $sRegex &= $sChar
        EndSwitch
    Next
    Return StringRegExp($sText, "(?i)\A" & $sRegex & "\z") = 1
EndFunc   ;==>_Rules_WildcardMatch

; -----------------------------------------------------------------------------
; Appends a window (title, process, class) to a list in the format of
; _Filter_ListRuleTargets ([0][0] = count). A window whose process AND class
; are already listed is skipped (case-insensitive), as is a window without
; both. Returns True if a row was added.
; -----------------------------------------------------------------------------
Func _Rules_AddWindowEntry(ByRef $aWindows, $sTitle, $sProcess, $sClass)
    If $sProcess = "" And $sClass = "" Then Return False
    Local $iCount = $aWindows[0][0]
    For $i = 1 To $iCount
        If $aWindows[$i][1] = $sProcess And $aWindows[$i][2] = $sClass Then Return False
    Next
    If $iCount + 1 >= UBound($aWindows, 1) Then ReDim $aWindows[($iCount + 1) * 2][3]
    $aWindows[$iCount + 1][0] = $sTitle
    $aWindows[$iCount + 1][1] = $sProcess
    $aWindows[$iCount + 1][2] = $sClass
    $aWindows[0][0] = $iCount + 1
    Return True
EndFunc   ;==>_Rules_AddWindowEntry

; -----------------------------------------------------------------------------
; Index of the first rule in $aRules ([i][0] process, [i][1] class, the first
; $iCount rows used) with exactly the same process and class patterns
; (case-insensitive, wildcards compared as text), or -1.
; -----------------------------------------------------------------------------
Func _Rules_FindSame($aRules, $iCount, $sProcess, $sClass)
    For $i = 0 To $iCount - 1
        If $aRules[$i][0] = $sProcess And $aRules[$i][1] = $sClass Then Return $i
    Next
    Return -1
EndFunc   ;==>_Rules_FindSame
