#include-once
; =============================================================================
; Border.au3
; Wide coloured frame around the active window (issue #2).
;
; The native Windows 11 border colour (DWMWA_BORDER_COLOR, see Core.au3) is
; always 1 pixel wide. For a configurable thickness, this module draws the
; frame itself: four thin popup windows ("bars") placed around the visible
; frame of the target window, outside of it, i.e. in the gap between tiles.
;
; The bars are layered + transparent (click-through), never activate, have no
; taskbar button (tool windows) and belong to TilingWM's own process, so the
; window filter ignores them. They are kept directly above the target window
; in the Z-order, so windows in front of the target also cover the frame.
;
; Apply layer: Core decides WHICH window gets the frame; this module only
; draws it. _Border_CalcBars() is a pure function.
; =============================================================================

Global Const $BORDER_WS_POPUP = 0x80000000
Global Const $BORDER_WS_EX_EXSTYLE = BitOR(0x00000080, 0x08000000, 0x00080000, 0x00000020) ; TOOLWINDOW | NOACTIVATE | LAYERED | TRANSPARENT
Global Const $BORDER_GW_HWNDPREV = 3
Global Const $BORDER_SWP_FLAGS = BitOR(0x0010, 0x0040, 0x0200) ; NOACTIVATE | SHOWWINDOW | NOOWNERZORDER

Global $g_aBorderBars[4] = [0, 0, 0, 0]   ; GUI handles: top, bottom, left, right
Global $g_bBorderVisible = False
Global $g_iBorderColor = -1               ; current bar colour (0xRRGGBB)

; -----------------------------------------------------------------------------
; Computes the four bars around a visible frame rectangle [x, y, w, h].
; Returns a [4][4] array (top, bottom, left, right) of [x, y, w, h] rectangles
; that surround the frame from the outside with the given width.
; -----------------------------------------------------------------------------
Func _Border_CalcBars($aRect, $iWidth)
    Local $iX = $aRect[0], $iY = $aRect[1], $iW = $aRect[2], $iH = $aRect[3]
    Local $aBars[4][4] = [ _
            [$iX - $iWidth, $iY - $iWidth, $iW + 2 * $iWidth, $iWidth], _  ; top
            [$iX - $iWidth, $iY + $iH, $iW + 2 * $iWidth, $iWidth], _      ; bottom
            [$iX - $iWidth, $iY, $iWidth, $iH], _                          ; left
            [$iX + $iW, $iY, $iWidth, $iH]]                                ; right
    Return $aBars
EndFunc   ;==>_Border_CalcBars

; Creates the bar windows. Called once at startup (before the settings window
; can exist, because GUICreate changes AutoIt's "current" GUI) and again on
; first use if that failed.
Func _Border_Init()
    Return __Border_Create()
EndFunc   ;==>_Border_Init

Func __Border_Create()
    If $g_aBorderBars[0] <> 0 Then Return True
    For $i = 0 To 3
        $g_aBorderBars[$i] = GUICreate("TilingWM Border", 1, 1, -32000, -32000, $BORDER_WS_POPUP, $BORDER_WS_EX_EXSTYLE)
        If $g_aBorderBars[$i] = 0 Then
            _LogWarn("Could not create the window border bars.")
            Return False
        EndIf
        WinSetTrans($g_aBorderBars[$i], "", 255) ; layered windows need an alpha value to be visible
    Next
    $g_iBorderColor = -1
    Return True
EndFunc   ;==>__Border_Create

; -----------------------------------------------------------------------------
; Shows the frame around $hTarget, whose visible frame is $aRect [x, y, w, h].
; $iRgb = colour (0xRRGGBB), $iWidth = thickness in pixels (>= 1).
; -----------------------------------------------------------------------------
Func _Border_Show($hTarget, $aRect, $iWidth, $iRgb)
    If Not __Border_Create() Then Return False
    If $iRgb <> $g_iBorderColor Then
        For $i = 0 To 3
            GUISetBkColor($iRgb, $g_aBorderBars[$i])
        Next
        $g_iBorderColor = $iRgb
    EndIf

    ; Directly above the target: insert after the window that is in front of
    ; it, skipping our own bars (after the first call they are right there).
    Local $hInsertAfter = 0 ; HWND_TOP
    Local $hPrev = $hTarget, $aPrev
    While 1
        $aPrev = DllCall("user32.dll", "hwnd", "GetWindow", "hwnd", $hPrev, "uint", $BORDER_GW_HWNDPREV)
        If @error Or $aPrev[0] = 0 Then ExitLoop
        $hPrev = $aPrev[0]
        If Not __Border_IsBar($hPrev) Then
            $hInsertAfter = $hPrev
            ExitLoop
        EndIf
    WEnd

    Local $aBars = _Border_CalcBars($aRect, $iWidth)
    For $i = 0 To 3
        DllCall("user32.dll", "bool", "SetWindowPos", "hwnd", $g_aBorderBars[$i], "hwnd", $hInsertAfter, _
                "int", $aBars[$i][0], "int", $aBars[$i][1], "int", $aBars[$i][2], "int", $aBars[$i][3], "uint", $BORDER_SWP_FLAGS)
    Next
    $g_bBorderVisible = True
    Return True
EndFunc   ;==>_Border_Show

; True if $hWnd is one of the bar windows.
Func __Border_IsBar($hWnd)
    For $i = 0 To 3
        If $g_aBorderBars[$i] <> 0 And String($g_aBorderBars[$i]) = String($hWnd) Then Return True
    Next
    Return False
EndFunc   ;==>__Border_IsBar

Func _Border_Hide()
    If Not $g_bBorderVisible Then Return
    For $i = 0 To 3
        If $g_aBorderBars[$i] <> 0 Then GUISetState(@SW_HIDE, $g_aBorderBars[$i])
    Next
    $g_bBorderVisible = False
EndFunc   ;==>_Border_Hide

; Destroys the bar windows (on exit).
Func _Border_Shutdown()
    For $i = 0 To 3
        If $g_aBorderBars[$i] <> 0 Then GUIDelete($g_aBorderBars[$i])
        $g_aBorderBars[$i] = 0
    Next
    $g_bBorderVisible = False
EndFunc   ;==>_Border_Shutdown
