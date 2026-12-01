#include-once
; =============================================================================
; Core.au3
; Orchestration: connects detection (Filter/Model), layout calculation
; (Layouts) and applying (Apply). Runs exclusively in the main loop.
;
;   _Core_ProcessEvents()  drains the event and command queues, updates the model
;   _Core_RequestLayout()  marks a re-layout as pending (debounced)
;   _Core_IsLayoutDue()    True when the debounce time has elapsed
;   _Core_Relayout()       computes and applies the current layout
;   _Core_FullRescan()     enumerates all top-level windows (startup/recovery)
; =============================================================================

Global $g_bRunning = True        ; main loop runs while True
Global $g_iLayoutIndex = 0       ; index into the layout registry

; Layout parameters (master ratio, master count, Fibonacci splits; see
; Layouts.au3), one set per layout, so every layout keeps its own split while
; TilingWM runs. Built from the configured defaults.
Global $g_aLayoutParams[1]
Global $g_iParamsDefaultRatioPct = -1 ; defaults the current sets were built from
Global $g_iParamsDefaultMasters = -1
Global Const $CORE_RATIO_STEP = 0.05  ; step of GrowMaster / ShrinkMaster

; --- Debounce state ---------------------------------------------------------------
Global $g_bLayoutPending = False
Global $g_hPendingFirst = 0      ; timer of the first event of the current burst
Global $g_hPendingLast = 0       ; timer of the latest event

; One delayed re-check, e.g. for windows that the shell reported as destroyed
; while they were still closing. Not polling: armed only by such an event.
Global Const $CORE_RECHECK_DELAY_MS = 1000
Global $g_bRecheckPending = False
Global $g_hRecheckTimer = 0

; --- Result of the last layout pass (used for drag & drop hit testing and,
;     later, for a drop preview). [i][0] = hWnd, [i][1..4] = x, y, w, h
Global $g_aLastTiles[1][5]
Global $g_iLastTileCount = 0

; --- Coloured border of the active window (Windows 11 DWM border colour) -------
Global $g_bBorderSupported = False   ; native DWM border colour available (Windows 11)
Global $g_bBorderOverlayDirty = False ; the wide frame (Border.au3) must be redrawn
Global $g_bBordersTouched = False    ; True once any border colour was changed
Global $g_hBorderWnd = 0             ; window that currently shows the active colour

; Window currently dragged by the user (or 0). A record's "Dragging" flag only
; counts while it matches this handle; see _Core_IsBeingDragged().
Global $g_hDragWnd = 0

; =============================================================================
; Layout selection
; =============================================================================

Func _Core_SelectLayout($sName)
    Local $iIndex = _Layout_Find($sName)
    If $iIndex < 0 Then
        _LogWarn("Unknown layout '" & $sName & "'. Available: " & _Layout_ListNames() & ". Using '" & _Layout_GetName(0) & "'.")
        $iIndex = 0
    EndIf
    _Core_SetLayoutIndex($iIndex)
EndFunc   ;==>_Core_SelectLayout

Func _Core_NextLayout()
    If _Layout_Count() = 0 Then Return
    _Core_SetLayoutIndex(Mod($g_iLayoutIndex + 1, _Layout_Count()))
EndFunc   ;==>_Core_NextLayout

Func _Core_PrevLayout()
    If _Layout_Count() = 0 Then Return
    _Core_SetLayoutIndex(Mod($g_iLayoutIndex - 1 + _Layout_Count(), _Layout_Count()))
EndFunc   ;==>_Core_PrevLayout

; =============================================================================
; Layout parameters (issue #4)
; =============================================================================

; -----------------------------------------------------------------------------
; Builds one parameter set per layout from the configured defaults. Without
; $bForce, existing sets (with the user's adjustments) are kept unless the
; defaults changed (e.g. in the settings window).
; -----------------------------------------------------------------------------
Func _Core_InitLayoutParams($bForce = False)
    Local $iCount = _Layout_Max(1, _Layout_Count())
    If Not $bForce And $g_iParamsDefaultRatioPct = $g_iMasterRatioPct And $g_iParamsDefaultMasters = $g_iMasterCount _
            And UBound($g_aLayoutParams) = $iCount Then Return
    ReDim $g_aLayoutParams[$iCount]
    For $i = 0 To $iCount - 1
        $g_aLayoutParams[$i] = _Layout_DefaultParams($g_iMasterRatioPct / 100, $g_iMasterCount)
    Next
    $g_iParamsDefaultRatioPct = $g_iMasterRatioPct
    $g_iParamsDefaultMasters = $g_iMasterCount
EndFunc   ;==>_Core_InitLayoutParams

Func _Core_CurrentParams()
    Return $g_aLayoutParams[$g_iLayoutIndex]
EndFunc   ;==>_Core_CurrentParams

Func _Core_SetCurrentParams($aParams)
    $g_aLayoutParams[$g_iLayoutIndex] = $aParams
EndFunc   ;==>_Core_SetCurrentParams

; Text for the log, e.g. "main area 55 %, 1 main window(s)".
Func _Core_DescribeParams($aParams)
    Return "main area " & Round($aParams[$LAYOUT_P_RATIO] * 100) & " %, " & $aParams[$LAYOUT_P_MASTERS] & " main window(s)"
EndFunc   ;==>_Core_DescribeParams

; GrowMaster / ShrinkMaster: changes the share of the main area.
Func _Core_AdjustRatio($fDelta)
    Local $aParams = _Core_CurrentParams()
    $aParams[$LAYOUT_P_RATIO] = _Layout_ClampRatio(Round($aParams[$LAYOUT_P_RATIO] + $fDelta, 3))
    _Core_SetCurrentParams($aParams)
    _LogInfo("Layout '" & _Layout_GetName($g_iLayoutIndex) & "': " & _Core_DescribeParams($aParams))
    _Core_Relayout()
EndFunc   ;==>_Core_AdjustRatio

; IncMasters / DecMasters: changes the number of windows in the main area.
Func _Core_AdjustMasters($iDelta)
    Local $aParams = _Core_CurrentParams()
    $aParams[$LAYOUT_P_MASTERS] = _Layout_ClampMasters($aParams[$LAYOUT_P_MASTERS] + $iDelta)
    _Core_SetCurrentParams($aParams)
    _LogInfo("Layout '" & _Layout_GetName($g_iLayoutIndex) & "': " & _Core_DescribeParams($aParams))
    _Core_Relayout()
EndFunc   ;==>_Core_AdjustMasters

; ResetLayout: the current layout gets the default split again.
Func _Core_ResetLayoutParams()
    _Core_SetCurrentParams(_Layout_DefaultParams($g_iMasterRatioPct / 100, $g_iMasterCount))
    _LogInfo("Layout '" & _Layout_GetName($g_iLayoutIndex) & "' reset: " & _Core_DescribeParams(_Core_CurrentParams()))
    _Core_Relayout()
EndFunc   ;==>_Core_ResetLayoutParams

; -----------------------------------------------------------------------------
; After the user resized tiled window $hWnd with the mouse: let the layout turn
; the new size into new parameters (e.g. a new master ratio). Layouts without
; a resize handler keep their split; the window then snaps back.
; -----------------------------------------------------------------------------
Func _Core_ApplyMouseResize($hWnd)
    If Not _Layout_IsResizable($g_iLayoutIndex) Then
        _LogDebug("Resize ended, layout '" & _Layout_GetName($g_iLayoutIndex) & "' is not adjustable, snapping back.")
        Return
    EndIf
    Local $iTile = _Core_FindTileIndex($hWnd)
    If $iTile < 0 Then Return
    Local $aNew = _W32_GetExtendedFrameBounds($hWnd)
    If @error Then $aNew = _W32_GetWindowRect($hWnd)
    If Not IsArray($aNew) Then Return
    Local $aOld[4] = [$g_aLastTiles[$iTile][1], $g_aLastTiles[$iTile][2], $g_aLastTiles[$iTile][3], $g_aLastTiles[$iTile][4]]
    Local $aParams = _Layout_ResizeParams($g_iLayoutIndex, _WorkArea_Get(0), $g_iLastTileCount, $g_iGap, $g_iOuterGap, _
            _Core_CurrentParams(), $iTile, $aOld, $aNew)
    If @error Then
        _LogDebug("Resize could not be applied to the layout (error " & @error & ").")
        Return
    EndIf
    _Core_SetCurrentParams($aParams)
    _LogInfo("Layout '" & _Layout_GetName($g_iLayoutIndex) & "' adjusted by mouse: " & _Core_DescribeParams($aParams))
EndFunc   ;==>_Core_ApplyMouseResize

; True for an empty window handle (0). Must not use HWnd(), which returns 0
; for every window that no longer exists (see _Model_Key).
Func _Core_IsNullHandle($hWnd)
    Return Dec(StringTrimLeft(_Model_Key($hWnd), 2), 2) = 0
EndFunc   ;==>_Core_IsNullHandle

; Single place that changes the active layout (keeps log and tray tooltip in sync).
Func _Core_SetLayoutIndex($iIndex)
    $g_iLayoutIndex = $iIndex
    TraySetToolTip("TilingWM - " & _Layout_GetName($g_iLayoutIndex))
    _LogInfo("Active layout: " & _Layout_GetName($g_iLayoutIndex))
EndFunc   ;==>_Core_SetLayoutIndex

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
    If $g_bRecheckPending And TimerDiff($g_hRecheckTimer) >= $CORE_RECHECK_DELAY_MS Then
        $g_bRecheckPending = False
        _LogDebug("Delayed re-check.")
        Return True
    EndIf
    If Not $g_bLayoutPending Then Return False
    If TimerDiff($g_hPendingLast) >= $g_iDebounceMs Then Return True
    Return TimerDiff($g_hPendingFirst) >= $g_iDebounceMaxMs
EndFunc   ;==>_Core_IsLayoutDue

; =============================================================================
; Event processing
; =============================================================================

Func _Core_ProcessEvents()
    Local $iType, $hWnd, $sAction, $iDropped
    While _Queue_Pop($iType, $hWnd)
        _Core_HandleEvent($iType, $hWnd)
    WEnd
    $iDropped = _Queue_TakeDropped()
    If $iDropped > 0 Then
        ; Lost window events are recovered by looking at the real state again.
        _LogWarn($iDropped & " window event(s) were dropped (queue full or busy), performing a full rescan.")
        _Core_FullRescan()
        _Core_RequestLayout()
    EndIf

    While _Queue_PopCommand($hWnd, $sAction)
        _LogDebug("Command " & $sAction & " " & String($hWnd))
        _Commands_Execute($sAction, $hWnd)
    WEnd
    $iDropped = _Queue_TakeDroppedCommands()
    If $iDropped > 0 Then _LogWarn($iDropped & " hotkey press(es) were dropped, please press again.")

    ; At most one redraw of the wide frame per loop, however many events
    ; (e.g. while the active window is dragged) touched it.
    If $g_bBorderOverlayDirty Then _Core_UpdateBorderOverlay()
EndFunc   ;==>_Core_ProcessEvents

Func _Core_HandleEvent($iType, $hWnd)
    ; Redraw and location events arrive in large numbers (e.g. hundreds while
    ; a window is dragged) and are not logged individually.
    If $iType <> $EVT_WINDOW_REDRAW And $iType <> $EVT_LOCATION_CHANGED Then _LogDebug("Event " & _Queue_EventName($iType) & " " & String($hWnd))
    ; Anything that happens to the framed window (move, resize, minimize,
    ; hide, close ...) means the frame has to follow.
    If _Model_Key($hWnd) = _Model_Key($g_hBorderWnd) Then $g_bBorderOverlayDirty = True

    Switch $iType
        Case $EVT_WINDOW_DESTROYED, $EVT_OBJECT_DESTROYED
            ; The shell sends HSHELL_WINDOWDESTROYED when the taskbar button goes
            ; away: when a window is destroyed, when it is only hidden (e.g.
            ; minimized to the tray), and sometimes shortly BEFORE a closing
            ; window really disappears. Hidden windows stay in the model with
            ; their place in the order and their saved geometry;
            ; _Filter_IsPresent() keeps them out of the layout until they are
            ; shown again. A window that was still closing is caught by the
            ; later EVENT_OBJECT_DESTROY ($EVT_OBJECT_DESTROYED) or HIDE event.
            ; Many of these shell messages carry no window handle; ignore them.
            If _Core_IsNullHandle($hWnd) Then Return
            Local $bExists = _W32_IsWindow($hWnd), $bManaged = _Model_Has($hWnd)
            _LogDebug("Window closed or hidden: " & String($hWnd) & " exists=" & $bExists & _
                    " managed=" & $bManaged & " tiled=" & _Model_IsTiled($hWnd))
            If Not $bExists Then
                If _Core_IsDragWindow($hWnd) Then $g_hDragWnd = 0
                If $bManaged Then
                    _LogInfo("Window gone: " & _Core_Describe($hWnd))
                    _Model_Remove($hWnd)
                EndIf
            EndIf
            ; Always re-tile - also when the window is no longer in the model -
            ; and look again once more after a second, in case the window was
            ; still closing. Both are debounced and cheap: windows that are
            ; already in place are not moved.
            _Core_RequestLayout()
            $g_bRecheckPending = True
            $g_hRecheckTimer = TimerInit()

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

        Case $EVT_LOCATION_CHANGED
            _Core_OnLocationChanged($hWnd)

        Case $EVT_VISIBILITY_CHANGED
            ; A managed window was shown or hidden: it gains or loses its tile.
            ; (The hook only forwards windows that were in the model.)
            _LogDebug("Visibility changed: " & String($hWnd) & " visible=" & _W32_IsWindowVisible($hWnd))
            _Core_RequestLayout()

        Case $EVT_WORKAREA_CHANGED
            _LogInfo("Work area changed, re-tiling.")
            _Core_RequestLayout()

        Case $EVT_WINDOW_ACTIVATED, $EVT_WINDOW_REDRAW
            ; Known windows: nothing to do. Unknown windows may have become
            ; tileable in the meantime (e.g. a title was set after creation).
            If Not _Model_Has($hWnd) And _Core_TryManage($hWnd) Then _Core_RequestLayout()
            If $iType = $EVT_WINDOW_ACTIVATED Then _Core_UpdateFocusBorder()

        Case $EVT_FOREGROUND_CHANGED
            _Core_UpdateFocusBorder()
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

    ; Decide before the record exists: for unknown windows _IsTileable()
    ; applies the rules (a "float" rule makes it floating).
    Local $bTile = _IsTileable($hWnd)
    Local $sProcess = _W32_GetProcessName($hWnd)
    Local $sClass = _W32_GetClassName($hWnd)
    _Model_Add($hWnd, $sProcess, $sClass, WinGetTitle($hWnd))
    _Model_SaveGeometry($hWnd)

    If Not $bTile Then
        _Model_SetState($hWnd, $STATE_FLOATING, $SOURCE_RULE)
    ElseIf _Rules_Match($sProcess, $sClass) = $RULE_ACTION_TILE Then
        _Model_SetState($hWnd, $STATE_TILED, $SOURCE_RULE)
    Else
        _Model_SetState($hWnd, $STATE_TILED, $SOURCE_AUTO)
    EndIf
    _LogInfo("Managing " & _Core_Describe($hWnd) & " as " & _Model_Get($hWnd, "State"))
    If _Model_IsTiled($hWnd) Then _Core_PrepareForTiling($hWnd)
    _Core_InitWindowBorder($hWnd)
    Return True
EndFunc   ;==>_Core_TryManage

; -----------------------------------------------------------------------------
; A window that is maximized when it enters the tiling (at startup or when the
; user tiles it explicitly) is restored first, without activating it. A window
; the user maximizes LATER stays maximized (see _Core_OnLocationChanged).
; The "Maximized" flag starts as the current state, so the restore that
; follows is noticed as a change and triggers a layout pass.
; -----------------------------------------------------------------------------
Func _Core_PrepareForTiling($hWnd)
    Local $bZoomed = _W32_IsZoomed($hWnd)
    _Model_Set($hWnd, "Maximized", $bZoomed)
    If $bZoomed And Not _Apply_IsProtected($hWnd) Then
        _LogDebug("Restoring maximized window before tiling: " & _Core_Describe($hWnd))
        _Apply_Unmaximize($hWnd)
    EndIf
EndFunc   ;==>_Core_PrepareForTiling

; -----------------------------------------------------------------------------
; Maximize / restore by the user. A maximized tiled window keeps its place in
; the order but gets no tile (the others share the screen behind it); once
; the user restores it, it is put back into its tile.
; -----------------------------------------------------------------------------
Func _Core_OnLocationChanged($hWnd)
    If Not _Model_IsTiled($hWnd) Then Return
    ; Minimizing is handled by the minimize events; IsZoomed is False while a
    ; maximized window is minimized, which must not count as "restored".
    If _W32_IsIconic($hWnd) Then Return
    Local $bZoomed = _W32_IsZoomed($hWnd)
    If $bZoomed = _Model_Get($hWnd, "Maximized", False) Then Return
    _Model_Set($hWnd, "Maximized", $bZoomed)
    If $bZoomed Then
        _LogInfo("Maximized by the user, leaving it maximized: " & _Core_Describe($hWnd))
    Else
        _LogInfo("Restored, back to its tile: " & _Core_Describe($hWnd))
    EndIf
    _Core_RequestLayout()
EndFunc   ;==>_Core_OnLocationChanged

; Synchronises the "Maximized" flags with reality (after lost events).
Func _Core_SyncMaximizedFlags()
    Local $aKeys = _Model_Keys(), $hWnd
    For $sKey In $aKeys
        $hWnd = _Model_KeyToHwnd($sKey)
        If _Model_IsTiled($hWnd) Then _Model_Set($hWnd, "Maximized", _W32_IsZoomed($hWnd))
    Next
EndFunc   ;==>_Core_SyncMaximizedFlags

; True if a tiled window takes part in the layout right now: present
; (not minimized, hidden or cloaked) and not maximized by the user.
Func _Core_GetsTile($hWnd)
    Return _Filter_IsPresent($hWnd) And Not _W32_IsZoomed($hWnd)
EndFunc   ;==>_Core_GetsTile

; -----------------------------------------------------------------------------
; Enumerates all top-level windows once (startup, manual retile, recovery).
; WinList returns windows in Z-order, so the active window gets the first tile.
; -----------------------------------------------------------------------------
Func _Core_FullRescan()
    _Model_PruneDead()
    _Core_ResetStaleDrag()
    _Core_SyncMaximizedFlags()
    Local $aList = WinList()
    Local $iAdded = 0
    For $i = 1 To $aList[0][0]
        If _Core_TryManage($aList[$i][1]) Then $iAdded += 1
    Next
    _LogInfo("Rescan: " & $iAdded & " new window(s), " & _Model_Count() & " managed, " & _Order_Count() & " tiled.")
EndFunc   ;==>_Core_FullRescan

; Takes a window out of the tiling because it cannot be moved.
Func _Core_MarkUnmovable($hWnd)
    _LogWarn("Cannot move " & _Core_Describe($hWnd) & _
            " because it belongs to an elevated process (run TilingWM as administrator to tile it). It is now floating.")
    _Model_SetState($hWnd, $STATE_FLOATING, $SOURCE_ERROR)
EndFunc   ;==>_Core_MarkUnmovable

; Puts windows that were floated because they could not be moved back into the
; tiling (used by the Retile command). Returns the number of windows.
Func _Core_RetryUnmovable()
    Local $aKeys = _Model_Keys(), $hWnd, $iCount = 0
    For $sKey In $aKeys
        $hWnd = _Model_KeyToHwnd($sKey)
        If _Model_IsFloating($hWnd) And _Model_Get($hWnd, "StateSource") = $SOURCE_ERROR Then
            ; Restore the original reason for tiling (rule or automatic).
            If _Rules_Match(_Model_Get($hWnd, "Process"), _Model_Get($hWnd, "Class")) = $RULE_ACTION_TILE Then
                _Model_SetState($hWnd, $STATE_TILED, $SOURCE_RULE)
            Else
                _Model_SetState($hWnd, $STATE_TILED, $SOURCE_AUTO)
            EndIf
            _Core_PrepareForTiling($hWnd)
            $iCount += 1
        EndIf
    Next
    If $iCount > 0 Then _LogInfo("Retrying " & $iCount & " window(s) that could not be moved before.")
    Return $iCount
EndFunc   ;==>_Core_RetryUnmovable

; =============================================================================
; Layout pass
; =============================================================================

; -----------------------------------------------------------------------------
; Computes the layout for all present tiled windows (in order) and applies it.
; Windows being dragged keep their slot but are not moved.
; -----------------------------------------------------------------------------
Func _Core_Relayout()
    $g_bLayoutPending = False
    Local $iPruned = _Model_PruneDead()
    If $iPruned > 0 Then _LogDebug("Relayout: removed " & $iPruned & " closed window(s) from the model.")
    If IsHWnd($g_hDragWnd) And Not _W32_IsWindow($g_hDragWnd) Then $g_hDragWnd = 0

    ; 1. Collect tiled windows that get a tile, in order (minimized, hidden,
    ;    cloaked or user-maximized ones keep their place but get no rectangle).
    Local $iOrderCount = _Order_Count()
    Local $aWindows[$iOrderCount + 1], $iCount = 0, $hWnd
    For $i = 0 To $iOrderCount - 1
        $hWnd = _Order_Get($i)
        If _Core_GetsTile($hWnd) Then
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
    Local $aRects = _Layout_Compute($g_iLayoutIndex, $aArea, $iCount, $g_iGap, $g_iOuterGap, _Core_CurrentParams())
    If @error Then
        _LogError("Layout '" & _Layout_GetName($g_iLayoutIndex) & "' failed (error " & @error & ").")
        If $g_iLayoutIndex = 0 Then Return
        _Core_SetLayoutIndex(0)
        $aRects = _Layout_Compute($g_iLayoutIndex, $aArea, $iCount, $g_iGap, $g_iOuterGap, _Core_CurrentParams())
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
        If _Core_IsBeingDragged($aWindows[$i]) Then ContinueLoop
        If Not _Apply_MoveWindow($aWindows[$i], $aRect) Then
            _Core_MarkUnmovable($aWindows[$i])
            $bRetry = True
        EndIf
    Next
    $g_iLastTileCount = $iCount
    _LogDebug("Relayout: " & $iCount & " window(s) with layout '" & _Layout_GetName($g_iLayoutIndex) & "'.")

    ; A window dropped out of the tiling -> the others can use its space.
    If $bRetry Then _Core_RequestLayout()
    $g_bBorderOverlayDirty = True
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

; True if $hWnd is the window of the drag currently in progress.
Func _Core_IsDragWindow($hWnd)
    Return IsHWnd($g_hDragWnd) And _Model_Key($g_hDragWnd) = _Model_Key($hWnd)
EndFunc   ;==>_Core_IsDragWindow

; -----------------------------------------------------------------------------
; True if the layout must leave this window alone because the user drags it.
; A "Dragging" flag that does not belong to the current drag is stale (its
; MOVESIZEEND event was lost) and is cleared here, so a window can never be
; excluded from the layout forever.
; -----------------------------------------------------------------------------
Func _Core_IsBeingDragged($hWnd)
    If Not _Model_Get($hWnd, "Dragging", False) Then Return False
    If _Core_IsDragWindow($hWnd) Then Return True
    _LogDebug("Clearing stale drag flag: " & _Core_Describe($hWnd))
    _Model_Set($hWnd, "Dragging", False)
    Return False
EndFunc   ;==>_Core_IsBeingDragged

; Ends the current drag without swapping (its end event never arrived).
Func _Core_CancelDrag()
    If IsHWnd($g_hDragWnd) Then
        _LogDebug("Cancelling drag of " & _Core_Describe($g_hDragWnd))
        _Model_Set($g_hDragWnd, "Dragging", False)
    EndIf
    $g_hDragWnd = 0
EndFunc   ;==>_Core_CancelDrag

; -----------------------------------------------------------------------------
; Used by the full rescan (Retile command, dropped events): if a drag is
; recorded but the mouse button is no longer held, its end event was lost.
; Also clears every other leftover "Dragging" flag.
; -----------------------------------------------------------------------------
Func _Core_ResetStaleDrag()
    If IsHWnd($g_hDragWnd) And Not _W32_IsPrimaryMouseButtonDown() Then _Core_CancelDrag()
    Local $aKeys = _Model_Keys(), $hWnd
    For $sKey In $aKeys
        $hWnd = _Model_KeyToHwnd($sKey)
        _Core_IsBeingDragged($hWnd) ; clears the flag unless it is the active drag
    Next
EndFunc   ;==>_Core_ResetStaleDrag

Func _Core_OnDragStart($hWnd)
    If Not _Model_IsTiled($hWnd) Then Return
    ; Only one drag can be in progress; a leftover one is stale.
    If IsHWnd($g_hDragWnd) And Not _Core_IsDragWindow($hWnd) Then _Core_CancelDrag()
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
    If _Core_IsDragWindow($hWnd) Then $g_hDragWnd = 0
    If Not _Model_IsTiled($hWnd) Then Return
    Local $bWasDragging = _Model_Get($hWnd, "Dragging", False)
    _Model_Set($hWnd, "Dragging", False)

    If $bWasDragging Then
        ; A changed size means the user resized the window: adjustable layouts
        ; take the new size over (issue #4), the others snap back.
        Local $aRect = _W32_GetWindowRect($hWnd)
        Local $bResized = IsArray($aRect) And _
                (Abs($aRect[2] - _Model_Get($hWnd, "DragStartW", 0)) > 2 Or Abs($aRect[3] - _Model_Get($hWnd, "DragStartH", 0)) > 2)
        If $bResized Then
            _Core_ApplyMouseResize($hWnd)
        Else
            Local $aCursor = _W32_GetCursorPos()
            If IsArray($aCursor) Then
                Local $iTile = _Core_HitTestTile($aCursor[0], $aCursor[1])
                If $iTile >= 0 Then
                    Local $hTarget = $g_aLastTiles[$iTile][0]
                    ; The tiles are from the last layout pass; the target may have
                    ; been minimized or floated since. Only swap with a window
                    ; that still holds its tile.
                    If _Model_Key($hTarget) <> _Model_Key($hWnd) And _Model_IsTiled($hTarget) And _Core_GetsTile($hTarget) Then
                        Local $iFrom = _Order_IndexOf($hWnd)
                        Local $iTo = _Order_IndexOf($hTarget)
                        If _Order_Swap($iFrom, $iTo) Then _LogInfo("Swapped " & _Core_Describe($hWnd) & " with " & _Core_Describe($hTarget))
                    EndIf
                EndIf
            EndIf
        EndIf
    EndIf
    _Core_Relayout()
EndFunc   ;==>_Core_OnDragEnd

; =============================================================================
; Order manipulation / floating
; =============================================================================

; -----------------------------------------------------------------------------
; Swaps the active window with the neighbouring tile in a direction ("left",
; "right", "up", "down"). Like the focus hotkeys, the neighbour is found
; geometrically, so "right" is the window that is really to the right on the
; screen, in every layout. The two windows swap their places in the order;
; the focus stays on the moved window.
; -----------------------------------------------------------------------------
Func _Core_MoveDirection($hWnd, $sDirection)
    Local $iSource = _Core_FindTileIndex($hWnd)
    If $iSource < 0 Then
        _LogDebug("Move " & $sDirection & ": active window has no tile.")
        Return
    EndIf
    Local $iTarget = _Layout_FindNeighbor(_Core_LastTileRects(), $g_iLastTileCount, $iSource, $sDirection)
    If $iTarget < 0 Then
        _LogDebug("Move " & $sDirection & ": no window in that direction.")
        Return
    EndIf
    Local $hTarget = $g_aLastTiles[$iTarget][0]
    If Not _Model_IsTiled($hTarget) Or Not _Core_GetsTile($hTarget) Then Return
    If _Order_Swap(_Order_IndexOf($hWnd), _Order_IndexOf($hTarget)) Then
        _LogInfo("Moved " & $sDirection & ": swapped " & _Core_Describe($hWnd) & " with " & _Core_Describe($hTarget))
        _Core_Relayout()
    EndIf
EndFunc   ;==>_Core_MoveDirection

; Rectangles [n][4] of the last layout pass (for _Layout_FindNeighbor).
Func _Core_LastTileRects()
    Local $iCount = _Layout_Max(1, $g_iLastTileCount)
    Local $aRects[$iCount][4]
    For $i = 0 To $g_iLastTileCount - 1
        For $j = 0 To 3
            $aRects[$i][$j] = $g_aLastTiles[$i][$j + 1]
        Next
    Next
    Return $aRects
EndFunc   ;==>_Core_LastTileRects

; Index of a window in the last layout pass, or -1.
Func _Core_FindTileIndex($hWnd)
    Local $sKey = _Model_Key($hWnd)
    For $i = 0 To $g_iLastTileCount - 1
        If _Model_Key($g_aLastTiles[$i][0]) = $sKey Then Return $i
    Next
    Return -1
EndFunc   ;==>_Core_FindTileIndex

; -----------------------------------------------------------------------------
; Moves the focus to the neighbouring tile in a direction (issue #5). The
; neighbour is found geometrically from the last layout pass, so it works
; with every layout. If the active window has no tile (floating, unmanaged,
; desktop), the first tile is focused.
; -----------------------------------------------------------------------------
Func _Core_FocusDirection($hActive, $sDirection)
    If $g_iLastTileCount = 0 Then Return
    Local $iSource = _Core_FindTileIndex($hActive)
    Local $iTarget = 0
    If $iSource >= 0 Then $iTarget = _Layout_FindNeighbor(_Core_LastTileRects(), $g_iLastTileCount, $iSource, $sDirection)
    If $iTarget < 0 Then
        _LogDebug("Focus " & $sDirection & ": no window in that direction.")
        Return
    EndIf
    Local $hTarget = $g_aLastTiles[$iTarget][0]
    ; The tiles are from the last layout pass; skip a window that has gone.
    If Not _Model_IsTiled($hTarget) Or Not _Core_GetsTile($hTarget) Then Return
    _LogDebug("Focus " & $sDirection & ": " & _Core_Describe($hTarget))
    ; WinActivate uses the usual workarounds for the foreground lock; the
    ; hotkey press gives this process the right to change the foreground.
    WinActivate($hTarget)
EndFunc   ;==>_Core_FocusDirection

; -----------------------------------------------------------------------------
; Toggles a window between tiled and floating (manual / temporary).
; Floating: leaves the order and returns to its geometry from before tiling.
; Tiled again: current geometry is remembered, window is appended to the order.
; -----------------------------------------------------------------------------
Func _Core_ToggleFloat($hWnd)
    If Not IsHWnd($hWnd) Then Return
    If Not _Model_Has($hWnd) Then
        ; Not managed yet: an unmanaged window is effectively floating, so the
        ; toggle means "tile it". Add it first; if a float rule made it
        ; floating, the explicit user action overrides the rule.
        If Not _Core_TryManage($hWnd) Then
            _LogInfo("Active window cannot be managed: " & _Filter_Check($hWnd))
            Return
        EndIf
        If _Model_IsFloating($hWnd) Then
            _Model_SetState($hWnd, $STATE_TILED, $SOURCE_MANUAL)
            _Core_PrepareForTiling($hWnd)
        EndIf
        _LogInfo("Tiled: " & _Core_Describe($hWnd))
        _Core_Relayout()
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
        _Core_PrepareForTiling($hWnd)
        _LogInfo("Tiled: " & _Core_Describe($hWnd))
    EndIf
    _Core_Relayout()
EndFunc   ;==>_Core_ToggleFloat

; -----------------------------------------------------------------------------
; Re-evaluates the rules for all managed windows after the configuration was
; reloaded. Windows the user toggled manually and windows that could not be
; moved keep their state.
; -----------------------------------------------------------------------------
Func _Core_ReapplyRules()
    Local $aKeys = _Model_Keys(), $hWnd, $sSource, $sAction
    For $sKey In $aKeys
        $hWnd = _Model_KeyToHwnd($sKey)
        $sSource = _Model_Get($hWnd, "StateSource")
        If $sSource = $SOURCE_MANUAL Or $sSource = $SOURCE_ERROR Then ContinueLoop
        $sAction = _Rules_Match(_Model_Get($hWnd, "Process"), _Model_Get($hWnd, "Class"))

        If $sAction = $RULE_ACTION_IGNORE Then
            ; No longer managed: leave the window where it is.
            _LogInfo("Rule change: no longer managing " & _Core_Describe($hWnd))
            If $g_bBordersTouched Then _Apply_SetBorderColor($hWnd, -1)
            _Model_Remove($hWnd)
        ElseIf $sAction = $RULE_ACTION_FLOAT Then
            If _Model_IsTiled($hWnd) Then
                _Model_SetState($hWnd, $STATE_FLOATING, $SOURCE_RULE)
                _Apply_RestoreGeometry($hWnd, _Model_Get($hWnd, "OrigX"), _Model_Get($hWnd, "OrigY"), _
                        _Model_Get($hWnd, "OrigW"), _Model_Get($hWnd, "OrigH"), _Model_Get($hWnd, "WasMaximized", False))
                _LogInfo("Rule change: floating " & _Core_Describe($hWnd))
            EndIf
        ElseIf _Model_IsFloating($hWnd) Then
            ; Floating only because of a rule that no longer applies.
            If Not _Filter_IsCandidate($hWnd) Then ContinueLoop
            _Model_SaveGeometry($hWnd)
            _Model_SetState($hWnd, $STATE_TILED, ($sAction = $RULE_ACTION_TILE ? $SOURCE_RULE : $SOURCE_AUTO))
            _Core_PrepareForTiling($hWnd)
            _LogInfo("Rule change: tiling " & _Core_Describe($hWnd))
        Else
            _Model_Set($hWnd, "StateSource", ($sAction = $RULE_ACTION_TILE ? $SOURCE_RULE : $SOURCE_AUTO))
        EndIf
    Next
EndFunc   ;==>_Core_ReapplyRules

; =============================================================================
; Coloured border of the active window (issue #2)
;
; Windows 11 lets other processes set the colour of a window's border via
; DwmSetWindowAttribute(DWMWA_BORDER_COLOR). It does not change the window
; size, so the tiling geometry is unaffected. The active managed window gets
; ActiveBorderColor, all other managed windows InactiveBorderColor (or the
; system default). Unmanaged windows are never touched.
; =============================================================================

Func _Core_InitBorders()
    _Border_Init()
    $g_bBorderSupported = (@OSBuild >= 22000)
    If Not $g_bBorderSupported And ($g_iActiveBorderRgb >= 0 Or $g_iInactiveBorderRgb >= 0) Then
        _LogInfo("The thin native border colour needs Windows 11; only the wide frame (BorderWidth) is shown.")
    EndIf
EndFunc   ;==>_Core_InitBorders

; True if any border feature is configured. The native colour additionally
; needs Windows 11 (checked in _Core_ApplyBorder); the wide frame works on
; Windows 10 as well.
Func _Core_BordersEnabled()
    Return $g_iActiveBorderRgb >= 0 Or $g_iInactiveBorderRgb >= 0
EndFunc   ;==>_Core_BordersEnabled

; Sets the active or inactive colour (-1 = system default) on one window.
Func _Core_ApplyBorder($hWnd, $bActive)
    If Not $g_bBorderSupported Then Return
    Local $iRgb = ($bActive ? $g_iActiveBorderRgb : $g_iInactiveBorderRgb)
    $g_bBordersTouched = True
    If Not _Apply_SetBorderColor($hWnd, $iRgb) Then
        _LogDebug("Could not set the border colour of " & String($hWnd) & " (HRESULT 0x" & Hex(@extended, 8) & ")")
    EndIf
EndFunc   ;==>_Core_ApplyBorder

; Called for every newly managed window.
Func _Core_InitWindowBorder($hWnd)
    If Not _Core_BordersEnabled() Then Return
    If $g_iInactiveBorderRgb >= 0 Then _Core_ApplyBorder($hWnd, False)
    _Core_UpdateFocusBorder()
EndFunc   ;==>_Core_InitWindowBorder

; -----------------------------------------------------------------------------
; Moves the active colour to the current foreground window (if it is managed)
; and gives the previously active window the inactive colour back.
; -----------------------------------------------------------------------------
Func _Core_UpdateFocusBorder()
    If Not _Core_BordersEnabled() Or $g_iActiveBorderRgb < 0 Then Return
    Local $hForeground = _W32_GetForegroundWindow()
    If _Model_Key($hForeground) = _Model_Key($g_hBorderWnd) Then Return

    If Not _Core_IsNullHandle($g_hBorderWnd) And _Model_Has($g_hBorderWnd) And _W32_IsWindow($g_hBorderWnd) Then
        _Core_ApplyBorder($g_hBorderWnd, False)
    EndIf
    $g_hBorderWnd = 0
    If Not _Core_IsNullHandle($hForeground) And _Model_Has($hForeground) Then
        _Core_ApplyBorder($hForeground, True)
        $g_hBorderWnd = $hForeground
    EndIf
    $g_bBorderOverlayDirty = True
EndFunc   ;==>_Core_UpdateFocusBorder

; -----------------------------------------------------------------------------
; Shows the wide frame (Border.au3) around the active managed window, or hides
; it when there is none, the feature is off, or the window is minimized,
; hidden, cloaked or maximized (a maximized window has no room for a frame).
; -----------------------------------------------------------------------------
Func _Core_UpdateBorderOverlay()
    $g_bBorderOverlayDirty = False
    If $g_iBorderWidth <= 0 Or $g_iActiveBorderRgb < 0 Or _Core_IsNullHandle($g_hBorderWnd) _
            Or Not _Model_Has($g_hBorderWnd) Or Not _Filter_IsPresent($g_hBorderWnd) Or _W32_IsZoomed($g_hBorderWnd) Then
        _Border_Hide()
        Return
    EndIf
    Local $aFrame = _W32_GetExtendedFrameBounds($g_hBorderWnd)
    If @error Then $aFrame = _W32_GetWindowRect($g_hBorderWnd)
    If Not IsArray($aFrame) Then
        _Border_Hide()
        Return
    EndIf
    _Border_Show($g_hBorderWnd, $aFrame, $g_iBorderWidth, $g_iActiveBorderRgb)
EndFunc   ;==>_Core_UpdateBorderOverlay

; Re-applies the colours to all managed windows (after the settings changed;
; also resets them to the default when the feature was switched off).
Func _Core_RefreshAllBorders()
    If $g_bBorderSupported And (_Core_BordersEnabled() Or $g_bBordersTouched) Then
        Local $aKeys = _Model_Keys(), $hWnd
        For $sKey In $aKeys
            $hWnd = _Model_KeyToHwnd($sKey)
            If _W32_IsWindow($hWnd) Then _Core_ApplyBorder($hWnd, False)
        Next
    EndIf
    $g_hBorderWnd = 0
    _Core_UpdateFocusBorder()
    _Core_UpdateBorderOverlay() ; also hides the frame when it was switched off
EndFunc   ;==>_Core_RefreshAllBorders

; Gives all managed windows the system default border back (on exit).
Func _Core_ResetAllBorders()
    _Border_Shutdown()
    If Not $g_bBordersTouched Then Return
    Local $aKeys = _Model_Keys(), $hWnd
    For $sKey In $aKeys
        $hWnd = _Model_KeyToHwnd($sKey)
        If _W32_IsWindow($hWnd) Then _Apply_SetBorderColor($hWnd, -1)
    Next
    $g_hBorderWnd = 0
EndFunc   ;==>_Core_ResetAllBorders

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

; Raw Win32/DWM state of a window, for diagnostics (DumpState).
Func _Core_DescribeWindowState($hWnd)
    Local $sState = String($hWnd) & " " & _Model_Get($hWnd, "State") & ": exists=" & _W32_IsWindow($hWnd)
    If Not _W32_IsWindow($hWnd) Then Return $sState
    $sState &= " visible=" & _W32_IsWindowVisible($hWnd) & " minimized=" & _W32_IsIconic($hWnd) & _
            " maximized=" & _W32_IsZoomed($hWnd) & " cloaked=" & _W32_IsCloaked($hWnd) & _
            " alpha=" & _W32_GetLayeredAlpha($hWnd) & _
            " style=0x" & Hex(_W32_GetWindowLong($hWnd, $W32_GWL_STYLE), 8) & _
            " exstyle=0x" & Hex(_W32_GetWindowLong($hWnd, $W32_GWL_EXSTYLE), 8)
    Local $aRect = _W32_GetWindowRect($hWnd)
    If IsArray($aRect) Then $sState &= " rect=" & $aRect[0] & "," & $aRect[1] & " " & $aRect[2] & "x" & $aRect[3]
    Local $aFrame = _W32_GetExtendedFrameBounds($hWnd)
    If IsArray($aFrame) Then $sState &= " frame=" & $aFrame[0] & "," & $aFrame[1] & " " & $aFrame[2] & "x" & $aFrame[3]
    Return $sState & " title=""" & StringLeft(WinGetTitle($hWnd), 40) & """"
EndFunc   ;==>_Core_DescribeWindowState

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
        _LogInfo("  order[" & $i & "] " & _Core_Describe($hWnd) & (_Core_GetsTile($hWnd) ? "" : " (no tile: minimized, hidden or maximized)"))
    Next
    Local $aKeys = _Model_Keys()
    For $sKey In $aKeys
        $hWnd = _Model_KeyToHwnd($sKey)
        If _Model_IsFloating($hWnd) Then _LogInfo("  floating (" & _Model_Get($hWnd, "StateSource") & ") " & _Core_Describe($hWnd))
    Next
    ; Detailed window state, to find out how an application hides a window.
    For $sKey In $aKeys
        $hWnd = _Model_KeyToHwnd($sKey)
        _LogInfo("  detail " & _Core_DescribeWindowState($hWnd))
    Next
    For $i = 0 To $g_iLastTileCount - 1
        _LogInfo("  tile[" & $i & "] " & $g_aLastTiles[$i][1] & "," & $g_aLastTiles[$i][2] & " " & _
                $g_aLastTiles[$i][3] & "x" & $g_aLastTiles[$i][4] & " -> " & String($g_aLastTiles[$i][0]))
    Next
EndFunc   ;==>_Core_DumpState
