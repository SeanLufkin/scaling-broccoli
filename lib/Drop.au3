#include-once
; =============================================================================
; Drop.au3
; Drag & drop of tiled windows (issue #10): what happens when a dragged window
; is released at a mouse position. Pure functions only - Core.au3 collects the
; facts (tiles of the last layout pass, monitors, model state) and uses the
; SAME decision for the drop itself (_Core_OnDragEnd) and for the preview
; shown while dragging (_Core_UpdateDropPreview), so the preview can never
; differ from the result.
; =============================================================================

; Drop actions
Global Const $DROP_NONE = "none"        ; snaps back (own tile, outside any tile)
Global Const $DROP_SWAP = "swap"        ; swaps places with the window under the mouse
Global Const $DROP_PRESEL = "presel"    ; goes into the preselected half (manual layout)
Global Const $DROP_MONITOR = "monitor"  ; joins another monitor (not over a tile there)
Global Const $DROP_RESIZE = "resize"    ; the window was resized, not moved

; Minimum change of the size in pixels that counts as resized.
Global Const $DROP_TOLERANCE = 2

; -----------------------------------------------------------------------------
; Index of the tile containing the point, or -1. $aTiles is laid out like
; $g_aLastTiles in Core.au3: [i][0] = hWnd, [i][1..4] = x, y, w, h.
; -----------------------------------------------------------------------------
Func _Drop_HitTest(ByRef $aTiles, $iCount, $iX, $iY)
    For $i = 0 To $iCount - 1
        If $iX >= $aTiles[$i][1] And $iX < $aTiles[$i][1] + $aTiles[$i][3] And _
                $iY >= $aTiles[$i][2] And $iY < $aTiles[$i][2] + $aTiles[$i][4] Then Return $i
    Next
    Return -1
EndFunc   ;==>_Drop_HitTest

; -----------------------------------------------------------------------------
; True if the window rectangle [x, y, w, h] differs in size from the one at
; the start of the drag ($iStartW x $iStartH).
; -----------------------------------------------------------------------------
Func _Drop_IsResized($aRect, $iStartW, $iStartH)
    Return Abs($aRect[2] - $iStartW) > $DROP_TOLERANCE Or Abs($aRect[3] - $iStartH) > $DROP_TOLERANCE
EndFunc   ;==>_Drop_IsResized

; -----------------------------------------------------------------------------
; What a release does:
;   $bOtherMonitor   the mouse is over another monitor than the window's own
;   $bHasTarget      the mouse is over the tile of another window that can
;                    swap places with it
;   $bTargetPresel   that window is the preselected one (manual layout)
;   $bResized        the window changed its size since the drag started
;   $bAddModifier    the "add" modifier key (DropAddModifier) is held
; On another monitor the size does not count: moving to a monitor with
; another scaling resizes many windows.
; With the add modifier held, a window released over a tile on another
; monitor joins that monitor instead of swapping (issue #20); the
; preselected half still wins. On its own monitor the modifier changes
; nothing.
; Returns one of the $DROP_* constants.
; -----------------------------------------------------------------------------
Func _Drop_Decide($bOtherMonitor, $bHasTarget, $bTargetPresel, $bResized, $bAddModifier = False)
    If $bOtherMonitor Then
        If $bHasTarget And $bTargetPresel Then Return $DROP_PRESEL
        If $bHasTarget And Not $bAddModifier Then Return $DROP_SWAP
        Return $DROP_MONITOR
    EndIf
    If $bResized Then Return $DROP_RESIZE
    If Not $bHasTarget Then Return $DROP_NONE
    Return ($bTargetPresel ? $DROP_PRESEL : $DROP_SWAP)
EndFunc   ;==>_Drop_Decide

; -----------------------------------------------------------------------------
; Virtual-key code for a DropAddModifier name (case and surrounding spaces
; ignored), 0 for "off". Unknown names return 0 with @error = 1.
; Pure function.
; -----------------------------------------------------------------------------
Func _Drop_ModifierVk($sName)
    Switch StringLower(StringStripWS($sName, 3))
        Case $CFG_DROPMOD_CTRL
            Return 0x11 ; VK_CONTROL
        Case $CFG_DROPMOD_SHIFT
            Return 0x10 ; VK_SHIFT
        Case $CFG_DROPMOD_ALT
            Return 0x12 ; VK_MENU
        Case $CFG_DROPMOD_OFF
            Return 0
    EndSwitch
    Return SetError(1, 0, 0)
EndFunc   ;==>_Drop_ModifierVk

; -----------------------------------------------------------------------------
; Tile [x, y, w, h] that a window joining a monitor gets in every layout
; except "manual" (issue #21): it is appended to the monitor's order, so it
; is the last of $iCount + 1 windows. @error = 1 if the layout fails.
; Pure function.
; -----------------------------------------------------------------------------
Func _Drop_AddedTile($iLayout, $aWorkArea, $iCount, $iGap, $iOuterGap, $aParams)
    Local $aRects = _Layout_Compute($iLayout, $aWorkArea, $iCount + 1, $iGap, $iOuterGap, $aParams)
    If @error Then Return SetError(1, 0, 0)
    Local $aRect[4] = [$aRects[$iCount][0], $aRects[$iCount][1], $aRects[$iCount][2], $aRects[$iCount][3]]
    Return $aRect
EndFunc   ;==>_Drop_AddedTile

; -----------------------------------------------------------------------------
; Tile [x, y, w, h] that window $sKey gets in the manual layout when it joins
; a monitor (issue #21): it is inserted into the monitor's full tree
; ($aParams[$LAYOUT_P_TREE]) next to $sTarget on $sSide ("" = defaults, see
; _Tree_ResolveInsert), and the tiles are computed for the $iShown shown
; windows ($aShown, keys) plus the new one, as the layout pass does.
; @error = 1 if no tile could be computed. Pure function.
; -----------------------------------------------------------------------------
Func _Drop_AddedTileManual($iLayout, $aWorkArea, $iGap, $iOuterGap, $aParams, $aShown, $iShown, $sKey, $sTarget, $sSide)
    Local $aTree = $aParams[$LAYOUT_P_TREE]
    _Tree_ResolveInsert($aTree, $aShown, $iShown, $aWorkArea, $sTarget, $sSide)
    _Tree_Insert($aTree, $sKey, $sTarget, $sSide)
    Local $aKeys[$iShown + 1]
    For $i = 0 To $iShown - 1
        $aKeys[$i] = $aShown[$i]
    Next
    $aKeys[$iShown] = $sKey
    Local $aView = $aParams
    $aView[$LAYOUT_P_TREE] = _Tree_Prune($aTree, $aKeys, $iShown + 1)
    Local $aLeaves = _Tree_Leaves($aView[$LAYOUT_P_TREE]), $iLeaves = @extended, $iIndex = -1
    For $i = 0 To $iLeaves - 1
        If $aLeaves[$i] = $sKey Then $iIndex = $i
    Next
    If $iIndex < 0 Or $iLeaves <> $iShown + 1 Then Return SetError(1, 0, 0)
    Local $aRects = _Layout_Compute($iLayout, $aWorkArea, $iShown + 1, $iGap, $iOuterGap, $aView)
    If @error Then Return SetError(1, 0, 0)
    Local $aRect[4] = [$aRects[$iIndex][0], $aRects[$iIndex][1], $aRects[$iIndex][2], $aRects[$iIndex][3]]
    Return $aRect
EndFunc   ;==>_Drop_AddedTileManual

; -----------------------------------------------------------------------------
; Area to highlight for an action, as [x, y, w, h], or 0 (with @error = 1)
; when nothing is shown:
;   $DROP_SWAP     the target tile $aTile
;   $DROP_PRESEL   the preselected half of the target tile ($sPreselSide)
;   $DROP_MONITOR  $aJoinTile, the tile the window would get on the target
;                  monitor (see _Drop_AddedTile / _Drop_AddedTileManual)
; Pure function.
; -----------------------------------------------------------------------------
Func _Drop_PreviewRect($sAction, $aTile, $aJoinTile, $sPreselSide)
    Switch $sAction
        Case $DROP_SWAP
            Return $aTile
        Case $DROP_PRESEL
            Return _Border_CalcMarker($aTile, $sPreselSide)
        Case $DROP_MONITOR
            Return $aJoinTile
    EndSwitch
    Return SetError(1, 0, 0)
EndFunc   ;==>_Drop_PreviewRect
