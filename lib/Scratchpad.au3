#include-once
; =============================================================================
; Scratchpad.au3
; Scratchpad (issue #24): helper windows (terminal, notes, calculator ...) are
; hidden and shown on demand as a floating window on top of the tiles.
; Pure functions only - Core.au3 keeps the state (State "scratchpad" in the
; window record, see WindowModel.au3) and hides / shows the windows through
; Apply.au3.
; =============================================================================

; Size of a scratchpad window the first time it is shown, as a share of the
; work area (afterwards it keeps the size the user gave it).
Global Const $SCRATCH_DEFAULT_WIDTH = 0.5
Global Const $SCRATCH_DEFAULT_HEIGHT = 0.6

; -----------------------------------------------------------------------------
; Visible rectangle [x, y, w, h] of a scratchpad window that is shown on the
; work area $aArea ([x, y, w, h]).
;   $aSaved        rectangle the window had when it was hidden the last time,
;                  or anything that is not an array (= never shown before)
;   $bSameMonitor  True if $aSaved is on the monitor of $aArea
; Never shown: centred, $SCRATCH_DEFAULT_WIDTH x $SCRATCH_DEFAULT_HEIGHT of the
; work area. Shown before on the same monitor and still inside the work area:
; exactly where it was. Otherwise (other monitor, work area changed, partly
; outside): its last size, at most the work area, centred.
; -----------------------------------------------------------------------------
Func _Scratch_CalcRect($aArea, $aSaved, $bSameMonitor)
    Local $aRect[4]
    If Not IsArray($aSaved) Or UBound($aSaved) < 4 Or $aSaved[2] <= 0 Or $aSaved[3] <= 0 Then
        $aRect[2] = Round($aArea[2] * $SCRATCH_DEFAULT_WIDTH)
        $aRect[3] = Round($aArea[3] * $SCRATCH_DEFAULT_HEIGHT)
    ElseIf $bSameMonitor And _Scratch_IsInside($aSaved, $aArea) Then
        $aRect[0] = $aSaved[0]
        $aRect[1] = $aSaved[1]
        $aRect[2] = $aSaved[2]
        $aRect[3] = $aSaved[3]
        Return $aRect
    Else
        $aRect[2] = ($aSaved[2] < $aArea[2] ? $aSaved[2] : $aArea[2])
        $aRect[3] = ($aSaved[3] < $aArea[3] ? $aSaved[3] : $aArea[3])
    EndIf
    $aRect[0] = $aArea[0] + Floor(($aArea[2] - $aRect[2]) / 2)
    $aRect[1] = $aArea[1] + Floor(($aArea[3] - $aRect[3]) / 2)
    Return $aRect
EndFunc   ;==>_Scratch_CalcRect

; True if rectangle $aRect lies completely inside rectangle $aArea.
Func _Scratch_IsInside($aRect, $aArea)
    Return $aRect[0] >= $aArea[0] And $aRect[1] >= $aArea[1] And _
            $aRect[0] + $aRect[2] <= $aArea[0] + $aArea[2] And $aRect[1] + $aRect[3] <= $aArea[1] + $aArea[3]
EndFunc   ;==>_Scratch_IsInside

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
