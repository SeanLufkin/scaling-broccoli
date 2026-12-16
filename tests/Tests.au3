#AutoIt3Wrapper_UseX64=y
; =============================================================================
; Tests.au3 - unit tests for the side-effect free parts of TilingWM:
; layout calculation, gap handling, rule matching, monitor helpers and the
; tree of the manual layout.
; Run it like the main script; the results are written to the console and
; shown in a message box. No windows are moved.
; =============================================================================

Opt("MustDeclareVars", 1)

#include "..\lib\Log.au3"
#include "..\lib\Win32.au3"
#include "..\lib\EventQueue.au3"
#include "..\lib\WindowModel.au3"
#include "..\lib\Filter.au3"
#include "..\lib\Layouts.au3"
#include "..\lib\LayoutManual.au3"
#include "..\lib\WorkArea.au3"
#include "..\lib\HotkeyText.au3"
#include "..\lib\Config.au3"
#include "..\lib\Apply.au3"
#include "..\lib\Border.au3"
#include "..\lib\Drop.au3"
#include "..\lib\Scratchpad.au3"
#include "..\lib\Osd.au3"
#include "..\lib\Autostart.au3"

Global $g_iPassed = 0, $g_iFailed = 0
Global $g_sFailures = ""   ; names of failed tests, shown in the message box
Global $g_aTestParams = _Layout_DefaultParams(0.5, 1) ; default layout parameters

_Layout_RegisterBuiltins()
_Test_Fibonacci()
_Test_Gaps()
_Test_Registry()
_Test_Rules()
_Test_Filter()
_Test_Queue()
_Test_Config()
_Test_Colors()
_Test_Neighbors()
_Test_NewLayouts()
_Test_LayoutResize()
_Test_Monitors()
_Test_Fullscreen()
_Test_Manual()
_Test_HotkeyText()
_Test_HotkeyDuplicates()
_Test_HotkeySearch()
_Test_HotkeyColumns()
_Test_Autostart()
_Test_Drop()
_Test_Osd()
_Test_Scratchpad()

Global $sSummary = $g_iPassed & " passed, " & $g_iFailed & " failed"
ConsoleWrite($sSummary & @CRLF)
MsgBox(($g_iFailed = 0 ? 64 : 16), "TilingWM tests", $sSummary & ($g_iFailed = 0 ? "" : @CRLF & @CRLF & "Failed:" & @CRLF & $g_sFailures))
Exit ($g_iFailed = 0 ? 0 : 1)

Func _Assert($bCondition, $sName)
    If $bCondition Then
        $g_iPassed += 1
    Else
        $g_iFailed += 1
        ConsoleWrite("FAIL: " & $sName & @CRLF)
        $g_sFailures &= "- " & $sName & @CRLF
    EndIf
EndFunc   ;==>_Assert

Func _AssertRect($aRects, $iRow, $iX, $iY, $iW, $iH, $sName)
    _Assert($aRects[$iRow][0] = $iX And $aRects[$iRow][1] = $iY And $aRects[$iRow][2] = $iW And $aRects[$iRow][3] = $iH, _
            $sName & " (got " & $aRects[$iRow][0] & "," & $aRects[$iRow][1] & " " & $aRects[$iRow][2] & "x" & $aRects[$iRow][3] & ")")
EndFunc   ;==>_AssertRect

Func _Test_Fibonacci()
    Local $aArea[4] = [0, 0, 1000, 800]
    Local $a = _Layout_Fibonacci($aArea, 1, $g_aTestParams)
    _AssertRect($a, 0, 0, 0, 1000, 800, "fib 1 window fills area")

    $a = _Layout_Fibonacci($aArea, 2, $g_aTestParams)
    _AssertRect($a, 0, 0, 0, 500, 800, "fib 2: first left half")
    _AssertRect($a, 1, 500, 0, 500, 800, "fib 2: second right half")

    $a = _Layout_Fibonacci($aArea, 4, $g_aTestParams)
    _AssertRect($a, 0, 0, 0, 500, 800, "fib 4: #1 left")
    _AssertRect($a, 1, 500, 0, 500, 400, "fib 4: #2 top right")
    _AssertRect($a, 2, 500, 400, 250, 400, "fib 4: #3 bottom right, left part")
    _AssertRect($a, 3, 750, 400, 250, 400, "fib 4: #4 remaining space")

    ; Odd sizes: no pixel may be lost.
    Local $aOdd[4] = [10, 20, 1001, 801]
    $a = _Layout_Fibonacci($aOdd, 3, $g_aTestParams)
    _Assert($a[0][2] + $a[1][2] = 1001, "fib odd width covers area")
    _Assert($a[1][3] + $a[2][3] = 801, "fib odd height covers area")
EndFunc   ;==>_Test_Fibonacci

Func _Test_Gaps()
    Local $aWork[4] = [0, 0, 1000, 800]
    Local $iFib = _Layout_Find("fibonacci")
    Local $a = _Layout_Compute($iFib, $aWork, 2, 10, 5, $g_aTestParams)
    _Assert(Not @error, "compute without error")
    _AssertRect($a, 0, 5, 5, 490, 790, "gap: left tile")
    _AssertRect($a, 1, 505, 5, 490, 790, "gap: right tile")
    _Assert($a[1][0] - ($a[0][0] + $a[0][2]) = 10, "gap: exactly 10 px between tiles")

    _Layout_Compute($iFib, $aWork, 0, 10, 5, $g_aTestParams)
    _Assert(@error = 1, "compute with 0 windows fails")
EndFunc   ;==>_Test_Gaps

Func _Test_Registry()
    _Assert(_Layout_Find("fibonacci") >= 0, "fibonacci registered")
    _Assert(_Layout_Find("FIBONACCI") >= 0, "layout lookup is case-insensitive")
    _Assert(_Layout_Find("does-not-exist") = -1, "unknown layout")
    _Assert(Not _Layout_Register("fibonacci", "_Layout_Fibonacci"), "duplicate registration rejected")
    _Layout_Register("broken", "_Layout_DoesNotExist")
    Local $aWork[4] = [0, 0, 100, 100]
    _Layout_Compute(_Layout_Find("broken"), $aWork, 1, 0, 0, $g_aTestParams)
    _Assert(@error = 2, "missing layout function detected")
EndFunc   ;==>_Test_Registry

Func _Test_Rules()
    _Assert(_Rules_WildcardMatch("firefox.exe", "FireFox.EXE"), "exact, case-insensitive")
    _Assert(Not _Rules_WildcardMatch("firefox.exe", "firefox"), "exact needs full match")
    _Assert(_Rules_WildcardMatch("firefox.exe", "fire*"), "wildcard *")
    _Assert(_Rules_WildcardMatch("notepad.exe", "notepa?.exe"), "wildcard ?")
    _Assert(Not _Rules_WildcardMatch("notepadXexe", "notepad.exe"), "dot is literal")
    _Assert(_Rules_WildcardMatch("anything", ""), "empty pattern matches all")

    _Rules_Clear()
    _Assert(Not _Rules_Add("", "", "float"), "rule without process and class rejected")
    _Assert(Not _Rules_Add("a.exe", "", "explode"), "invalid action rejected")
    _Rules_Add("firefox.exe", "", "float")
    _Rules_Add("*", "ConsoleWindowClass", "tile")
    _Assert(_Rules_Match("Firefox.exe", "MozillaWindowClass") = "float", "process rule matches")
    _Assert(_Rules_Match("cmd.exe", "ConsoleWindowClass") = "tile", "class rule matches")
    _Assert(_Rules_Match("notepad.exe", "Notepad") = "", "no rule matches")
    Local $iSame = _Rules_FindSame($g_aRules, $g_iRuleCount, "FIREFOX.EXE", "")
    _Assert($iSame = 0, "same rule found case-insensitively (got " & $iSame & ")")
    $iSame = _Rules_FindSame($g_aRules, $g_iRuleCount, "firefox.exe", "MozillaWindowClass")
    _Assert($iSame = -1, "rule with other class is not the same (got " & $iSame & ")")
    $iSame = _Rules_FindSame($g_aRules, $g_iRuleCount, "*", "ConsoleWindowClass")
    _Assert($iSame = 1, "wildcard rule compared as text (got " & $iSame & ")")
    $iSame = _Rules_FindSame($g_aRules, 1, "*", "ConsoleWindowClass")
    _Assert($iSame = -1, "only the used rows are searched (got " & $iSame & ")")
    _Rules_Clear()

    ; Open windows for the settings window (issue #9): one row per process + class.
    Local $aWindows[1][3]
    $aWindows[0][0] = 0
    _Assert(_Rules_AddWindowEntry($aWindows, "Mozilla Firefox", "firefox.exe", "MozillaWindowClass"), "first window added")
    _Assert(Not _Rules_AddWindowEntry($aWindows, "Other tab", "Firefox.exe", "mozillawindowclass"), "same process and class skipped")
    _Assert(_Rules_AddWindowEntry($aWindows, "Library", "firefox.exe", "MozillaDialogClass"), "same process, other class added")
    _Assert(Not _Rules_AddWindowEntry($aWindows, "Nameless", "", ""), "window without process and class skipped")
    _Assert(_Rules_AddWindowEntry($aWindows, "Untitled - Notepad", "notepad.exe", "Notepad"), "third window added")
    _Assert($aWindows[0][0] = 3, "window count (got " & $aWindows[0][0] & ")")
    _Assert($aWindows[1][0] = "Mozilla Firefox" And $aWindows[3][1] = "notepad.exe" And $aWindows[3][2] = "Notepad", _
            "window rows keep order and values (got " & $aWindows[1][0] & " / " & $aWindows[3][1] & " / " & $aWindows[3][2] & ")")
EndFunc   ;==>_Test_Rules

Func _Test_Filter()
    _Model_Init()
    _Assert(_Filter_Check(HWnd(0)) <> "", "null handle is not tileable")
    _Assert(_Filter_IsShellClass("Shell_TrayWnd"), "taskbar is a shell window")
    _Assert(Not _Filter_IsShellClass("Notepad"), "notepad is not a shell window")
    _Assert(_Filter_IsShellClass("Ghost"), "DWM ghost window of a hung app is excluded")
    ; Handle conversions with a handle of a window that does NOT exist (like a
    ; window that was just closed). HWnd() would turn it into 0, the model
    ; must keep the real value. The names contain the actual values.
    Local $pClosed = Ptr(0x2E0094)
    Local $sKey = _Model_Key($pClosed)
    _Assert(Dec(StringTrimLeft($sKey, 2), 2) = 0x2E0094, "key of a closed window keeps its value (key=" & $sKey & ")")
    Local $sBack = _Model_Key(_Model_KeyToHwnd($sKey))
    _Assert($sBack = $sKey, "window key round trip (key=" & $sKey & ", back=" & $sBack & ")")
    _Assert(_Model_Key(0x2E0094) = $sKey, "key from a number (got " & _Model_Key(0x2E0094) & ")")
    _Assert(Dec(StringTrimLeft(_Model_Key(0), 2), 2) = 0, "key of the null handle (got " & _Model_Key(0) & ")")

    ; A live window (the desktop) must keep the same key as HWND and as pointer.
    Local $hDesktop = WinGetHandle("[CLASS:Progman]")
    If IsHWnd($hDesktop) Then
        _Assert(_Model_Key($hDesktop) = _Model_Key(Ptr($hDesktop)), "same key for HWND and pointer (" & _
                _Model_Key($hDesktop) & " / " & _Model_Key(Ptr($hDesktop)) & ")")
        _Assert(IsHWnd(_Model_KeyToHwnd(_Model_Key($hDesktop))), "key of a live window converts back to an HWND")
    EndIf

    ; Removing a closed window by its key must work.
    _Model_Add($pClosed, "test.exe", "TestClass", "Test")
    _Model_SetState($pClosed, $STATE_TILED, $SOURCE_AUTO)
    _Assert(_Model_Has($pClosed) And _Order_IndexOf($pClosed) >= 0, "closed window can be found")
    _Assert(_Model_PruneDead() = 1 And Not _Model_Has($pClosed) And _Order_IndexOf($pClosed) = -1, _
            "pruning removes a closed window from model and order")
EndFunc   ;==>_Test_Filter

Func _Test_Queue()
    Local $iType, $hWnd, $sAction
    _Assert(Not _Queue_Pop($iType, $hWnd), "event queue starts empty")
    _Queue_Push($EVT_WINDOW_CREATED, HWnd(0x1234))
    _Queue_Push($EVT_WINDOW_DESTROYED, HWnd(0x5678))
    _Assert(_Queue_Pop($iType, $hWnd) And $iType = $EVT_WINDOW_CREATED And $hWnd = HWnd(0x1234), "FIFO order 1")
    _Assert(_Queue_Pop($iType, $hWnd) And $iType = $EVT_WINDOW_DESTROYED, "FIFO order 2")

    ; Simulate a push that interrupts another push.
    $g_bQueueBusy = True
    _Assert(Not _Queue_Push($EVT_WINDOW_CREATED, HWnd(0x1)), "reentrant push is rejected")
    $g_bQueueBusy = False
    _Assert(Not _Queue_Pop($iType, $hWnd), "rejected push left no half-written entry")
    _Assert(_Queue_TakeDropped() = 1, "dropped event is counted")
    _Assert(_Queue_TakeDropped() = 0, "dropped counter is reset")

    ; Fill the queue completely.
    For $i = 1 To $QUEUE_SIZE
        _Queue_Push($EVT_WINDOW_REDRAW, HWnd($i))
    Next
    _Assert(_Queue_TakeDropped() = 1, "full queue drops exactly one event")
    While _Queue_Pop($iType, $hWnd)
    WEnd

    _Assert(_Queue_PushCommand(HWnd(0x42), "Quit"), "command push")
    _Assert(_Queue_PopCommand($hWnd, $sAction) And $sAction = "Quit", "command pop")
    _Assert(Not _Queue_PopCommand($hWnd, $sAction), "command queue empty again")
EndFunc   ;==>_Test_Queue

; Tile a window gets when it joins another monitor (issue #21): area
; 0,0 1000x800, no gaps.
Func _Test_DropAddedTile()
    Local $aArea[4] = [0, 0, 1000, 800], $a
    Local $iColumns = _Layout_Find("columns"), $iManual = _Layout_Find("manual")
    $a = _Drop_AddedTile($iColumns, $aArea, 1, 0, 0, $g_aTestParams)
    _Assert(Not @error And _RectIs($a, 500, 0, 500, 800), "join tile: columns, 1 window -> right half (got " & _RectStr($a) & ")")
    $a = _Drop_AddedTile($iColumns, $aArea, 0, 0, 0, $g_aTestParams)
    _Assert(Not @error And _RectIs($a, 0, 0, 1000, 800), "join tile: empty monitor -> whole area (got " & _RectStr($a) & ")")
    $a = _Drop_AddedTile($iColumns, $aArea, 0, 8, 10, $g_aTestParams)
    _Assert(Not @error And _RectIs($a, 10, 10, 980, 780), "join tile: empty monitor, outer gap 10 (got " & _RectStr($a) & ")")

    ; Manual: A alone, new window B.
    Local $t = _Tree_New(), $aShown[3] = ["A", "", ""]
    _Tree_Insert($t, "A", "", "right")
    $a = _Drop_AddedTileManual($iManual, $aArea, 0, 0, _ManualParams($t), $aShown, 1, "B", "", "")
    _Assert(Not @error And _RectIs($a, 500, 0, 500, 800), "join tile manual: wide A is split, B right (got " & _RectStr($a) & ")")
    $a = _Drop_AddedTileManual($iManual, $aArea, 0, 0, _ManualParams($t), $aShown, 1, "B", "A", "down")
    _Assert(Not @error And _RectIs($a, 0, 400, 1000, 400), "join tile manual: preselected A down -> lower half (got " & _RectStr($a) & ")")
    $a = _Drop_AddedTileManual($iManual, $aArea, 0, 0, _ManualParams($t), $aShown, 1, "B", "A", "left")
    _Assert(Not @error And _RectIs($a, 0, 0, 500, 800), "join tile manual: A left -> left half (got " & _RectStr($a) & ")")
    _Assert(_Tree_FindLeaf($t, "B") < 0, "join tile manual: the tree itself is not changed")

    ; A and B (right of A), B minimized (not shown): the new window C splits
    ; the last leaf B and gets its place while B is hidden.
    _Tree_Insert($t, "B", "A", "right")
    $a = _Drop_AddedTileManual($iManual, $aArea, 0, 0, _ManualParams($t), $aShown, 1, "C", "", "")
    _Assert(Not @error And _RectIs($a, 500, 0, 500, 800), "join tile manual: hidden B split, C right half (got " & _RectStr($a) & ")")
    ; Both shown, the window active before the drag is A (left half, higher
    ; than wide): C goes below A.
    $aShown[1] = "B"
    $a = _Drop_AddedTileManual($iManual, $aArea, 0, 0, _ManualParams($t), $aShown, 2, "C", "A", "")
    _Assert(Not @error And _RectIs($a, 0, 400, 500, 400), "join tile manual: high A split, C below A (got " & _RectStr($a) & ")")

    ; _Tree_ResolveInsert: defaults for target and side.
    Local $sTarget = "", $sSide = ""
    _Tree_ResolveInsert($t, $aShown, 2, $aArea, $sTarget, $sSide)
    _Assert($sTarget = "B" And $sSide = "down", "resolve insert: last leaf B, high -> down (got " & $sTarget & " " & $sSide & ")")
    $sTarget = "A"
    $sSide = "left"
    _Tree_ResolveInsert($t, $aShown, 2, $aArea, $sTarget, $sSide)
    _Assert($sTarget = "A" And $sSide = "left", "resolve insert: given target and side are kept (got " & $sTarget & " " & $sSide & ")")
    Local $tEmpty = _Tree_New()
    $sTarget = ""
    $sSide = ""
    _Tree_ResolveInsert($tEmpty, $aShown, 0, $aArea, $sTarget, $sSide)
    _Assert($sTarget = "", "resolve insert: empty tree has no target (got " & $sTarget & ")")
EndFunc   ;==>_Test_DropAddedTile

Func _RectIs($a, $iX, $iY, $iW, $iH)
    If Not IsArray($a) Or UBound($a) < 4 Then Return False
    Return $a[0] = $iX And $a[1] = $iY And $a[2] = $iW And $a[3] = $iH
EndFunc   ;==>_RectIs

Func _RectStr($a)
    If Not IsArray($a) Or UBound($a) < 4 Then Return "-"
    Return $a[0] & "," & $a[1] & " " & $a[2] & "x" & $a[3]
EndFunc   ;==>_RectStr

Func _Test_Config()
    _Assert(_Config_IsValidInt("8", 0, 200), "valid number")
    _Assert(_Config_IsValidInt(" 0 ", 0, 200), "number with spaces")
    _Assert(Not _Config_IsValidInt("201", 0, 200), "number above range")
    _Assert(Not _Config_IsValidInt("-1", 0, 200), "number below range")
    _Assert(Not _Config_IsValidInt("abc", 0, 200), "text is not a number")
    _Assert(Not _Config_IsValidInt("", 0, 200), "empty is not a number")
    _Assert(UBound($g_aHotkeys) = UBound($CFG_HOTKEY_DEFAULTS), "hotkey table matches defaults")
    _Assert(_Config_IsValidDropModifier("ctrl"), "DropAddModifier ctrl is valid")
    _Assert(_Config_IsValidDropModifier("off"), "DropAddModifier off is valid")
    _Assert(Not _Config_IsValidDropModifier("none"), "DropAddModifier none is not valid")
    _Assert(Not _Config_IsValidDropModifier("win"), "DropAddModifier win is not valid")
    _Assert(Not _Config_IsValidDropModifier(""), "DropAddModifier empty is not valid")
    _Assert(Not _Config_IsValidDropModifier("ctrl|shift"), "DropAddModifier ctrl|shift is not valid")
    Local $sLabel = _Config_DropModifierLabel("off")
    _Assert($sLabel = "Off (always swap)", "DropAddModifier label of off (got " & $sLabel & ")")
    $sLabel = _Config_DropModifierLabel("bogus")
    _Assert(@error = 1 And $sLabel = "Ctrl", "DropAddModifier label of bogus = default Ctrl (got " & $sLabel & ")")
    Local $sValue = _Config_DropModifierFromLabel("Off (always swap)")
    _Assert($sValue = "off", "DropAddModifier value of 'Off (always swap)' (got " & $sValue & ")")
    $sValue = _Config_DropModifierFromLabel("bogus")
    _Assert(@error = 1 And $sValue = "ctrl", "DropAddModifier value of bogus = default ctrl (got " & $sValue & ")")
    $sValue = _Config_DropModifierFromLabel("Shift")
    _Assert($sValue = "shift", "DropAddModifier value of 'Shift' (got " & $sValue & ")")
    _Assert(UBound(StringSplit($CFG_DROPMOD_ALL, "|", 2)) = UBound(StringSplit($CFG_DROPMOD_LABELS, "|", 2)), _
            "DropAddModifier values and labels have the same count")
    Local $aMods = StringSplit($CFG_DROPMOD_ALL, "|", 2)
    For $sMod In $aMods
        _Drop_ModifierVk($sMod)
        _Assert(@error = 0, "DropAddModifier " & $sMod & " has a key code")
    Next
    _Test_LogFile()
EndFunc   ;==>_Test_Config

; LogFile setting: only a plain .log/.txt file name in the base folder (issue #17).
Func _AssertLogFile($sSetting, $sExpected, $bError)
    Local $sPath = _Config_ResolveLogFile($sSetting, "C:\TWM")
    Local $iError = @error
    _Assert($sPath = $sExpected And ($iError <> 0) = $bError, _
            "log file '" & $sSetting & "' (got '" & $sPath & "', error " & $iError & ")")
EndFunc   ;==>_AssertLogFile

Func _Test_LogFile()
    _AssertLogFile("TilingWM.log", "C:\TWM\TilingWM.log", False)
    _AssertLogFile(" debug.TXT ", "C:\TWM\debug.TXT", False)
    _AssertLogFile("", "", False)
    _AssertLogFile("   ", "", False)
    _AssertLogFile("..\x.log", "", True)
    _AssertLogFile("logs\x.log", "", True)
    _AssertLogFile("logs/x.log", "", True)
    _AssertLogFile("C:\Temp\x.log", "", True)
    _AssertLogFile("C:x.log", "", True)
    _AssertLogFile("\\server\share\x.log", "", True)
    _AssertLogFile("x.dll", "", True)
    _AssertLogFile("x.log.dll", "", True)
    _AssertLogFile("x", "", True)
    _AssertLogFile(".log", "", True)
    _AssertLogFile("x..log", "", True)
    _AssertLogFile("x.log:stream", "", True)
    _AssertLogFile("x?.log", "", True)
    _AssertLogFile("NUL.log", "", True)
    _AssertLogFile("com1.txt", "", True)
    _Assert(_Config_ResolveLogFile("a.log", "C:\TWM\") = "C:\TWM\a.log", "log file: base folder with trailing backslash")
EndFunc   ;==>_Test_LogFile

Func _Test_Colors()
    _Assert(_Config_NormalizeColor("#3b82f6") = "#3B82F6", "colour with # is normalised")
    _Assert(_Config_NormalizeColor("3B82F6") = "#3B82F6", "colour without # is accepted")
    _Assert(_Config_NormalizeColor("0x3B82F6") = "#3B82F6", "colour with 0x is accepted")
    _Assert(_Config_NormalizeColor(" ") = "" And Not @error, "empty colour means not set")
    _Config_NormalizeColor("#12345")
    _Assert(@error <> 0, "too short colour is rejected")
    _Config_NormalizeColor("blue")
    _Assert(@error <> 0, "colour name is rejected")
    _Assert(_Config_ColorToRgb("#3B82F6") = 0x3B82F6, "colour to RGB value")
    _Assert(_Config_ColorToRgb("") = -1, "empty colour to -1")
    Local $iRef = _Apply_RgbToColorRef(0x112233)
    _Assert($iRef = 0x332211, "RGB to COLORREF swaps red and blue (got 0x" & Hex($iRef, 6) & ")")

    ; Frame window around a 100x50 window at 10,20 with width 4.
    Local $aWindow[4] = [10, 20, 100, 50]
    Local $aFrame = _Border_CalcFrame($aWindow, 4, 8)
    _Assert($aFrame[0] = 6 And $aFrame[1] = 16 And $aFrame[2] = 108 And $aFrame[3] = 58, _
            "border: frame window surrounds the window (got " & $aFrame[0] & "," & $aFrame[1] & " " & $aFrame[2] & "x" & $aFrame[3] & ")")
    _Assert($aFrame[4] = 24 And $aFrame[5] = 16, "border: corner diameters follow the window radius (got " & $aFrame[4] & "/" & $aFrame[5] & ")")
    $aFrame = _Border_CalcFrame($aWindow, 4, 0)
    _Assert($aFrame[4] = 0 And $aFrame[5] = 0, "border: square corners without radius")
    ; Frame inside the work area 0,0 1920x1040 of an empty monitor (issue #28).
    Local $aArea[4] = [0, 0, 1920, 1040]
    $aFrame = _Border_CalcAreaFrame($aArea, 6)
    _Assert($aFrame[0] = 0 And $aFrame[1] = 0 And $aFrame[2] = 1920 And $aFrame[3] = 1040 And $aFrame[4] = 0 And $aFrame[5] = 0, _
            "border: area frame lies inside the area, square (got " & $aFrame[0] & "," & $aFrame[1] & " " & $aFrame[2] & "x" & $aFrame[3] & _
            " r" & $aFrame[4] & "/" & $aFrame[5] & ")")
EndFunc   ;==>_Test_Colors

Func _Test_Neighbors()
    ; Fibonacci with 4 windows on 1000x800:
    ;   +-----+-----+
    ;   |     |  1  |
    ;   |  0  +--+--+
    ;   |     | 2| 3|
    ;   +-----+--+--+
    Local $aArea[4] = [0, 0, 1000, 800]
    Local $a = _Layout_Fibonacci($aArea, 4, $g_aTestParams)
    _Assert(_Layout_FindNeighbor($a, 4, 0, "right") = 1, "neighbour: 0 right -> 1 (tie broken by order)")
    _Assert(_Layout_FindNeighbor($a, 4, 0, "left") = -1, "neighbour: nothing left of 0")
    _Assert(_Layout_FindNeighbor($a, 4, 3, "left") = 2, "neighbour: 3 left -> 2")
    _Assert(_Layout_FindNeighbor($a, 4, 2, "left") = 0, "neighbour: 2 left -> 0")
    _Assert(_Layout_FindNeighbor($a, 4, 2, "up") = 1, "neighbour: 2 up -> 1")
    _Assert(_Layout_FindNeighbor($a, 4, 3, "up") = 1, "neighbour: 3 up -> 1")
    _Assert(_Layout_FindNeighbor($a, 4, 1, "down") = 2, "neighbour: 1 down -> 2")
    _Assert(_Layout_FindNeighbor($a, 4, 1, "up") = -1, "neighbour: nothing above 1")
    _Assert(_Layout_FindNeighbor($a, 4, 0, "sideways") = -1, "neighbour: unknown direction")

    ; With gaps the tiles do not touch; neighbours must still be found.
    Local $g = _Layout_Compute(_Layout_Find("fibonacci"), $aArea, 4, 10, 10, $g_aTestParams)
    _Assert(_Layout_FindNeighbor($g, 4, 2, "right") = 3, "neighbour with gaps: 2 right -> 3")
    _Assert(_Layout_FindNeighbor($g, 4, 3, "up") = 1, "neighbour with gaps: 3 up -> 1")
EndFunc   ;==>_Test_Neighbors

; Checks that the rectangles cover the area exactly once (sum of areas, all
; inside the area, no overlaps). Not for monocle.
Func _CoversArea($a, $iCount, $aArea)
    Local $iSum = 0
    For $i = 0 To $iCount - 1
        If $a[$i][0] < $aArea[0] Or $a[$i][1] < $aArea[1] Or $a[$i][0] + $a[$i][2] > $aArea[0] + $aArea[2] _
                Or $a[$i][1] + $a[$i][3] > $aArea[1] + $aArea[3] Or $a[$i][2] < 1 Or $a[$i][3] < 1 Then Return False
        $iSum += $a[$i][2] * $a[$i][3]
        For $j = $i + 1 To $iCount - 1
            If $a[$i][0] < $a[$j][0] + $a[$j][2] And $a[$j][0] < $a[$i][0] + $a[$i][2] _
                    And $a[$i][1] < $a[$j][1] + $a[$j][3] And $a[$j][1] < $a[$i][1] + $a[$i][3] Then Return False
        Next
    Next
    Return $iSum = $aArea[2] * $aArea[3]
EndFunc   ;==>_CoversArea

Func _Test_NewLayouts()
    Local $aArea[4] = [0, 0, 1000, 800]
    Local $aOdd[4] = [7, 3, 1001, 799]
    Local $a, $sName
    Local $aNames[7] = ["fibonacci", "master-stack", "wide", "centered-master", "columns", "rows", "grid"]
    For $sName In $aNames
        For $n = 1 To 7
            $a = Call($g_aLayouts[_Layout_Find($sName)][1], $aOdd, $n, $g_aTestParams)
            _Assert(_CoversArea($a, $n, $aOdd), "layout " & $sName & " with " & $n & " windows covers the area exactly")
        Next
    Next

    $a = _Layout_MasterStack($aArea, 3, $g_aTestParams)
    _AssertRect($a, 0, 0, 0, 500, 800, "master-stack: master left")
    _AssertRect($a, 1, 500, 0, 500, 400, "master-stack: stack top")
    _AssertRect($a, 2, 500, 400, 500, 400, "master-stack: stack bottom")

    Local $aTwoMasters = _Layout_DefaultParams(0.6, 2)
    $a = _Layout_MasterStack($aArea, 3, $aTwoMasters)
    _AssertRect($a, 0, 0, 0, 600, 400, "master-stack: two masters, ratio 0.6 (1)")
    _AssertRect($a, 1, 0, 400, 600, 400, "master-stack: two masters, ratio 0.6 (2)")
    _AssertRect($a, 2, 600, 0, 400, 800, "master-stack: one stack window")

    $a = _Layout_Wide($aArea, 3, $g_aTestParams)
    _AssertRect($a, 0, 0, 0, 1000, 400, "wide: master on top")
    _AssertRect($a, 1, 0, 400, 500, 400, "wide: stack left")

    $a = _Layout_CenteredMaster($aArea, 3, $g_aTestParams)
    _AssertRect($a, 0, 250, 0, 500, 800, "centered-master: master in the middle")
    _AssertRect($a, 1, 750, 0, 250, 800, "centered-master: first stack window right")
    _AssertRect($a, 2, 0, 0, 250, 800, "centered-master: second stack window left")

    $a = _Layout_Grid($aArea, 5, $g_aTestParams)
    _AssertRect($a, 0, 0, 0, 333, 400, "grid 5: first cell")
    _AssertRect($a, 3, 0, 400, 500, 400, "grid 5: incomplete last row is stretched")

    $a = _Layout_Monocle($aArea, 3, $g_aTestParams)
    _AssertRect($a, 2, 0, 0, 1000, 800, "monocle: every window full size")

    Local $aSplit = _Layout_DefaultParams(0.7, 1)
    $a = _Layout_Fibonacci($aArea, 2, $aSplit)
    _AssertRect($a, 0, 0, 0, 700, 800, "fibonacci: first split uses the master ratio")

    _Assert(_Layout_ClampRatio(0.95) = 0.9 And _Layout_ClampRatio(0.01) = 0.1, "ratio is limited to 10..90 %")
    _Assert(_Layout_ClampMasters(0) = 1 And _Layout_ClampMasters(99) = 10, "master count is limited to 1..10")
    _Assert(_Layout_Find("master-stack") >= 0 And _Layout_Find("monocle") >= 0, "new layouts are registered")
EndFunc   ;==>_Test_NewLayouts

Func _Test_LayoutResize()
    Local $aArea[4] = [0, 0, 1000, 800]
    Local $aOld[4], $aNew[4], $p

    ; master-stack: master's right edge dragged from 500 to 600 -> ratio 0.6
    $aOld[0] = 0
    $aOld[1] = 0
    $aOld[2] = 500
    $aOld[3] = 800
    $aNew[0] = 0
    $aNew[1] = 0
    $aNew[2] = 600
    $aNew[3] = 800
    $p = _LayoutResize_MasterStack($aArea, 3, $g_aTestParams, 0, $aOld, $aNew)
    _Assert(Abs($p[$LAYOUT_P_RATIO] - 0.6) < 0.001, "resize master-stack: master edge -> ratio 0.6 (got " & $p[$LAYOUT_P_RATIO] & ")")

    ; master-stack: stack window's left edge dragged to 300 -> ratio 0.3
    $aOld[0] = 500
    $aOld[2] = 500
    $aOld[3] = 400
    $aNew[0] = 300
    $aNew[2] = 700
    $aNew[3] = 400
    $p = _LayoutResize_MasterStack($aArea, 3, $g_aTestParams, 1, $aOld, $aNew)
    _Assert(Abs($p[$LAYOUT_P_RATIO] - 0.3) < 0.001, "resize master-stack: stack edge -> ratio 0.3 (got " & $p[$LAYOUT_P_RATIO] & ")")

    ; limits
    $aNew[0] = 5
    $aNew[2] = 995
    $p = _LayoutResize_MasterStack($aArea, 3, $g_aTestParams, 1, $aOld, $aNew)
    _Assert(Abs($p[$LAYOUT_P_RATIO] - 0.1) < 0.001, "resize master-stack: ratio limited to 10 % (got " & $p[$LAYOUT_P_RATIO] & ")")

    ; fibonacci, 3 windows: window 1 (top right, 500..1000 x 0..400) bottom edge
    ; dragged to 600 -> split 1 ratio 0.75; window 2 left edge to 400 -> split 0 = 0.4
    $aOld[0] = 500
    $aOld[1] = 0
    $aOld[2] = 500
    $aOld[3] = 400
    $aNew[0] = 500
    $aNew[1] = 0
    $aNew[2] = 500
    $aNew[3] = 600
    $p = _LayoutResize_Fibonacci($aArea, 3, $g_aTestParams, 1, $aOld, $aNew)
    _Assert(Abs(_Layout_GetSplitRatio($p, 1) - 0.75) < 0.001, "resize fibonacci: bottom edge -> split 1 = 0.75 (got " & _Layout_GetSplitRatio($p, 1) & ")")
    _Assert(Abs(_Layout_GetSplitRatio($p, 0) - 0.5) < 0.001, "resize fibonacci: other splits unchanged")
    $aOld[1] = 400
    $aNew[0] = 400
    $aNew[1] = 400
    $aNew[2] = 600
    $aNew[3] = 400
    $p = _LayoutResize_Fibonacci($aArea, 3, $g_aTestParams, 2, $aOld, $aNew)
    _Assert(Abs(_Layout_GetSplitRatio($p, 0) - 0.4) < 0.001, "resize fibonacci: left edge of window 3 -> split 0 = 0.4 (got " & _Layout_GetSplitRatio($p, 0) & ")")

    ; Gaps are removed before the handler sees the rectangles. The area is the
    ; usable area (outer gap 5 already removed); the left tile of two with a
    ; gap of 10 ends at 495 and belongs to the split at 500.
    Local $aInner[4] = [5, 5, 990, 790]
    Local $aGapped[4] = [5, 5, 490, 790]
    Local $aUngapped = _Layout_RemoveGaps($aGapped, $aInner, 10)
    _Assert($aUngapped[0] = 5 And $aUngapped[2] + $aUngapped[0] = 500, "remove gaps: inner edge moves back by half the gap (got " & _
            $aUngapped[0] & " + " & $aUngapped[2] & ")")
EndFunc   ;==>_Test_LayoutResize

Func _Test_Monitors()
    ; Two monitors side by side: 1920x1080 at 0,0 (taskbar 48 px) and
    ; 2560x1440 at 1920,-200 (no taskbar).
    Local $aMon[2][$MON_COLS] = [["\\.\DISPLAY1", 0, 0, 1920, 1032, 0, 0, 1920, 1080], _
            ["\\.\DISPLAY2", 1920, -200, 2560, 1440, 1920, -200, 2560, 1440]]
    _Assert(_WorkArea_FindMonitorAt($aMon, 2, 100, 100) = 0, "monitor at 100,100 -> 0")
    _Assert(_WorkArea_FindMonitorAt($aMon, 2, 1919, 1079) = 0, "monitor at 1919,1079 -> 0 (last pixel)")
    _Assert(_WorkArea_FindMonitorAt($aMon, 2, 1920, 0) = 1, "monitor at 1920,0 -> 1")
    _Assert(_WorkArea_FindMonitorAt($aMon, 2, 2000, -150) = 1, "monitor at 2000,-150 -> 1 (negative y)")
    _Assert(_WorkArea_FindMonitorAt($aMon, 2, 100, -150) = -1, "no monitor at 100,-150")

    ; Neighbouring monitor found from the monitor rectangles.
    Local $aMonRects[2][4] = [[0, 0, 1920, 1080], [1920, -200, 2560, 1440]]
    _Assert(_Layout_FindNeighbor($aMonRects, 2, 0, "right") = 1, "monitor 0 right -> 1")
    _Assert(_Layout_FindNeighbor($aMonRects, 2, 1, "left") = 0, "monitor 1 left -> 0")
    _Assert(_Layout_FindNeighbor($aMonRects, 2, 0, "up") = -1, "no monitor above 0")

    ; Tiles of both monitors in one array: master-stack on each monitor.
    ;   monitor 0: [0] left half, [1] right half
    ;   monitor 1: [2] left half, [3] right top, [4] right bottom
    Local $aTiles[5][4] = [[0, 0, 960, 1032], [960, 0, 960, 1032], _
            [1920, -200, 1280, 1440], [3200, -200, 1280, 720], [3200, 520, 1280, 720]]
    Local $iRight = _Layout_FindNeighbor($aTiles, 5, 1, "right")
    _Assert($iRight = 2, "tile neighbour across monitors: 1 right -> 2 (got " & $iRight & ")")
    Local $iLeft = _Layout_FindNeighbor($aTiles, 5, 2, "left")
    _Assert($iLeft = 1, "tile neighbour across monitors: 2 left -> 1 (got " & $iLeft & ")")

    ; Entry tile of a group of tiles (the tiles of the neighbouring monitor).
    Local $aGroup[3][4] = [[1920, -200, 1280, 1440], [3200, -200, 1280, 720], [3200, 520, 1280, 720]]
    Local $aSource[4] = [960, 0, 960, 1032]
    Local $iEntry = _Layout_FindEntryTile($aGroup, 3, $aSource, "right")
    _Assert($iEntry = 0, "entry tile coming from the left -> left tile (got " & $iEntry & ")")
    Local $aFromRight[4] = [4600, 600, 100, 100]
    $iEntry = _Layout_FindEntryTile($aGroup, 3, $aFromRight, "left")
    _Assert($iEntry = 2, "entry tile coming from the right, low -> right bottom (got " & $iEntry & ")")
    Local $aFromRightHigh[4] = [4600, -100, 100, 100]
    $iEntry = _Layout_FindEntryTile($aGroup, 3, $aFromRightHigh, "left")
    _Assert($iEntry = 1, "entry tile coming from the right, high -> right top (got " & $iEntry & ")")
    Local $aFromAbove[4] = [3500, -1000, 100, 100]
    $iEntry = _Layout_FindEntryTile($aGroup, 3, $aFromAbove, "down")
    _Assert($iEntry = 1, "entry tile coming from above -> top tile closest to the source (got " & $iEntry & ")")
    _Assert(_Layout_FindEntryTile($aGroup, 0, $aSource, "right") = -1, "entry tile: no tiles -> -1")
    _Assert(_Layout_FindEntryTile($aGroup, 3, $aSource, "sideways") = -1, "entry tile: unknown direction -> -1")

    ; Position of a window that joins another monitor (fibonacci, no gaps,
    ; monitor 0,0 1000x800).
    Local $iFib = _Layout_Find("fibonacci"), $aArea[4] = [0, 0, 1000, 800]
    Local $aFromRightMon[4] = [1100, 0, 900, 800], $aFromLeftMon[4] = [-1000, 0, 900, 800]
    Local $iPos = _Layout_FindInsertIndex($iFib, $aArea, 1, 0, 0, $g_aTestParams, $aFromRightMon, "left")
    _Assert($iPos = 1, "insert from the right next to 1 window -> at the end, right half (got " & $iPos & ")")
    $iPos = _Layout_FindInsertIndex($iFib, $aArea, 1, 0, 0, $g_aTestParams, $aFromLeftMon, "right")
    _Assert($iPos = 0, "insert from the left next to 1 window -> first, left half (got " & $iPos & ")")
    $iPos = _Layout_FindInsertIndex($iFib, $aArea, 2, 0, 0, $g_aTestParams, $aFromRightMon, "left")
    _Assert($iPos = 2, "insert from the right next to 2 windows -> at the end (got " & $iPos & ")")
    Local $aFromRightHigh[4] = [1100, 0, 900, 200]
    $iPos = _Layout_FindInsertIndex($iFib, $aArea, 2, 0, 0, $g_aTestParams, $aFromRightHigh, "left")
    _Assert($iPos = 1, "insert from the right, high source -> top right (got " & $iPos & ")")
    $iPos = _Layout_FindInsertIndex($iFib, $aArea, 0, 0, 0, $g_aTestParams, $aFromRightMon, "left")
    _Assert($iPos = 0, "insert into an empty monitor -> 0 (got " & $iPos & ")")

    ; Mouse resize in centered-master on a monitor left of the primary one
    ; (negative coordinates): master 500 px wide in the middle of 1000 px.
    Local $aLeftMon[4] = [-1000, 0, 1000, 800]
    Local $aOldMaster[4] = [-750, 0, 500, 800], $aNewMaster[4] = [-800, 0, 600, 800]
    Local $aResized = _LayoutResize_CenteredMaster($aLeftMon, 3, $g_aTestParams, 0, $aOldMaster, $aNewMaster)
    _Assert(Abs($aResized[$LAYOUT_P_RATIO] - 0.6) < 0.001, _
            "centered-master resize at negative x: ratio 0.6 (got " & $aResized[$LAYOUT_P_RATIO] & ")")

    ; Duplicate monitor ids are detected.
    _Assert(__WorkArea_HasId($aMon, 2, "\\.\DISPLAY2") And Not __WorkArea_HasId($aMon, 1, "\\.\DISPLAY2"), "monitor id lookup")

    ; Inserting into the order (moving a window to another monitor).
    Local $aSaved = $g_aOrder, $iSavedCount = $g_iOrderCount
    $g_iOrderCount = 0
    _Order_Append(Ptr(0x10))
    _Order_Append(Ptr(0x20))
    _Order_Insert(1, Ptr(0x30))
    _Assert(_Order_Count() = 3 And _Order_IndexOf(Ptr(0x30)) = 1 And _Order_IndexOf(Ptr(0x20)) = 2, _
            "order insert before index 1 (got count " & _Order_Count() & ", index " & _Order_IndexOf(Ptr(0x30)) & ")")
    _Order_Insert(-1, Ptr(0x40))
    _Assert(_Order_IndexOf(Ptr(0x40)) = 3, "order insert at -1 appends (got " & _Order_IndexOf(Ptr(0x40)) & ")")
    _Assert(Not _Order_Insert(0, Ptr(0x10)) And _Order_Count() = 4, "order insert: no duplicates")
    $g_aOrder = $aSaved
    $g_iOrderCount = $iSavedCount
EndFunc   ;==>_Test_Monitors

Func _AssertCovers($aMon, $iX, $iY, $iW, $iH, $bExpected, $sName)
    Local $aRect[4] = [$iX, $iY, $iW, $iH]
    Local $bGot = _WorkArea_CoversMonitor($aMon, UBound($aMon), $aRect)
    _Assert($bGot = $bExpected, "fullscreen: " & $sName & " " & $iX & "," & $iY & " " & $iW & "x" & $iH & _
            " -> " & $bExpected & " (got " & $bGot & ")")
EndFunc   ;==>_AssertCovers

Func _Test_Fullscreen()
    ; Same monitors as in _Test_Monitors: 1920x1080 at 0,0 (taskbar 48 px)
    ; and 2560x1440 at 1920,-200 (no taskbar).
    Local $aMon[2][$MON_COLS] = [["\\.\DISPLAY1", 0, 0, 1920, 1032, 0, 0, 1920, 1080], _
            ["\\.\DISPLAY2", 1920, -200, 2560, 1440, 1920, -200, 2560, 1440]]
    _AssertCovers($aMon, 0, 0, 1920, 1080, True, "rect equal to monitor 1")
    _AssertCovers($aMon, 0, 0, 1920, 1032, False, "rect equal to work area only")
    _AssertCovers($aMon, -8, -8, 1936, 1096, True, "rect larger than monitor 1")
    _AssertCovers($aMon, 1920, -200, 2560, 1440, True, "rect equal to monitor 2")
    _AssertCovers($aMon, 1928, -192, 2544, 1424, False, "tile with outer gap on monitor 2")
    _AssertCovers($aMon, 0, 0, 960, 1032, False, "half tile on monitor 1")
    _AssertCovers($aMon, 1, 0, 1920, 1080, False, "rect one pixel off monitor 1")
EndFunc   ;==>_Test_Fullscreen

; Leaves of a tree as text, e.g. "A,B,C".
Func _TreeText($aTree)
    Local $aKeys = _Tree_Leaves($aTree), $iCount = @extended, $s = ""
    For $i = 0 To $iCount - 1
        $s &= ($i > 0 ? "," : "") & $aKeys[$i]
    Next
    Return $s
EndFunc   ;==>_TreeText

Func _ManualParams($aTree)
    Local $aParams = $g_aTestParams
    $aParams[$LAYOUT_P_TREE] = $aTree
    Return $aParams
EndFunc   ;==>_ManualParams

; Manual layout (issue #7): binary split tree, area 0,0 1000x800, no gaps.
Func _Test_Manual()
    Local $aArea[4] = [0, 0, 1000, 800], $a, $s
    Local $t = _Tree_New()
    _Assert(_TreeText($t) = "", "manual: new tree is empty")
    _Assert(_Tree_Insert($t, "A", "", "right"), "manual: first window becomes the root")
    _Assert(Not _Tree_Insert($t, "A", "", "right"), "manual: a window cannot be inserted twice")
    $a = _Layout_Manual($aArea, 1, _ManualParams($t))
    _AssertRect($a, 0, 0, 0, 1000, 800, "manual: one window gets the whole area")

    _Tree_Insert($t, "B", "A", "right")
    _Tree_Insert($t, "C", "B", "down")
    $s = _TreeText($t)
    _Assert($s = "A,B,C", "manual: leaves in tree order A,B,C (got " & $s & ")")
    $a = _Layout_Manual($aArea, 3, _ManualParams($t))
    _AssertRect($a, 0, 0, 0, 500, 800, "manual: A left half")
    _AssertRect($a, 1, 500, 0, 500, 400, "manual: B right top")
    _AssertRect($a, 2, 500, 400, 500, 400, "manual: C right bottom")

    ; Left / up: the new window becomes the first child.
    Local $t2 = $t
    _Tree_Insert($t2, "D", "A", "left")
    $s = _TreeText($t2)
    _Assert($s = "D,A,B,C", "manual: insert left of A -> D,A,B,C (got " & $s & ")")
    $a = _Layout_Manual($aArea, 4, _ManualParams($t2))
    _AssertRect($a, 0, 0, 0, 250, 800, "manual: D left of A")
    _AssertRect($a, 1, 250, 0, 250, 800, "manual: A right of D")
    Local $iRows = UBound($t2)
    _Tree_Remove($t2, "A")
    $s = _TreeText($t2)
    _Assert($s = "D,B,C", "manual: remove A -> D,B,C (got " & $s & ")")
    $a = _Layout_Manual($aArea, 3, _ManualParams($t2))
    _AssertRect($a, 0, 0, 0, 500, 800, "manual: D takes over the space of A")
    _Tree_Insert($t2, "E", "D", "up")
    _Assert(UBound($t2) = $iRows, "manual: free rows are reused (rows " & UBound($t2) & ", expected " & $iRows & ")")
    $s = _TreeText($t2)
    _Assert($s = "E,D,B,C", "manual: insert above D -> E,D,B,C (got " & $s & ")")
    $a = _Layout_Manual($aArea, 4, _ManualParams($t2))
    _AssertRect($a, 0, 0, 0, 500, 400, "manual: E above D")

    ; Unknown target: the last window is split.
    $t2 = $t
    _Tree_Insert($t2, "F", "gone", "right")
    $s = _TreeText($t2)
    _Assert($s = "A,B,C,F", "manual: unknown target splits the last window (got " & $s & ")")

    ; Removing until empty.
    $t2 = $t
    _Tree_Remove($t2, "B")
    $a = _Layout_Manual($aArea, 2, _ManualParams($t2))
    _AssertRect($a, 1, 500, 0, 500, 800, "manual: C takes over the space of B")
    _Assert(Not _Tree_Remove($t2, "B"), "manual: removing a missing window -> False")
    _Tree_Remove($t2, "A")
    _Tree_Remove($t2, "C")
    _Assert($t2[0][0] = -1 And _TreeText($t2) = "", "manual: tree empty after removing all windows")

    ; Wrong number of windows or no tree: fibonacci is used instead.
    $a = _Layout_Manual($aArea, 2, _ManualParams($t))
    _Assert(_Layout_IsValidResult($a, 2), "manual: count mismatch falls back to a valid layout")
    $a = _Layout_Compute(_Layout_Find("manual"), $aArea, 3, 0, 0, $g_aTestParams)
    _Assert(Not @error And _Layout_IsValidResult($a, 3), "manual: empty tree falls back to a valid layout")

    ; Pruning keeps node indexes; split changes can be copied back.
    Local $aKeep[2] = ["A", "C"]
    Local $p = _Tree_Prune($t, $aKeep, 2)
    $s = _TreeText($p)
    _Assert($s = "A,C", "manual: pruned view A,C (got " & $s & ")")
    _Assert(_Tree_FindLeaf($p, "C") = _Tree_FindLeaf($t, "C"), "manual: pruning keeps node indexes")
    $a = _Layout_Manual($aArea, 2, _ManualParams($p))
    _AssertRect($a, 1, 500, 0, 500, 800, "manual: C gets the place of hidden B")
    _Tree_AdjustRatio($p, "A", 0.1)
    _Tree_CopySplits($t, $p)
    $a = _Layout_Manual($aArea, 3, _ManualParams($t))
    _AssertRect($a, 0, 0, 0, 600, 800, "manual: ratio change of the view copied back")

    ; Ratio of the split next to a window (second child: inverted).
    _Tree_AdjustRatio($t, "C", 0.2)
    $a = _Layout_Manual($aArea, 3, _ManualParams($t))
    _AssertRect($a, 1, 600, 0, 400, 240, "manual: growing C (bottom) shrinks B")
    _Tree_AdjustRatio($t, "A", 5)
    $a = _Layout_Manual($aArea, 3, _ManualParams($t))
    _AssertRect($a, 0, 0, 0, 900, 800, "manual: ratio limited to 90 %")
    _Tree_ResetRatios($t)
    $a = _Layout_Manual($aArea, 3, _ManualParams($t))
    _AssertRect($a, 0, 0, 0, 500, 800, "manual: reset ratios to 50 %")

    ; Toggle split direction of B / C.
    _Assert(_Tree_ToggleSplit($t, "C"), "manual: toggle split of C")
    $a = _Layout_Manual($aArea, 3, _ManualParams($t))
    _AssertRect($a, 2, 750, 0, 250, 800, "manual: C right of B after toggle")
    _Tree_ToggleSplit($t, "C")
    Local $t1 = _Tree_New()
    _Tree_Insert($t1, "A", "", "right")
    _Assert(Not _Tree_ToggleSplit($t1, "A"), "manual: a single window has no split to toggle")

    ; Swapping windows, also with a window of another tree.
    $t2 = $t
    _Tree_SwapKeys($t2, "A", "C")
    $s = _TreeText($t2)
    _Assert($s = "C,B,A", "manual: swap A and C -> C,B,A (got " & $s & ")")
    _Tree_SwapKeys($t2, "B", "X")
    $s = _TreeText($t2)
    _Assert($s = "C,X,A", "manual: swap with a window of another monitor -> C,X,A (got " & $s & ")")

    ; Longer side decides the direction without preselection.
    Local $aWide[4] = [0, 0, 300, 200], $aSquare[4] = [0, 0, 200, 200], $aHigh[4] = [0, 0, 200, 300]
    _Assert(_Tree_SideForRect($aWide) = "right", "manual: wide window is split to the right")
    _Assert(_Tree_SideForRect($aSquare) = "right", "manual: square window is split to the right")
    _Assert(_Tree_SideForRect($aHigh) = "down", "manual: high window is split downwards")
    Local $aRegion = _Tree_LeafRegion($t, "C", $aArea)
    _Assert($aRegion[0] = 500 And $aRegion[1] = 400 And $aRegion[2] = 500 And $aRegion[3] = 400, _
            "manual: region of C (got " & $aRegion[0] & "," & $aRegion[1] & " " & $aRegion[2] & "x" & $aRegion[3] & ")")

    ; Mouse resize: right edge of A, top edge of C.
    Local $iManual = _Layout_Find("manual")
    Local $aOld[4] = [0, 0, 500, 800], $aNew[4] = [0, 0, 600, 800]
    Local $aParams = _Layout_ResizeParams($iManual, $aArea, 3, 0, 0, _ManualParams($t), 0, $aOld, $aNew)
    _Assert(Not @error, "manual: resize accepted")
    $a = _Layout_Manual($aArea, 3, $aParams)
    _AssertRect($a, 0, 0, 0, 600, 800, "manual: right edge of A moved to 600")
    Local $aOldC[4] = [500, 400, 500, 400], $aNewC[4] = [500, 200, 500, 600]
    $aParams = _Layout_ResizeParams($iManual, $aArea, 3, 0, 0, _ManualParams($t), 2, $aOldC, $aNewC)
    $a = _Layout_Manual($aArea, 3, $aParams)
    _AssertRect($a, 1, 500, 0, 500, 200, "manual: top edge of C moved to 200, B shrinks")
    _AssertRect($a, 0, 0, 0, 500, 800, "manual: A unchanged by the resize of C")

    ; Preselection marker: the half where the next window goes.
    Local $aWin[4] = [100, 50, 400, 300]
    Local $aM = _Border_CalcMarker($aWin, "right")
    _Assert($aM[0] = 300 And $aM[1] = 50 And $aM[2] = 200 And $aM[3] = 300, "marker right (got " & $aM[0] & "," & $aM[1] & " " & $aM[2] & "x" & $aM[3] & ")")
    $aM = _Border_CalcMarker($aWin, "down")
    _Assert($aM[0] = 100 And $aM[1] = 200 And $aM[2] = 400 And $aM[3] = 150, "marker down (got " & $aM[0] & "," & $aM[1] & " " & $aM[2] & "x" & $aM[3] & ")")
EndFunc   ;==>_Test_Manual

; Hotkey display and recording (issue #3).
Func _AssertText($sHotkey, $sExpected)
    Local $sGot = _Hotkey_ToText($sHotkey)
    _Assert($sGot == $sExpected, "hotkey text " & $sHotkey & " -> " & $sExpected & " (got " & $sGot & ")")
EndFunc   ;==>_AssertText

Func _AssertFromKey($iVk, $bCtrl, $bAlt, $bShift, $bWin, $sChar, $sExpected)
    Local $sGot = _Hotkey_FromKey($iVk, $bCtrl, $bAlt, $bShift, $bWin, $sChar)
    _Assert($sGot == $sExpected, "hotkey from key 0x" & Hex($iVk, 2) & " -> " & $sExpected & " (got " & $sGot & ")")
EndFunc   ;==>_AssertFromKey

Func _Test_HotkeyText()
    _AssertText("^!{LEFT}", "Ctrl+Alt+Left")
    _AssertText("^!+{RIGHT}", "Ctrl+Alt+Shift+Right")
    _AssertText("!^f", "Ctrl+Alt+F") ; modifiers in fixed order
    _AssertText("^!,", "Ctrl+Alt+,")
    _AssertText("^!+.", "Ctrl+Alt+Shift+.")
    _AssertText("^!{BACKSPACE}", "Ctrl+Alt+Backspace")
    _AssertText("^!{BS}", "Ctrl+Alt+Backspace")
    _AssertText("^!{ESC}", "Ctrl+Alt+Esc")
    _AssertText("#{F5}", "Win+F5")
    _AssertText("^{NUMPAD7}", "Ctrl+Num 7")
    _AssertText("^!{+}", "Ctrl+Alt++")
    _AssertText("^!+", "Ctrl+Alt++") ; last character is the key
    _AssertText("{F13}", "F13")
    _AssertText("", "")
    _AssertText("^!{NOSUCHKEY}", "^!{NOSUCHKEY}") ; unknown: unchanged

    _AssertFromKey(0x25, True, True, False, False, "", "^!{LEFT}")
    _AssertFromKey(0x46, True, True, False, False, "f", "^!f")
    _AssertFromKey(0x51, True, True, True, False, "q", "^!+q")
    _AssertFromKey(0x32, False, True, False, True, "2", "!#2")
    _AssertFromKey(0x74, False, False, False, False, "", "{F5}")
    _AssertFromKey(0x63, True, False, False, False, "", "^{NUMPAD3}")
    _AssertFromKey(0x08, True, True, False, False, "", "^!{BACKSPACE}")
    _AssertFromKey(0xBC, True, True, False, False, ",", "^!,")
    _AssertFromKey(0xBB, True, True, False, False, "+", "^!{+}") ; HotKeySet special character escaped
    _AssertFromKey(0xBF, True, True, False, False, "#", "^!{#}")
    _AssertFromKey(0xA2, True, False, False, False, "", "") ; modifier alone
    _AssertFromKey(0xFF, True, False, False, False, "", "") ; unknown key
    ; Round trip: recorded -> text -> the INI value shows the same text.
    _AssertText(_Hotkey_FromKey(0xBE, True, True, True, False, "."), "Ctrl+Alt+Shift+.")

    _Assert(_Hotkey_CheckUsable("^!f") = "", "hotkey usable: Ctrl+Alt+F")
    _Assert(_Hotkey_CheckUsable("#{LEFT}") = "", "hotkey usable: Win+Left")
    _Assert(_Hotkey_CheckUsable("{F9}") = "", "hotkey usable: F9 alone")
    _Assert(_Hotkey_CheckUsable("f") <> "", "hotkey not usable: F alone")
    _Assert(_Hotkey_CheckUsable("+a") <> "", "hotkey not usable: Shift+A")
    _Assert(_Hotkey_ReservedWarning("!{TAB}") <> "", "reserved: Alt+Tab")
    _Assert(_Hotkey_ReservedWarning("^+{ESC}") <> "", "reserved: Ctrl+Shift+Esc")
    _Assert(_Hotkey_ReservedWarning("#l") <> "", "reserved: Win+L")
    _Assert(_Hotkey_ReservedWarning("^!{LEFT}") = "", "not reserved: Ctrl+Alt+Left")
    ; Every default hotkey can be shown readably.
    Local $sText
    For $i = 0 To UBound($CFG_HOTKEY_DEFAULTS) - 1
        $sText = _Hotkey_ToText($CFG_HOTKEY_DEFAULTS[$i][1])
        _Assert(StringLeft($sText, 4) = "Ctrl", "default hotkey " & $CFG_HOTKEY_DEFAULTS[$i][0] & " readable (got " & $sText & ")")
    Next
    ; No two actions share a default hotkey (e.g. TogglePause Ctrl+Alt+Shift+P
    ; and MoveToPreselection Ctrl+Alt+P).
    For $i = 0 To UBound($CFG_HOTKEY_DEFAULTS) - 1
        For $j = $i + 1 To UBound($CFG_HOTKEY_DEFAULTS) - 1
            _Assert($CFG_HOTKEY_DEFAULTS[$i][1] <> $CFG_HOTKEY_DEFAULTS[$j][1], "default hotkeys differ: " & _
                    $CFG_HOTKEY_DEFAULTS[$i][0] & " / " & $CFG_HOTKEY_DEFAULTS[$j][0] & " (both " & $CFG_HOTKEY_DEFAULTS[$i][1] & ")")
        Next
    Next
    _Assert(_Hotkey_ToText("^!+p") = "Ctrl+Alt+Shift+P", "TogglePause default readable (got " & _Hotkey_ToText("^!+p") & ")")
EndFunc   ;==>_Test_HotkeyText

; Duplicate key combinations in a hand-edited INI file (issue #22).
Func _HotkeyTable($sKeys)
    Local $aKeys = StringSplit($sKeys, "|", 2)
    Local $a[UBound($aKeys)][3]
    For $i = 0 To UBound($aKeys) - 1
        $a[$i][0] = "Action" & $i
        $a[$i][1] = $aKeys[$i]
        $a[$i][2] = "Name " & $i
    Next
    Return $a
EndFunc   ;==>_HotkeyTable

Func _AssertDuplicates($sKeys, $sExpected)
    Local $aFirst = _Hotkey_FindDuplicates(_HotkeyTable($sKeys))
    Local $sGot = ""
    For $i = 0 To UBound($aFirst) - 1
        $sGot &= ($i > 0 ? "," : "") & $aFirst[$i]
    Next
    _Assert($sGot = $sExpected, "hotkey duplicates " & $sKeys & " -> " & $sExpected & " (got " & $sGot & ")")
EndFunc   ;==>_AssertDuplicates

Func _AssertDuplicatesText($sKeys, $sExpected)
    Local $sGot = _Hotkey_DuplicatesText(_HotkeyTable($sKeys))
    _Assert($sGot == $sExpected, "hotkey duplicates text " & $sKeys & " -> [" & $sExpected & "] (got [" & $sGot & "])")
EndFunc   ;==>_AssertDuplicatesText

Func _Test_HotkeyDuplicates()
    _AssertDuplicates("^!f|^!l", "-1,-1")                  ; no conflict
    _AssertDuplicates("^!f|!^f", "-1,0")                   ; other modifier order
    _AssertDuplicates("^!f|^!f", "-1,0")                   ; exactly the same
    _AssertDuplicates("^!f|^!F", "-1,0")                   ; upper case is the same key
    _AssertDuplicates("^!{BS}|^!{BACKSPACE}", "-1,0")      ; alias
    _AssertDuplicates("^!f|^!+f", "-1,-1")                 ; Shift makes a difference
    _AssertDuplicates("|", "-1,-1")                        ; disabled hotkeys never conflict
    _AssertDuplicates("^!f|^!l|!^f|^!L|^!f", "-1,-1,0,1,0") ; later duplicates point to the first
    _AssertDuplicates("^!{NOSUCHKEY}|^!{NOSUCHKEY}", "-1,0") ; unreadable: compared as written
    ; Every default hotkey may be registered.
    Local $aFirst = _Hotkey_FindDuplicates($CFG_HOTKEY_DEFAULTS), $sGot = ""
    For $i = 0 To UBound($aFirst) - 1
        If $aFirst[$i] <> -1 Then $sGot &= " " & $CFG_HOTKEY_DEFAULTS[$i][0]
    Next
    _Assert($sGot = "", "no duplicates in the default hotkeys (got" & $sGot & ")")

    _AssertDuplicatesText("^!f|^!l", "")
    _AssertDuplicatesText("^!f|!^f", "Ctrl+Alt+F is assigned to ""Name 0"" and ""Name 1"". Only ""Name 0"" works.")
    _AssertDuplicatesText("|^!f|^!l|^!F|!^f", _
            "Ctrl+Alt+F is assigned to ""Name 1"", ""Name 3"" and ""Name 4"". Only ""Name 1"" works.")
    _AssertDuplicatesText("^!f|^!l|!^f|^!L", _
            "Ctrl+Alt+F is assigned to ""Name 0"" and ""Name 2"". Only ""Name 0"" works." & @CRLF & @CRLF & _
            "Ctrl+Alt+L is assigned to ""Name 1"" and ""Name 3"". Only ""Name 1"" works.")
EndFunc   ;==>_Test_HotkeyDuplicates

; Search on the Hotkeys tab of the settings window (issue #23).
Func _AssertSearch($sSearch, $sAction, $sName, $sHotkey, $bExpected)
    Local $bGot = _Hotkey_MatchesSearch($sSearch, $sAction, $sName, $sHotkey)
    _Assert($bGot = $bExpected, "hotkey search [" & $sSearch & "] in " & $sAction & " / " & $sName & " / " & $sHotkey & _
            " -> " & $bExpected & " (got " & $bGot & ")")
EndFunc   ;==>_AssertSearch

Func _Test_HotkeySearch()
    _AssertSearch("", "ToggleFloat", "Toggle floating", "^!f", True)            ; empty: everything
    _AssertSearch("   ", "ToggleFloat", "Toggle floating", "^!f", True)         ; only spaces: everything
    _AssertSearch("float", "ToggleFloat", "Toggle floating", "^!f", True)       ; readable name
    _AssertSearch("FLOAT", "ToggleFloat", "Toggle floating", "^!f", True)       ; case ignored
    _AssertSearch("togglefloat", "ToggleFloat", "Toggle floating", "^!f", True) ; INI name
    _AssertSearch("ctrl+alt+f", "ToggleFloat", "Toggle floating", "!^f", True)  ; readable key, any spelling
    _AssertSearch("float", "NextLayout", "Next layout", "^!l", False)
    _AssertSearch("manual split", "ToggleSplit", "Manual: toggle split direction", "^!t", True) ; all words
    _AssertSearch("split manual", "ToggleSplit", "Manual: toggle split direction", "^!t", True) ; any order
    _AssertSearch("manual  split", "ToggleSplit", "Manual: toggle split direction", "^!t", True) ; double space
    _AssertSearch("manual split", "PreselectRight", "Manual: next window to the right", "^!h", False) ; one word missing
    _AssertSearch("xyz", "ToggleFloat", "Toggle floating", "^!f", False)
    _AssertSearch("ctrl", "ToggleFloat", "Toggle floating", "", False)          ; disabled: no key text
    ; Group heading (issue #26): searching for it finds every row of the group.
    Local $bGot = _Hotkey_MatchesSearch("other", "Quit", "Quit TilingWM", "^!+q", "Other")
    _Assert($bGot, "hotkey search [other] finds the group Other (got " & $bGot & ")")
    $bGot = _Hotkey_MatchesSearch("manual", "CancelPreselect", "Cancel preselection", "^!{ESC}", "Manual layout")
    _Assert($bGot, "hotkey search [manual] finds the group Manual layout (got " & $bGot & ")")
    $bGot = _Hotkey_MatchesSearch("other", "Quit", "Quit TilingWM", "^!+q")
    _Assert(Not $bGot, "hotkey search [other] without group (got " & $bGot & ")")
    ; Every default row is found by its INI name.
    For $i = 0 To UBound($CFG_HOTKEY_DEFAULTS) - 1
        _AssertSearch($CFG_HOTKEY_DEFAULTS[$i][0], $CFG_HOTKEY_DEFAULTS[$i][0], $CFG_HOTKEY_DEFAULTS[$i][2], $CFG_HOTKEY_DEFAULTS[$i][1], True)
    Next
EndFunc   ;==>_Test_HotkeySearch

Func _Test_Autostart()
    Local $a = _Autostart_Command(True, "C:\AutoIt3\AutoIt3_x64.exe", "C:\Tools\TilingWM\TilingWM.exe")
    _Assert($a[0] = "C:\Tools\TilingWM\TilingWM.exe" And $a[1] = "", "autostart compiled: exe without arguments (got " & $a[0] & " / " & $a[1] & ")")
    $a = _Autostart_Command(False, "C:\AutoIt3\AutoIt3_x64.exe", "C:\My Tools\TilingWM.au3")
    _Assert($a[0] = "C:\AutoIt3\AutoIt3_x64.exe" And $a[1] = '"C:\My Tools\TilingWM.au3"', _
            "autostart script: AutoIt with quoted script path (got " & $a[0] & " / " & $a[1] & ")")
    _Assert(StringRight(_Autostart_ShortcutPath(), 13) = "\TilingWM.lnk", "shortcut file name (got " & _Autostart_ShortcutPath() & ")")
EndFunc   ;==>_Test_Autostart

; Drop decision and preview while dragging (issue #10).
Func _Test_Drop()
    ; Two tiles side by side on one monitor, a third on a second monitor.
    Local $aTiles[3][6] = [[0, 0, 0, 500, 800, 0], [0, 500, 0, 500, 800, 0], [0, 1000, 0, 800, 600, 1]]
    Local $i = _Drop_HitTest($aTiles, 3, 10, 10)
    _Assert($i = 0, "drop hit test: inside first tile (got " & $i & ")")
    $i = _Drop_HitTest($aTiles, 3, 500, 400)
    _Assert($i = 1, "drop hit test: left edge belongs to second tile (got " & $i & ")")
    $i = _Drop_HitTest($aTiles, 3, 999, 799)
    _Assert($i = 1, "drop hit test: last pixel of second tile (got " & $i & ")")
    $i = _Drop_HitTest($aTiles, 3, 1200, 700)
    _Assert($i = -1, "drop hit test: below the tile on the second monitor (got " & $i & ")")
    $i = _Drop_HitTest($aTiles, 2, 1200, 100)
    _Assert($i = -1, "drop hit test: only the first 2 tiles count (got " & $i & ")")

    Local $aSame[4] = [300, 40, 501, 798], $aBigger[4] = [0, 0, 560, 800]
    _Assert(Not _Drop_IsResized($aSame, 500, 800), "drop: moved by 300,40 and +-2 px is no resize")
    _Assert(_Drop_IsResized($aBigger, 500, 800), "drop: 60 px wider is a resize")

    ; _Drop_Decide($bOtherMonitor, $bHasTarget, $bTargetPresel, $bResized)
    Local $s = _Drop_Decide(False, True, False, False)
    _Assert($s = $DROP_SWAP, "drop decide: same monitor, over a tile = swap (got " & $s & ")")
    $s = _Drop_Decide(False, False, False, False)
    _Assert($s = $DROP_NONE, "drop decide: same monitor, no tile = none (got " & $s & ")")
    $s = _Drop_Decide(False, True, False, True)
    _Assert($s = $DROP_RESIZE, "drop decide: resized over a tile = resize (got " & $s & ")")
    $s = _Drop_Decide(False, True, True, False)
    _Assert($s = $DROP_PRESEL, "drop decide: same monitor, preselected tile = presel (got " & $s & ")")
    $s = _Drop_Decide(True, True, False, True)
    _Assert($s = $DROP_SWAP, "drop decide: other monitor, over a tile, size changed = swap (got " & $s & ")")
    $s = _Drop_Decide(True, False, False, True)
    _Assert($s = $DROP_MONITOR, "drop decide: other monitor, no tile = monitor (got " & $s & ")")
    $s = _Drop_Decide(True, True, True, False)
    _Assert($s = $DROP_PRESEL, "drop decide: other monitor, preselected tile = presel (got " & $s & ")")

    ; Add modifier held (issue #20): only matters over a tile on another monitor.
    $s = _Drop_Decide(True, True, False, False, True)
    _Assert($s = $DROP_MONITOR, "drop decide: other monitor, over a tile, modifier = monitor (got " & $s & ")")
    $s = _Drop_Decide(True, False, False, False, True)
    _Assert($s = $DROP_MONITOR, "drop decide: other monitor, no tile, modifier = monitor (got " & $s & ")")
    $s = _Drop_Decide(True, True, True, False, True)
    _Assert($s = $DROP_PRESEL, "drop decide: other monitor, preselected tile, modifier = presel (got " & $s & ")")
    $s = _Drop_Decide(False, True, False, False, True)
    _Assert($s = $DROP_SWAP, "drop decide: same monitor, over a tile, modifier = swap (got " & $s & ")")
    $s = _Drop_Decide(False, False, False, False, True)
    _Assert($s = $DROP_NONE, "drop decide: same monitor, no tile, modifier = none (got " & $s & ")")
    $s = _Drop_Decide(False, True, False, True, True)
    _Assert($s = $DROP_RESIZE, "drop decide: same monitor, resized, modifier = resize (got " & $s & ")")

    Local $iVk = _Drop_ModifierVk("ctrl")
    _Assert($iVk = 0x11, "drop modifier: ctrl = VK_CONTROL (got " & $iVk & ")")
    $iVk = _Drop_ModifierVk(" Shift ")
    _Assert($iVk = 0x10, "drop modifier: ' Shift ' = VK_SHIFT (got " & $iVk & ")")
    $iVk = _Drop_ModifierVk("ALT")
    _Assert($iVk = 0x12, "drop modifier: ALT = VK_MENU (got " & $iVk & ")")
    $iVk = _Drop_ModifierVk("off")
    _Assert($iVk = 0 And Not @error, "drop modifier: off = 0 without error (got " & $iVk & ")")
    $iVk = _Drop_ModifierVk("win")
    _Assert($iVk = 0 And @error = 1, "drop modifier: win is not allowed (got " & $iVk & ")")

    Local $aTile[4] = [500, 0, 500, 800], $aWork[4] = [1000, 0, 800, 560]
    Local $a = _Drop_PreviewRect($DROP_SWAP, $aTile, $aWork, "right")
    _Assert(Not @error And $a[0] = 500 And $a[2] = 500 And $a[3] = 800, "drop preview: swap shows the tile")
    $a = _Drop_PreviewRect($DROP_PRESEL, $aTile, $aWork, "down")
    _Assert(Not @error And $a[0] = 500 And $a[1] = 400 And $a[2] = 500 And $a[3] = 400, "drop preview: presel shows the lower half")
    $a = _Drop_PreviewRect($DROP_MONITOR, $aTile, $aWork, "right")
    _Assert(Not @error And $a[0] = 1000 And $a[3] = 560, "drop preview: monitor shows the tile it would get")
    _Drop_PreviewRect($DROP_NONE, $aTile, $aWork, "right")
    _Assert(@error = 1, "drop preview: none shows nothing")
    _Drop_PreviewRect($DROP_RESIZE, $aTile, $aWork, "right")
    _Assert(@error = 1, "drop preview: resize shows nothing")

    _Test_DropAddedTile()
EndFunc   ;==>_Test_Drop

Func _Test_Osd()
    Local $aArea[4] = [1920, 0, 1000, 800]
    Local $a = _Osd_CalcRect($aArea, 200, 30, 96)
    _Assert($a[2] = 200 + 2 * $OSD_PAD_X And $a[3] = 30 + 2 * $OSD_PAD_Y, "osd rect 96 dpi: size = text + padding (got " & $a[2] & "x" & $a[3] & ")")
    _Assert($a[0] = 1920 + Int((1000 - $a[2]) / 2) And $a[1] = Int((800 - $a[3]) / 2), "osd rect: centred on the area (got " & $a[0] & "," & $a[1] & ")")
    _Assert($a[4] = $OSD_RADIUS, "osd rect 96 dpi: radius (got " & $a[4] & ")")
    $a = _Osd_CalcRect($aArea, 200, 30, 144)
    _Assert($a[2] = 200 + 2 * Round($OSD_PAD_X * 1.5) And $a[4] = Round($OSD_RADIUS * 1.5), _
            "osd rect 144 dpi: padding and radius scaled (got w=" & $a[2] & " r=" & $a[4] & ")")
    $a = _Osd_CalcRect($aArea, 5000, 30, 96)
    _Assert($a[2] = 1000 And $a[0] = 1920, "osd rect: never wider than the area (got x=" & $a[0] & " w=" & $a[2] & ")")
    $a = _Osd_CalcRect($aArea, 200, 30, 0)
    _Assert($a[2] = 200 + 2 * $OSD_PAD_X, "osd rect: dpi 0 counts as 96 (got w=" & $a[2] & ")")

    Local $i = _Osd_AlphaAt(0, 1000, 200, 230)
    _Assert($i = 230, "osd alpha: full at start (got " & $i & ")")
    $i = _Osd_AlphaAt(999, 1000, 200, 230)
    _Assert($i = 230, "osd alpha: full until the timeout (got " & $i & ")")
    $i = _Osd_AlphaAt(1100, 1000, 200, 230)
    _Assert($i = 115, "osd alpha: half way through the fade (got " & $i & ")")
    $i = _Osd_AlphaAt(1199.9, 1000, 200, 230)
    _Assert($i = 1, "osd alpha: still visible just before the end (got " & $i & ")")
    $i = _Osd_AlphaAt(1200, 1000, 200, 230)
    _Assert($i = 0, "osd alpha: hidden after the fade (got " & $i & ")")
    $i = _Osd_AlphaAt(1000, 1000, 0, 230)
    _Assert($i = 0, "osd alpha: no fade hides at the timeout (got " & $i & ")")

    Local $s = _Osd_RatioText(0.55)
    _Assert($s = "Main area 55 %", "osd text ratio (got '" & $s & "')")
    $s = _Osd_MastersText(1)
    _Assert($s = "Main area: 1 window", "osd text 1 master (got '" & $s & "')")
    $s = _Osd_MastersText(3)
    _Assert($s = "Main area: 3 windows", "osd text 3 masters (got '" & $s & "')")
    $s = _Osd_ShareText(0.6)
    _Assert($s = "Window 60 %", "osd text share (got '" & $s & "')")
    $s = _Osd_SplitText($TREE_STACKED)
    _Assert($s = "Split: on top of each other", "osd text stacked (got '" & $s & "')")
    $s = _Osd_SplitText($TREE_SIDE_BY_SIDE)
    _Assert($s = "Split: side by side", "osd text side by side (got '" & $s & "')")

    ; Manual layout helpers used by the hints.
    Local $aTree = _Tree_New()
    _Tree_Insert($aTree, "A", "", "right")
    _Assert(_Tree_SplitDirection($aTree, "A") = "", "tree split direction: single window has none")
    _Assert(_Tree_Share($aTree, "A") = -1, "tree share: single window has none")
    _Tree_Insert($aTree, "B", "A", "right", 0.6)
    $s = _Tree_SplitDirection($aTree, "B")
    _Assert($s = $TREE_SIDE_BY_SIDE, "tree split direction: right = side by side (got " & $s & ")")
    Local $f = _Tree_Share($aTree, "A")
    _Assert($f = 0.6, "tree share: first window 0.6 (got " & $f & ")")
    $f = _Tree_Share($aTree, "B")
    _Assert($f = 0.4, "tree share: second window 0.4 (got " & $f & ")")
    _Tree_ToggleSplit($aTree, "B")
    $s = _Tree_SplitDirection($aTree, "A")
    _Assert($s = $TREE_STACKED, "tree split direction after toggle = stacked (got " & $s & ")")
EndFunc   ;==>_Test_Osd

; Scratchpad (issue #24): size and position when shown, cycling order.
Func _Test_Scratchpad()
    Local $aArea[4] = [1920, 40, 1000, 800]
    ; 50 % x 60 % (defaults) of the work area, centred.
    Local $a = _Scratch_CalcRect($aArea, $CFG_DEFAULT_SCRATCHWIDTH, $CFG_DEFAULT_SCRATCHHEIGHT)
    _Assert($a[0] = 2170 And $a[1] = 200 And $a[2] = 500 And $a[3] = 480, _
            "scratchpad rect: default size centred (got " & $a[0] & "," & $a[1] & " " & $a[2] & "x" & $a[3] & ")")
    $a = _Scratch_CalcRect($aArea, 80, 30)
    _Assert($a[0] = 2020 And $a[1] = 320 And $a[2] = 800 And $a[3] = 240, _
            "scratchpad rect: 80 % x 30 % centred (got " & $a[0] & "," & $a[1] & " " & $a[2] & "x" & $a[3] & ")")
    $a = _Scratch_CalcRect($aArea, 100, 100)
    _Assert($a[0] = 1920 And $a[1] = 40 And $a[2] = 1000 And $a[3] = 800, _
            "scratchpad rect: 100 % covers the work area (got " & $a[0] & "," & $a[1] & " " & $a[2] & "x" & $a[3] & ")")
    $a = _Scratch_CalcRect($aArea, 150, 0)
    _Assert($a[2] = 1000 And $a[3] = 8, "scratchpad rect: out of range limited to 1-100 % (got " & $a[2] & "x" & $a[3] & ")")
    _Assert($CFG_DEFAULT_SCRATCHWIDTH >= $CFG_MIN_SCRATCHWIDTH And $CFG_DEFAULT_SCRATCHWIDTH <= $CFG_MAX_SCRATCHWIDTH And _
            $CFG_DEFAULT_SCRATCHHEIGHT >= $CFG_MIN_SCRATCHHEIGHT And $CFG_DEFAULT_SCRATCHHEIGHT <= $CFG_MAX_SCRATCHHEIGHT, _
            "scratchpad size defaults inside their ranges")
    Local $aOdd[4] = [0, 0, 1002, 805]
    $a = _Scratch_CalcRect($aOdd, 50, 60)
    _Assert($a[0] = 250 And $a[1] = 161 And $a[2] = 501 And $a[3] = 483, _
            "scratchpad rect: odd work area size (got " & $a[0] & "," & $a[1] & " " & $a[2] & "x" & $a[3] & ")")

    ; Cycling: numbers 5, 2, 9 (hidden windows in any order).
    Local $aSeqs[3] = [5, 2, 9]
    Local $i = _Scratch_NextIndex($aSeqs, 3, 0)
    _Assert($i = 1, "scratchpad next: nothing shown yet -> smallest number (got " & $i & ")")
    $i = _Scratch_NextIndex($aSeqs, 3, 2)
    _Assert($i = 0, "scratchpad next: after 2 comes 5 (got " & $i & ")")
    $i = _Scratch_NextIndex($aSeqs, 3, 6)
    _Assert($i = 2, "scratchpad next: after 6 comes 9 (got " & $i & ")")
    $i = _Scratch_NextIndex($aSeqs, 3, 9)
    _Assert($i = 1, "scratchpad next: after the last starts again (got " & $i & ")")
    $i = _Scratch_NextIndex($aSeqs, 0, 0)
    _Assert($i = -1, "scratchpad next: empty list (got " & $i & ")")

    Local $s = _Osd_ScratchpadEmptyText()
    _Assert($s = "Scratchpad is empty", "osd text scratchpad empty (got '" & $s & "')")
    ; Moved window (issue #27): its name, the count only from 2 windows on.
    $s = _Osd_ScratchpadMovedText("Untitled - Notepad", "Notepad.exe", 1)
    _Assert($s = "Moved to the scratchpad: Untitled - Notepad", "osd text scratchpad moved, 1 window (got '" & $s & "')")
    $s = _Osd_ScratchpadMovedText("Untitled - Notepad", "Notepad.exe", 3)
    _Assert($s = "Moved to the scratchpad: Untitled - Notepad (3 in the scratchpad)", "osd text scratchpad moved, 3 windows (got '" & $s & "')")
    $s = _Osd_ScratchpadMovedText("  ", "WindowsTerminal.EXE", 1)
    _Assert($s = "Moved to the scratchpad: WindowsTerminal", "osd text scratchpad moved, no title -> process (got '" & $s & "')")
    $s = _Osd_ScratchpadMovedText("", "", 1)
    _Assert($s = "Moved to the scratchpad: window", "osd text scratchpad moved, no title and process (got '" & $s & "')")
    $s = _Osd_ScratchpadMovedText("A  very   long title of a document that goes on and on", "x.exe", 1)
    _Assert($s = "Moved to the scratchpad: A very long title of a document that...", _
            "osd text scratchpad moved, long title shortened (got '" & $s & "')")
EndFunc   ;==>_Test_Scratchpad

; Hotkey groups in two columns of the settings window (issue #26).
Func _HotkeyGroups($sGroups)
    Local $aSplit = StringSplit($sGroups, ",", 2)
    Local $a[UBound($aSplit)][4]
    For $i = 0 To UBound($aSplit) - 1
        $a[$i][3] = $aSplit[$i]
    Next
    Return $a
EndFunc   ;==>_HotkeyGroups

Func _Test_HotkeyColumns()
    Local $a = _HotkeyGroups("A,A,B,B")
    Local $i = _Hotkey_SecondColumnStart($a, 20, 20)
    _Assert($i = 2, "hotkey columns: two equal groups split in the middle (got " & $i & ")")
    $a = _HotkeyGroups("A,A,A,A")
    $i = _Hotkey_SecondColumnStart($a, 20, 20)
    _Assert($i = 4, "hotkey columns: one group stays in one column (got " & $i & ")")
    $a = _HotkeyGroups("A,B,B,B,C")
    $i = _Hotkey_SecondColumnStart($a, 20, 20)
    _Assert($i = 1 Or $i = 4, "hotkey columns: groups are not split (got " & $i & ")")
    $a = _HotkeyGroups("A,A,A,A,B,C")
    $i = _Hotkey_SecondColumnStart($a, 20, 20)
    _Assert($i = 4, "hotkey columns: balanced heights (got " & $i & ")")
    $i = _Hotkey_GroupCount($a, 0, 6)
    _Assert($i = 3, "hotkey group count (got " & $i & ")")
    $i = _Hotkey_GroupCount($a, 4, 6)
    _Assert($i = 2, "hotkey group count of the second column (got " & $i & ")")
    ; Default table: every row has a group and the rows of a group follow each other.
    Local $sSeen = "|", $sGroup
    For $i = 0 To UBound($CFG_HOTKEY_DEFAULTS) - 1
        $sGroup = $CFG_HOTKEY_DEFAULTS[$i][3]
        _Assert($sGroup <> "", "default hotkey " & $CFG_HOTKEY_DEFAULTS[$i][0] & " has a group")
        If $i > 0 And $sGroup = $CFG_HOTKEY_DEFAULTS[$i - 1][3] Then ContinueLoop
        _Assert(Not StringInStr($sSeen, "|" & $sGroup & "|"), "hotkey group " & $sGroup & " is in one piece (row " & $i & ")")
        $sSeen &= $sGroup & "|"
    Next
EndFunc   ;==>_Test_HotkeyColumns
