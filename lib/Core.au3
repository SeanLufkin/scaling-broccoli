#include-once
; =============================================================================
; Core.au3
; Orchestration: connects detection (Filter/Model), layout calculation
; (Layouts) and applying (Apply). Runs exclusively in the main loop.
;
;   _Core_ProcessEvents()  drains the event queue and updates the model
;   _Core_RequestLayout()  marks a re-layout as pending (debounced)
;   _Core_IsLayoutDue()    True when the debounce time has elapsed
;   _Core_Relayout()       computes and applies the current layout
;   _Core_FullRescan()     enumerates all top-level windows (startup/recovery)
; =============================================================================

Global $g_bRunning = True        ; main loop runs while True
Global $g_iLayoutIndex = 0       ; index into the layout registry

; --- Debounce state ---------------------------------------------------------------
Global $g_bLayoutPending = False
Global $g_hPendingFirst = 0      ; timer of the first event of the current burst
Global $g_hPendingLast = 0       ; timer of the latest event

; --- Result of the last layout pass (used for drag & drop hit testing and,
;     later, for a drop preview). [i][0] = hWnd, [i][1..4] = x, y, w, h
Global $g_aLastTiles[1][5]
Global $g_iLastTileCount = 0

Global $g_hDragWnd = 0           ; window currently dragged by the user (or 0)

; =============================================================================
; Layout selection
; =============================================================================

Func _Core_SelectLayout($sName)
    Local $iIndex = _Layout_Find($sName)
    If $iIndex < 0 Then
        _LogWarn("Unknown layout '" & $sName & "'. Available: " & _Layout_ListNames() & ". Using '" & _Layout_GetName(0) & "'.")
        $iIndex = 0
    EndIf
    $g_iLayoutIndex = $iIndex
    _LogInfo("Active layout: " & _Layout_GetName($g_iLayoutIndex))
EndFunc   ;==>_Core_SelectLayout

Func _Core_NextLayout()
    If _Layout_Count() = 0 Then Return
    $g_iLayoutIndex = Mod($g_iLayoutIndex + 1, _Layout_Count())
    _LogInfo("Switched layout to: " & _Layout_GetName($g_iLayoutIndex))
EndFunc   ;==>_Core_NextLayout

; =============================================================================
; Debounce
; =============================================================================

Func _Core_RequestLayout()
    If Not $g_bLayoutPending Then
        $g_bLayoutPending = True
        $g_hPendingFirst = TimerInit()
    EndIf
    $g_hPendingLast = TimerInit()
EndFunc   ;==>_Core_RequestLayout

; A burst of events is merged into one re-layout: it runs when no new event
; arrived for DebounceMs, or at the latest DebounceMaxMs after the first event.
Func _Core_IsLayoutDue()
    If Not $g_bLayoutPending Then Return False
    If TimerDiff($g_hPendingLast) >= $g_iDebounceMs Then Return True
    Return TimerDiff($g_hPendingFirst) >= $g_iDebounceMaxMs
EndFunc   ;==>_Core_IsLayoutDue

; =============================================================================
; Event processing
; =============================================================================

Func _Core_ProcessEvents()
    Local $iType, $hWnd, $sData
    While _Queue_Pop($iType, $hWnd, $sData)
        _Core_HandleEvent($iType, $hWnd, $sData)
    WEnd
    If _Queue_TakeOverflow() Then
        _LogWarn("Event queue overflow, performing a full rescan.")
        _Core_FullRescan()
        _Core_RequestLayout()
    EndIf
EndFunc   ;==>_Core_ProcessEvents

Func _Core_HandleEvent($iType, $hWnd, $sData)
    If $iType <> $EVT_WINDOW_REDRAW Then _LogDebug("Event " & _Queue_EventName($iType) & " " & String($hWnd) & " " & $sData)

    Switch $iType
        Case $EVT_COMMAND
            _Commands_Execute($sData, $hWnd)

        Case $EVT_WINDOW_DESTROYED
            If $g_hDragWnd <> 0 And _Model_Key($g_hDragWnd) = _Model_Key($hWnd) Then $g_hDragWnd = 0
            If _Model_Has($hWnd) Then
                _LogInfo("Window gone: " & _Core_Describe($hWnd))
                _Model_Remove($hWnd)
                _Core_RequestLayout()
            EndIf

        Case $EVT_MOVESIZE_START
            _Core_OnDragStart($hWnd)

        Case $EVT_MOVESIZE_END
            _Core_OnDragEnd($hWnd)

        Case $EVT_MINIMIZE_START, $EVT_MINIMIZE_END, $EVT_CLOAK_CHANGED, $EVT_WINDOW_CREATED
            ; Presence of a window may have changed.
            If _Model_Has($hWnd) Then
                If _Model_IsTiled($hWnd) Then _Core_RequestLayout()
            ElseIf _Core_TryManage($hWnd) Then
                _Core_RequestLayout()
            EndIf

        Case $EVT_WINDOW_ACTIVATED, $EVT_WINDOW_REDRAW
            ; Known windows: nothing to do. Unknown windows may have become
            ; tileable in the meantime (e.g. a title was set after creation).
            If Not _Model_Has($hWnd) And _Core_TryManage($hWnd) Then _Core_RequestLayout()
    EndSwitch
EndFunc   ;==>_Core_HandleEvent

; =============================================================================
; Window management
; =============================================================================

; -----------------------------------------------------------------------------
; Adds a window to the model if it passes the filter. Rules decide whether it
; starts tiled or floating. Returns True if the model changed.
; -----------------------------------------------------------------------------
Func _Core_TryManage($hWnd)
    If Not IsHWnd($hWnd) Or _Model_Has($hWnd) Then Return False
    Local $sReason = _Filter_Check($hWnd)
    If $sReason <> "" Then
        If $sReason <> "not visible" And $sReason <> "not a window" Then _LogDebug("Not managed " & _Core_DescribeLive($hWnd) & ": " & $sReason)
        Return False
    EndIf

    Local $sProcess = _W32_GetProcessName($hWnd)
    Local $sClass = _W32_GetClassName($hWnd)
    _Model_Add($hWnd, $sProcess, $sClass, WinGetTitle($hWnd))
    _Model_SaveGeometry($hWnd)

    Local $sAction = _Rules_Match($sProcess, $sClass)
    If $sAction = $RULE_ACTION_FLOAT Then
        _Model_SetState($hWnd, $STATE_FLOATING, $SOURCE_RULE)
    ElseIf $sAction = $RULE_ACTION_TILE Then
        _Model_SetState($hWnd, $STATE_TILED, $SOURCE_RULE)
    Else
        _Model_SetState($hWnd, $STATE_TILED, $SOURCE_AUTO)
    EndIf
    _LogInfo("Managing " & _Core_Describe($hWnd) & " as " & _Model_Get($hWnd, "State"))
    Return True
EndFunc   ;==>_Core_TryManage

; -----------------------------------------------------------------------------
; Enumerates all top-level windows once (startup, manual retile, recovery).
; WinList returns windows in Z-order, so the active window gets the first tile.
; -----------------------------------------------------------------------------
Func _Core_FullRescan()
    _Model_PruneDead()
    Local $aList = WinList()
    Local $iAdded = 0
    For $i = 1 To $aList[0][0]
        If _Core_TryManage($aList[$i][1]) Then $iAdded += 1
    Next
    _LogInfo("Rescan: " & $iAdded & " new window(s), " & _Model_Count() & " managed, " & _Order_Count() & " tiled.")
EndFunc   ;==>_Core_FullRescan

; Takes a window out of the tiling because it cannot be moved.
Func _Core_MarkUnmovable($hWnd)
    _LogWarn("Cannot move " & _Core_Describe($hWnd) & " (elevated process?). It is now floating.")
    _Model_SetState($hWnd, $STATE_FLOATING, $SOURCE_ERROR)
EndFunc   ;==>_Core_MarkUnmovable

; =============================================================================
; Layout pass
; =============================================================================

; -----------------------------------------------------------------------------
; Computes the layout for all present tiled windows (in order) and applies it.
; Windows being dragged keep their slot but are not moved.
; -----------------------------------------------------------------------------
Func _Core_Relayout()
    $g_bLayoutPending = False
    _Model_PruneDead()

    ; 1. Collect present tiled windows in order (minimized/cloaked ones keep
    ;    their place in the order but get no rectangle).
    Local $iOrderCount = _Order_Count()
    Local $aWindows[$iOrderCount + 1], $iCount = 0, $hWnd
    For $i = 0 To $iOrderCount - 1
        $hWnd = _Order_Get($i)
        If _Filter_IsPresent($hWnd) Then
            $aWindows[$iCount] = $hWnd
            $iCount += 1
        EndIf
    Next
    $g_iLastTileCount = 0
    If $iCount = 0 Then
        _LogDebug("Relayout: no tiled windows.")
        Return
    EndIf

    ; 2. Pure layout calculation.
    Local $aArea = _WorkArea_Get(0)
    Local $aRects = _Layout_Compute($g_iLayoutIndex, $aArea, $iCount, $g_iGap, $g_iOuterGap)
    If @error Then
        _LogError("Layout '" & _Layout_GetName($g_iLayoutIndex) & "' failed (error " & @error & ").")
        If $g_iLayoutIndex = 0 Then Return
        $g_iLayoutIndex = 0
        $aRects = _Layout_Compute($g_iLayoutIndex, $aArea, $iCount, $g_iGap, $g_iOuterGap)
        If @error Then Return
    EndIf

    ; 3. Remember the result and apply it.
    ReDim $g_aLastTiles[$iCount][5]
    Local $aRect[4], $bRetry = False
    For $i = 0 To $iCount - 1
        $g_aLastTiles[$i][0] = $aWindows[$i]
        For $j = 0 To 3
            $g_aLastTiles[$i][$j + 1] = $aRects[$i][$j]
            $aRect[$j] = $aRects[$i][$j]
        Next
        If _Model_Get($aWindows[$i], "Dragging", False) Then ContinueLoop
        If Not _Apply_MoveWindow($aWindows[$i], $aRect) Then
            _Core_MarkUnmovable($aWindows[$i])
            $bRetry = True
        EndIf
    Next
    $g_iLastTileCount = $iCount
    _LogDebug("Relayout: " & $iCount & " window(s) with layout '" & _Layout_GetName($g_iLayoutIndex) & "'.")

    ; A window dropped out of the tiling -> the others can use its space.
    If $bRetry Then _Core_RequestLayout()
EndFunc   ;==>_Core_Relayout

; Returns the index into $g_aLastTiles containing the point, or -1.
Func _Core_HitTestTile($iX, $iY)
    For $i = 0 To $g_iLastTileCount - 1
        If $iX >= $g_aLastTiles[$i][1] And $iX < $g_aLastTiles[$i][1] + $g_aLastTiles[$i][3] And _
                $iY >= $g_aLastTiles[$i][2] And $iY < $g_aLastTiles[$i][2] + $g_aLastTiles[$i][4] Then Return $i
    Next
    Return -1
EndFunc   ;==>_Core_HitTestTile

; =============================================================================
; Drag & drop
; =============================================================================

Func _Core_OnDragStart($hWnd)
    If Not _Model_IsTiled($hWnd) Then Return
    Local $aRect = _W32_GetWindowRect($hWnd)
    If IsArray($aRect) Then
        _Model_Set($hWnd, "DragStartW", $aRect[2])
        _Model_Set($hWnd, "DragStartH", $aRect[3])
    EndIf
    ; From now on the layout code leaves this window alone.
    _Model_Set($hWnd, "Dragging", True)
    $g_hDragWnd = $hWnd
    _LogDebug("Drag started: " & _Core_Describe($hWnd))
EndFunc   ;==>_Core_OnDragStart

; -----------------------------------------------------------------------------
; On release: if the MOUSE (not the window) is over another tile, swap the two
; windows in the order. Afterwards the layout is applied normally, so snapping
; back after an invalid drop or a resize is not a special case.
; -----------------------------------------------------------------------------
Func _Core_OnDragEnd($hWnd)
    $g_hDragWnd = 0
    If Not _Model_IsTiled($hWnd) Then Return
    Local $bWasDragging = _Model_Get($hWnd, "Dragging", False)
    _Model_Set($hWnd, "Dragging", False)

    If $bWasDragging Then
        ; A changed size means the user resized the window -> just snap back.
        Local $aRect = _W32_GetWindowRect($hWnd)
        Local $bResized = IsArray($aRect) And _
                (Abs($aRect[2] - _Model_Get($hWnd, "DragStartW", 0)) > 2 Or Abs($aRect[3] - _Model_Get($hWnd, "DragStartH", 0)) > 2)
        If $bResized Then
            _LogDebug("Resize ended, snapping back: " & _Core_Describe($hWnd))
        Else
            Local $aCursor = _W32_GetCursorPos()
            If IsArray($aCursor) Then
                Local $iTile = _Core_HitTestTile($aCursor[0], $aCursor[1])
                If $iTile >= 0 And _Model_Key($g_aLastTiles[$iTile][0]) <> _Model_Key($hWnd) Then
                    Local $iFrom = _Order_IndexOf($hWnd)
                    Local $iTo = _Order_IndexOf($g_aLastTiles[$iTile][0])
                    If _Order_Swap($iFrom, $iTo) Then _LogInfo("Swapped " & _Core_Describe($hWnd) & " with " & _Core_Describe($g_aLastTiles[$iTile][0]))
                EndIf
            EndIf
        EndIf
    EndIf
    _Core_Relayout()
EndFunc   ;==>_Core_OnDragEnd

; =============================================================================
; Order manipulation / floating
; =============================================================================

; Swaps a window with its nearest present neighbour in the order (-1 / +1).
Func _Core_MoveInOrder($hWnd, $iDirection)
    Local $iFrom = _Order_IndexOf($hWnd)
    If $iFrom < 0 Then
        _LogDebug("MoveInOrder: active window is not tiled.")
        Return
    EndIf
    Local $iTo = $iFrom + $iDirection
    While $iTo >= 0 And $iTo < _Order_Count()
        If _Filter_IsPresent(_Order_Get($iTo)) Then ExitLoop
        $iTo += $iDirection
    WEnd
    If $iTo < 0 Or $iTo >= _Order_Count() Then Return
    _Order_Swap($iFrom, $iTo)
    _Core_Relayout()
EndFunc   ;==>_Core_MoveInOrder

; -----------------------------------------------------------------------------
; Toggles a window between tiled and floating (manual / temporary).
; Floating: leaves the order and returns to its geometry from before tiling.
; Tiled again: current geometry is remembered, window is appended to the order.
; -----------------------------------------------------------------------------
Func _Core_ToggleFloat($hWnd)
    If Not IsHWnd($hWnd) Then Return
    If Not _Model_Has($hWnd) Then
        If _Core_TryManage($hWnd) Then
            _Core_Relayout()
        Else
            _LogInfo("Active window cannot be managed: " & _Filter_Check($hWnd))
        EndIf
        Return
    EndIf

    If _Model_IsTiled($hWnd) Then
        _Model_SetState($hWnd, $STATE_FLOATING, $SOURCE_MANUAL)
        If _Model_Get($hWnd, "HasOrig", False) Then
            _Apply_RestoreGeometry($hWnd, _Model_Get($hWnd, "OrigX"), _Model_Get($hWnd, "OrigY"), _
                    _Model_Get($hWnd, "OrigW"), _Model_Get($hWnd, "OrigH"), _Model_Get($hWnd, "WasMaximized", False))
        EndIf
        _LogInfo("Floating: " & _Core_Describe($hWnd))
    Else
        If Not _Filter_IsCandidate($hWnd) Then
            _LogInfo("Window cannot be tiled: " & _Filter_Check($hWnd))
            Return
        EndIf
        _Model_SaveGeometry($hWnd)
        _Model_SetState($hWnd, $STATE_TILED, $SOURCE_MANUAL)
        _LogInfo("Tiled: " & _Core_Describe($hWnd))
    EndIf
    _Core_Relayout()
EndFunc   ;==>_Core_ToggleFloat

; Moves all windows that are tiled back to their geometry from before tiling.
Func _Core_RestoreAllWindows()
    Local $aKeys = _Model_Keys(), $hWnd
    For $sKey In $aKeys
        $hWnd = _Model_KeyToHwnd($sKey)
        If _Model_IsTiled($hWnd) And _Model_Get($hWnd, "HasOrig", False) Then
            _Apply_RestoreGeometry($hWnd, _Model_Get($hWnd, "OrigX"), _Model_Get($hWnd, "OrigY"), _
                    _Model_Get($hWnd, "OrigW"), _Model_Get($hWnd, "OrigH"), _Model_Get($hWnd, "WasMaximized", False))
        EndIf
    Next
EndFunc   ;==>_Core_RestoreAllWindows

; =============================================================================
; Debug helpers
; =============================================================================

; Description from the model, e.g. 0x00000000000A12F4 [firefox.exe | MozillaWindowClass] "Title"
Func _Core_Describe($hWnd)
    If Not _Model_Has($hWnd) Then Return _Core_DescribeLive($hWnd)
    Return String($hWnd) & " [" & _Model_Get($hWnd, "Process") & " | " & _Model_Get($hWnd, "Class") & "] """ & _
            StringLeft(_Model_Get($hWnd, "Title"), 60) & """"
EndFunc   ;==>_Core_Describe

; Description from live window data (for windows not in the model).
Func _Core_DescribeLive($hWnd)
    Return String($hWnd) & " [" & _W32_GetProcessName($hWnd) & " | " & _W32_GetClassName($hWnd) & "] """ & _
            StringLeft(WinGetTitle($hWnd), 60) & """"
EndFunc   ;==>_Core_DescribeLive

; Writes the complete model and order to the log.
Func _Core_DumpState()
    _LogInfo("===== State: layout=" & _Layout_GetName($g_iLayoutIndex) & ", managed=" & _Model_Count() & ", tiled=" & _Order_Count() & " =====")
    Local $hWnd
    For $i = 0 To _Order_Count() - 1
        $hWnd = _Order_Get($i)
        _LogInfo("  order[" & $i & "] " & _Core_Describe($hWnd) & (_Filter_IsPresent($hWnd) ? "" : " (not present)"))
    Next
    Local $aKeys = _Model_Keys()
    For $sKey In $aKeys
        $hWnd = _Model_KeyToHwnd($sKey)
        If _Model_IsFloating($hWnd) Then _LogInfo("  floating (" & _Model_Get($hWnd, "StateSource") & ") " & _Core_Describe($hWnd))
    Next
    For $i = 0 To $g_iLastTileCount - 1
        _LogInfo("  tile[" & $i & "] " & $g_aLastTiles[$i][1] & "," & $g_aLastTiles[$i][2] & " " & _
                $g_aLastTiles[$i][3] & "x" & $g_aLastTiles[$i][4] & " -> " & String($g_aLastTiles[$i][0]))
    Next
EndFunc   ;==>_Core_DumpState
