#include-once
; =============================================================================
; Border.au3
; Wide coloured frame around the active window (issue #2).
;
; The native Windows 11 border colour (DWMWA_BORDER_COLOR, see Core.au3) is
; always 1 pixel wide. For a configurable thickness, this module draws the
; frame itself: ONE popup window that covers the target plus the frame width
; on every side and is cut to a ring shape with a window region:
;
;     outer rounded rectangle (radius = corner radius + width)
;   - inner rounded rectangle (radius = corner radius, = the window's frame)
;
; so the frame follows the rounded corners of Windows 11 windows exactly and
; the target window stays visible through the hole. The frame lies outside
; the window, i.e. in the gap between tiles.
;
; The frame window is layered + transparent (click-through), never activates,
; has no taskbar button (tool window) and belongs to TilingWM's own process,
; so the window filter ignores it. It is kept directly above the target window
; in the Z-order, so windows in front of the target also cover the frame.
;
; A second window of the same kind, the preselection marker (issue #7), is a
; translucent filled rectangle over the half of a window where the next new
; window will go in the manual layout.
;
; The frame window also marks an empty monitor that the next new window
; will open on (issue #28): a ring inside the monitor's work area, shown only
; while no managed window is active.
;
; A third one, the drop preview (issue #10), highlights the tile, half or
; work area where a dragged window would go if released now. It is topmost,
; so the dragged window cannot cover it.
;
; Apply layer: Core decides WHICH window gets the frame; this module only
; draws it. _Border_CalcFrame() and _Border_CalcMarker() are pure functions.
; =============================================================================

Global Const $BORDER_WS_POPUP = 0x80000000
Global Const $BORDER_WS_EX_EXSTYLE = BitOR(0x00000080, 0x08000000, 0x00080000, 0x00000020) ; TOOLWINDOW | NOACTIVATE | LAYERED | TRANSPARENT
Global Const $BORDER_GW_HWNDPREV = 3
Global Const $BORDER_SWP_FLAGS = BitOR(0x0010, 0x0040, 0x0200) ; NOACTIVATE | SHOWWINDOW | NOOWNERZORDER
Global Const $BORDER_RGN_DIFF = 4
Global Const $BORDER_WIN11_RADIUS = 8   ; corner radius of Windows 11 windows at 100 % scaling

Global $g_hBorderWin = 0           ; the frame window
Global $g_bBorderVisible = False
Global $g_iBorderColor = -1        ; current colour (0xRRGGBB)
Global $g_sBorderShape = ""        ; "w|h|width|radius" of the current region
Global $g_hMarkerWin = 0           ; the preselection marker window
Global $g_bMarkerVisible = False
Global $g_iMarkerColor = -1
Global Const $BORDER_MARKER_ALPHA = 90 ; translucent: the window stays readable
Global $g_hDropWin = 0             ; the drop preview window
Global $g_bDropVisible = False
Global $g_iDropColor = -1
Global Const $BORDER_DROP_ALPHA = 80
Global Const $BORDER_HWND_TOPMOST = -1

; -----------------------------------------------------------------------------
; Computes the frame window for a visible window frame [x, y, w, h].
; Returns [x, y, w, h, outer corner diameter, inner corner diameter]:
; the frame window rectangle (window + $iWidth on every side) and the ellipse
; diameters for CreateRoundRectRgn. $iRadius = 0 gives square corners.
; Pure function.
; -----------------------------------------------------------------------------
Func _Border_CalcFrame($aRect, $iWidth, $iRadius)
    Local $aFrame[6]
    $aFrame[0] = $aRect[0] - $iWidth
    $aFrame[1] = $aRect[1] - $iWidth
    $aFrame[2] = $aRect[2] + 2 * $iWidth
    $aFrame[3] = $aRect[3] + 2 * $iWidth
    $aFrame[4] = ($iRadius > 0 ? 2 * ($iRadius + $iWidth) : 0)
    $aFrame[5] = 2 * $iRadius
    Return $aFrame
EndFunc   ;==>_Border_CalcFrame

; -----------------------------------------------------------------------------
; Frame window for marking a whole area [x, y, w, h] (the work area of an
; empty monitor, issue #28): the ring lies INSIDE the area, with square
; corners. Same result format as _Border_CalcFrame. Pure function.
; -----------------------------------------------------------------------------
Func _Border_CalcAreaFrame($aArea, $iWidth)
    Local $aInner[4] = [$aArea[0] + $iWidth, $aArea[1] + $iWidth, $aArea[2] - 2 * $iWidth, $aArea[3] - 2 * $iWidth]
    Return _Border_CalcFrame($aInner, $iWidth, 0)
EndFunc   ;==>_Border_CalcAreaFrame

; -----------------------------------------------------------------------------
; Preselection marker for a window frame [x, y, w, h]: the half on $sSide
; ("right", "left", "down", "up"), as [x, y, w, h]. Pure function.
; -----------------------------------------------------------------------------
Func _Border_CalcMarker($aRect, $sSide)
    Local $aMarker[4] = [$aRect[0], $aRect[1], $aRect[2], $aRect[3]]
    Local $iHalfW = Int($aRect[2] / 2), $iHalfH = Int($aRect[3] / 2)
    Switch $sSide
        Case "left"
            $aMarker[2] = $iHalfW
        Case "right"
            $aMarker[0] = $aRect[0] + $aRect[2] - $iHalfW
            $aMarker[2] = $iHalfW
        Case "up"
            $aMarker[3] = $iHalfH
        Case Else ; "down"
            $aMarker[1] = $aRect[1] + $aRect[3] - $iHalfH
            $aMarker[3] = $iHalfH
    EndSwitch
    Return $aMarker
EndFunc   ;==>_Border_CalcMarker

; -----------------------------------------------------------------------------
; Corner radius in physical pixels for a window: 8 logical pixels scaled to
; the window's DPI on Windows 11, 0 (square) on older Windows.
; -----------------------------------------------------------------------------
Func _Border_GetCornerRadius($hTarget)
    If @OSBuild < 22000 Then Return 0
    Local $iDpi = 96
    Local $aRet = DllCall("user32.dll", "uint", "GetDpiForWindow", "hwnd", $hTarget)
    If Not @error And $aRet[0] > 0 Then $iDpi = $aRet[0]
    Return Round($BORDER_WIN11_RADIUS * $iDpi / 96)
EndFunc   ;==>_Border_GetCornerRadius

; Creates the frame, marker and drop preview windows. Called once at startup (before the settings
; window can exist, because GUICreate changes AutoIt's "current" GUI) and
; again on first use if that failed.
Func _Border_Init()
    If $g_hMarkerWin = 0 Then
        ; Same kind of window as the frame, filled and translucent.
        $g_hMarkerWin = GUICreate("TilingWM Preselection", 1, 1, -32000, -32000, $BORDER_WS_POPUP, $BORDER_WS_EX_EXSTYLE)
        If $g_hMarkerWin = 0 Then
            _LogWarn("Could not create the preselection marker.")
        Else
            WinSetTrans($g_hMarkerWin, "", $BORDER_MARKER_ALPHA)
            $g_iMarkerColor = -1
        EndIf
    EndIf
    If $g_hDropWin = 0 Then
        $g_hDropWin = GUICreate("TilingWM Drop Preview", 1, 1, -32000, -32000, $BORDER_WS_POPUP, $BORDER_WS_EX_EXSTYLE)
        If $g_hDropWin = 0 Then
            _LogWarn("Could not create the drop preview.")
        Else
            WinSetTrans($g_hDropWin, "", $BORDER_DROP_ALPHA)
            $g_iDropColor = -1
        EndIf
    EndIf
    If $g_hBorderWin <> 0 Then Return True
    $g_hBorderWin = GUICreate("TilingWM Border", 1, 1, -32000, -32000, $BORDER_WS_POPUP, $BORDER_WS_EX_EXSTYLE)
    If $g_hBorderWin = 0 Then
        _LogWarn("Could not create the window border.")
        Return False
    EndIf
    ; Layered windows need an alpha value to be visible. 254 instead of 255:
    ; looks identical, but the frame window covers the whole target window
    ; (only cut by its region), and applications that check whether they are
    ; covered by other windows (e.g. Chromium/Electron stop painting when
    ; occluded) treat non-opaque layered windows as not covering them.
    WinSetTrans($g_hBorderWin, "", 254)
    $g_iBorderColor = -1
    $g_sBorderShape = ""
    Return True
EndFunc   ;==>_Border_Init

; -----------------------------------------------------------------------------
; Shows the frame around $hTarget, whose visible frame is $aRect [x, y, w, h].
; $iRgb = colour (0xRRGGBB), $iWidth = thickness in pixels (>= 1).
; -----------------------------------------------------------------------------
Func _Border_Show($hTarget, $aRect, $iWidth, $iRgb)
    Local $iRadius = _Border_GetCornerRadius($hTarget)
    Return __Border_ShowFrame(_Border_CalcFrame($aRect, $iWidth, $iRadius), $iWidth, $iRadius, $iRgb, __Border_InsertAfter($hTarget))
EndFunc   ;==>_Border_Show

; -----------------------------------------------------------------------------
; Shows the frame inside the area $aArea [x, y, w, h] (work area of an empty
; monitor, issue #28), above all normal windows. Uses the same window as the
; frame of the active window: the two are never shown at the same time.
; -----------------------------------------------------------------------------
Func _Border_ShowArea($aArea, $iWidth, $iRgb)
    Return __Border_ShowFrame(_Border_CalcAreaFrame($aArea, $iWidth), $iWidth, 0, $iRgb, 0)
EndFunc   ;==>_Border_ShowArea

; Places the frame window at $aFrame (see _Border_CalcFrame) after
; $hInsertAfter in the Z-order (0 = HWND_TOP) and cuts it to a ring.
Func __Border_ShowFrame($aFrame, $iWidth, $iRadius, $iRgb, $hInsertAfter)
    If Not _Border_Init() Then Return False
    If $iRgb <> $g_iBorderColor Then
        GUISetBkColor($iRgb, $g_hBorderWin)
        $g_iBorderColor = $iRgb
    EndIf

    DllCall("user32.dll", "bool", "SetWindowPos", "hwnd", $g_hBorderWin, "hwnd", $hInsertAfter, _
            "int", $aFrame[0], "int", $aFrame[1], "int", $aFrame[2], "int", $aFrame[3], "uint", $BORDER_SWP_FLAGS)

    ; The ring shape only changes with the size (not while the window moves).
    Local $sShape = $aFrame[2] & "|" & $aFrame[3] & "|" & $iWidth & "|" & $iRadius
    If $sShape <> $g_sBorderShape Then
        If __Border_SetRingRegion($aFrame, $iWidth) Then $g_sBorderShape = $sShape
    EndIf
    $g_bBorderVisible = True
    Return True
EndFunc   ;==>__Border_ShowFrame

; Window after which an overlay goes so that it lies directly above $hTarget
; in the Z-order: the window in front of the target, skipping TilingWM's own
; overlays (after the first call they are right there). 0 = HWND_TOP.
Func __Border_InsertAfter($hTarget)
    Local $hPrev = $hTarget, $aPrev
    While 1
        $aPrev = DllCall("user32.dll", "hwnd", "GetWindow", "hwnd", $hPrev, "uint", $BORDER_GW_HWNDPREV)
        If @error Or $aPrev[0] = 0 Then Return 0
        $hPrev = $aPrev[0]
        If String($hPrev) <> String($g_hBorderWin) And String($hPrev) <> String($g_hMarkerWin) _
                And String($hPrev) <> String($g_hDropWin) Then Return $hPrev
    WEnd
EndFunc   ;==>__Border_InsertAfter

; -----------------------------------------------------------------------------
; Shows the preselection marker $aRect [x, y, w, h] above window $hTarget.
; -----------------------------------------------------------------------------
Func _Border_ShowMarker($hTarget, $aRect, $iRgb)
    If $g_hMarkerWin = 0 Then Return False
    If $iRgb <> $g_iMarkerColor Then
        GUISetBkColor($iRgb, $g_hMarkerWin)
        $g_iMarkerColor = $iRgb
    EndIf
    DllCall("user32.dll", "bool", "SetWindowPos", "hwnd", $g_hMarkerWin, "hwnd", __Border_InsertAfter($hTarget), _
            "int", $aRect[0], "int", $aRect[1], "int", $aRect[2], "int", $aRect[3], "uint", $BORDER_SWP_FLAGS)
    $g_bMarkerVisible = True
    Return True
EndFunc   ;==>_Border_ShowMarker

Func _Border_HideMarker()
    If Not $g_bMarkerVisible Then Return
    If $g_hMarkerWin <> 0 Then GUISetState(@SW_HIDE, $g_hMarkerWin)
    $g_bMarkerVisible = False
EndFunc   ;==>_Border_HideMarker

; -----------------------------------------------------------------------------
; Shows the drop preview $aRect [x, y, w, h] in colour $iRgb, above all
; normal windows (also above the window being dragged).
; -----------------------------------------------------------------------------
Func _Border_ShowDrop($aRect, $iRgb)
    If $g_hDropWin = 0 Then Return False
    If $iRgb <> $g_iDropColor Then
        GUISetBkColor($iRgb, $g_hDropWin)
        $g_iDropColor = $iRgb
    EndIf
    DllCall("user32.dll", "bool", "SetWindowPos", "hwnd", $g_hDropWin, "hwnd", $BORDER_HWND_TOPMOST, _
            "int", $aRect[0], "int", $aRect[1], "int", $aRect[2], "int", $aRect[3], "uint", $BORDER_SWP_FLAGS)
    $g_bDropVisible = True
    Return True
EndFunc   ;==>_Border_ShowDrop

Func _Border_HideDrop()
    If Not $g_bDropVisible Then Return
    If $g_hDropWin <> 0 Then GUISetState(@SW_HIDE, $g_hDropWin)
    $g_bDropVisible = False
EndFunc   ;==>_Border_HideDrop

; Cuts the frame window to a ring: outer rounded rectangle minus inner one.
Func __Border_SetRingRegion($aFrame, $iWidth)
    ; CreateRoundRectRgn excludes the right/bottom edge, hence the +1.
    Local $aOuter = DllCall("gdi32.dll", "handle", "CreateRoundRectRgn", "int", 0, "int", 0, _
            "int", $aFrame[2] + 1, "int", $aFrame[3] + 1, "int", $aFrame[4], "int", $aFrame[4])
    If @error Or $aOuter[0] = 0 Then Return False
    Local $aInner = DllCall("gdi32.dll", "handle", "CreateRoundRectRgn", "int", $iWidth, "int", $iWidth, _
            "int", $aFrame[2] - $iWidth + 1, "int", $aFrame[3] - $iWidth + 1, "int", $aFrame[5], "int", $aFrame[5])
    If @error Or $aInner[0] = 0 Then
        DllCall("gdi32.dll", "bool", "DeleteObject", "handle", $aOuter[0])
        Return False
    EndIf
    DllCall("gdi32.dll", "int", "CombineRgn", "handle", $aOuter[0], "handle", $aOuter[0], "handle", $aInner[0], "int", $BORDER_RGN_DIFF)
    DllCall("gdi32.dll", "bool", "DeleteObject", "handle", $aInner[0])
    ; After SetWindowRgn the system owns the region; it must not be deleted.
    DllCall("user32.dll", "int", "SetWindowRgn", "hwnd", $g_hBorderWin, "handle", $aOuter[0], "bool", True)
    Return True
EndFunc   ;==>__Border_SetRingRegion

Func _Border_Hide()
    If Not $g_bBorderVisible Then Return
    If $g_hBorderWin <> 0 Then GUISetState(@SW_HIDE, $g_hBorderWin)
    $g_bBorderVisible = False
EndFunc   ;==>_Border_Hide

; Destroys the frame window (on exit).
Func _Border_Shutdown()
    If $g_hBorderWin <> 0 Then GUIDelete($g_hBorderWin)
    $g_hBorderWin = 0
    If $g_hMarkerWin <> 0 Then GUIDelete($g_hMarkerWin)
    $g_hMarkerWin = 0
    $g_bMarkerVisible = False
    If $g_hDropWin <> 0 Then GUIDelete($g_hDropWin)
    $g_hDropWin = 0
    $g_bDropVisible = False
    $g_bBorderVisible = False
    $g_sBorderShape = ""
EndFunc   ;==>_Border_Shutdown
