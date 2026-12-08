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
; ignored), 0 for "none". Unknown names return 0 with @error = 1.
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
        Case $CFG_DROPMOD_NONE
            Return 0
    EndSwitch
    Return SetError(1, 0, 0)
EndFunc   ;==>_Drop_ModifierVk

; -----------------------------------------------------------------------------
; Area to highlight for an action, as [x, y, w, h], or 0 (with @error = 1)
; when nothing is shown:
;   $DROP_SWAP     the target tile $aTile
;   $DROP_PRESEL   the preselected half of the target tile ($sPreselSide)
;   $DROP_MONITOR  the work area $aWorkArea of the target monitor
; Pure function.
; -----------------------------------------------------------------------------
Func _Drop_PreviewRect($sAction, $aTile, $aWorkArea, $sPreselSide)
    Switch $sAction
        Case $DROP_SWAP
            Return $aTile
        Case $DROP_PRESEL
            Return _Border_CalcMarker($aTile, $sPreselSide)
        Case $DROP_MONITOR
            Return $aWorkArea
    EndSwitch
    Return SetError(1, 0, 0)
EndFunc   ;==>_Drop_PreviewRect
