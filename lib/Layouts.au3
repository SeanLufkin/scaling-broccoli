#include-once
; =============================================================================
; Layouts.au3
; Layout calculation layer: PURE functions without side effects.
;
; Contract for every layout function:
;
;     Func _Layout_<Name>($aArea, $iCount)
;
;   $aArea   1D array [x, y, width, height] - the usable area (outer gap
;            already removed).
;   $iCount  Number of windows to place, always >= 1.
;   Returns  2D array [$iCount][4] with one rectangle [x, y, w, h] per window.
;            Row 0 is for the first window of the order array, and so on.
;
; Rectangles should be integers and must touch each other exactly (no gaps,
; no overlaps). Inner gaps are applied afterwards by _Layout_ApplyGaps(), so
; layouts never have to care about them.
;
; Layouts are registered by name in $g_aLayouts and called via Call(), so the
; core never contains layout specific branches. See README.md for how to add
; a new layout.
; =============================================================================

; Registry: [i][0] = layout name, [i][1] = function name
Global $g_aLayouts[1][2]
Global $g_iLayoutCount = 0

; -----------------------------------------------------------------------------
; Registers all built-in layouts. Add new layouts here.
; -----------------------------------------------------------------------------
Func _Layout_RegisterBuiltins()
    _Layout_Register("fibonacci", "_Layout_Fibonacci")
    ; Planned: _Layout_Register("master-stack", "_Layout_MasterStack")
    ; Planned: _Layout_Register("columns", "_Layout_Columns")
    ; Planned: _Layout_Register("monocle", "_Layout_Monocle")
EndFunc   ;==>_Layout_RegisterBuiltins

; =============================================================================
; Registry
; =============================================================================

Func _Layout_Register($sName, $sFunction)
    If _Layout_Find($sName) >= 0 Then Return SetError(1, 0, False)
    If $g_iLayoutCount >= UBound($g_aLayouts, 1) Then ReDim $g_aLayouts[UBound($g_aLayouts, 1) * 2][2]
    $g_aLayouts[$g_iLayoutCount][0] = StringLower($sName)
    $g_aLayouts[$g_iLayoutCount][1] = $sFunction
    $g_iLayoutCount += 1
    Return True
EndFunc   ;==>_Layout_Register

; Returns the registry index of a layout name (case-insensitive) or -1.
Func _Layout_Find($sName)
    For $i = 0 To $g_iLayoutCount - 1
        If $g_aLayouts[$i][0] = $sName Then Return $i
    Next
    Return -1
EndFunc   ;==>_Layout_Find

Func _Layout_Count()
    Return $g_iLayoutCount
EndFunc   ;==>_Layout_Count

Func _Layout_GetName($iIndex)
    If $iIndex < 0 Or $iIndex >= $g_iLayoutCount Then Return ""
    Return $g_aLayouts[$iIndex][0]
EndFunc   ;==>_Layout_GetName

; Comma separated list of registered layout names (for logging).
Func _Layout_ListNames()
    Local $sList = ""
    For $i = 0 To $g_iLayoutCount - 1
        $sList &= ($i > 0 ? ", " : "") & $g_aLayouts[$i][0]
    Next
    Return $sList
EndFunc   ;==>_Layout_ListNames

; =============================================================================
; Computation pipeline
; =============================================================================

; -----------------------------------------------------------------------------
; Computes the final tile rectangles:
;   work area -> outer gap -> layout function (via Call) -> inner gaps.
; Returns a 2D array [$iCount][4] or sets @error:
;   1 = invalid arguments, 2 = layout function not found, 3 = invalid result.
; -----------------------------------------------------------------------------
Func _Layout_Compute($iLayout, $aWorkArea, $iCount, $iGap, $iOuterGap)
    If $iCount < 1 Or $iLayout < 0 Or $iLayout >= $g_iLayoutCount Then Return SetError(1, 0, 0)
    Local $aArea = _Layout_InsetRect($aWorkArea, $iOuterGap)
    Local $aRects = Call($g_aLayouts[$iLayout][1], $aArea, $iCount)
    If @error = 0xDEAD And @extended = 0xBEEF Then Return SetError(2, 0, 0)
    If Not _Layout_IsValidResult($aRects, $iCount) Then Return SetError(3, 0, 0)
    Return _Layout_ApplyGaps($aRects, $aArea, $iGap)
EndFunc   ;==>_Layout_Compute

; Checks the shape of a layout result.
Func _Layout_IsValidResult($aRects, $iCount)
    If Not IsArray($aRects) Then Return False
    If UBound($aRects, 0) <> 2 Then Return False
    If UBound($aRects, 1) <> $iCount Or UBound($aRects, 2) <> 4 Then Return False
    Return True
EndFunc   ;==>_Layout_IsValidResult

; Shrinks a rectangle by $iInset on every side (width/height stay >= 1).
Func _Layout_InsetRect($aRect, $iInset)
    Local $aResult[4] = [$aRect[0] + $iInset, $aRect[1] + $iInset, _
            _Layout_Max(1, $aRect[2] - 2 * $iInset), _Layout_Max(1, $aRect[3] - 2 * $iInset)]
    Return $aResult
EndFunc   ;==>_Layout_InsetRect

; -----------------------------------------------------------------------------
; Applies the inner gap generically for every layout: each edge that does not
; lie on the border of the usable area is moved inwards by half the gap, so two
; adjacent tiles end up exactly $iGap pixels apart and border tiles keep the
; outer gap only.
; -----------------------------------------------------------------------------
Func _Layout_ApplyGaps($aRects, $aArea, $iGap)
    If $iGap <= 0 Then Return $aRects
    Local $iHalfA = Int($iGap / 2)       ; removed from right/bottom edges
    Local $iHalfB = $iGap - $iHalfA      ; removed from left/top edges
    Local $iAreaR = $aArea[0] + $aArea[2], $iAreaB = $aArea[1] + $aArea[3]
    Local $iL, $iT, $iR, $iB
    For $i = 0 To UBound($aRects, 1) - 1
        $iL = $aRects[$i][0]
        $iT = $aRects[$i][1]
        $iR = $iL + $aRects[$i][2]
        $iB = $iT + $aRects[$i][3]
        If $iL > $aArea[0] Then $iL += $iHalfB
        If $iT > $aArea[1] Then $iT += $iHalfB
        If $iR < $iAreaR Then $iR -= $iHalfA
        If $iB < $iAreaB Then $iB -= $iHalfA
        $aRects[$i][0] = $iL
        $aRects[$i][1] = $iT
        $aRects[$i][2] = _Layout_Max(1, $iR - $iL)
        $aRects[$i][3] = _Layout_Max(1, $iB - $iT)
    Next
    Return $aRects
EndFunc   ;==>_Layout_ApplyGaps

; -----------------------------------------------------------------------------
; Finds the neighbouring tile of tile $iSource in a direction ("left",
; "right", "up", "down"). Works on the computed rectangles, so it is
; independent of the layout. Pure function.
;
;   $aRects  2D array [n][4] of [x, y, w, h]; $iCount valid rows
;   Returns  index of the neighbour or -1.
;
; A candidate must lie completely on that side of the source (1 px tolerance)
; and overlap it on the other axis. The nearest candidate wins; on a tie the
; one whose centre is closest to the source centre on the other axis.
; -----------------------------------------------------------------------------
Func _Layout_FindNeighbor($aRects, $iCount, $iSource, $sDirection)
    If $iSource < 0 Or $iSource >= $iCount Then Return -1
    Local $iSL = $aRects[$iSource][0], $iST = $aRects[$iSource][1]
    Local $iSR = $iSL + $aRects[$iSource][2], $iSB = $iST + $aRects[$iSource][3]
    Local $fSCX = ($iSL + $iSR) / 2, $fSCY = ($iST + $iSB) / 2
    Local $iBest = -1, $fBestDist = 0, $fBestPerp = 0
    Local $iL, $iT, $iR, $iB, $fDist, $fPerp, $bOverlap
    For $i = 0 To $iCount - 1
        If $i = $iSource Then ContinueLoop
        $iL = $aRects[$i][0]
        $iT = $aRects[$i][1]
        $iR = $iL + $aRects[$i][2]
        $iB = $iT + $aRects[$i][3]
        Switch $sDirection
            Case "left"
                If $iR > $iSL + 1 Then ContinueLoop
                $bOverlap = ($iT < $iSB And $iB > $iST)
                $fDist = $iSL - $iR
                $fPerp = Abs(($iT + $iB) / 2 - $fSCY)
            Case "right"
                If $iL < $iSR - 1 Then ContinueLoop
                $bOverlap = ($iT < $iSB And $iB > $iST)
                $fDist = $iL - $iSR
                $fPerp = Abs(($iT + $iB) / 2 - $fSCY)
            Case "up"
                If $iB > $iST + 1 Then ContinueLoop
                $bOverlap = ($iL < $iSR And $iR > $iSL)
                $fDist = $iST - $iB
                $fPerp = Abs(($iL + $iR) / 2 - $fSCX)
            Case "down"
                If $iT < $iSB - 1 Then ContinueLoop
                $bOverlap = ($iL < $iSR And $iR > $iSL)
                $fDist = $iT - $iSB
                $fPerp = Abs(($iL + $iR) / 2 - $fSCX)
            Case Else
                Return -1
        EndSwitch
        If Not $bOverlap Then ContinueLoop
        If $iBest < 0 Or $fDist < $fBestDist Or ($fDist = $fBestDist And $fPerp < $fBestPerp) Then
            $iBest = $i
            $fBestDist = $fDist
            $fBestPerp = $fPerp
        EndIf
    Next
    Return $iBest
EndFunc   ;==>_Layout_FindNeighbor

; Helper for layouts: writes one rectangle into a result array.
Func _Layout_SetRect(ByRef $aRects, $iIndex, $iX, $iY, $iW, $iH)
    $aRects[$iIndex][0] = $iX
    $aRects[$iIndex][1] = $iY
    $aRects[$iIndex][2] = $iW
    $aRects[$iIndex][3] = $iH
EndFunc   ;==>_Layout_SetRect

Func _Layout_Max($iA, $iB)
    Return ($iA > $iB ? $iA : $iB)
EndFunc   ;==>_Layout_Max

; =============================================================================
; Layout implementations
; =============================================================================

; -----------------------------------------------------------------------------
; Fibonacci (spiral / dwindle) layout.
;
;   +-------+-------+     The first split is vertical: window 1 gets the left
;   |       |   2   |     half. The remaining space is then split alternately
;   |   1   +---+---+     horizontally and vertically; the current window
;   |       | 3 | 4 |     always gets the top / left half. The last window
;   +-------+---+---+     takes whatever space is left.
; -----------------------------------------------------------------------------
Func _Layout_Fibonacci($aArea, $iCount)
    Local $aRects[$iCount][4]
    Local $iX = $aArea[0], $iY = $aArea[1], $iW = $aArea[2], $iH = $aArea[3]
    Local $iPart
    For $i = 0 To $iCount - 1
        If $i = $iCount - 1 Then
            ; Last window: remaining space.
            _Layout_SetRect($aRects, $i, $iX, $iY, $iW, $iH)
        ElseIf Mod($i, 2) = 0 Then
            ; Vertical split: current window left, rest right.
            $iPart = Int($iW / 2)
            _Layout_SetRect($aRects, $i, $iX, $iY, $iPart, $iH)
            $iX += $iPart
            $iW -= $iPart
        Else
            ; Horizontal split: current window top, rest bottom.
            $iPart = Int($iH / 2)
            _Layout_SetRect($aRects, $i, $iX, $iY, $iW, $iPart)
            $iY += $iPart
            $iH -= $iPart
        EndIf
    Next
    Return $aRects
EndFunc   ;==>_Layout_Fibonacci
