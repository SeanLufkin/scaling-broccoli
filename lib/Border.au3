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
; Apply layer: Core decides WHICH window gets the frame; this module only
; draws it. _Border_CalcFrame() is a pure function.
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

; Creates the frame window. Called once at startup (before the settings
; window can exist, because GUICreate changes AutoIt's "current" GUI) and
; again on first use if that failed.
Func _Border_Init()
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
    If Not _Border_Init() Then Return False
    If $iRgb <> $g_iBorderColor Then
        GUISetBkColor($iRgb, $g_hBorderWin)
        $g_iBorderColor = $iRgb
    EndIf

    Local $iRadius = _Border_GetCornerRadius($hTarget)
    Local $aFrame = _Border_CalcFrame($aRect, $iWidth, $iRadius)

    ; Directly above the target: insert after the window that is in front of
    ; it, skipping our own frame window (after the first call it is right there).
    Local $hInsertAfter = 0 ; HWND_TOP
    Local $hPrev = $hTarget, $aPrev
    While 1
        $aPrev = DllCall("user32.dll", "hwnd", "GetWindow", "hwnd", $hPrev, "uint", $BORDER_GW_HWNDPREV)
        If @error Or $aPrev[0] = 0 Then ExitLoop
        $hPrev = $aPrev[0]
        If String($hPrev) <> String($g_hBorderWin) Then
            $hInsertAfter = $hPrev
            ExitLoop
        EndIf
    WEnd
    DllCall("user32.dll", "bool", "SetWindowPos", "hwnd", $g_hBorderWin, "hwnd", $hInsertAfter, _
            "int", $aFrame[0], "int", $aFrame[1], "int", $aFrame[2], "int", $aFrame[3], "uint", $BORDER_SWP_FLAGS)

    ; The ring shape only changes with the size (not while the window moves).
    Local $sShape = $aFrame[2] & "|" & $aFrame[3] & "|" & $iWidth & "|" & $iRadius
    If $sShape <> $g_sBorderShape Then
        If __Border_SetRingRegion($aFrame, $iWidth) Then $g_sBorderShape = $sShape
    EndIf
    $g_bBorderVisible = True
    Return True
EndFunc   ;==>_Border_Show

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
    $g_bBorderVisible = False
    $g_sBorderShape = ""
EndFunc   ;==>_Border_Shutdown
