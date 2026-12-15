#include-once
; =============================================================================
; Osd.au3
; Short on-screen hint (issue #15): a small dark box with one line of text,
; e.g. the name of the new layout, centred on a monitor. It stays for
; $OSD_SHOW_MS, then fades out within $OSD_FADE_MS and is hidden.
;
; Like the overlays in Border.au3 the hint is ONE window that is created once
; and only moved, re-labelled, shown and hidden: a layered (alpha < 255),
; click-through (WS_EX_TRANSPARENT), never activating tool window of
; TilingWM's own process, so the window filter ignores it. Showing it again
; while it is visible only changes text and position (no flicker, no
; stacking).
;
; The font is created for the DPI of the target monitor (the process is per
; monitor DPI aware, all sizes are physical pixels), so the hint has the same
; visual size on every monitor.
;
; Fading is driven by _Osd_Tick() from the main loop (TimerDiff, no Sleep, no
; AutoIt timer functions).
;
; Apply layer: Core decides WHEN and WHAT to show; this module only draws.
; _Osd_CalcRect(), _Osd_AlphaAt() and the _Osd_*Text() functions are pure.
; =============================================================================

Global Const $OSD_WS_POPUP = 0x80000000
Global Const $OSD_WS_EX_STYLE = BitOR(0x00000080, 0x08000000, 0x00080000, 0x00000020, 0x00000008) ; TOOLWINDOW | NOACTIVATE | LAYERED | TRANSPARENT | TOPMOST
Global Const $OSD_SS_STYLE = BitOR(0x0001, 0x0200, 0x0080) ; SS_CENTER | SS_CENTERIMAGE | SS_NOPREFIX
; Resize without showing; NOCOPYBITS: do not copy the old content (the old
; text at its old position) into the resized window.
Global Const $OSD_SWP_RESIZE = BitOR(0x0010, 0x0100, 0x0200) ; NOACTIVATE | NOCOPYBITS | NOOWNERZORDER
Global Const $OSD_SWP_SHOW = BitOR(0x0001, 0x0002, 0x0010, 0x0040, 0x0200) ; NOSIZE | NOMOVE | NOACTIVATE | SHOWWINDOW | NOOWNERZORDER
Global Const $OSD_RDW_FLAGS = BitOR(0x0001, 0x0004, 0x0080, 0x0100) ; INVALIDATE | ERASE | ALLCHILDREN | UPDATENOW
Global Const $OSD_HWND_TOPMOST = -1
Global Const $OSD_WM_SETFONT = 0x0030

Global Const $OSD_SHOW_MS = 1000     ; fully visible
Global Const $OSD_FADE_MS = 250      ; then fades out
Global Const $OSD_ALPHA = 230        ; opacity while fully visible (< 255, see CLAUDE.md)
Global Const $OSD_FONT_PX = 22       ; text height at 100 % scaling (96 DPI)
Global Const $OSD_PAD_X = 28, $OSD_PAD_Y = 14 ; padding around the text at 96 DPI
Global Const $OSD_RADIUS = 8         ; corner radius at 96 DPI
Global Const $OSD_BACK_RGB = 0x202020
Global Const $OSD_TEXT_RGB = 0xFFFFFF
Global Const $OSD_FONT_NAME = "Segoe UI"

Global $g_hOsdWin = 0          ; the hint window
Global $g_idOsdLabel = 0       ; its label control
Global $g_hOsdFont = 0         ; GDI font of the label
Global $g_iOsdFontDpi = 0      ; DPI $g_hOsdFont was created for
Global $g_sOsdShape = ""       ; "w|h|radius" of the current window region
Global $g_bOsdVisible = False
Global $g_hOsdTimer = 0        ; started when the hint was (last) shown
Global $g_iOsdAlpha = -1       ; current opacity

; -----------------------------------------------------------------------------
; Rectangle of the hint for a text of $iTextW x $iTextH pixels, centred on
; $aArea [x, y, w, h], at $iDpi. Returns [x, y, w, h, corner radius]; the box
; is never wider or higher than the area. Pure function.
; -----------------------------------------------------------------------------
Func _Osd_CalcRect($aArea, $iTextW, $iTextH, $iDpi)
    If $iDpi <= 0 Then $iDpi = 96
    Local $aRect[5]
    $aRect[2] = $iTextW + 2 * Round($OSD_PAD_X * $iDpi / 96)
    $aRect[3] = $iTextH + 2 * Round($OSD_PAD_Y * $iDpi / 96)
    If $aRect[2] > $aArea[2] Then $aRect[2] = $aArea[2]
    If $aRect[3] > $aArea[3] Then $aRect[3] = $aArea[3]
    $aRect[0] = $aArea[0] + Int(($aArea[2] - $aRect[2]) / 2)
    $aRect[1] = $aArea[1] + Int(($aArea[3] - $aRect[3]) / 2)
    $aRect[4] = Round($OSD_RADIUS * $iDpi / 96)
    Return $aRect
EndFunc   ;==>_Osd_CalcRect

; -----------------------------------------------------------------------------
; Opacity of the hint $fElapsed ms after it was shown: $iAlpha during
; $iShowMs, then linearly down within $iFadeMs. 0 = hide it. Pure function.
; -----------------------------------------------------------------------------
Func _Osd_AlphaAt($fElapsed, $iShowMs, $iFadeMs, $iAlpha)
    If $fElapsed < $iShowMs Then Return $iAlpha
    If $iFadeMs <= 0 Or $fElapsed >= $iShowMs + $iFadeMs Then Return 0
    Local $iResult = Round($iAlpha * (1 - ($fElapsed - $iShowMs) / $iFadeMs))
    Return ($iResult < 1 ? 1 : $iResult)
EndFunc   ;==>_Osd_AlphaAt

; --- Hint texts (pure functions) ------------------------------------------------

; Share of the main area, e.g. "Main area 55 %".
Func _Osd_RatioText($fRatio)
    Return "Main area " & Round($fRatio * 100) & " %"
EndFunc   ;==>_Osd_RatioText

; Number of windows in the main area, e.g. "Main area: 2 windows".
Func _Osd_MastersText($iCount)
    Return "Main area: " & $iCount & " window" & ($iCount = 1 ? "" : "s")
EndFunc   ;==>_Osd_MastersText

; Share of the active window in its split (manual layout), e.g. "Window 60 %".
Func _Osd_ShareText($fShare)
    Return "Window " & Round($fShare * 100) & " %"
EndFunc   ;==>_Osd_ShareText

; After ResetLayout.
Func _Osd_ResetText()
    Return "Split reset"
EndFunc   ;==>_Osd_ResetText

; Direction of a split in the manual layout ($TREE_SIDE_BY_SIDE / $TREE_STACKED).
Func _Osd_SplitText($sDirection)
    Return "Split: " & ($sDirection = $TREE_STACKED ? "on top of each other" : "side by side")
EndFunc   ;==>_Osd_SplitText

; Longest window name in a hint; longer titles are shortened with "...".
Global Const $OSD_MAX_NAME = 40

; ToggleScratchpad with an empty scratchpad (issue #24).
Func _Osd_ScratchpadEmptyText()
    Return "Scratchpad is empty"
EndFunc   ;==>_Osd_ScratchpadEmptyText

; A window was moved to the scratchpad (issue #27): says which one, as the
; window disappears, e.g. "Moved to the scratchpad: Untitled - Notepad".
; $sTitle is the window title, $sProcess the process name (used if the title
; is empty, without ".exe"), $iCount the number of windows in the scratchpad
; now; from 2 on it is added: "... (3 in the scratchpad)".
Func _Osd_ScratchpadMovedText($sTitle, $sProcess, $iCount)
    Local $sName = StringStripWS($sTitle, 7)
    If $sName = "" Then $sName = StringRegExpReplace(StringStripWS($sProcess, 3), "(?i)\.exe$", "")
    If $sName = "" Then $sName = "window"
    If StringLen($sName) > $OSD_MAX_NAME Then $sName = StringStripWS(StringLeft($sName, $OSD_MAX_NAME - 3), 2) & "..."
    Local $sText = "Moved to the scratchpad: " & $sName
    If $iCount > 1 Then $sText &= " (" & $iCount & " in the scratchpad)"
    Return $sText
EndFunc   ;==>_Osd_ScratchpadMovedText

; -----------------------------------------------------------------------------
; Creates the hint window. Called once at startup, before the settings window
; can exist (GUICreate changes AutoIt's "current" GUI).
; -----------------------------------------------------------------------------
Func _Osd_Init()
    If $g_hOsdWin <> 0 Then Return True
    $g_hOsdWin = GUICreate("TilingWM Hint", 1, 1, -32000, -32000, $OSD_WS_POPUP, $OSD_WS_EX_STYLE)
    If $g_hOsdWin = 0 Then
        _LogWarn("Could not create the on-screen hint window.")
        Return False
    EndIf
    GUISetBkColor($OSD_BACK_RGB, $g_hOsdWin)
    $g_idOsdLabel = GUICtrlCreateLabel("", 0, 0, 1, 1, $OSD_SS_STYLE)
    GUICtrlSetColor($g_idOsdLabel, $OSD_TEXT_RGB)
    GUICtrlSetBkColor($g_idOsdLabel, $OSD_BACK_RGB)
    WinSetTrans($g_hOsdWin, "", $OSD_ALPHA)
    $g_iOsdAlpha = $OSD_ALPHA
    Return True
EndFunc   ;==>_Osd_Init

; -----------------------------------------------------------------------------
; Shows $sText centred on $aArea [x, y, w, h] (physical pixels) and restarts
; the timeout. Never activates a window.
; -----------------------------------------------------------------------------
Func _Osd_Show($sText, $aArea)
    If $g_hOsdWin = 0 Then Return False
    Local $iDpi = _W32_GetDpiForRect($aArea)
    If Not __Osd_SetFont($iDpi) Then Return False
    Local $aText = __Osd_MeasureText($sText)
    If Not IsArray($aText) Then Return False
    Local $aRect = _Osd_CalcRect($aArea, $aText[0], $aText[1], $iDpi)

    ; First size the window and the label (still with the old content hidden
    ; or unchanged on screen), then show it and repaint window and label
    ; completely, so no part of the previous text can stay behind.
    DllCall("user32.dll", "bool", "SetWindowPos", "hwnd", $g_hOsdWin, "hwnd", $OSD_HWND_TOPMOST, _
            "int", $aRect[0], "int", $aRect[1], "int", $aRect[2], "int", $aRect[3], "uint", $OSD_SWP_RESIZE)
    GUICtrlSetPos($g_idOsdLabel, 0, 0, $aRect[2], $aRect[3])
    GUICtrlSetData($g_idOsdLabel, $sText)
    ; Set the font again each time, so the label surely draws with the font
    ; the text was measured with (else the text does not fit the box).
    DllCall("user32.dll", "lresult", "SendMessageW", "hwnd", GUICtrlGetHandle($g_idOsdLabel), "uint", $OSD_WM_SETFONT, _
            "wparam", $g_hOsdFont, "lparam", 0)
    Local $sShape = $aRect[2] & "|" & $aRect[3] & "|" & $aRect[4]
    If $sShape <> $g_sOsdShape Then
        If __Osd_SetRoundRegion($aRect[2], $aRect[3], $aRect[4]) Then $g_sOsdShape = $sShape
    EndIf
    If $g_iOsdAlpha <> $OSD_ALPHA Then
        WinSetTrans($g_hOsdWin, "", $OSD_ALPHA)
        $g_iOsdAlpha = $OSD_ALPHA
    EndIf
    DllCall("user32.dll", "bool", "SetWindowPos", "hwnd", $g_hOsdWin, "hwnd", $OSD_HWND_TOPMOST, _
            "int", 0, "int", 0, "int", 0, "int", 0, "uint", $OSD_SWP_SHOW)
    DllCall("user32.dll", "bool", "RedrawWindow", "hwnd", $g_hOsdWin, "ptr", 0, "handle", 0, "uint", $OSD_RDW_FLAGS)
    $g_hOsdTimer = TimerInit()
    $g_bOsdVisible = True
    Return True
EndFunc   ;==>_Osd_Show

; Called from the main loop: fades the hint out and hides it after the timeout.
Func _Osd_Tick()
    If Not $g_bOsdVisible Then Return
    Local $iAlpha = _Osd_AlphaAt(TimerDiff($g_hOsdTimer), $OSD_SHOW_MS, $OSD_FADE_MS, $OSD_ALPHA)
    If $iAlpha = 0 Then
        _Osd_Hide()
    ElseIf $iAlpha <> $g_iOsdAlpha Then
        WinSetTrans($g_hOsdWin, "", $iAlpha)
        $g_iOsdAlpha = $iAlpha
    EndIf
EndFunc   ;==>_Osd_Tick

Func _Osd_Hide()
    If Not $g_bOsdVisible Then Return
    If $g_hOsdWin <> 0 Then GUISetState(@SW_HIDE, $g_hOsdWin)
    $g_bOsdVisible = False
EndFunc   ;==>_Osd_Hide

; Destroys the hint window and its font (on exit).
Func _Osd_Shutdown()
    If $g_hOsdWin <> 0 Then GUIDelete($g_hOsdWin)
    $g_hOsdWin = 0
    $g_idOsdLabel = 0
    If $g_hOsdFont <> 0 Then DllCall("gdi32.dll", "bool", "DeleteObject", "handle", $g_hOsdFont)
    $g_hOsdFont = 0
    $g_iOsdFontDpi = 0
    $g_sOsdShape = ""
    $g_bOsdVisible = False
EndFunc   ;==>_Osd_Shutdown

; Gives the label a font of $OSD_FONT_PX logical pixels at $iDpi (only
; recreated when the DPI changes).
Func __Osd_SetFont($iDpi)
    If $g_hOsdFont <> 0 And $g_iOsdFontDpi = $iDpi Then Return True
    Local $aFont = DllCall("gdi32.dll", "handle", "CreateFontW", "int", -Round($OSD_FONT_PX * $iDpi / 96), "int", 0, "int", 0, "int", 0, _
            "int", 600, "dword", 0, "dword", 0, "dword", 0, "dword", 1, "dword", 0, "dword", 0, "dword", 4, "dword", 0, "wstr", $OSD_FONT_NAME)
    ; 600 = semibold, 1 = DEFAULT_CHARSET, 4 = ANTIALIASED_QUALITY (no ClearType colour fringes on a layered window)
    If @error Or $aFont[0] = 0 Then
        _LogDebug("Could not create the font of the on-screen hint.")
        Return False
    EndIf
    DllCall("user32.dll", "lresult", "SendMessageW", "hwnd", GUICtrlGetHandle($g_idOsdLabel), "uint", $OSD_WM_SETFONT, _
            "wparam", $aFont[0], "lparam", 0)
    If $g_hOsdFont <> 0 Then DllCall("gdi32.dll", "bool", "DeleteObject", "handle", $g_hOsdFont)
    $g_hOsdFont = $aFont[0]
    $g_iOsdFontDpi = $iDpi
    Return True
EndFunc   ;==>__Osd_SetFont

; Size [w, h] of $sText in the label font, or 0 on failure.
Func __Osd_MeasureText($sText)
    Local $aDC = DllCall("user32.dll", "handle", "GetDC", "hwnd", 0)
    If @error Or $aDC[0] = 0 Then Return 0
    Local $hDC = $aDC[0]
    Local $aOld = DllCall("gdi32.dll", "handle", "SelectObject", "handle", $hDC, "handle", $g_hOsdFont)
    Local $tSize = DllStructCreate("long cx;long cy")
    Local $aRet = DllCall("gdi32.dll", "bool", "GetTextExtentPoint32W", "handle", $hDC, "wstr", $sText, "int", StringLen($sText), _
            "struct*", $tSize)
    Local $bOk = (Not @error And $aRet[0] <> 0)
    If IsArray($aOld) Then DllCall("gdi32.dll", "handle", "SelectObject", "handle", $hDC, "handle", $aOld[0])
    DllCall("user32.dll", "int", "ReleaseDC", "hwnd", 0, "handle", $hDC)
    If Not $bOk Then Return 0
    Local $aSize[2] = [DllStructGetData($tSize, "cx"), DllStructGetData($tSize, "cy")]
    Return $aSize
EndFunc   ;==>__Osd_MeasureText

; Cuts the hint window to a rounded rectangle.
Func __Osd_SetRoundRegion($iW, $iH, $iRadius)
    ; CreateRoundRectRgn excludes the right/bottom edge, hence the +1.
    Local $aRgn = DllCall("gdi32.dll", "handle", "CreateRoundRectRgn", "int", 0, "int", 0, "int", $iW + 1, "int", $iH + 1, _
            "int", 2 * $iRadius, "int", 2 * $iRadius)
    If @error Or $aRgn[0] = 0 Then Return False
    ; After SetWindowRgn the system owns the region; it must not be deleted.
    DllCall("user32.dll", "int", "SetWindowRgn", "hwnd", $g_hOsdWin, "handle", $aRgn[0], "bool", True)
    Return True
EndFunc   ;==>__Osd_SetRoundRegion
