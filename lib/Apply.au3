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
; Moves a window so that its visible frame covers $aRect ([x, y, w, h]).
;
; Returns True if the window was moved, did not need to move, or was skipped
; temporarily (hung). Returns False if the window refuses to be moved (e.g. an
; elevated process while TilingWM runs without admin rights); the caller then
; takes it out of the tiling.
; -----------------------------------------------------------------------------
Func _Apply_MoveWindow($hWnd, $aRect)
    If Not _W32_IsWindow($hWnd) Then Return True
    If _W32_IsHungAppWindow($hWnd) Then
        _LogDebug("Skipping hung window " & String($hWnd))
        Return True
    EndIf

    ; Maximized windows are restored before tiling.
    If _W32_IsZoomed($hWnd) Then
        _LogDebug("Restoring maximized window " & String($hWnd))
        _W32_ShowWindow($hWnd, $W32_SW_RESTORE)
    EndIf

    Local $aTarget = _Apply_CompensateRect($hWnd, $aRect)
    Local $aBefore = _W32_GetWindowRect($hWnd)
    If _Apply_RectEquals($aBefore, $aTarget) Then Return True ; already in place

    If Not _W32_SetWindowPos($hWnd, $aTarget[0], $aTarget[1], $aTarget[2], $aTarget[3], $W32_SWP_MOVE_FLAGS) Then
        Return False
    EndIf

    ; SetWindowPos can "succeed" without effect (UIPI blocks elevated windows,
    ; and some programs veto position changes). If the position had to change
    ; but did not, report failure. Only the position is checked because
    ; windows may legitimately enforce a minimum size. The caller floats such
    ; windows; the Retile command gives them another try.
    If IsArray($aBefore) And ($aBefore[0] <> $aTarget[0] Or $aBefore[1] <> $aTarget[1]) Then
        Local $aAfter = _W32_GetWindowRect($hWnd)
        If IsArray($aAfter) And $aAfter[0] = $aBefore[0] And $aAfter[1] = $aBefore[1] Then Return False
    EndIf
    Return True
EndFunc   ;==>_Apply_MoveWindow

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
