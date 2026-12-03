#include-once
; =============================================================================
; WorkArea.au3
; Monitors and the area available for tiling on each of them (monitor minus
; taskbar).
;
; The monitor list is read with _WorkArea_Refresh() (at startup, on a full
; rescan and when the display configuration changes) and kept in
; $g_aMonitors. Monitors are addressed by index (0 .. count - 1) for the
; current layout pass and by their device name (e.g. "\\.\DISPLAY1") in the
; window model, because indexes change when monitors are added or removed.
; The primary monitor is not special.
; =============================================================================

; $g_aMonitors[i][...]: device name, work area x/y/w/h, monitor x/y/w/h
Global Const $MON_ID = 0
Global Const $MON_WORK = 1     ; [1..4] work area x, y, w, h
Global Const $MON_RECT = 5     ; [5..8] whole monitor x, y, w, h
Global Const $MON_COLS = 9
Global $g_aMonitors[1][$MON_COLS]
Global $g_iMonitorCount = 0

; -----------------------------------------------------------------------------
; Reads the monitors again. Returns True if the list changed (monitor added,
; removed, moved, resolution or taskbar changed). If the monitors cannot be
; enumerated, the primary work area is used as a single monitor.
; -----------------------------------------------------------------------------
Func _WorkArea_Refresh()
    Local $aHandles = _W32_EnumMonitors()
    Local $iCount = (@error ? 0 : UBound($aHandles))
    Local $aNew[_WorkArea_Max(1, $iCount)][$MON_COLS], $iValid = 0, $aInfo
    For $i = 0 To $iCount - 1
        $aInfo = _W32_GetMonitorInfo($aHandles[$i])
        If @error Then ContinueLoop
        ; Monitors are identified by their device name; a duplicate name would
        ; let one window be tiled twice. Never seen, but keep the first only.
        If __WorkArea_HasId($aNew, $iValid, $aInfo[0]) Then
            _LogWarn("Monitor " & $aInfo[0] & " was reported twice, ignoring the second one.")
            ContinueLoop
        EndIf
        For $j = 0 To $MON_COLS - 1
            $aNew[$iValid][$j] = $aInfo[$j]
        Next
        $iValid += 1
    Next
    If $iValid = 0 Then
        _LogWarn("Could not enumerate the monitors, using the primary work area only.")
        Local $aArea = _W32_GetPrimaryWorkArea()
        If @error Then
            Local $aFallback[4] = [0, 0, @DesktopWidth, @DesktopHeight]
            $aArea = $aFallback
        EndIf
        $aNew[0][$MON_ID] = "primary"
        For $j = 0 To 3
            $aNew[0][$MON_WORK + $j] = $aArea[$j]
            $aNew[0][$MON_RECT + $j] = $aArea[$j]
        Next
        $iValid = 1
    EndIf

    Local $bChanged = ($iValid <> $g_iMonitorCount)
    If Not $bChanged Then
        For $i = 0 To $iValid - 1
            For $j = 0 To $MON_COLS - 1
                If $aNew[$i][$j] <> $g_aMonitors[$i][$j] Then $bChanged = True
            Next
        Next
    EndIf
    If Not $bChanged Then Return False

    ReDim $aNew[$iValid][$MON_COLS]
    $g_aMonitors = $aNew
    $g_iMonitorCount = $iValid
    For $i = 0 To $g_iMonitorCount - 1
        _LogInfo("Monitor " & $i & ": " & _WorkArea_Describe($i))
    Next
    Return True
EndFunc   ;==>_WorkArea_Refresh

; Number of monitors (at least 1 once _WorkArea_Refresh() ran).
Func _WorkArea_Count()
    If $g_iMonitorCount = 0 Then _WorkArea_Refresh()
    Return $g_iMonitorCount
EndFunc   ;==>_WorkArea_Count

; Kept for compatibility with older callers.
Func _WorkArea_MonitorCount()
    Return _WorkArea_Count()
EndFunc   ;==>_WorkArea_MonitorCount

; -----------------------------------------------------------------------------
; Returns the work area of a monitor as [x, y, width, height] in physical pixels.
; -----------------------------------------------------------------------------
Func _WorkArea_Get($iMonitor = 0)
    If $iMonitor < 0 Or $iMonitor >= _WorkArea_Count() Then $iMonitor = 0
    Local $aArea[4]
    For $j = 0 To 3
        $aArea[$j] = $g_aMonitors[$iMonitor][$MON_WORK + $j]
    Next
    Return $aArea
EndFunc   ;==>_WorkArea_Get

; Stable identifier (device name) of a monitor, or "" for an invalid index.
Func _WorkArea_GetId($iMonitor)
    If $iMonitor < 0 Or $iMonitor >= _WorkArea_Count() Then Return ""
    Return $g_aMonitors[$iMonitor][$MON_ID]
EndFunc   ;==>_WorkArea_GetId

; Index of a monitor identifier, or -1 if no such monitor is connected.
Func _WorkArea_IndexOfId($sId)
    For $i = 0 To _WorkArea_Count() - 1
        If $g_aMonitors[$i][$MON_ID] = $sId Then Return $i
    Next
    Return -1
EndFunc   ;==>_WorkArea_IndexOfId

; -----------------------------------------------------------------------------
; Index of the monitor a window is on (largest part of it, or the nearest
; monitor), or -1 if it is not in the list (list not refreshed yet).
; -----------------------------------------------------------------------------
Func _WorkArea_IndexOfWindow($hWnd)
    Local $hMonitor = _W32_MonitorFromWindow($hWnd)
    If $hMonitor = 0 Then Return -1
    Local $aInfo = _W32_GetMonitorInfo($hMonitor)
    If @error Then Return -1
    Return _WorkArea_IndexOfId($aInfo[0])
EndFunc   ;==>_WorkArea_IndexOfWindow

; -----------------------------------------------------------------------------
; True if a window is in fullscreen mode (e.g. F11 in a browser or Windows
; Terminal, a fullscreen video): not maximized, no caption, and its window
; rectangle covers a whole monitor (not just the work area). Such windows
; remove their caption and frame themselves and are not maximized, so
; IsZoomed does not see them.
; -----------------------------------------------------------------------------
Func _WorkArea_IsFullscreenWindow($hWnd)
    If _W32_IsZoomed($hWnd) Or _W32_IsIconic($hWnd) Then Return False
    Local $iStyle = _W32_GetWindowLong($hWnd, $W32_GWL_STYLE)
    If BitAND($iStyle, $W32_WS_CAPTION) = $W32_WS_CAPTION Then Return False
    Local $aRect = _W32_GetWindowRect($hWnd)
    If @error Or Not IsArray($aRect) Then Return False
    Return _WorkArea_CoversMonitor($g_aMonitors, _WorkArea_Count(), $aRect)
EndFunc   ;==>_WorkArea_IsFullscreenWindow

; Index of the monitor that contains a point, or -1.
Func _WorkArea_IndexOfPoint($iX, $iY)
    Return _WorkArea_FindMonitorAt($g_aMonitors, _WorkArea_Count(), $iX, $iY)
EndFunc   ;==>_WorkArea_IndexOfPoint

; Rectangles [n][4] of the whole monitors (for _Layout_FindNeighbor).
Func _WorkArea_MonitorRects()
    Local $iCount = _WorkArea_Count()
    Local $aRects[$iCount][4]
    For $i = 0 To $iCount - 1
        For $j = 0 To 3
            $aRects[$i][$j] = $g_aMonitors[$i][$MON_RECT + $j]
        Next
    Next
    Return $aRects
EndFunc   ;==>_WorkArea_MonitorRects

; Text for the log, e.g. "\\.\DISPLAY1 1920x1080 at 0,0, work area 0,0 1920x1032".
Func _WorkArea_Describe($iMonitor)
    If $iMonitor < 0 Or $iMonitor >= $g_iMonitorCount Then Return "(none)"
    Return $g_aMonitors[$iMonitor][$MON_ID] & " " & $g_aMonitors[$iMonitor][$MON_RECT + 2] & "x" & _
            $g_aMonitors[$iMonitor][$MON_RECT + 3] & " at " & $g_aMonitors[$iMonitor][$MON_RECT] & "," & _
            $g_aMonitors[$iMonitor][$MON_RECT + 1] & ", work area " & $g_aMonitors[$iMonitor][$MON_WORK] & "," & _
            $g_aMonitors[$iMonitor][$MON_WORK + 1] & " " & $g_aMonitors[$iMonitor][$MON_WORK + 2] & "x" & _
            $g_aMonitors[$iMonitor][$MON_WORK + 3]
EndFunc   ;==>_WorkArea_Describe

; =============================================================================
; Pure helpers (tested in tests/Tests.au3)
; =============================================================================

; -----------------------------------------------------------------------------
; Index of the monitor whose whole rectangle contains the point, or -1.
; $aMonitors has the layout of $g_aMonitors; $iCount valid rows.
; -----------------------------------------------------------------------------
Func _WorkArea_FindMonitorAt($aMonitors, $iCount, $iX, $iY)
    For $i = 0 To $iCount - 1
        If $iX >= $aMonitors[$i][$MON_RECT] And $iX < $aMonitors[$i][$MON_RECT] + $aMonitors[$i][$MON_RECT + 2] And _
                $iY >= $aMonitors[$i][$MON_RECT + 1] And $iY < $aMonitors[$i][$MON_RECT + 1] + $aMonitors[$i][$MON_RECT + 3] Then Return $i
    Next
    Return -1
EndFunc   ;==>_WorkArea_FindMonitorAt

; -----------------------------------------------------------------------------
; True if the rectangle $aRect ([x, y, w, h]) covers the whole rectangle of
; one of the monitors (not just its work area). $aMonitors has the layout of
; $g_aMonitors; $iCount valid rows.
; -----------------------------------------------------------------------------
Func _WorkArea_CoversMonitor($aMonitors, $iCount, $aRect)
    If Not IsArray($aRect) Or UBound($aRect) < 4 Then Return False
    Local $iMx, $iMy
    For $i = 0 To $iCount - 1
        $iMx = $aMonitors[$i][$MON_RECT]
        $iMy = $aMonitors[$i][$MON_RECT + 1]
        If $aMonitors[$i][$MON_RECT + 2] <= 0 Or $aMonitors[$i][$MON_RECT + 3] <= 0 Then ContinueLoop
        If $aRect[0] <= $iMx And $aRect[1] <= $iMy And _
                $aRect[0] + $aRect[2] >= $iMx + $aMonitors[$i][$MON_RECT + 2] And _
                $aRect[1] + $aRect[3] >= $iMy + $aMonitors[$i][$MON_RECT + 3] Then Return True
    Next
    Return False
EndFunc   ;==>_WorkArea_CoversMonitor

; True if one of the first $iCount rows of $aMonitors has the id $sId.
Func __WorkArea_HasId($aMonitors, $iCount, $sId)
    For $i = 0 To $iCount - 1
        If $aMonitors[$i][$MON_ID] = $sId Then Return True
    Next
    Return False
EndFunc   ;==>__WorkArea_HasId

Func _WorkArea_Max($iA, $iB)
    Return ($iA > $iB ? $iA : $iB)
EndFunc   ;==>_WorkArea_Max
