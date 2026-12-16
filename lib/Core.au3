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
; Paused tiling (issue #13): events still keep the model up to date, but no
; window is moved and no frame or border colour is shown. Changed only by
; _Core_SetPaused(); not saved, TilingWM always starts unpaused.
Global $g_bPaused = False

; Scratchpad (issue #24). The windows themselves are marked in the model
; (State "scratchpad", see WindowModel.au3).
Global $g_iScratchSeq = 0          ; number given to the last window moved to the scratchpad
Global $g_iScratchLastSeq = 0      ; number of the window shown last (cycling)
Global $g_sScratchActivateKey = "" ; window to activate as soon as it is visible

; Layout parameters (master ratio, master count, Fibonacci splits; see
; Layouts.au3), one set per monitor and layout, so every monitor and every
; layout keeps its own split while TilingWM runs. Sets are created from the
; configured defaults the first time they are changed.
;   $g_oParamIndex  key "<monitor id>|<layout index>" -> index into $g_aParamSets
Global $g_oParamIndex = 0
Global $g_aParamSets[1]
Global $g_iParamSetCount = 0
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

; --- Result of the last layout pass, all monitors (used for drag & drop hit
;     testing and the directional hotkeys). [i][0] = hWnd, [i][1..4] = x, y, w, h,
;     [i][5] = monitor index. The tiles of one monitor are stored together, in
;     the order the layout got them.
Global $g_aLastTiles[1][6]
Global $g_iLastTileCount = 0

; --- Coloured border of the active window (Windows 11 DWM border colour) -------
Global $g_bBorderSupported = False   ; native DWM border colour available (Windows 11)
Global $g_bBorderOverlayDirty = False ; the wide frame (Border.au3) must be redrawn
Global $g_bBordersTouched = False    ; True once any border colour was changed
Global $g_hBorderWnd = 0             ; window that currently shows the active colour

; --- Manual layout (issue #7) -------------------------------------------------
; Preselection: the window (key) that the next new window splits, and the side
; it goes to ("right", "down", ...). Global, not per monitor: only one window
; is active at a time.
Global $g_sPreselKey = ""
Global $g_sPreselSide = ""
Global Const $CORE_PRESEL_RGB = 0xF59E0B ; colour of frame and marker while preselected
Global Const $CORE_DROP_RGB = 0x3B82F6   ; drop preview colour when the active border colour is off
; The last two tiled windows that were active, newest first. A new window
; usually becomes active before it is tiled, so the window that was active
; before it is the one it splits.
Global $g_sFocusKey = ""
Global $g_sPrevFocusKey = ""

; --- Chosen empty monitor (issue #28) -------------------------------------------
; An empty monitor (no tiles) chosen with a focus hotkey or a click on its
; desktop: the next new tiled window opens there. Id of the monitor, "" = none.
; Only with NewWindowMonitor=focused and while the tiling is not paused.
Global $g_sTargetMonitor = ""
Global $g_bTargetByHotkey = False ; chosen by a focus hotkey (not by a click)
Global $g_hTargetTimer = 0        ; when it was chosen
; The focus hotkey activates the desktop itself; the desktop activation that
; follows must not be taken for a click (the mouse may be anywhere).
Global Const $CORE_TARGET_HOTKEY_GRACE_MS = 1000
Global Const $CORE_TARGET_MIN_FRAME = 4 ; frame width if the active window frame is off
Global $g_bTargetMouseDown = False ; primary mouse button state at the last tick

; Window currently dragged by the user (or 0). A record's "Dragging" flag only
; counts while it matches this handle; see _Core_IsBeingDragged().
Global $g_hDragWnd = 0
; Drop preview while dragging (issue #10): what is shown ("x|y|w|h|colour",
; "" = hidden) and the action it shows (for the log).
Global $g_sDropPreviewShown = ""
Global $g_sDropPreviewAction = ""
; Tile a dragged window would get on another monitor (issue #21), computed
; again only when what it depends on changes ($g_sJoinPreviewFor).
Global $g_sJoinPreviewFor = ""
Global $g_aJoinPreviewTile = 0
Global $g_bJoinPreviewPresel = False
; Counts the layout passes, so cached results notice a new layout.
Global $g_iLayoutPass = 0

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
; On-screen hint (issue #15)
; =============================================================================

; -----------------------------------------------------------------------------
; Shows $sText briefly (Osd.au3) on the monitor a command acts on: the monitor
; of window $hWnd, or the one under the mouse. Only for changes the user made
; while TilingWM runs, never at startup. Off with ShowLayoutHint=0.
; -----------------------------------------------------------------------------
Func _Core_ShowHint($hWnd, $sText)
    If Not $g_bShowLayoutHint Then Return
    Local $iMonitor = _WorkArea_IndexOfId(_Core_CommandMonitor($hWnd))
    If $iMonitor < 0 Then $iMonitor = 0
    _Osd_Show($sText, _WorkArea_Get($iMonitor))
EndFunc   ;==>_Core_ShowHint

; Shows the name of the active layout (after NextLayout / PrevLayout or a
; layout change in the settings).
Func _Core_ShowLayoutHint($hWnd)
    _Core_ShowHint($hWnd, _Layout_GetName($g_iLayoutIndex))
EndFunc   ;==>_Core_ShowLayoutHint

; =============================================================================
; Layout parameters (issue #4)
; =============================================================================

; -----------------------------------------------------------------------------
; Resets all parameter sets to the configured defaults. Without $bForce,
; existing sets (with the user's adjustments) are kept unless the defaults
; changed (e.g. in the settings window).
; -----------------------------------------------------------------------------
Func _Core_InitLayoutParams($bForce = False)
    If Not IsObj($g_oParamIndex) Then
        $g_oParamIndex = ObjCreate("Scripting.Dictionary")
        $g_oParamIndex.CompareMode = 1
        $bForce = True
    EndIf
    If Not $bForce And $g_iParamsDefaultRatioPct = $g_iMasterRatioPct And $g_iParamsDefaultMasters = $g_iMasterCount Then Return
    $g_oParamIndex.RemoveAll()
    $g_iParamSetCount = 0
    $g_iParamsDefaultRatioPct = $g_iMasterRatioPct
    $g_iParamsDefaultMasters = $g_iMasterCount
EndFunc   ;==>_Core_InitLayoutParams

; Parameters of the current layout on a monitor (monitor id).
Func _Core_GetParams($sMonitor)
    Local $sKey = $sMonitor & "|" & $g_iLayoutIndex
    If $g_oParamIndex.Exists($sKey) Then Return $g_aParamSets[$g_oParamIndex.Item($sKey)]
    Return _Layout_DefaultParams($g_iMasterRatioPct / 100, $g_iMasterCount)
EndFunc   ;==>_Core_GetParams

Func _Core_SetParams($sMonitor, $aParams)
    Local $sKey = $sMonitor & "|" & $g_iLayoutIndex
    If Not $g_oParamIndex.Exists($sKey) Then
        If $g_iParamSetCount >= UBound($g_aParamSets) Then ReDim $g_aParamSets[UBound($g_aParamSets) * 2]
        $g_oParamIndex.Item($sKey) = $g_iParamSetCount
        $g_iParamSetCount += 1
    EndIf
    $g_aParamSets[$g_oParamIndex.Item($sKey)] = $aParams
EndFunc   ;==>_Core_SetParams

; Text for the log, e.g. "main area 55 %, 1 main window(s)".
Func _Core_DescribeParams($aParams)
    If _Core_IsManual() And UBound($aParams) > $LAYOUT_P_TREE Then Return "tree " & _Tree_Describe($aParams[$LAYOUT_P_TREE])
    Return "main area " & Round($aParams[$LAYOUT_P_RATIO] * 100) & " %, " & $aParams[$LAYOUT_P_MASTERS] & " main window(s)"
EndFunc   ;==>_Core_DescribeParams

; Text for the log, e.g. "Layout 'fibonacci' on \\.\DISPLAY1".
Func _Core_DescribeLayoutOn($sMonitor)
    Return "Layout '" & _Layout_GetName($g_iLayoutIndex) & "' on " & $sMonitor
EndFunc   ;==>_Core_DescribeLayoutOn

; GrowMaster / ShrinkMaster: changes the share of the main area on the
; monitor of the active window $hWnd.
Func _Core_AdjustRatio($hWnd, $fDelta)
    Local $sMonitor = _Core_CommandMonitor($hWnd)
    If _Core_IsManual() Then
        ; Manual layout: the split next to the active window.
        Local $aView = _Core_ManualView($sMonitor)
        Local $aTree = $aView[$LAYOUT_P_TREE]
        If Not _Tree_AdjustRatio($aTree, _Model_Key($hWnd), $fDelta) Then
            _LogDebug("Resize split: the active window is not split with another window.")
            Return
        EndIf
        $aView[$LAYOUT_P_TREE] = $aTree
        _Core_StoreManualView($sMonitor, $aView)
        _LogInfo(_Core_DescribeLayoutOn($sMonitor) & ": " & _Core_DescribeParams(_Core_GetParams($sMonitor)))
        _Core_ShowHint($hWnd, _Osd_ShareText(_Tree_Share($aTree, _Model_Key($hWnd))))
        _Core_Relayout()
        Return
    EndIf
    Local $aParams = _Core_GetParams($sMonitor)
    $aParams[$LAYOUT_P_RATIO] = _Layout_ClampRatio(Round($aParams[$LAYOUT_P_RATIO] + $fDelta, 3))
    _Core_SetParams($sMonitor, $aParams)
    _LogInfo(_Core_DescribeLayoutOn($sMonitor) & ": " & _Core_DescribeParams($aParams))
    _Core_ShowHint($hWnd, _Osd_RatioText($aParams[$LAYOUT_P_RATIO]))
    _Core_Relayout()
EndFunc   ;==>_Core_AdjustRatio

; IncMasters / DecMasters: changes the number of windows in the main area on
; the monitor of the active window $hWnd.
Func _Core_AdjustMasters($hWnd, $iDelta)
    Local $sMonitor = _Core_CommandMonitor($hWnd)
    Local $aParams = _Core_GetParams($sMonitor)
    $aParams[$LAYOUT_P_MASTERS] = _Layout_ClampMasters($aParams[$LAYOUT_P_MASTERS] + $iDelta)
    _Core_SetParams($sMonitor, $aParams)
    _LogInfo(_Core_DescribeLayoutOn($sMonitor) & ": " & _Core_DescribeParams($aParams))
    _Core_ShowHint($hWnd, _Osd_MastersText($aParams[$LAYOUT_P_MASTERS]))
    _Core_Relayout()
EndFunc   ;==>_Core_AdjustMasters

; ResetLayout: the current layout gets the default split again on the monitor
; of the active window $hWnd.
Func _Core_ResetLayoutParams($hWnd)
    Local $sMonitor = _Core_CommandMonitor($hWnd)
    If _Core_IsManual() Then
        ; Manual layout: keep the arrangement, only even out the splits.
        Local $aParams = _Core_GetParams($sMonitor), $aTree = $aParams[$LAYOUT_P_TREE]
        _Tree_ResetRatios($aTree)
        $aParams[$LAYOUT_P_TREE] = $aTree
        _Core_SetParams($sMonitor, $aParams)
        _LogInfo(_Core_DescribeLayoutOn($sMonitor) & " reset: " & _Core_DescribeParams($aParams))
        _Core_ShowHint($hWnd, _Osd_ResetText())
        _Core_Relayout()
        Return
    EndIf
    _Core_SetParams($sMonitor, _Layout_DefaultParams($g_iMasterRatioPct / 100, $g_iMasterCount))
    _LogInfo(_Core_DescribeLayoutOn($sMonitor) & " reset: " & _Core_DescribeParams(_Core_GetParams($sMonitor)))
    _Core_ShowHint($hWnd, _Osd_ResetText())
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
    ; The layout only sees the tiles of the window's monitor.
    Local $iMonitor = $g_aLastTiles[$iTile][5], $sMonitor = _WorkArea_GetId($iMonitor)
    If $sMonitor = "" Then Return
    Local $iIndex = 0, $iCount = 0
    For $i = 0 To $g_iLastTileCount - 1
        If $g_aLastTiles[$i][5] <> $iMonitor Then ContinueLoop
        If $i < $iTile Then $iIndex += 1
        $iCount += 1
    Next
    Local $aOld[4] = [$g_aLastTiles[$iTile][1], $g_aLastTiles[$iTile][2], $g_aLastTiles[$iTile][3], $g_aLastTiles[$iTile][4]]
    ; The manual layout works on the tree of the windows that are shown.
    Local $bManual = _Core_IsManual()
    Local $aCurrent = ($bManual ? _Core_ManualView($sMonitor) : _Core_GetParams($sMonitor))
    Local $aParams = _Layout_ResizeParams($g_iLayoutIndex, _WorkArea_Get($iMonitor), $iCount, $g_iGap, $g_iOuterGap, _
            $aCurrent, $iIndex, $aOld, $aNew)
    Local $iError = @error
    If $iError Then
        _LogDebug("Resize could not be applied to the layout (error " & $iError & ").")
        Return
    EndIf
    If $bManual Then
        _Core_StoreManualView($sMonitor, $aParams)
        $aParams = _Core_GetParams($sMonitor)
    Else
        _Core_SetParams($sMonitor, $aParams)
    EndIf
    _LogInfo(_Core_DescribeLayoutOn($sMonitor) & " adjusted by mouse: " & _Core_DescribeParams($aParams))
EndFunc   ;==>_Core_ApplyMouseResize

; True for an empty window handle (0). Must not use HWnd(), which returns 0
; for every window that no longer exists (see _Model_Key).
Func _Core_IsNullHandle($hWnd)
    Return Dec(StringTrimLeft(_Model_Key($hWnd), 2), 2) = 0
EndFunc   ;==>_Core_IsNullHandle

; Single place that changes the active layout (keeps log and tray tooltip in sync).
Func _Core_SetLayoutIndex($iIndex)
    $g_iLayoutIndex = $iIndex
    If Not _Core_IsManual() Then _Core_ClearPreselect()
    _Core_UpdateTrayToolTip()
    _LogInfo("Active layout: " & _Layout_GetName($g_iLayoutIndex))
EndFunc   ;==>_Core_SetLayoutIndex

Func _Core_UpdateTrayToolTip()
    TraySetToolTip("TilingWM - " & ($g_bPaused ? "paused" : _Layout_GetName($g_iLayoutIndex)))
EndFunc   ;==>_Core_UpdateTrayToolTip

; =============================================================================
; Pause (issue #13)
; =============================================================================

; -----------------------------------------------------------------------------
; Single place that pauses or resumes the tiling. While paused, TilingWM
; leaves all windows alone: no layout passes, no drag & drop handling, no
; frame, marker or border colours (the guards are in _Core_Relayout,
; _Core_OnDragStart/End, _Core_ApplyBorder, _Core_UpdateFocusBorder,
; _Core_UpdateBorderOverlay and, for the hotkeys, _Commands_Execute). Events
; are still processed, so the model stays up to date; resuming rescans and
; re-tiles everything.
; -----------------------------------------------------------------------------
Func _Core_SetPaused($bPaused)
    If $bPaused = $g_bPaused Then Return
    If $bPaused Then
        ; The preselection would apply to a window opened during the pause.
        If $g_sPreselKey <> "" Then
            _Core_ClearPreselect()
            _LogInfo("Preselection cancelled (tiling paused).")
        EndIf
        _Core_CancelDrag()
        _Core_ClearTargetMonitor("tiling paused")
        $g_bPaused = True
        $g_bLayoutPending = False
        $g_bRecheckPending = False
        ; Native border colours back to the system default, frame and marker off.
        If $g_bBordersTouched Then
            Local $aKeys = _Model_Keys(), $hWnd
            For $sKey In $aKeys
                $hWnd = _Model_KeyToHwnd($sKey)
                If _W32_IsWindow($hWnd) Then _Apply_SetBorderColor($hWnd, -1)
            Next
        EndIf
        $g_hBorderWnd = 0
        _Core_UpdateBorderOverlay()
        ; Hidden scratchpad windows could not be reached while paused.
        _Core_ShowAllScratchpad()
        _LogInfo("Tiling paused: windows are left alone until it is resumed.")
    Else
        $g_bPaused = False
        _LogInfo("Tiling resumed.")
        _Core_FullRescan()
        _Core_Relayout()
        _Core_RefreshAllBorders()
    EndIf
    _Core_UpdateTrayToolTip()
    _Tray_ShowPaused($g_bPaused)
EndFunc   ;==>_Core_SetPaused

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
    If _Model_Key($hWnd) = _Model_Key($g_hBorderWnd) Or ($g_sPreselKey <> "" And _Model_Key($hWnd) = $g_sPreselKey) Then $g_bBorderOverlayDirty = True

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
            ElseIf _Core_TryManage($hWnd, True) Then
                _Core_RequestLayout()
            EndIf

        Case $EVT_LOCATION_CHANGED
            _Core_OnLocationChanged($hWnd)

        Case $EVT_VISIBILITY_CHANGED
            ; A managed window was shown or hidden: it gains or loses its tile.
            ; (The hook only forwards windows that were in the model.)
            _LogDebug("Visibility changed: " & String($hWnd) & " visible=" & _W32_IsWindowVisible($hWnd))
            _Core_RequestLayout()
            ; A scratchpad window that was shown asynchronously is visible now.
            If $g_sScratchActivateKey <> "" And _Model_Key($hWnd) = $g_sScratchActivateKey And _W32_IsWindowVisible($hWnd) Then
                $g_sScratchActivateKey = ""
                WinActivate($hWnd)
            EndIf

        Case $EVT_WORKAREA_CHANGED
            ; Monitor connected, disconnected or rearranged, resolution,
            ; scaling or taskbar changed. Windows of a monitor that is gone
            ; are given another monitor in the layout pass.
            If _WorkArea_Refresh() Then
                _LogInfo("Monitors or work areas changed, re-tiling.")
            Else
                _LogDebug("Display settings changed, re-tiling.")
            EndIf
            _Core_RequestLayout()
            ; Windows moves windows off a removed monitor on its own, and
            ; applications adapt to a new scaling with a delay: look again.
            $g_bRecheckPending = True
            $g_hRecheckTimer = TimerInit()

        Case $EVT_WINDOW_ACTIVATED, $EVT_WINDOW_REDRAW
            ; Known windows: nothing to do. Unknown windows may have become
            ; tileable in the meantime (e.g. a title was set after creation).
            If Not _Model_Has($hWnd) And _Core_TryManage($hWnd, True) Then _Core_RequestLayout()
            If $iType = $EVT_WINDOW_ACTIVATED Then
                _Core_TrackFocus()
                _Core_TargetOnForeground()
                _Core_UpdateFocusBorder()
            EndIf

        Case $EVT_FOREGROUND_CHANGED
            _Core_TrackFocus()
            _Core_TargetOnForeground()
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
Func _Core_TryManage($hWnd, $bNewWindow = False)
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
    If _Model_IsTiled($hWnd) Then
        _Core_PrepareForTiling($hWnd)
        ; While paused, a new window stays on the monitor it was opened on.
        If $bNewWindow And Not $g_bPaused Then _Core_FollowFocusMonitor($hWnd)
        _Core_FollowPreselection($hWnd) ; a preselection wins
    EndIf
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
    ; The window is tiled on the monitor it is on right now.
    _Model_Set($hWnd, "Monitor", _Core_CurrentMonitorId($hWnd))
    Local $bZoomed = _W32_IsZoomed($hWnd)
    _Model_Set($hWnd, "Maximized", $bZoomed)
    ; A fullscreen window is left alone (it gets no tile until it leaves
    ; fullscreen); the flag starts as the current state.
    _Model_Set($hWnd, "Fullscreen", _WorkArea_IsFullscreenWindow($hWnd))
    ; While paused, a maximized window stays maximized (and is treated like a
    ; window the user maximized once the tiling is resumed).
    If $bZoomed And Not $g_bPaused And Not _Apply_IsProtected($hWnd) Then
        _LogDebug("Restoring maximized window before tiling: " & _Core_Describe($hWnd))
        _Apply_Unmaximize($hWnd)
    EndIf
EndFunc   ;==>_Core_PrepareForTiling

; -----------------------------------------------------------------------------
; Maximize / restore and fullscreen (e.g. F11) by the user. A maximized or
; fullscreen tiled window keeps its place in the order but gets no tile (the
; others share the screen behind it); once the user restores it or leaves
; fullscreen, it is put back into its tile.
; -----------------------------------------------------------------------------
Func _Core_OnLocationChanged($hWnd)
    If Not _Model_IsTiled($hWnd) Then Return
    ; Minimizing is handled by the minimize events; IsZoomed is False while a
    ; maximized window is minimized, which must not count as "restored".
    If _W32_IsIconic($hWnd) Then Return
    _Core_FollowMonitorChange($hWnd)
    Local $bChanged = False
    Local $bZoomed = _W32_IsZoomed($hWnd)
    If $bZoomed <> _Model_Get($hWnd, "Maximized", False) Then
        _Model_Set($hWnd, "Maximized", $bZoomed)
        If $bZoomed Then
            _LogInfo("Maximized by the user, leaving it maximized: " & _Core_Describe($hWnd))
        Else
            _LogInfo("Restored, back to its tile: " & _Core_Describe($hWnd))
        EndIf
        $bChanged = True
    EndIf
    Local $bFullscreen = _WorkArea_IsFullscreenWindow($hWnd)
    If $bFullscreen <> _Model_Get($hWnd, "Fullscreen", False) Then
        _Model_Set($hWnd, "Fullscreen", $bFullscreen)
        If $bFullscreen Then
            _LogInfo("Fullscreen, leaving it alone: " & _Core_Describe($hWnd))
        Else
            _LogInfo("Left fullscreen, back to its tile: " & _Core_Describe($hWnd))
        EndIf
        $bChanged = True
    EndIf
    If Not $bChanged Then Return
    $g_bBorderOverlayDirty = True
    _Core_RequestLayout()
EndFunc   ;==>_Core_OnLocationChanged

; -----------------------------------------------------------------------------
; A tiled window that the user moved to another monitor without dragging it
; (e.g. Win+Shift+Left/Right) is tiled on that monitor from now on. The
; top-left corner of the visible frame decides, not the largest part: a
; window whose minimum size is larger than its tile may reach into the next
; monitor, but its corner stays in the tile TilingWM gave it.
; -----------------------------------------------------------------------------
Func _Core_FollowMonitorChange($hWnd)
    If _Core_IsBeingDragged($hWnd) Then Return
    ; A window that TilingWM has not placed yet is still being opened by its
    ; application; its monitor was decided when it was taken over (it may
    ; belong to a preselection on another monitor).
    If _Model_Get($hWnd, "PlacedOn") = "" Then Return
    Local $aFrame = _W32_GetExtendedFrameBounds($hWnd)
    If @error Then $aFrame = _W32_GetWindowRect($hWnd)
    If Not IsArray($aFrame) Then Return
    Local $iMonitor = _WorkArea_IndexOfPoint($aFrame[0] + 1, $aFrame[1] + 1)
    If $iMonitor < 0 Then Return
    Local $sMonitor = _WorkArea_GetId($iMonitor)
    If $sMonitor = _Model_Get($hWnd, "Monitor") Then Return
    _Core_MoveToMonitor($hWnd, $iMonitor)
    _Core_RequestLayout()
EndFunc   ;==>_Core_FollowMonitorChange

; Synchronises the "Maximized" and "Fullscreen" flags with reality (after
; lost events).
Func _Core_SyncMaximizedFlags()
    Local $aKeys = _Model_Keys(), $hWnd
    For $sKey In $aKeys
        $hWnd = _Model_KeyToHwnd($sKey)
        If Not _Model_IsTiled($hWnd) Then ContinueLoop
        _Model_Set($hWnd, "Maximized", _W32_IsZoomed($hWnd))
        _Model_Set($hWnd, "Fullscreen", _WorkArea_IsFullscreenWindow($hWnd))
    Next
EndFunc   ;==>_Core_SyncMaximizedFlags

; True if the user maximized the window or switched it to fullscreen (F11):
; it keeps the whole screen and is neither moved nor framed by TilingWM.
Func _Core_IsMaximizedOrFullscreen($hWnd)
    Return _W32_IsZoomed($hWnd) Or _WorkArea_IsFullscreenWindow($hWnd)
EndFunc   ;==>_Core_IsMaximizedOrFullscreen

; True if a tiled window takes part in the layout right now: present
; (not minimized, hidden or cloaked) and not maximized or fullscreen.
Func _Core_GetsTile($hWnd)
    Return _Filter_IsPresent($hWnd) And Not _Core_IsMaximizedOrFullscreen($hWnd)
EndFunc   ;==>_Core_GetsTile

; -----------------------------------------------------------------------------
; Enumerates all top-level windows once (startup, manual retile, recovery).
; WinList returns windows in Z-order, so the active window gets the first tile.
; -----------------------------------------------------------------------------
Func _Core_FullRescan()
    _WorkArea_Refresh()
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
; Computes the layout for all present tiled windows and applies it: one layout
; pass per monitor, each with the windows assigned to that monitor (in order).
; Windows being dragged keep their slot but are not moved.
; -----------------------------------------------------------------------------
Func _Core_Relayout()
    $g_bLayoutPending = False
    $g_iLayoutPass += 1
    Local $iPruned = _Model_PruneDead()
    If $iPruned > 0 Then _LogDebug("Relayout: removed " & $iPruned & " closed window(s) from the model.")
    If IsHWnd($g_hDragWnd) And Not _W32_IsWindow($g_hDragWnd) Then $g_hDragWnd = 0
    _Core_AssignMissingMonitors()
    If $g_bPaused Then Return ; nothing is moved; resuming re-tiles

    Local $iOrderCount = _Order_Count()
    ReDim $g_aLastTiles[_Layout_Max(1, $iOrderCount)][6]
    $g_iLastTileCount = 0
    Local $aWindows[$iOrderCount + 1], $iCount, $hWnd, $sMonitor, $aRects, $aRect[4], $bRetry = False
    Local $bManual = _Core_IsManual(), $aParams
    For $iMonitor = 0 To _WorkArea_Count() - 1
        ; 1. Tiled windows of this monitor that get a tile, in order (minimized,
        ;    hidden, cloaked or user-maximized ones keep their place but get no
        ;    rectangle).
        $sMonitor = _WorkArea_GetId($iMonitor)
        $iCount = _Core_CollectTileWindows($sMonitor, $aWindows)
        ; Manual layout: bring the tree up to date (also when no window is
        ; shown, so closed windows leave it) and put the windows in its order.
        $aParams = _Core_GetParams($sMonitor)
        If $bManual Then $aParams = _Core_PrepareManual($sMonitor, _WorkArea_Get($iMonitor), $aWindows, $iCount)
        If $iCount = 0 Then ContinueLoop

        ; 2. Pure layout calculation.
        $aRects = _Core_ComputeLayout($sMonitor, _WorkArea_Get($iMonitor), $iCount, $aParams)
        If @error Then ContinueLoop

        ; 3. Remember the result and apply it.
        For $i = 0 To $iCount - 1
            $hWnd = $aWindows[$i]
            ; Every window belongs to one monitor, so there are never more tiles
            ; than windows in the order; guard anyway instead of crashing.
            If $g_iLastTileCount >= UBound($g_aLastTiles) Then ExitLoop
            $g_aLastTiles[$g_iLastTileCount][0] = $hWnd
            For $j = 0 To 3
                $g_aLastTiles[$g_iLastTileCount][$j + 1] = $aRects[$i][$j]
                $aRect[$j] = $aRects[$i][$j]
            Next
            $g_aLastTiles[$g_iLastTileCount][5] = $iMonitor
            $g_iLastTileCount += 1
            If _Core_IsBeingDragged($hWnd) Then ContinueLoop
            If _Model_Get($hWnd, "PlacedOn") <> $sMonitor Then
                ; Many applications resize themselves after moving to a monitor
                ; with another scaling; look once more after a second.
                If _Model_Get($hWnd, "PlacedOn") <> "" Then
                    $g_bRecheckPending = True
                    $g_hRecheckTimer = TimerInit()
                EndIf
                _Model_Set($hWnd, "PlacedOn", $sMonitor)
            EndIf
            If Not _Apply_MoveWindow($hWnd, $aRect) Then
                _Core_MarkUnmovable($hWnd)
                $bRetry = True
            EndIf
        Next
        _LogDebug("Relayout: " & $iCount & " window(s) on monitor " & $iMonitor & " (" & $sMonitor & ") with layout '" & _
                _Layout_GetName($g_iLayoutIndex) & "'.")
    Next
    If $g_iLastTileCount = 0 Then _LogDebug("Relayout: no tiled windows.")
    ; The chosen empty monitor is not empty any more (e.g. a window was moved there).
    Local $iTargetMonitor = _Core_TargetMonitorIndex()
    If $iTargetMonitor >= 0 And _Core_MonitorTileCount($iTargetMonitor) > 0 Then _Core_ClearTargetMonitor("it has windows now")

    ; A window dropped out of the tiling -> the others can use its space.
    If $bRetry Then _Core_RequestLayout()
    $g_bBorderOverlayDirty = True
EndFunc   ;==>_Core_Relayout

; -----------------------------------------------------------------------------
; Puts the tiled windows of monitor $sMonitor that get a tile into $aWindows,
; in order ($aWindows must have room for _Order_Count() windows). Returns
; their number. Shared by the layout pass and the drop preview (issue #21).
; -----------------------------------------------------------------------------
Func _Core_CollectTileWindows($sMonitor, ByRef $aWindows)
    Local $iCount = 0, $hWnd
    For $i = 0 To _Order_Count() - 1
        $hWnd = _Order_Get($i)
        If _Model_Get($hWnd, "Monitor") = $sMonitor And _Core_GetsTile($hWnd) Then
            $aWindows[$iCount] = $hWnd
            $iCount += 1
        EndIf
    Next
    Return $iCount
EndFunc   ;==>_Core_CollectTileWindows

; -----------------------------------------------------------------------------
; Computes the rectangles for $iCount windows on one monitor. If the layout
; fails, TilingWM switches to the first layout (logged). Sets @error if no
; rectangles could be computed.
; -----------------------------------------------------------------------------
Func _Core_ComputeLayout($sMonitor, $aArea, $iCount, $aParams)
    Local $aRects = _Layout_Compute($g_iLayoutIndex, $aArea, $iCount, $g_iGap, $g_iOuterGap, $aParams)
    Local $iError = @error
    If Not $iError Then Return $aRects
    _LogError("Layout '" & _Layout_GetName($g_iLayoutIndex) & "' failed (error " & $iError & ").")
    If $g_iLayoutIndex = 0 Then Return SetError(1, 0, 0)
    _Core_SetLayoutIndex(0)
    $aRects = _Layout_Compute($g_iLayoutIndex, $aArea, $iCount, $g_iGap, $g_iOuterGap, _Core_GetParams($sMonitor))
    If @error Then Return SetError(1, 0, 0)
    Return $aRects
EndFunc   ;==>_Core_ComputeLayout

; =============================================================================
; Manual layout (issue #7)
; =============================================================================
; Every monitor keeps a tree (LayoutManual.au3) of ALL its tiled windows,
; including minimized, hidden and maximized ones, so these get their exact
; place back. Layout, resize and ratio commands work on a pruned copy (the
; "view") that only contains the windows that are shown; changed splits are
; copied back into the full tree (node indexes are the same in both).

; True if the active layout is the manual one.
Func _Core_IsManual()
    Return _Layout_GetName($g_iLayoutIndex) = "manual"
EndFunc   ;==>_Core_IsManual

; -----------------------------------------------------------------------------
; Called by the layout pass for one monitor. Brings the monitor's tree up to
; date (windows that left the monitor or the tiling are removed, new ones are
; inserted), sorts $aWindows (the $iCount windows that get a tile) into the
; order of the tree's leaves and returns the parameters with the view tree.
; -----------------------------------------------------------------------------
Func _Core_PrepareManual($sMonitor, $aArea, ByRef $aWindows, $iCount)
    Local $aParams = _Core_GetParams($sMonitor), $aTree = $aParams[$LAYOUT_P_TREE]
    Local $sBefore = _Tree_Describe($aTree)

    ; All tiled windows of this monitor (also those without a tile), and the
    ; keys of the shown ones.
    Local $iOrderCount = _Order_Count(), $hWnd
    Local $aAll[$iOrderCount + 1], $iAll = 0, $aShown[$iCount + 1]
    For $i = 0 To $iOrderCount - 1
        $hWnd = _Order_Get($i)
        If _Model_Get($hWnd, "Monitor") <> $sMonitor Then ContinueLoop
        $aAll[$iAll] = $hWnd
        $iAll += 1
    Next
    For $i = 0 To $iCount - 1
        $aShown[$i] = _Model_Key($aWindows[$i])
    Next

    ; 1. Windows that were closed, floated or moved to another monitor leave
    ;    the tree; their siblings take over their space.
    Local $aLeaves = _Tree_Leaves($aTree), $iLeaves = @extended, $bFound
    For $i = 0 To $iLeaves - 1
        $bFound = False
        For $j = 0 To $iAll - 1
            If _Model_Key($aAll[$j]) = $aLeaves[$i] Then
                $bFound = True
                ExitLoop
            EndIf
        Next
        If $bFound Then ContinueLoop
        _Tree_Remove($aTree, $aLeaves[$i])
        If $aLeaves[$i] = $g_sPreselKey Then _Core_ClearPreselect()
    Next

    ; 2. New windows split a window: see _Core_ManualInsertTarget.
    Local $sKey, $sTarget, $sSide, $sLastInserted = ""
    For $j = 0 To $iAll - 1
        $sKey = _Model_Key($aAll[$j])
        If _Tree_FindLeaf($aTree, $sKey) >= 0 Then ContinueLoop
        $sTarget = _Core_ManualInsertTarget($aAll[$j], $aTree, $sLastInserted, $sSide)
        _Tree_ResolveInsert($aTree, $aShown, $iCount, $aArea, $sTarget, $sSide)
        _Tree_Insert($aTree, $sKey, $sTarget, $sSide)
        _LogDebug("Manual layout: " & $sKey & ($sTarget = "" ? " is the first window" : " placed " & $sSide & " of " & $sTarget))
        $sLastInserted = $sKey
    Next

    $aParams[$LAYOUT_P_TREE] = $aTree
    _Core_SetParams($sMonitor, $aParams)
    If _Tree_Describe($aTree) <> $sBefore Then _LogDebug("Manual layout on " & $sMonitor & ": " & _Tree_Describe($aTree))

    ; 3. The view: only the shown windows, in the order of the tree.
    Local $aView = $aParams
    $aView[$LAYOUT_P_TREE] = _Tree_Prune($aTree, $aShown, $iCount)
    Local $aKeys = _Tree_Leaves($aView[$LAYOUT_P_TREE]), $iKeys = @extended
    If $iKeys = $iCount Then
        For $i = 0 To $iCount - 1
            $aWindows[$i] = _Model_KeyToHwnd($aKeys[$i])
        Next
    EndIf
    Return $aView
EndFunc   ;==>_Core_PrepareManual

; -----------------------------------------------------------------------------
; Window (key) that a new window $hWnd splits, in this order:
;   1. the tile it was moved to with a hotkey from another monitor,
;   2. the preselected window (the preselection is used up),
;   3. the window inserted just before in the same pass (e.g. at startup),
;   4. the active tiled window, or the one active before $hWnd itself,
;   5. "" = the last window of the tree.
; $sSide is set for 1 and 2, otherwise "" (longer side).
; -----------------------------------------------------------------------------
Func _Core_ManualInsertTarget($hWnd, $aTree, $sLastInserted, ByRef $sSide)
    Local $sSource
    Local $sTarget = _Core_ManualPeekTarget($hWnd, $aTree, $sLastInserted, $sSide, $sSource)
    ; The hotkey hint is used once, also when its window is gone.
    If _Model_Get($hWnd, "ManualTarget", "") <> "" Then
        _Model_Set($hWnd, "ManualTarget", "")
        _Model_Set($hWnd, "ManualSide", "")
    EndIf
    If $sSource = "presel" Then
        _LogInfo("Manual layout: new window placed " & $sSide & " of the preselected window.")
        _Core_ClearPreselect()
    EndIf
    Return $sTarget
EndFunc   ;==>_Core_ManualInsertTarget

; -----------------------------------------------------------------------------
; The choice of _Core_ManualInsertTarget without using anything up, for the
; drop preview (issue #21). $sSource tells which rule decided: "hint",
; "presel", "last", "focus", "prevfocus" or "end".
; -----------------------------------------------------------------------------
Func _Core_ManualPeekTarget($hWnd, $aTree, $sLastInserted, ByRef $sSide, ByRef $sSource)
    $sSide = ""
    Local $sTarget = _Model_Get($hWnd, "ManualTarget", "")
    If $sTarget <> "" And _Tree_FindLeaf($aTree, $sTarget) >= 0 Then
        $sSide = _Model_Get($hWnd, "ManualSide", "")
        $sSource = "hint"
        Return $sTarget
    EndIf
    If $g_sPreselKey <> "" And _Tree_FindLeaf($aTree, $g_sPreselKey) >= 0 Then
        $sSide = $g_sPreselSide
        $sSource = "presel"
        Return $g_sPreselKey
    EndIf
    If $sLastInserted <> "" Then
        $sSource = "last"
        Return $sLastInserted
    EndIf
    If _Tree_FindLeaf($aTree, $g_sFocusKey) >= 0 Then
        $sSource = "focus"
        Return $g_sFocusKey
    EndIf
    If _Tree_FindLeaf($aTree, $g_sPrevFocusKey) >= 0 Then
        $sSource = "prevfocus"
        Return $g_sPrevFocusKey
    EndIf
    $sSource = "end"
    Return ""
EndFunc   ;==>_Core_ManualPeekTarget

; -----------------------------------------------------------------------------
; NewWindowMonitor=focused (issue #8): a window that opened while TilingWM
; runs goes to the monitor of the last active tiled window. The new window
; usually becomes active before it is tiled; it is not tiled yet then, so
; $g_sFocusKey is still the window that was active before it. If no tiled
; window was active yet, the application's choice is kept.
; A chosen empty monitor (issue #28) comes first and is used up by the window.
; -----------------------------------------------------------------------------
Func _Core_FollowFocusMonitor($hWnd)
    If $g_sNewWindowMonitor <> $CFG_NEWWINDOW_FOCUSED Then Return
    Local $iTargetMonitor = _Core_TargetMonitorIndex()
    If $iTargetMonitor >= 0 Then
        Local $sTarget = _WorkArea_GetId($iTargetMonitor), $sFrom = _Model_Get($hWnd, "Monitor")
        _Core_ClearTargetMonitor("a new window opens there")
        If $sTarget = $sFrom Then Return
        _Model_Set($hWnd, "Monitor", $sTarget)
        _LogInfo("New window opened on " & $sFrom & ", moved to the chosen empty monitor " & $sTarget & ": " & _Core_Describe($hWnd))
        $g_bRecheckPending = True
        $g_hRecheckTimer = TimerInit()
        Return
    EndIf
    Local $aKeys[2] = [$g_sFocusKey, $g_sPrevFocusKey], $hFocus, $sMonitor = ""
    For $i = 0 To 1
        If $aKeys[$i] = "" Or $aKeys[$i] = _Model_Key($hWnd) Then ContinueLoop
        $hFocus = _Model_KeyToHwnd($aKeys[$i])
        If Not _Model_IsTiled($hFocus) Then ContinueLoop
        $sMonitor = _Model_Get($hFocus, "Monitor")
        ExitLoop
    Next
    Local $sOld = _Model_Get($hWnd, "Monitor")
    If $sMonitor = "" Or $sMonitor = $sOld Or _WorkArea_IndexOfId($sMonitor) < 0 Then Return
    _Model_Set($hWnd, "Monitor", $sMonitor)
    _LogInfo("New window opened on " & $sOld & ", moved to the monitor of the active window " & $sMonitor & ": " & _Core_Describe($hWnd))
    ; Applications often adapt their size to another scaling with a delay.
    $g_bRecheckPending = True
    $g_hRecheckTimer = TimerInit()
EndFunc   ;==>_Core_FollowFocusMonitor

; -----------------------------------------------------------------------------
; A new tiled window goes to the monitor of the preselected window, wherever
; its application opened it, so the preselection applies to it.
; -----------------------------------------------------------------------------
Func _Core_FollowPreselection($hWnd)
    If $g_sPreselKey = "" Or Not _Core_IsManual() Then Return
    Local $hPresel = _Model_KeyToHwnd($g_sPreselKey)
    If Not _Model_IsTiled($hPresel) Then Return
    Local $sMonitor = _Model_Get($hPresel, "Monitor"), $sOld = _Model_Get($hWnd, "Monitor")
    If $sMonitor = "" Or $sMonitor = $sOld Or _WorkArea_IndexOfId($sMonitor) < 0 Then Return
    _Model_Set($hWnd, "Monitor", $sMonitor)
    _LogInfo("New window opened on " & $sOld & ", moved to the preselection on " & $sMonitor & ": " & _Core_Describe($hWnd))
    ; Applications often adapt their size to another scaling with a delay.
    $g_bRecheckPending = True
    $g_hRecheckTimer = TimerInit()
EndFunc   ;==>_Core_FollowPreselection

; Remembers the last two active tiled windows (see $g_sFocusKey).
Func _Core_TrackFocus()
    Local $hForeground = _W32_GetForegroundWindow()
    If Not _Model_IsTiled($hForeground) Then Return
    Local $sKey = _Model_Key($hForeground)
    If $sKey = $g_sFocusKey Then Return
    $g_sPrevFocusKey = $g_sFocusKey
    $g_sFocusKey = $sKey
EndFunc   ;==>_Core_TrackFocus

; Parameters of the manual layout on a monitor with the view tree of the last
; layout pass (the windows that hold a tile there, in tile order).
Func _Core_ManualView($sMonitor)
    Local $aParams = _Core_GetParams($sMonitor), $iMonitor = _WorkArea_IndexOfId($sMonitor)
    Local $aKeys[$g_iLastTileCount + 1], $iCount = 0
    For $i = 0 To $g_iLastTileCount - 1
        If $g_aLastTiles[$i][5] <> $iMonitor Then ContinueLoop
        $aKeys[$iCount] = _Model_Key($g_aLastTiles[$i][0])
        $iCount += 1
    Next
    $aParams[$LAYOUT_P_TREE] = _Tree_Prune($aParams[$LAYOUT_P_TREE], $aKeys, $iCount)
    Return $aParams
EndFunc   ;==>_Core_ManualView

; Takes the splits of a changed view (see _Core_ManualView) over into the
; monitor's full tree.
Func _Core_StoreManualView($sMonitor, $aView)
    Local $aParams = _Core_GetParams($sMonitor), $aTree = $aParams[$LAYOUT_P_TREE]
    _Tree_CopySplits($aTree, $aView[$LAYOUT_P_TREE])
    $aParams[$LAYOUT_P_TREE] = $aTree
    _Core_SetParams($sMonitor, $aParams)
EndFunc   ;==>_Core_StoreManualView

; Swaps two windows in the tree of a monitor (see _Tree_SwapKeys).
Func _Core_SwapTreeKeys($sMonitor, $hA, $hB)
    Local $aParams = _Core_GetParams($sMonitor), $aTree = $aParams[$LAYOUT_P_TREE]
    If Not _Tree_SwapKeys($aTree, _Model_Key($hA), _Model_Key($hB)) Then Return
    $aParams[$LAYOUT_P_TREE] = $aTree
    _Core_SetParams($sMonitor, $aParams)
EndFunc   ;==>_Core_SwapTreeKeys

Func _Core_OppositeSide($sSide)
    Switch $sSide
        Case "left"
            Return "right"
        Case "right"
            Return "left"
        Case "up"
            Return "down"
    EndSwitch
    Return "up"
EndFunc   ;==>_Core_OppositeSide

; -----------------------------------------------------------------------------
; Preselection hotkeys: the next new window goes to $sSide of the active
; window. The same hotkey again cancels it.
; -----------------------------------------------------------------------------
Func _Core_Preselect($hWnd, $sSide)
    If Not _Core_IsManual() Then
        _LogInfo("Preselection only works in the layout 'manual' (active: '" & _Layout_GetName($g_iLayoutIndex) & "').")
        Return
    EndIf
    If Not _Model_IsTiled($hWnd) Or Not _Core_GetsTile($hWnd) Then
        _LogDebug("Preselection: the active window is not tiled.")
        Return
    EndIf
    Local $sKey = _Model_Key($hWnd)
    If $sKey = $g_sPreselKey And $sSide = $g_sPreselSide Then
        _Core_ClearPreselect()
        _LogInfo("Preselection cancelled.")
        Return
    EndIf
    _Core_ClearPreselect()
    $g_sPreselKey = $sKey
    $g_sPreselSide = $sSide
    _Core_ApplyBorder($hWnd, True)
    $g_bBorderOverlayDirty = True
    _LogInfo("Preselection: the next window goes " & $sSide & " of " & _Core_Describe($hWnd))
EndFunc   ;==>_Core_Preselect

; True if $hWnd is the preselected window (manual layout).
Func _Core_IsPreselected($hWnd)
    Return $g_sPreselKey <> "" And Not _Core_IsNullHandle($hWnd) And _Model_Key($hWnd) = $g_sPreselKey And _Core_IsManual()
EndFunc   ;==>_Core_IsPreselected

; -----------------------------------------------------------------------------
; Moves an existing tiled window into the preselected area (MoveToPreselection
; hotkey, or dropping it onto the preselected window), also from another
; monitor. Its old place is given to its neighbour; the preselection is used up.
; Does not relayout (callers do).
; -----------------------------------------------------------------------------
Func _Core_MoveToPreselection($hWnd)
    If $g_sPreselKey = "" Or Not _Core_IsManual() Then
        _LogInfo("Move to preselection: there is no preselection (Ctrl+Alt+H / Ctrl+Alt+V in the layout 'manual').")
        Return False
    EndIf
    Local $hPresel = _Model_KeyToHwnd($g_sPreselKey)
    If Not _Model_IsTiled($hWnd) Or _Model_Key($hWnd) = $g_sPreselKey Or Not _Model_IsTiled($hPresel) Then
        _LogDebug("Move to preselection: the window is not tiled or is the preselected window itself.")
        Return False
    EndIf
    ; Take the window out of its tree; the next layout pass inserts it at
    ; the preselected window (see _Core_ManualInsertTarget).
    Local $sOldMonitor = _Model_Get($hWnd, "Monitor"), $sNewMonitor = _Model_Get($hPresel, "Monitor")
    Local $aParams = _Core_GetParams($sOldMonitor), $aTree = $aParams[$LAYOUT_P_TREE]
    If _Tree_Remove($aTree, _Model_Key($hWnd)) Then
        $aParams[$LAYOUT_P_TREE] = $aTree
        _Core_SetParams($sOldMonitor, $aParams)
    EndIf
    _Model_Set($hWnd, "ManualTarget", $g_sPreselKey)
    _Model_Set($hWnd, "ManualSide", $g_sPreselSide)
    _LogInfo("Moved " & $g_sPreselSide & " of the preselected window: " & _Core_Describe($hWnd))
    _Core_ClearPreselect()
    If $sNewMonitor <> $sOldMonitor Then _Core_MoveToMonitor($hWnd, _WorkArea_IndexOfId($sNewMonitor))
    Return True
EndFunc   ;==>_Core_MoveToPreselection

; Removes the preselection and its colour (no log; callers log the reason).
Func _Core_ClearPreselect()
    If $g_sPreselKey = "" Then Return
    Local $hWnd = _Model_KeyToHwnd($g_sPreselKey)
    $g_sPreselKey = ""
    $g_sPreselSide = ""
    If _Model_Has($hWnd) And _W32_IsWindow($hWnd) Then
        _Core_ApplyBorder($hWnd, _Model_Key($hWnd) = _Model_Key($g_hBorderWnd) And $g_iActiveBorderRgb >= 0)
    EndIf
    $g_bBorderOverlayDirty = True
EndFunc   ;==>_Core_ClearPreselect

; Shows the half of the preselected window where the next window will go.
Func _Core_UpdatePreselMarker()
    If $g_sPreselKey = "" Then
        _Border_HideMarker()
        Return
    EndIf
    Local $hWnd = _Model_KeyToHwnd($g_sPreselKey)
    If Not _Model_Has($hWnd) Or Not _Filter_IsPresent($hWnd) Or _Core_IsMaximizedOrFullscreen($hWnd) Then
        _Border_HideMarker()
        Return
    EndIf
    Local $aFrame = _W32_GetExtendedFrameBounds($hWnd)
    If @error Then $aFrame = _W32_GetWindowRect($hWnd)
    If Not IsArray($aFrame) Then
        _Border_HideMarker()
        Return
    EndIf
    _Border_ShowMarker($hWnd, _Border_CalcMarker($aFrame, $g_sPreselSide), $CORE_PRESEL_RGB)
EndFunc   ;==>_Core_UpdatePreselMarker

; ToggleSplit: switches the split next to the active window between side by
; side and on top of each other.
Func _Core_ToggleSplit($hWnd)
    If Not _Core_IsManual() Then
        _LogInfo("Toggling the split only works in the layout 'manual'.")
        Return
    EndIf
    Local $sMonitor = _Core_CommandMonitor($hWnd)
    Local $aView = _Core_ManualView($sMonitor), $aTree = $aView[$LAYOUT_P_TREE]
    If Not _Tree_ToggleSplit($aTree, _Model_Key($hWnd)) Then
        _LogDebug("Toggle split: the active window is not split with another window.")
        Return
    EndIf
    $aView[$LAYOUT_P_TREE] = $aTree
    _Core_StoreManualView($sMonitor, $aView)
    _LogInfo(_Core_DescribeLayoutOn($sMonitor) & ": " & _Core_DescribeParams(_Core_GetParams($sMonitor)))
    _Core_ShowHint($hWnd, _Osd_SplitText(_Tree_SplitDirection($aTree, _Model_Key($hWnd))))
    _Core_Relayout()
EndFunc   ;==>_Core_ToggleSplit

; =============================================================================
; Monitors (issue #6)
; =============================================================================

; Id of the monitor a window is on right now (the first monitor if unknown).
Func _Core_CurrentMonitorId($hWnd)
    Local $iMonitor = _WorkArea_IndexOfWindow($hWnd)
    If $iMonitor < 0 Then $iMonitor = 0
    Return _WorkArea_GetId($iMonitor)
EndFunc   ;==>_Core_CurrentMonitorId

; -----------------------------------------------------------------------------
; Monitor a command (GrowMaster, ResetLayout, ...) acts on: the monitor of
; the active window $hWnd, or the one under the mouse if there is no window.
; -----------------------------------------------------------------------------
Func _Core_CommandMonitor($hWnd)
    If _Model_IsTiled($hWnd) And _WorkArea_IndexOfId(_Model_Get($hWnd, "Monitor")) >= 0 Then Return _Model_Get($hWnd, "Monitor")
    If Not _Core_IsNullHandle($hWnd) And _W32_IsWindow($hWnd) Then Return _Core_CurrentMonitorId($hWnd)
    Local $aCursor = _W32_GetCursorPos(), $iMonitor = -1
    If IsArray($aCursor) Then $iMonitor = _WorkArea_IndexOfPoint($aCursor[0], $aCursor[1])
    If $iMonitor < 0 Then $iMonitor = 0
    Return _WorkArea_GetId($iMonitor)
EndFunc   ;==>_Core_CommandMonitor

; -----------------------------------------------------------------------------
; Gives every tiled window whose monitor is not connected (any more) the
; monitor it is on now. Windows does the same with the windows themselves
; when a monitor is disconnected.
; -----------------------------------------------------------------------------
Func _Core_AssignMissingMonitors()
    Local $hWnd, $sOld, $sNew
    For $i = 0 To _Order_Count() - 1
        $hWnd = _Order_Get($i)
        $sOld = _Model_Get($hWnd, "Monitor")
        If _WorkArea_IndexOfId($sOld) >= 0 Then ContinueLoop
        $sNew = _Core_CurrentMonitorId($hWnd)
        If $sOld <> "" Then _LogInfo("Monitor " & $sOld & " is not connected, tiling on " & $sNew & ": " & _Core_Describe($hWnd))
        _Model_Set($hWnd, "Monitor", $sNew)
    Next
EndFunc   ;==>_Core_AssignMissingMonitors

; -----------------------------------------------------------------------------
; Assigns a tiled window to another monitor. It is put into the order just
; before $hBefore (so it takes over that window's tile), or at the end if
; $hBefore is 0 or not tiled.
; -----------------------------------------------------------------------------
Func _Core_MoveToMonitor($hWnd, $iMonitor, $hBefore = 0)
    Local $sMonitor = _WorkArea_GetId($iMonitor)
    If $sMonitor = "" Or Not _Model_IsTiled($hWnd) Then Return False
    _Model_Set($hWnd, "Monitor", $sMonitor)
    _Order_Remove($hWnd)
    Local $iIndex = -1
    If Not _Core_IsNullHandle($hBefore) Then $iIndex = _Order_IndexOf($hBefore)
    _Order_Insert($iIndex, $hWnd)
    _LogInfo("Moved to monitor " & $iMonitor & " (" & $sMonitor & "): " & _Core_Describe($hWnd))
    Return True
EndFunc   ;==>_Core_MoveToMonitor

; Swaps two tiled windows: their places in the order and, if they are on
; different monitors, their monitors.
Func _Core_SwapWindows($hA, $hB)
    If Not _Order_Swap(_Order_IndexOf($hA), _Order_IndexOf($hB)) Then Return False
    Local $sA = _Model_Get($hA, "Monitor"), $sB = _Model_Get($hB, "Monitor")
    If _Core_IsManual() Then
        ; The two leaves swap their windows (on two monitors: each tree gets
        ; the other window in place of its own).
        _Core_SwapTreeKeys($sA, $hA, $hB)
        If $sB <> $sA Then _Core_SwapTreeKeys($sB, $hA, $hB)
    EndIf
    If $sA <> $sB Then
        _Model_Set($hA, "Monitor", $sB)
        _Model_Set($hB, "Monitor", $sA)
    EndIf
    Return True
EndFunc   ;==>_Core_SwapWindows

; True if $hTarget (from the last layout pass) can swap places with $hWnd:
; another window that is still tiled and still holds its tile.
Func _Core_IsSwapTarget($hWnd, $hTarget)
    Return _Model_Key($hTarget) <> _Model_Key($hWnd) And _Model_IsTiled($hTarget) And _Core_GetsTile($hTarget)
EndFunc   ;==>_Core_IsSwapTarget

; Returns the index into $g_aLastTiles containing the point, or -1.
Func _Core_HitTestTile($iX, $iY)
    Return _Drop_HitTest($g_aLastTiles, $g_iLastTileCount, $iX, $iY)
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
    _Core_HideDropPreview()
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
    If $g_bPaused Or Not _Model_IsTiled($hWnd) Then Return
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
; What releasing the dragged window $hWnd at the mouse position $aCursor
; [x, y] does (one of the $DROP_* constants, see Drop.au3). The same decision
; is used for the drop and for the preview while dragging. Returns via ByRef
; the tile index under the mouse (-1 = none), the window there that the
; dragged window would swap with (0 = none) and the monitor under the mouse
; (-1 = none).
; -----------------------------------------------------------------------------
Func _Core_GetDropAction($hWnd, $aCursor, ByRef $iTile, ByRef $hTarget, ByRef $iDropMonitor)
    $iTile = -1
    $hTarget = 0
    $iDropMonitor = -1
    If IsArray($aCursor) Then
        $iDropMonitor = _WorkArea_IndexOfPoint($aCursor[0], $aCursor[1])
        $iTile = _Core_HitTestTile($aCursor[0], $aCursor[1])
    EndIf
    ; The tiles are from the last layout pass; the target may have been
    ; minimized or floated since. Only swap with a window that still
    ; holds its tile.
    If $iTile >= 0 And _Core_IsSwapTarget($hWnd, $g_aLastTiles[$iTile][0]) Then $hTarget = $g_aLastTiles[$iTile][0]
    Local $sDropMonitor = _WorkArea_GetId($iDropMonitor)
    Local $bOtherMonitor = ($sDropMonitor <> "" And $sDropMonitor <> _Model_Get($hWnd, "Monitor"))
    ; A changed size means the user resized the window (not checked on another
    ; monitor, see _Drop_Decide).
    Local $bResized = False
    If Not $bOtherMonitor Then
        Local $aRect = _W32_GetWindowRect($hWnd)
        $bResized = IsArray($aRect) And _Drop_IsResized($aRect, _Model_Get($hWnd, "DragStartW", 0), _Model_Get($hWnd, "DragStartH", 0))
    EndIf
    ; Add modifier (issue #20): read when the decision is made, like the mouse
    ; position, so the preview follows pressing and releasing the key.
    Local $bAddModifier = $bOtherMonitor And _W32_IsKeyDown(_Drop_ModifierVk($g_sDropAddModifier))
    Return _Drop_Decide($bOtherMonitor, Not _Core_IsNullHandle($hTarget), _Core_IsPreselected($hTarget), $bResized, $bAddModifier)
EndFunc   ;==>_Core_GetDropAction

; -----------------------------------------------------------------------------
; Tile [x, y, w, h] the dragged window $hWnd would get if it joined monitor
; $iMonitor now ($DROP_MONITOR, issue #21), computed like the layout pass
; that follows the drop. $bPresel is set if it would go into the preselected
; half (manual layout). @error = 1 if no tile could be computed. Changes
; nothing.
; -----------------------------------------------------------------------------
Func _Core_PredictJoinTile($hWnd, $iMonitor, ByRef $bPresel)
    $bPresel = False
    Local $sMonitor = _WorkArea_GetId($iMonitor)
    If $sMonitor = "" Then Return SetError(1, 0, 0)
    Local $aArea = _WorkArea_Get($iMonitor), $aParams = _Core_GetParams($sMonitor), $aRect
    Local $aWindows[_Order_Count() + 1]
    Local $iCount = _Core_CollectTileWindows($sMonitor, $aWindows)
    If Not _Core_IsManual() Then
        ; Appended to the order (_Core_MoveToMonitor): the last tile.
        $aRect = _Drop_AddedTile($g_iLayoutIndex, $aArea, $iCount, $g_iGap, $g_iOuterGap, $aParams)
        Return SetError(@error, 0, $aRect)
    EndIf
    Local $aShown[$iCount + 1], $sSide, $sSource
    For $i = 0 To $iCount - 1
        $aShown[$i] = _Model_Key($aWindows[$i])
    Next
    Local $sTarget = _Core_ManualPeekTarget($hWnd, $aParams[$LAYOUT_P_TREE], "", $sSide, $sSource)
    $bPresel = ($sSource = "presel")
    $aRect = _Drop_AddedTileManual($g_iLayoutIndex, $aArea, $g_iGap, $g_iOuterGap, $aParams, $aShown, $iCount, _
            _Model_Key($hWnd), $sTarget, $sSide)
    Return SetError(@error, 0, $aRect)
EndFunc   ;==>_Core_PredictJoinTile

; Text "x,y,w,h" of a rectangle for the log.
Func _Core_RectText($aRect)
    If Not IsArray($aRect) Then Return "-"
    Return $aRect[0] & "," & $aRect[1] & "," & $aRect[2] & "," & $aRect[3]
EndFunc   ;==>_Core_RectText

; -----------------------------------------------------------------------------
; Debug check after a drop that added $hWnd to another monitor (issue #21):
; logs the tile the preview predicted and the tile the window got.
; -----------------------------------------------------------------------------
Func _Core_LogJoinPrediction($hWnd, $aPredicted)
    If Not $g_bDebug Then Return
    Local $iTile = _Core_FindTileIndex($hWnd), $aGot = 0
    If $iTile >= 0 Then
        Local $aTile[4] = [$g_aLastTiles[$iTile][1], $g_aLastTiles[$iTile][2], $g_aLastTiles[$iTile][3], $g_aLastTiles[$iTile][4]]
        $aGot = $aTile
    EndIf
    Local $sPredicted = _Core_RectText($aPredicted), $sGot = _Core_RectText($aGot)
    _LogDebug("Drop preview check: predicted " & $sPredicted & ", got " & $sGot & _
            ($sPredicted = $sGot ? " (match)" : " (MISMATCH)"))
EndFunc   ;==>_Core_LogJoinPrediction

; -----------------------------------------------------------------------------
; On release: if the MOUSE (not the window) is over another tile, swap the two
; windows in the order (and their monitors). Released on another monitor but
; not over a tile, or over a tile with the add modifier held (issue #20), the
; window joins that monitor. Afterwards the layout is
; applied normally, so snapping back after an invalid drop or a resize is not
; a special case.
; -----------------------------------------------------------------------------
Func _Core_OnDragEnd($hWnd)
    If _Core_IsDragWindow($hWnd) Then $g_hDragWnd = 0
    _Core_HideDropPreview()
    If Not _Model_IsTiled($hWnd) Then Return
    Local $bWasDragging = _Model_Get($hWnd, "Dragging", False)
    _Model_Set($hWnd, "Dragging", False)
    If $g_bPaused Then Return ; the window stays where the user put it

    Local $sAction = $DROP_NONE, $aPredicted = 0, $bPresel
    If $bWasDragging Then
        Local $iTile, $hTarget, $iDropMonitor
        $sAction = _Core_GetDropAction($hWnd, _W32_GetCursorPos(), $iTile, $hTarget, $iDropMonitor)
        _LogDebug("Drop: " & $sAction & " (tile " & $iTile & ", monitor " & $iDropMonitor & ")")
        Switch $sAction
            Case $DROP_PRESEL
                _Core_MoveToPreselection($hWnd)
            Case $DROP_SWAP
                If _Core_SwapWindows($hWnd, $hTarget) Then _LogInfo("Swapped " & _Core_Describe($hWnd) & " with " & _Core_Describe($hTarget))
            Case $DROP_MONITOR
                ; Joins that monitor at the end of its order.
                If $g_bDebug Then $aPredicted = _Core_PredictJoinTile($hWnd, $iDropMonitor, $bPresel)
                _Core_MoveToMonitor($hWnd, $iDropMonitor)
            Case $DROP_RESIZE
                ; Adjustable layouts take the new size over (issue #4), the
                ; others snap back.
                _Core_ApplyMouseResize($hWnd)
        EndSwitch
    EndIf
    _Core_Relayout()
    If $sAction = $DROP_MONITOR Then _Core_LogJoinPrediction($hWnd, $aPredicted)
EndFunc   ;==>_Core_OnDragEnd

; -----------------------------------------------------------------------------
; Drop preview (issue #10): while a tiled window is dragged, highlights what
; releasing it now would do - the tile it would swap with, the preselected
; half, or the work area of the monitor it would join. Polled from the main
; loop (hooks only queue events); cheap when no drag is in progress. Polling
; also follows the add modifier (issue #20) being pressed or released.
; Hidden when the drag ends, the mouse button is no longer held (lost end
; event; keyboard moves get no preview) or the feature is switched off.
; -----------------------------------------------------------------------------
Func _Core_UpdateDropPreview()
    If Not IsHWnd($g_hDragWnd) Then
        _Core_HideDropPreview()
        Return
    EndIf
    If Not $g_bDropPreview Or Not _Model_Get($g_hDragWnd, "Dragging", False) Or Not _W32_IsPrimaryMouseButtonDown() Then
        _Core_HideDropPreview()
        Return
    EndIf
    Local $iTile, $hTarget, $iDropMonitor
    Local $sAction = _Core_GetDropAction($g_hDragWnd, _W32_GetCursorPos(), $iTile, $hTarget, $iDropMonitor)
    Local $aTile[4] = [0, 0, 0, 0]
    If $iTile >= 0 Then
        For $j = 0 To 3
            $aTile[$j] = $g_aLastTiles[$iTile][$j + 1]
        Next
    EndIf
    If $sAction = $DROP_MONITOR Then __Core_UpdateJoinPreview($iDropMonitor)
    If $sAction <> $g_sDropPreviewAction Then
        _LogDebug("Drop preview: " & $sAction & " (tile " & $iTile & ", monitor " & $iDropMonitor & ")" & _
                ($sAction = $DROP_MONITOR ? " at " & _Core_RectText($g_aJoinPreviewTile) & ($g_bJoinPreviewPresel ? " (preselected half)" : "") : ""))
        $g_sDropPreviewAction = $sAction
    EndIf
    Local $aRect = _Drop_PreviewRect($sAction, $aTile, $g_aJoinPreviewTile, $g_sPreselSide)
    If @error Then
        __Core_HideDropOverlay() ; nothing to show for this action
        Return
    EndIf
    Local $bOrange = ($sAction = $DROP_PRESEL Or ($sAction = $DROP_MONITOR And $g_bJoinPreviewPresel))
    Local $iRgb = ($bOrange ? $CORE_PRESEL_RGB : ($g_iActiveBorderRgb >= 0 ? $g_iActiveBorderRgb : $CORE_DROP_RGB))
    Local $sShown = $aRect[0] & "|" & $aRect[1] & "|" & $aRect[2] & "|" & $aRect[3] & "|" & $iRgb
    If $sShown = $g_sDropPreviewShown Then Return ; unchanged: do not touch the window
    If _Border_ShowDrop($aRect, $iRgb) Then $g_sDropPreviewShown = $sShown
EndFunc   ;==>_Core_UpdateDropPreview

; -----------------------------------------------------------------------------
; Brings $g_aJoinPreviewTile up to date for monitor $iMonitor (issue #21).
; Computed again only when the monitor, the layout pass, the preselection or
; the focus changed, not on every poll. If no tile can be computed, the whole
; work area is shown.
; -----------------------------------------------------------------------------
Func __Core_UpdateJoinPreview($iMonitor)
    Local $sFor = $iMonitor & "|" & $g_iLayoutPass & "|" & $g_sPreselKey & "|" & $g_sPreselSide & "|" & _
            $g_sFocusKey & "|" & $g_sPrevFocusKey
    If $sFor = $g_sJoinPreviewFor Then Return
    $g_sJoinPreviewFor = $sFor
    $g_aJoinPreviewTile = _Core_PredictJoinTile($g_hDragWnd, $iMonitor, $g_bJoinPreviewPresel)
    If @error Then
        $g_aJoinPreviewTile = _WorkArea_Get($iMonitor)
        $g_bJoinPreviewPresel = False
    EndIf
EndFunc   ;==>__Core_UpdateJoinPreview

; Hides the preview (drag ended or cancelled, feature off).
Func _Core_HideDropPreview()
    $g_sDropPreviewAction = ""
    $g_sJoinPreviewFor = ""
    __Core_HideDropOverlay()
EndFunc   ;==>_Core_HideDropPreview

Func __Core_HideDropOverlay()
    If $g_sDropPreviewShown = "" Then Return
    _Border_HideDrop()
    $g_sDropPreviewShown = ""
EndFunc   ;==>__Core_HideDropOverlay

; =============================================================================
; Order manipulation / floating
; =============================================================================

; -----------------------------------------------------------------------------
; Swaps the active window with the neighbouring tile in a direction ("left",
; "right", "up", "down"). Like the focus hotkeys, the neighbour is found
; geometrically, so "right" is the window that is really to the right on the
; screen, in every layout. The two windows swap their places in the order;
; the focus stays on the moved window. At the edge of a monitor the window
; moves on to the neighbouring monitor and is inserted so that its tile lies
; next to the edge it comes from (or, on an empty monitor, gets the whole
; monitor); the windows there move as little as possible.
; -----------------------------------------------------------------------------
Func _Core_MoveDirection($hWnd, $sDirection)
    Local $iSource = _Core_FindTileIndex($hWnd)
    If $iSource < 0 Then
        _LogDebug("Move " & $sDirection & ": active window has no tile.")
        Return
    EndIf
    Local $iMonitor = -1
    Local $iTarget = _Core_FindDirectionalTarget($iSource, $sDirection, $iMonitor, True)
    If $iMonitor < 0 Then
        _LogDebug("Move " & $sDirection & ": no window or monitor in that direction.")
        Return
    EndIf
    Local $hTarget = 0
    If $iTarget >= 0 And _Core_IsSwapTarget($hWnd, $g_aLastTiles[$iTarget][0]) Then $hTarget = $g_aLastTiles[$iTarget][0]

    If $iMonitor <> $g_aLastTiles[$iSource][5] Then
        If _Core_IsManual() Then
            ; Manual layout: split the tile next to the edge the window comes
            ; from, on that side (coming from the right: right of it).
            If $iTarget >= 0 Then
                _Model_Set($hWnd, "ManualTarget", _Model_Key($g_aLastTiles[$iTarget][0]))
                _Model_Set($hWnd, "ManualSide", _Core_OppositeSide($sDirection))
            EndIf
            If _Core_MoveToMonitor($hWnd, $iMonitor) Then _Core_Relayout()
            Return
        EndIf
        If _Core_MoveToMonitor($hWnd, $iMonitor, _Core_FindInsertBefore($iSource, $iMonitor, $sDirection)) Then _Core_Relayout()
        Return
    EndIf
    If _Core_IsNullHandle($hTarget) Then Return
    If _Core_SwapWindows($hWnd, $hTarget) Then
        _LogInfo("Moved " & $sDirection & ": swapped " & _Core_Describe($hWnd) & " with " & _Core_Describe($hTarget))
        _Core_Relayout()
    EndIf
EndFunc   ;==>_Core_MoveDirection

; -----------------------------------------------------------------------------
; A window (tile $iSource) moves to monitor $iMonitor in a direction. Returns
; the window of that monitor before which it is inserted into the order, so
; that its tile lies next to the edge it comes from (coming from the right it
; lands on the right side); 0 = at the end. See _Layout_FindInsertIndex.
; -----------------------------------------------------------------------------
Func _Core_FindInsertBefore($iSource, $iMonitor, $sDirection)
    ; Windows of the target monitor that hold a tile, in layout order.
    Local $aWindows[$g_iLastTileCount + 1], $iCount = 0
    For $i = 0 To $g_iLastTileCount - 1
        If $g_aLastTiles[$i][5] <> $iMonitor Or $i = $iSource Then ContinueLoop
        $aWindows[$iCount] = $g_aLastTiles[$i][0]
        $iCount += 1
    Next
    If $iCount = 0 Then Return 0
    Local $aSource[4] = [$g_aLastTiles[$iSource][1], $g_aLastTiles[$iSource][2], $g_aLastTiles[$iSource][3], $g_aLastTiles[$iSource][4]]
    Local $iIndex = _Layout_FindInsertIndex($g_iLayoutIndex, _WorkArea_Get($iMonitor), $iCount, $g_iGap, $g_iOuterGap, _
            _Core_GetParams(_WorkArea_GetId($iMonitor)), $aSource, $sDirection)
    _LogDebug("Move " & $sDirection & " to monitor " & $iMonitor & ": position " & $iIndex & " of " & $iCount)
    If $iIndex < 0 Or $iIndex >= $iCount Then Return 0
    Return $aWindows[$iIndex]
EndFunc   ;==>_Core_FindInsertBefore

; -----------------------------------------------------------------------------
; Target of a directional hotkey from tile $iSource: the neighbouring tile
; (also on another monitor, all tiles share one coordinate system), or - when
; there is none, e.g. because the monitors are not aligned - the tile of the
; neighbouring monitor that lies next to the edge one comes from.
;   Returns   the tile index, or -1 (nothing found or the monitor is empty)
;   $iMonitor the monitor index of the target, or -1 if there is no monitor
;             in that direction
; With $bStopAtEmpty (moving windows), an empty neighbouring monitor is the
; target (-1 with $iMonitor set) instead of a tile beyond it.
; -----------------------------------------------------------------------------
Func _Core_FindDirectionalTarget($iSource, $sDirection, ByRef $iMonitor, $bStopAtEmpty = False)
    $iMonitor = -1
    Local $iSourceMonitor = $g_aLastTiles[$iSource][5]
    Local $iNextMonitor = _Layout_FindNeighbor(_WorkArea_MonitorRects(), _WorkArea_Count(), $iSourceMonitor, $sDirection)
    Local $iTarget = _Layout_FindNeighbor(_Core_LastTileRects(), $g_iLastTileCount, $iSource, $sDirection)
    ; The nearest tile may lie beyond an empty monitor (three monitors, the
    ; middle one empty). Moving a window must stop at that monitor; the focus
    ; may skip it.
    If $iTarget >= 0 And $bStopAtEmpty And $g_aLastTiles[$iTarget][5] <> $iSourceMonitor _
            And $iNextMonitor >= 0 And $g_aLastTiles[$iTarget][5] <> $iNextMonitor And _Core_MonitorTileCount($iNextMonitor) = 0 Then
        $iMonitor = $iNextMonitor
        Return -1
    EndIf
    If $iTarget >= 0 Then
        $iMonitor = $g_aLastTiles[$iTarget][5]
        Return $iTarget
    EndIf
    $iMonitor = $iNextMonitor
    If $iMonitor < 0 Then Return -1

    Local $aSource[4] = [$g_aLastTiles[$iSource][1], $g_aLastTiles[$iSource][2], $g_aLastTiles[$iSource][3], $g_aLastTiles[$iSource][4]]
    Return _Core_FindEntryTileOn($iMonitor, $aSource, $sDirection)
EndFunc   ;==>_Core_FindDirectionalTarget

; Number of tiles on a monitor in the last layout pass.
Func _Core_MonitorTileCount($iMonitor)
    Local $iCount = 0
    For $i = 0 To $g_iLastTileCount - 1
        If $g_aLastTiles[$i][5] = $iMonitor Then $iCount += 1
    Next
    Return $iCount
EndFunc   ;==>_Core_MonitorTileCount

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
; with every layout and continues on the neighbouring monitor. If the active
; window has no tile (floating, unmanaged, desktop), the first tile is focused.
; With NewWindowMonitor=focused, the focus also stops at an empty monitor
; (issue #28): the desktop is activated and the monitor is chosen for the next
; new window. From there the focus goes on to the neighbouring monitor.
; -----------------------------------------------------------------------------
Func _Core_FocusDirection($hActive, $sDirection)
    Local $bStopAtEmpty = _Core_TargetEnabled()
    Local $iSource = _Core_FindTileIndex($hActive), $iFromMonitor = _Core_TargetMonitorIndex()
    Local $iTarget = -1, $iMonitor = -1
    If $iSource >= 0 Then
        $iTarget = _Core_FindDirectionalTarget($iSource, $sDirection, $iMonitor, $bStopAtEmpty)
    ElseIf $iFromMonitor >= 0 Then
        $iTarget = _Core_FindTargetFromMonitor($iFromMonitor, $sDirection, $iMonitor)
    ElseIf $g_iLastTileCount > 0 Then
        $iTarget = 0
    ElseIf $bStopAtEmpty Then
        ; No tiles at all: go on from the monitor under the mouse.
        $iTarget = _Core_FindTargetFromMonitor(_WorkArea_IndexOfId(_Core_CommandMonitor(0)), $sDirection, $iMonitor)
    Else
        Return
    EndIf
    If $iTarget < 0 Then
        If $bStopAtEmpty And $iMonitor >= 0 And _Core_MonitorTileCount($iMonitor) = 0 Then
            _Core_FocusEmptyMonitor($iMonitor)
            Return
        EndIf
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
; Target of a focus hotkey from a monitor without an active tile (the chosen
; empty monitor, issue #28): the entry tile of the neighbouring monitor.
;   Returns   the tile index, or -1 (no monitor there, or it is empty)
;   $iMonitor the neighbouring monitor, or -1
; -----------------------------------------------------------------------------
Func _Core_FindTargetFromMonitor($iFromMonitor, $sDirection, ByRef $iMonitor)
    $iMonitor = -1
    If $iFromMonitor < 0 Then Return -1
    Local $aMonitorRects = _WorkArea_MonitorRects()
    $iMonitor = _Layout_FindNeighbor($aMonitorRects, _WorkArea_Count(), $iFromMonitor, $sDirection)
    If $iMonitor < 0 Then Return -1
    Local $aSource[4] = [$aMonitorRects[$iFromMonitor][0], $aMonitorRects[$iFromMonitor][1], _
            $aMonitorRects[$iFromMonitor][2], $aMonitorRects[$iFromMonitor][3]]
    Return _Core_FindEntryTileOn($iMonitor, $aSource, $sDirection)
EndFunc   ;==>_Core_FindTargetFromMonitor

; Tile through which one enters monitor $iMonitor coming from $aSource
; [x, y, w, h] in a direction (see _Layout_FindEntryTile), or -1 if the
; monitor has no tiles.
Func _Core_FindEntryTileOn($iMonitor, $aSource, $sDirection)
    Local $aRects[_Layout_Max(1, $g_iLastTileCount)][4], $aIndex[_Layout_Max(1, $g_iLastTileCount)], $iCount = 0
    For $i = 0 To $g_iLastTileCount - 1
        If $g_aLastTiles[$i][5] <> $iMonitor Then ContinueLoop
        For $j = 0 To 3
            $aRects[$iCount][$j] = $g_aLastTiles[$i][$j + 1]
        Next
        $aIndex[$iCount] = $i
        $iCount += 1
    Next
    If $iCount = 0 Then Return -1
    Local $iEntry = _Layout_FindEntryTile($aRects, $iCount, $aSource, $sDirection)
    If $iEntry < 0 Then Return -1
    Return $aIndex[$iEntry]
EndFunc   ;==>_Core_FindEntryTileOn

; =============================================================================
; Chosen empty monitor (issue #28)
; =============================================================================

; The feature only works with NewWindowMonitor=focused and while not paused.
Func _Core_TargetEnabled()
    Return $g_sNewWindowMonitor = $CFG_NEWWINDOW_FOCUSED And Not $g_bPaused
EndFunc   ;==>_Core_TargetEnabled

; Index of the chosen empty monitor, or -1. Releases the choice if the
; feature was switched off or the monitor is not connected any more.
Func _Core_TargetMonitorIndex()
    If $g_sTargetMonitor = "" Then Return -1
    If Not _Core_TargetEnabled() Then
        _Core_ClearTargetMonitor("new windows do not follow the active monitor, or tiling is paused")
        Return -1
    EndIf
    Local $iMonitor = _WorkArea_IndexOfId($g_sTargetMonitor)
    If $iMonitor < 0 Then _Core_ClearTargetMonitor("the monitor is not connected")
    Return $iMonitor
EndFunc   ;==>_Core_TargetMonitorIndex

; Chooses monitor $iMonitor for the next new window and shows its frame.
Func _Core_SetTargetMonitor($iMonitor, $bByHotkey)
    Local $sMonitor = _WorkArea_GetId($iMonitor)
    If $sMonitor = "" Then Return False
    $g_bTargetByHotkey = $bByHotkey
    $g_hTargetTimer = TimerInit()
    $g_bBorderOverlayDirty = True
    If $sMonitor = $g_sTargetMonitor Then Return True
    $g_sTargetMonitor = $sMonitor
    _LogInfo("Empty monitor " & $iMonitor & " (" & $sMonitor & ") chosen " & ($bByHotkey ? "with the focus hotkey" : "by a click on the desktop") & _
            ": the next new window opens there.")
    Return True
EndFunc   ;==>_Core_SetTargetMonitor

; Releases the chosen empty monitor ($sReason for the log).
Func _Core_ClearTargetMonitor($sReason)
    If $g_sTargetMonitor = "" Then Return
    _LogInfo("Chosen empty monitor " & $g_sTargetMonitor & " released: " & $sReason & ".")
    $g_sTargetMonitor = ""
    $g_bTargetByHotkey = False
    $g_bBorderOverlayDirty = True
EndFunc   ;==>_Core_ClearTargetMonitor

; Focus hotkey onto an empty monitor: choose it and give the keyboard to the
; desktop (as a click on it would), so the window that was active does not
; look as if it still had the focus.
Func _Core_FocusEmptyMonitor($iMonitor)
    _Core_SetTargetMonitor($iMonitor, True)
    Local $hForeground = _W32_GetForegroundWindow()
    If _Core_IsDesktopWindow($hForeground) Then Return
    Local $hDesktop = WinGetHandle("[CLASS:Progman]")
    If @error Or Not IsHWnd($hDesktop) Then
        _LogDebug("Focus empty monitor: desktop window not found, the active window keeps the focus.")
        Return
    EndIf
    WinActivate($hDesktop)
EndFunc   ;==>_Core_FocusEmptyMonitor

; -----------------------------------------------------------------------------
; Called from the main loop. A click on the desktop while the desktop is
; already the active window changes nothing in the foreground, so no event
; tells of it (e.g. changing one's mind from one empty monitor to another).
; Such a click is noticed here: only the mouse button is read on every tick;
; the rest only when it was just pressed while the desktop is active.
; -----------------------------------------------------------------------------
Func _Core_TargetTick()
    Local $bDown = _W32_IsPrimaryMouseButtonDown()
    If $bDown = $g_bTargetMouseDown Then Return
    $g_bTargetMouseDown = $bDown
    If Not $bDown Or Not _Core_TargetEnabled() Then Return
    If Not _Core_IsDesktopWindow(_W32_GetForegroundWindow()) Then Return ; the foreground event handles that
    Local $aCursor = _W32_GetCursorPos()
    If Not IsArray($aCursor) Then Return
    ; Only a click on the desktop itself, not e.g. on a taskbar.
    If Not _Core_IsDesktopWindow(_W32_RootWindowFromPoint($aCursor[0], $aCursor[1])) Then Return
    Local $iMonitor = _WorkArea_IndexOfPoint($aCursor[0], $aCursor[1])
    If $iMonitor < 0 Or _Core_MonitorTileCount($iMonitor) > 0 Then Return
    _Core_SetTargetMonitor($iMonitor, False)
EndFunc   ;==>_Core_TargetTick

; True for the desktop window (the wallpaper with the icons).
Func _Core_IsDesktopWindow($hWnd)
    If _Core_IsNullHandle($hWnd) Then Return False
    Local $sClass = _W32_GetClassName($hWnd)
    Return $sClass = "Progman" Or $sClass = "WorkerW"
EndFunc   ;==>_Core_IsDesktopWindow

; -----------------------------------------------------------------------------
; The foreground changed: a managed window that becomes active releases the
; chosen empty monitor; a click on the desktop of an empty monitor chooses
; it (the desktop becomes the foreground window; the mouse is on the monitor
; that was clicked).
; -----------------------------------------------------------------------------
Func _Core_TargetOnForeground()
    Local $hForeground = _W32_GetForegroundWindow()
    If _Core_IsNullHandle($hForeground) Then Return
    If _Model_Has($hForeground) Then
        _Core_ClearTargetMonitor("a window was activated")
        Return
    EndIf
    If Not _Core_IsDesktopWindow($hForeground) Or Not _Core_TargetEnabled() Then Return
    ; The focus hotkey has just activated the desktop itself.
    If $g_bTargetByHotkey And TimerDiff($g_hTargetTimer) < $CORE_TARGET_HOTKEY_GRACE_MS Then Return
    Local $aCursor = _W32_GetCursorPos()
    If Not IsArray($aCursor) Then Return
    Local $iMonitor = _WorkArea_IndexOfPoint($aCursor[0], $aCursor[1])
    If $iMonitor < 0 Then Return
    ; The desktop also becomes active when the Start menu is closed without
    ; starting anything: a monitor with windows does not release the choice.
    If _Core_MonitorTileCount($iMonitor) > 0 Then Return
    _Core_SetTargetMonitor($iMonitor, False)
EndFunc   ;==>_Core_TargetOnForeground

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
        Local $bScratchpad = _Model_IsScratchpad($hWnd)
        _Model_SaveGeometry($hWnd)
        _Model_SetState($hWnd, $STATE_TILED, $SOURCE_MANUAL)
        _Core_PrepareForTiling($hWnd)
        _LogInfo("Tiled" & ($bScratchpad ? " (taken out of the scratchpad)" : "") & ": " & _Core_Describe($hWnd))
    EndIf
    _Core_Relayout()
EndFunc   ;==>_Core_ToggleFloat

; =============================================================================
; Scratchpad (issue #24)
;
; MoveToScratchpad takes the active window out of the tiling and hides it.
; ToggleScratchpad shows the next hidden scratchpad window as a floating
; window, centred on the monitor of the active window, or hides the active
; scratchpad window again (cycling through several windows, as in i3).
; ToggleFloat on a shown scratchpad window tiles it again, which takes it out
; of the scratchpad. On pause and on exit all hidden scratchpad windows are
; shown, so no window gets lost.
; =============================================================================

Func _Core_MoveToScratchpad($hWnd)
    If Not IsHWnd($hWnd) Or Not _W32_IsWindow($hWnd) Then Return
    If _Model_IsScratchpad($hWnd) Then
        ; Already in the scratchpad: just hide it.
        _Core_HideScratchpadWindow($hWnd)
        Return
    EndIf
    If Not _Model_Has($hWnd) And Not _Core_TryManage($hWnd) Then
        _LogInfo("Active window cannot be moved to the scratchpad: " & _Filter_Check($hWnd))
        Return
    EndIf
    If _Apply_IsProtected($hWnd) Then
        _LogWarn("Cannot move " & _Core_Describe($hWnd) & " to the scratchpad because it belongs to an elevated process " & _
                "(run TilingWM as administrator to do that).")
        Return
    EndIf
    Local $bWasTiled = _Model_IsTiled($hWnd)
    If $g_sPreselKey = _Model_Key($hWnd) Then _Core_ClearPreselect()
    $g_iScratchSeq += 1
    _Model_SetState($hWnd, $STATE_SCRATCHPAD, $SOURCE_MANUAL) ; leaves the order
    _Model_Set($hWnd, "ScratchSeq", $g_iScratchSeq)
    _Model_Set($hWnd, "ScratchMargins", _Apply_GetFrameMargins($hWnd))
    Local $sTitle = WinGetTitle($hWnd) ; current title, before the window is hidden
    _Apply_HideWindow($hWnd)
    _LogInfo("Moved to the scratchpad (#" & $g_iScratchSeq & "): " & _Core_Describe($hWnd))
    _Core_ShowHint($hWnd, _Osd_ScratchpadMovedText($sTitle, _Model_Get($hWnd, "Process"), _Core_ScratchpadCount()))
    If $bWasTiled Then _Core_Relayout()
EndFunc   ;==>_Core_MoveToScratchpad

Func _Core_ToggleScratchpad($hActive)
    ; The active window is a shown scratchpad window: hide it.
    If _Model_IsScratchpad($hActive) And _Filter_IsPresent($hActive) Then
        _Core_HideScratchpadWindow($hActive)
        Return
    EndIf
    Local $aKeys = _Model_Keys(), $hWnd, $hShown = 0, $bShown = False
    Local $aHidden[UBound($aKeys) + 1], $aSeqs[UBound($aKeys) + 1], $iHidden = 0
    For $sKey In $aKeys
        $hWnd = _Model_KeyToHwnd($sKey)
        If Not _Model_IsScratchpad($hWnd) Or Not _W32_IsWindow($hWnd) Then ContinueLoop
        If _Filter_IsPresent($hWnd) Then
            ; Shown but not active (e.g. behind a tile): the shown last wins.
            If Not $bShown Or _Model_Get($hWnd, "ScratchSeq") = $g_iScratchLastSeq Then $hShown = $hWnd
            $bShown = True
        Else
            $aHidden[$iHidden] = $hWnd
            $aSeqs[$iHidden] = _Model_Get($hWnd, "ScratchSeq")
            $iHidden += 1
        EndIf
    Next
    If $bShown Then
        ; A shown scratchpad window that is not active is brought to the front.
        _LogDebug("Scratchpad window is shown but not active, activating it: " & _Core_Describe($hShown))
        WinActivate($hShown)
        Return
    EndIf
    If $iHidden = 0 Then
        _LogInfo("The scratchpad is empty.")
        _Core_ShowHint($hActive, _Osd_ScratchpadEmptyText())
        Return
    EndIf
    $hWnd = $aHidden[_Scratch_NextIndex($aSeqs, $iHidden, $g_iScratchLastSeq)]
    _Core_ShowScratchpadWindow($hWnd, _Core_CommandMonitor($hActive), True)
EndFunc   ;==>_Core_ToggleScratchpad

; Number of windows in the scratchpad (shown and hidden).
Func _Core_ScratchpadCount()
    Local $aKeys = _Model_Keys(), $iCount = 0
    For $sKey In $aKeys
        If _Model_IsScratchpad(_Model_KeyToHwnd($sKey)) Then $iCount += 1
    Next
    Return $iCount
EndFunc   ;==>_Core_ScratchpadCount

; Hides a shown scratchpad window. Its position is not remembered: it is
; always shown centred in the default size (see _Scratch_CalcRect).
Func _Core_HideScratchpadWindow($hWnd)
    If _Model_Key($hWnd) = $g_sScratchActivateKey Then $g_sScratchActivateKey = ""
    ; The invisible border widths can only be read while it is visible (they
    ; change with the scaling of the monitor).
    If _Filter_IsPresent($hWnd) And Not _Core_IsMaximizedOrFullscreen($hWnd) Then
        _Model_Set($hWnd, "ScratchMargins", _Apply_GetFrameMargins($hWnd))
    EndIf
    _Apply_HideWindow($hWnd)
    _LogInfo("Scratchpad window hidden: " & _Core_Describe($hWnd))
EndFunc   ;==>_Core_HideScratchpadWindow

; -----------------------------------------------------------------------------
; Shows scratchpad window $hWnd as a floating window on monitor $sMonitor,
; centred in the default size (see _Scratch_CalcRect). With $bActivate it gets
; the focus as soon as it is visible (the show is asynchronous).
; -----------------------------------------------------------------------------
Func _Core_ShowScratchpadWindow($hWnd, $sMonitor, $bActivate)
    Local $iMonitor = _WorkArea_IndexOfId($sMonitor)
    If $iMonitor < 0 Then $iMonitor = 0
    $sMonitor = _WorkArea_GetId($iMonitor)
    Local $aTarget = _Scratch_CalcRect(_WorkArea_Get($iMonitor), $g_iScratchWidthPct, $g_iScratchHeightPct)
    ; Visible on another virtual desktop: hide it first, so it is shown again
    ; (on which desktop Windows shows it is up to Windows).
    If _W32_IsWindowVisible($hWnd) And _W32_IsCloaked($hWnd) Then _Apply_HideWindow($hWnd)
    If $bActivate Then
        $g_iScratchLastSeq = _Model_Get($hWnd, "ScratchSeq")
        $g_sScratchActivateKey = _Model_Key($hWnd)
    EndIf
    _Apply_ShowWindowAt($hWnd, $aTarget, _Model_Get($hWnd, "ScratchMargins"), $bActivate)
    _LogInfo("Scratchpad window shown on " & $sMonitor & " at " & $aTarget[0] & "," & $aTarget[1] & " " & _
            $aTarget[2] & "x" & $aTarget[3] & ": " & _Core_Describe($hWnd))
EndFunc   ;==>_Core_ShowScratchpadWindow

; Shows all hidden scratchpad windows without activating them (pause, exit).
; They stay in the scratchpad.
Func _Core_ShowAllScratchpad()
    If Not IsObj($g_oWindows) Then Return
    Local $aKeys = _Model_Keys(), $hWnd
    Local $sMonitor = _Core_CommandMonitor(0) ; monitor under the mouse
    For $sKey In $aKeys
        $hWnd = _Model_KeyToHwnd($sKey)
        If Not _Model_IsScratchpad($hWnd) Or Not _W32_IsWindow($hWnd) Or _W32_IsWindowVisible($hWnd) Then ContinueLoop
        _Core_ShowScratchpadWindow($hWnd, $sMonitor, False)
    Next
EndFunc   ;==>_Core_ShowAllScratchpad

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
                If Not $g_bPaused Then _Apply_RestoreGeometry($hWnd, _Model_Get($hWnd, "OrigX"), _Model_Get($hWnd, "OrigY"), _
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
    If Not $g_bBorderSupported Or $g_bPaused Then Return
    Local $iRgb = ($bActive ? $g_iActiveBorderRgb : $g_iInactiveBorderRgb)
    If $g_sPreselKey <> "" And _Model_Key($hWnd) = $g_sPreselKey Then $iRgb = $CORE_PRESEL_RGB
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
    If $g_bPaused Or Not _Core_BordersEnabled() Or $g_iActiveBorderRgb < 0 Then Return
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
; hidden, cloaked, maximized or fullscreen (no room for a frame).
; -----------------------------------------------------------------------------
Func _Core_UpdateBorderOverlay()
    $g_bBorderOverlayDirty = False
    _Core_UpdatePreselMarker()
    ; The chosen empty monitor (issue #28) is marked instead of the active
    ; window (same frame window). Activating a managed window releases it.
    Local $iTargetMonitor = _Core_TargetMonitorIndex()
    If $iTargetMonitor >= 0 Then
        _Border_ShowArea(_WorkArea_Get($iTargetMonitor), _Layout_Max($g_iBorderWidth, $CORE_TARGET_MIN_FRAME), _
                ($g_iActiveBorderRgb >= 0 ? $g_iActiveBorderRgb : $CORE_DROP_RGB))
        Return
    EndIf
    If $g_bPaused Or $g_iBorderWidth <= 0 Or $g_iActiveBorderRgb < 0 Or _Core_IsNullHandle($g_hBorderWnd) _
            Or Not _Model_Has($g_hBorderWnd) Or Not _Filter_IsPresent($g_hBorderWnd) Or _Core_IsMaximizedOrFullscreen($g_hBorderWnd) Then
        _Border_Hide()
        Return
    EndIf
    Local $aFrame = _W32_GetExtendedFrameBounds($g_hBorderWnd)
    If @error Then $aFrame = _W32_GetWindowRect($g_hBorderWnd)
    If Not IsArray($aFrame) Then
        _Border_Hide()
        Return
    EndIf
    _Border_Show($g_hBorderWnd, $aFrame, $g_iBorderWidth, _
            (_Model_Key($g_hBorderWnd) = $g_sPreselKey ? $CORE_PRESEL_RGB : $g_iActiveBorderRgb))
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
            " maximized=" & _W32_IsZoomed($hWnd) & " fullscreen=" & _WorkArea_IsFullscreenWindow($hWnd) & " cloaked=" & _W32_IsCloaked($hWnd) & _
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
    _LogInfo("===== State: layout=" & _Layout_GetName($g_iLayoutIndex) & ", managed=" & _Model_Count() & ", tiled=" & _Order_Count() & _
            ", monitors=" & _WorkArea_Count() & " =====")
    For $i = 0 To _WorkArea_Count() - 1
        _LogInfo("  monitor[" & $i & "] " & _WorkArea_Describe($i) & ", " & _Core_DescribeParams(_Core_GetParams(_WorkArea_GetId($i))))
    Next
    If $g_bPaused Then _LogInfo("  tiling is paused")
    If $g_sPreselKey <> "" Then _LogInfo("  preselection: " & $g_sPreselSide & " of " & $g_sPreselKey)
    If $g_sTargetMonitor <> "" Then _LogInfo("  chosen empty monitor: " & $g_sTargetMonitor & ($g_bTargetByHotkey ? " (hotkey)" : " (click)"))
    Local $hWnd
    For $i = 0 To _Order_Count() - 1
        $hWnd = _Order_Get($i)
        _LogInfo("  order[" & $i & "] on " & _Model_Get($hWnd, "Monitor") & " " & _Core_Describe($hWnd) & _
                (_Core_GetsTile($hWnd) ? "" : " (no tile: minimized, hidden, maximized or fullscreen)"))
    Next
    Local $aKeys = _Model_Keys()
    For $sKey In $aKeys
        $hWnd = _Model_KeyToHwnd($sKey)
        If _Model_IsFloating($hWnd) Then _LogInfo("  floating (" & _Model_Get($hWnd, "StateSource") & ") " & _Core_Describe($hWnd))
        If _Model_IsScratchpad($hWnd) Then _LogInfo("  scratchpad #" & _Model_Get($hWnd, "ScratchSeq") & _
                (_W32_IsWindowVisible($hWnd) ? " (shown) " : " (hidden) ") & _Core_Describe($hWnd))
    Next
    ; Detailed window state, to find out how an application hides a window.
    For $sKey In $aKeys
        $hWnd = _Model_KeyToHwnd($sKey)
        _LogInfo("  detail " & _Core_DescribeWindowState($hWnd))
    Next
    For $i = 0 To $g_iLastTileCount - 1
        _LogInfo("  tile[" & $i & "] monitor " & $g_aLastTiles[$i][5] & ": " & $g_aLastTiles[$i][1] & "," & $g_aLastTiles[$i][2] & " " & _
                $g_aLastTiles[$i][3] & "x" & $g_aLastTiles[$i][4] & " -> " & String($g_aLastTiles[$i][0]))
    Next
EndFunc   ;==>_Core_DumpState
