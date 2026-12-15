#include-once
; =============================================================================
; Scratchpad.au3
; Scratchpad (issue #24): helper windows (terminal, notes, calculator ...) are
; hidden and shown on demand as a floating window on top of the tiles.
; Pure functions only - Core.au3 keeps the state (State "scratchpad" in the
; window record, see WindowModel.au3) and hides / shows the windows through
; Apply.au3.
; =============================================================================

; Size of a shown scratchpad window as a share of the work area.
Global Const $SCRATCH_DEFAULT_WIDTH = 0.5
Global Const $SCRATCH_DEFAULT_HEIGHT = 0.6

; -----------------------------------------------------------------------------
; Visible rectangle [x, y, w, h] of a scratchpad window that is shown on the
; work area $aArea ([x, y, w, h]): always centred, $SCRATCH_DEFAULT_WIDTH x
; $SCRATCH_DEFAULT_HEIGHT of the work area. Its last position and size are
; deliberately not remembered.
; -----------------------------------------------------------------------------
Func _Scratch_CalcRect($aArea)
    Local $aRect[4]
    $aRect[2] = Round($aArea[2] * $SCRATCH_DEFAULT_WIDTH)
    $aRect[3] = Round($aArea[3] * $SCRATCH_DEFAULT_HEIGHT)
    $aRect[0] = $aArea[0] + Floor(($aArea[2] - $aRect[2]) / 2)
    $aRect[1] = $aArea[1] + Floor(($aArea[3] - $aRect[3]) / 2)
    Return $aRect
EndFunc   ;==>_Scratch_CalcRect

; -----------------------------------------------------------------------------
; Which hidden scratchpad window is shown next (cycling, as in i3). Every
; window gets an increasing number when it is moved to the scratchpad;
; $aSeqs holds the numbers of the $iCount hidden windows. Returns the index of
; the window with the smallest number after $iLastSeq (the window shown last),
; or - at the end of the list - the smallest number overall. -1 if $iCount = 0.
; -----------------------------------------------------------------------------
Func _Scratch_NextIndex($aSeqs, $iCount, $iLastSeq)
    Local $iNext = -1, $iFirst = -1
    For $i = 0 To $iCount - 1
        If $iFirst < 0 Or $aSeqs[$i] < $aSeqs[$iFirst] Then $iFirst = $i
        If $aSeqs[$i] > $iLastSeq And ($iNext < 0 Or $aSeqs[$i] < $aSeqs[$iNext]) Then $iNext = $i
    Next
    If $iNext >= 0 Then Return $iNext
    Return $iFirst
EndFunc   ;==>_Scratch_NextIndex
