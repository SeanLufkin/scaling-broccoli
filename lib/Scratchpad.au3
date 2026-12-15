#include-once
; =============================================================================
; Scratchpad.au3
; Scratchpad (issue #24): helper windows (terminal, notes, calculator ...) are
; hidden and shown on demand as a floating window on top of the tiles.
; Pure functions only - Core.au3 keeps the state (State "scratchpad" in the
; window record, see WindowModel.au3) and hides / shows the windows through
; Apply.au3.
; =============================================================================

; -----------------------------------------------------------------------------
; Visible rectangle [x, y, w, h] of a scratchpad window that is shown on the
; work area $aArea ([x, y, w, h]): always centred, $iWidthPct x $iHeightPct
; percent of the work area (settings ScratchpadWidth / ScratchpadHeight,
; limited to 1-100). Its last position and size are deliberately not
; remembered.
; -----------------------------------------------------------------------------
Func _Scratch_CalcRect($aArea, $iWidthPct, $iHeightPct)
    If $iWidthPct < 1 Then $iWidthPct = 1
    If $iWidthPct > 100 Then $iWidthPct = 100
    If $iHeightPct < 1 Then $iHeightPct = 1
    If $iHeightPct > 100 Then $iHeightPct = 100
    Local $aRect[4]
    $aRect[2] = Round($aArea[2] * $iWidthPct / 100)
    $aRect[3] = Round($aArea[3] * $iHeightPct / 100)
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
