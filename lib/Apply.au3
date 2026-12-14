#include-once
; =============================================================================
; Apply.au3
; Apply layer: moves real windows to computed rectangles.
;
; Windows 10/11 windows have invisible resize borders (drop shadow area):
; GetWindowRect includes them, the visible frame (DWMWA_EXTENDED_FRAME_BOUNDS)
; does not. Target rectangles describe the VISIBLE area, so they are enlarged
; by these margins before SetWindowPos is called. Without this correction
; there would be visible gaps between tiles.
; =============================================================================

; -----------------------------------------------------------------------------
; Returns the invisible border widths [left, top, right, bottom] of a window.
; All values are >= 0; [0,0,0,0] if DWM information is not available.
; -----------------------------------------------------------------------------
Func _Apply_GetFrameMargins($hWnd)
    Local $aMargins[4] = [0, 0, 0, 0]
    Local $aWin = _W32_GetWindowRect($hWnd)
    If @error Then Return $aMargins
    Local $aFrame = _W32_GetExtendedFrameBounds($hWnd)
    If @error Then Return $aMargins
    $aMargins[0] = $aFrame[0] - $aWin[0]                                ; left
    $aMargins[1] = $aFrame[1] - $aWin[1]                                ; top
    $aMargins[2] = ($aWin[0] + $aWin[2]) - ($aFrame[0] + $aFrame[2])    ; right
    $aMargins[3] = ($aWin[1] + $aWin[3]) - ($aFrame[1] + $aFrame[3])    ; bottom
    For $i = 0 To 3
        ; Guard against nonsense values (e.g. during animations).
        If $aMargins[$i] < 0 Or $aMargins[$i] > 64 Then $aMargins[$i] = 0
    Next
    Return $aMargins
EndFunc   ;==>_Apply_GetFrameMargins

; -----------------------------------------------------------------------------
; Converts a visible target rectangle into the outer rectangle for SetWindowPos.
; -----------------------------------------------------------------------------
Func _Apply_CompensateRect($hWnd, $aRect)
    Local $aM = _Apply_GetFrameMargins($hWnd)
    Local $aOuter[4] = [$aRect[0] - $aM[0], $aRect[1] - $aM[1], _
            $aRect[2] + $aM[0] + $aM[2], $aRect[3] + $aM[1] + $aM[3]]
    Return $aOuter
EndFunc   ;==>_Apply_CompensateRect

Func _Apply_RectEquals($aA, $aB)
    If Not IsArray($aA) Or Not IsArray($aB) Then Return False
    Return $aA[0] = $aB[0] And $aA[1] = $aB[1] And $aA[2] = $aB[2] And $aA[3] = $aB[3]
EndFunc   ;==>_Apply_RectEquals

; -----------------------------------------------------------------------------
; Converts an RGB value (0xRRGGBB, as written in the INI file) into a Windows
; COLORREF (0x00BBGGRR). Pure function.
; -----------------------------------------------------------------------------
Func _Apply_RgbToColorRef($iRgb)
    Return BitOR(BitShift(BitAND($iRgb, 0xFF), -16), BitAND($iRgb, 0xFF00), BitShift(BitAND($iRgb, 0xFF0000), 16))
EndFunc   ;==>_Apply_RgbToColorRef

; -----------------------------------------------------------------------------
; Sets the border colour of a window. $iRgb = 0xRRGGBB, or -1 for the system
; default. Returns True on success; @extended = HRESULT on failure.
; -----------------------------------------------------------------------------
Func _Apply_SetBorderColor($hWnd, $iRgb)
    Local $iColorRef = ($iRgb < 0 ? $W32_DWMWA_COLOR_DEFAULT : _Apply_RgbToColorRef($iRgb))
    Local $bOk = _W32_SetBorderColor($hWnd, $iColorRef)
    Return SetError(0, @extended, $bOk)
EndFunc   ;==>_Apply_SetBorderColor

; -----------------------------------------------------------------------------
; True if this process may not move the window: windows of elevated
; ("run as administrator") processes are protected by UIPI unless TilingWM
; itself runs elevated. Detected up front because asynchronous moves give no
; feedback.
; -----------------------------------------------------------------------------
Func _Apply_IsProtected($hWnd)
    If IsAdmin() Then Return False
    Return _W32_IsWindowProcessElevated($hWnd) = 1
EndFunc   ;==>_Apply_IsProtected

; -----------------------------------------------------------------------------
; Moves a window so that its visible frame covers $aRect ([x, y, w, h]).
;
; The move is asynchronous (SWP_ASYNCWINDOWPOS): the request is posted to the
; window's thread, so a busy or hung application can never freeze TilingWM.
; Maximized and fullscreen windows are not touched here: the core keeps them
; out of the layout until the user restores them or leaves fullscreen.
;
; Returns True if the window was moved, did not need to move, or was skipped
; temporarily (hung / maximized / fullscreen). Returns False if the window cannot be moved
; (elevated process while TilingWM runs without admin rights); the caller then
; takes it out of the tiling.
; -----------------------------------------------------------------------------
Func _Apply_MoveWindow($hWnd, $aRect)
    If Not _W32_IsWindow($hWnd) Then Return True
    If _W32_IsZoomed($hWnd) Or _WorkArea_IsFullscreenWindow($hWnd) Then Return True
    If _W32_IsHungAppWindow($hWnd) Then
        _LogDebug("Skipping hung window " & String($hWnd))
        Return True
    EndIf
    If _Apply_IsProtected($hWnd) Then Return False

    Local $aTarget = _Apply_CompensateRect($hWnd, $aRect)
    If _Apply_RectEquals(_W32_GetWindowRect($hWnd), $aTarget) Then Return True ; already in place

    If Not _W32_SetWindowPos($hWnd, $aTarget[0], $aTarget[1], $aTarget[2], $aTarget[3], $W32_SWP_MOVE_ASYNC_FLAGS) Then
        _LogDebug("SetWindowPos failed for " & String($hWnd))
    EndIf
    Return True
EndFunc   ;==>_Apply_MoveWindow

; -----------------------------------------------------------------------------
; Restores a maximized window to its normal size without activating it (so
; tiling never steals the focus). Asynchronous, see _Apply_MoveWindow.
; -----------------------------------------------------------------------------
Func _Apply_Unmaximize($hWnd)
    If Not _W32_IsZoomed($hWnd) Then Return True
    Return _W32_ShowWindowAsync($hWnd, $W32_SW_SHOWNOACTIVATE)
EndFunc   ;==>_Apply_Unmaximize

; -----------------------------------------------------------------------------
; Restores a window to a normal rectangle saved by _Model_SaveGeometry()
; (GetWindowPlacement coordinates) and maximizes it again if it was maximized.
; SetWindowPlacement sets the normal rectangle and the show state in one step,
; so a re-maximized window still un-maximizes to its original size.
; -----------------------------------------------------------------------------
Func _Apply_RestoreGeometry($hWnd, $iX, $iY, $iW, $iH, $bMaximize)
    If Not _W32_IsWindow($hWnd) Then Return False
    If _W32_IsHungAppWindow($hWnd) Then Return False
    If $iW <= 0 Or $iH <= 0 Then Return False
    Return _W32_SetNormalPosition($hWnd, $iX, $iY, $iW, $iH, ($bMaximize ? $W32_SW_MAXIMIZE : $W32_SW_SHOWNOACTIVATE))
EndFunc   ;==>_Apply_RestoreGeometry

; =============================================================================
; Scratchpad (issue #24)
; =============================================================================

; Hides a window (it also leaves the taskbar and Alt+Tab). Asynchronous.
Func _Apply_HideWindow($hWnd)
    If Not _W32_IsWindow($hWnd) Then Return False
    Return _W32_ShowWindowAsync($hWnd, $W32_SW_HIDE)
EndFunc   ;==>_Apply_HideWindow

; -----------------------------------------------------------------------------
; Shows a hidden window so that its visible frame covers $aRect ([x, y, w, h]),
; in front of all other windows. $aMargins are the invisible border widths
; [left, top, right, bottom] (see _Apply_GetFrameMargins); they cannot be read
; from a hidden window, so the caller remembers them from when it was visible.
; A minimized or maximized window is restored first. With $bActivate the
; window is activated by Windows when it is restored; otherwise it is shown
; without taking the focus (the caller activates it once it is visible).
; Asynchronous, so a busy application cannot block TilingWM.
; -----------------------------------------------------------------------------
Func _Apply_ShowWindowAt($hWnd, $aRect, $aMargins, $bActivate)
    If Not _W32_IsWindow($hWnd) Then Return False
    If Not IsArray($aMargins) Or UBound($aMargins) < 4 Then
        Local $aNone[4] = [0, 0, 0, 0]
        $aMargins = $aNone
    EndIf
    If _W32_IsIconic($hWnd) Or _W32_IsZoomed($hWnd) Then
        _W32_ShowWindowAsync($hWnd, ($bActivate ? $W32_SW_RESTORE : $W32_SW_SHOWNOACTIVATE))
    EndIf
    Local $iFlags = BitOR($W32_SWP_SHOWWINDOW, $W32_SWP_NOOWNERZORDER, $W32_SWP_ASYNCWINDOWPOS)
    If Not $bActivate Then $iFlags = BitOR($iFlags, $W32_SWP_NOACTIVATE)
    ; hWndInsertAfter = 0 (HWND_TOP): in front of the tiles.
    Return _W32_SetWindowPos($hWnd, $aRect[0] - $aMargins[0], $aRect[1] - $aMargins[1], _
            $aRect[2] + $aMargins[0] + $aMargins[2], $aRect[3] + $aMargins[1] + $aMargins[3], $iFlags)
EndFunc   ;==>_Apply_ShowWindowAt
