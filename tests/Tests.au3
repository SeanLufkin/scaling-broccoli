#AutoIt3Wrapper_UseX64=y
; =============================================================================
; Tests.au3 - unit tests for the side-effect free parts of TilingWM:
; layout calculation, gap handling and rule matching.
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
#include "..\lib\Config.au3"
#include "..\lib\Apply.au3"
#include "..\lib\Border.au3"

Global $g_iPassed = 0, $g_iFailed = 0
Global $g_sFailures = ""   ; names of failed tests, shown in the message box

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
    Local $a = _Layout_Fibonacci($aArea, 1)
    _AssertRect($a, 0, 0, 0, 1000, 800, "fib 1 window fills area")

    $a = _Layout_Fibonacci($aArea, 2)
    _AssertRect($a, 0, 0, 0, 500, 800, "fib 2: first left half")
    _AssertRect($a, 1, 500, 0, 500, 800, "fib 2: second right half")

    $a = _Layout_Fibonacci($aArea, 4)
    _AssertRect($a, 0, 0, 0, 500, 800, "fib 4: #1 left")
    _AssertRect($a, 1, 500, 0, 500, 400, "fib 4: #2 top right")
    _AssertRect($a, 2, 500, 400, 250, 400, "fib 4: #3 bottom right, left part")
    _AssertRect($a, 3, 750, 400, 250, 400, "fib 4: #4 remaining space")

    ; Odd sizes: no pixel may be lost.
    Local $aOdd[4] = [10, 20, 1001, 801]
    $a = _Layout_Fibonacci($aOdd, 3)
    _Assert($a[0][2] + $a[1][2] = 1001, "fib odd width covers area")
    _Assert($a[1][3] + $a[2][3] = 801, "fib odd height covers area")
EndFunc   ;==>_Test_Fibonacci

Func _Test_Gaps()
    Local $aWork[4] = [0, 0, 1000, 800]
    Local $iFib = _Layout_Find("fibonacci")
    Local $a = _Layout_Compute($iFib, $aWork, 2, 10, 5)
    _Assert(Not @error, "compute without error")
    _AssertRect($a, 0, 5, 5, 490, 790, "gap: left tile")
    _AssertRect($a, 1, 505, 5, 490, 790, "gap: right tile")
    _Assert($a[1][0] - ($a[0][0] + $a[0][2]) = 10, "gap: exactly 10 px between tiles")

    _Layout_Compute($iFib, $aWork, 0, 10, 5)
    _Assert(@error = 1, "compute with 0 windows fails")
EndFunc   ;==>_Test_Gaps

Func _Test_Registry()
    _Assert(_Layout_Find("fibonacci") >= 0, "fibonacci registered")
    _Assert(_Layout_Find("FIBONACCI") >= 0, "layout lookup is case-insensitive")
    _Assert(_Layout_Find("does-not-exist") = -1, "unknown layout")
    _Assert(Not _Layout_Register("fibonacci", "_Layout_Fibonacci"), "duplicate registration rejected")
    _Layout_Register("broken", "_Layout_DoesNotExist")
    Local $aWork[4] = [0, 0, 100, 100]
    _Layout_Compute(_Layout_Find("broken"), $aWork, 1, 0, 0)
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
    _Rules_Clear()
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

Func _Test_Config()
    _Assert(_Config_IsValidInt("8", 0, 200), "valid number")
    _Assert(_Config_IsValidInt(" 0 ", 0, 200), "number with spaces")
    _Assert(Not _Config_IsValidInt("201", 0, 200), "number above range")
    _Assert(Not _Config_IsValidInt("-1", 0, 200), "number below range")
    _Assert(Not _Config_IsValidInt("abc", 0, 200), "text is not a number")
    _Assert(Not _Config_IsValidInt("", 0, 200), "empty is not a number")
    _Assert(UBound($g_aHotkeys) = UBound($CFG_HOTKEY_DEFAULTS), "hotkey table matches defaults")
EndFunc   ;==>_Test_Config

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
EndFunc   ;==>_Test_Colors

Func _Test_Neighbors()
    ; Fibonacci with 4 windows on 1000x800:
    ;   +-----+-----+
    ;   |     |  1  |
    ;   |  0  +--+--+
    ;   |     | 2| 3|
    ;   +-----+--+--+
    Local $aArea[4] = [0, 0, 1000, 800]
    Local $a = _Layout_Fibonacci($aArea, 4)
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
    Local $g = _Layout_Compute(_Layout_Find("fibonacci"), $aArea, 4, 10, 10)
    _Assert(_Layout_FindNeighbor($g, 4, 2, "right") = 3, "neighbour with gaps: 2 right -> 3")
    _Assert(_Layout_FindNeighbor($g, 4, 3, "up") = 1, "neighbour with gaps: 3 up -> 1")
EndFunc   ;==>_Test_Neighbors
