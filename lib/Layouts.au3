#include-once
; =============================================================================
; Layouts.au3
; Layout calculation layer: PURE functions without side effects.
;
; Contract for every layout function:
;
;     Func _Layout_<Name>($aArea, $iCount, $aParams)
;
;   $aArea    1D array [x, y, width, height] - the usable area (outer gap
;             already removed).
;   $iCount   Number of windows to place, always >= 1.
;   $aParams  Layout parameters (see "Parameters" below). Layouts that have
;             nothing to adjust simply ignore them.
;   Returns   2D array [$iCount][4] with one rectangle [x, y, w, h] per window.
;             Row 0 is for the first window of the order array, and so on.
;
; Rectangles should be integers and must touch each other exactly (no gaps,
; no overlaps; monocle is the exception). Inner gaps are applied afterwards by
; _Layout_ApplyGaps(), so layouts never have to care about them.
;
; Optional resize handler (makes the layout adjustable with the mouse):
;
;     Func _LayoutResize_<Name>($aArea, $iCount, $aParams, $iIndex, $aOld, $aNew)
;
;   Called after the user resized window $iIndex from $aOld to $aNew (both
;   [x, y, w, h] without gaps). Returns the new parameters. Also pure.
;
; Layouts are registered by name in $g_aLayouts and called via Call(), so the
; core never contains layout specific branches. See README.md for how to add
; a new layout.
; =============================================================================

; --- Parameters ----------------------------------------------------------------
; $aParams[$LAYOUT_P_RATIO]   share of the master area (0.1 .. 0.9); in the
;                             Fibonacci layout the ratio of the first split
; $aParams[$LAYOUT_P_MASTERS] number of windows in the master area (>= 1)
; $aParams[$LAYOUT_P_SPLITS]  array with the ratios of the Fibonacci splits
;                             1 .. $LAYOUT_MAX_SPLITS - 1 (index = split number)
; $aParams[$LAYOUT_P_TREE]    tree of the manual layout (LayoutManual.au3)
Global Const $LAYOUT_P_RATIO = 0
Global Const $LAYOUT_P_MASTERS = 1
Global Const $LAYOUT_P_SPLITS = 2
Global Const $LAYOUT_P_TREE = 3
Global Const $LAYOUT_P_COUNT = 4
Global Const $LAYOUT_MAX_SPLITS = 64
Global Const $LAYOUT_MIN_RATIO = 0.1
Global Const $LAYOUT_MAX_RATIO = 0.9
Global Const $LAYOUT_MAX_MASTERS = 10
Global Const $LAYOUT_RESIZE_TOLERANCE = 2 ; px an edge must move to count as resized

; Registry: [i][0] = layout name, [i][1] = layout function,
;           [i][2] = resize handler function ("" = not adjustable by mouse)
Global $g_aLayouts[1][3]
Global $g_iLayoutCount = 0

; -----------------------------------------------------------------------------
; Registers all built-in layouts, in the order NextLayout cycles through them.
; Add new layouts here.
; -----------------------------------------------------------------------------
Func _Layout_RegisterBuiltins()
    _Layout_Register("fibonacci", "_Layout_Fibonacci", "_LayoutResize_Fibonacci")
    _Layout_Register("master-stack", "_Layout_MasterStack", "_LayoutResize_MasterStack")
    _Layout_Register("wide", "_Layout_Wide", "_LayoutResize_Wide")
    _Layout_Register("centered-master", "_Layout_CenteredMaster", "_LayoutResize_CenteredMaster")
    _Layout_Register("columns", "_Layout_Columns")
    _Layout_Register("rows", "_Layout_Rows")
    _Layout_Register("grid", "_Layout_Grid")
    _Layout_Register("monocle", "_Layout_Monocle")
    _Layout_Register("manual", "_Layout_Manual", "_LayoutResize_Manual") ; LayoutManual.au3
EndFunc   ;==>_Layout_RegisterBuiltins

; =============================================================================
; Registry
; =============================================================================

Func _Layout_Register($sName, $sFunction, $sResizeFunction = "")
    If _Layout_Find($sName) >= 0 Then Return SetError(1, 0, False)
    If $g_iLayoutCount >= UBound($g_aLayouts, 1) Then ReDim $g_aLayouts[UBound($g_aLayouts, 1) * 2][3]
    $g_aLayouts[$g_iLayoutCount][0] = StringLower($sName)
    $g_aLayouts[$g_iLayoutCount][1] = $sFunction
    $g_aLayouts[$g_iLayoutCount][2] = $sResizeFunction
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

; True if the layout can be adjusted by resizing a window with the mouse.
Func _Layout_IsResizable($iIndex)
    If $iIndex < 0 Or $iIndex >= $g_iLayoutCount Then Return False
    Return $g_aLayouts[$iIndex][2] <> ""
EndFunc   ;==>_Layout_IsResizable

; Comma separated list of registered layout names (for logging).
Func _Layout_ListNames()
    Local $sList = ""
    For $i = 0 To $g_iLayoutCount - 1
        $sList &= ($i > 0 ? ", " : "") & $g_aLayouts[$i][0]
    Next
    Return $sList
EndFunc   ;==>_Layout_ListNames

; =============================================================================
; Parameters
; =============================================================================

; Default parameters: master ratio, master count, all Fibonacci splits 0.5,
; empty tree for the manual layout.
Func _Layout_DefaultParams($fRatio, $iMasters)
    Local $aSplits[$LAYOUT_MAX_SPLITS]
    For $i = 0 To $LAYOUT_MAX_SPLITS - 1
        $aSplits[$i] = 0.5
    Next
    Local $aParams[$LAYOUT_P_COUNT]
    $aParams[$LAYOUT_P_RATIO] = _Layout_ClampRatio($fRatio)
    $aParams[$LAYOUT_P_MASTERS] = _Layout_ClampMasters($iMasters)
    $aParams[$LAYOUT_P_SPLITS] = $aSplits
    $aParams[$LAYOUT_P_TREE] = _Tree_New()
    Return $aParams
EndFunc   ;==>_Layout_DefaultParams

Func _Layout_ClampRatio($fRatio)
    If $fRatio < $LAYOUT_MIN_RATIO Then Return $LAYOUT_MIN_RATIO
    If $fRatio > $LAYOUT_MAX_RATIO Then Return $LAYOUT_MAX_RATIO
    Return $fRatio
EndFunc   ;==>_Layout_ClampRatio

Func _Layout_ClampMasters($iMasters)
    If $iMasters < 1 Then Return 1
    If $iMasters > $LAYOUT_MAX_MASTERS Then Return $LAYOUT_MAX_MASTERS
    Return Int($iMasters)
EndFunc   ;==>_Layout_ClampMasters

; Ratio of Fibonacci split $iSplit (split 0 = the master ratio).
Func _Layout_GetSplitRatio($aParams, $iSplit)
    If $iSplit = 0 Then Return $aParams[$LAYOUT_P_RATIO]
    If $iSplit >= $LAYOUT_MAX_SPLITS Then Return 0.5
    Local $aSplits = $aParams[$LAYOUT_P_SPLITS]
    Return $aSplits[$iSplit]
EndFunc   ;==>_Layout_GetSplitRatio

Func _Layout_SetSplitRatio(ByRef $aParams, $iSplit, $fRatio)
    $fRatio = _Layout_ClampRatio($fRatio)
    If $iSplit = 0 Then
        $aParams[$LAYOUT_P_RATIO] = $fRatio
    ElseIf $iSplit < $LAYOUT_MAX_SPLITS Then
        Local $aSplits = $aParams[$LAYOUT_P_SPLITS]
        $aSplits[$iSplit] = $fRatio
        $aParams[$LAYOUT_P_SPLITS] = $aSplits
    EndIf
EndFunc   ;==>_Layout_SetSplitRatio

; =============================================================================
; Computation pipeline
; =============================================================================

; -----------------------------------------------------------------------------
; Computes the final tile rectangles:
;   work area -> outer gap -> layout function (via Call) -> inner gaps.
; Returns a 2D array [$iCount][4] or sets @error:
;   1 = invalid arguments, 2 = layout function not found, 3 = invalid result.
; -----------------------------------------------------------------------------
Func _Layout_Compute($iLayout, $aWorkArea, $iCount, $iGap, $iOuterGap, $aParams)
    If $iCount < 1 Or $iLayout < 0 Or $iLayout >= $g_iLayoutCount Then Return SetError(1, 0, 0)
    Local $aArea = _Layout_InsetRect($aWorkArea, $iOuterGap)
    Local $aRects = Call($g_aLayouts[$iLayout][1], $aArea, $iCount, $aParams)
    If @error = 0xDEAD And @extended = 0xBEEF Then Return SetError(2, 0, 0)
    If Not _Layout_IsValidResult($aRects, $iCount) Then Return SetError(3, 0, 0)
    Return _Layout_ApplyGaps($aRects, $aArea, $iGap)
EndFunc   ;==>_Layout_Compute

; -----------------------------------------------------------------------------
; Converts a mouse resize of window $iIndex into new layout parameters.
; $aOldTile is the tile of the window (with gaps, as computed), $aNewRect its
; new visible rectangle. Returns the new parameters, or sets @error:
;   1 = layout not adjustable by mouse, 2 = handler failed.
; -----------------------------------------------------------------------------
Func _Layout_ResizeParams($iLayout, $aWorkArea, $iCount, $iGap, $iOuterGap, $aParams, $iIndex, $aOldTile, $aNewRect)
    If Not _Layout_IsResizable($iLayout) Then Return SetError(1, 0, $aParams)
    Local $aArea = _Layout_InsetRect($aWorkArea, $iOuterGap)
    Local $aOld = _Layout_RemoveGaps($aOldTile, $aArea, $iGap)
    Local $aNew = _Layout_RemoveGaps($aNewRect, $aArea, $iGap)
    Local $aResult = Call($g_aLayouts[$iLayout][2], $aArea, $iCount, $aParams, $iIndex, $aOld, $aNew)
    If @error = 0xDEAD And @extended = 0xBEEF Then Return SetError(2, 0, $aParams)
    If Not IsArray($aResult) Or UBound($aResult) <> $LAYOUT_P_COUNT Then Return SetError(2, 0, $aParams)
    Return $aResult
EndFunc   ;==>_Layout_ResizeParams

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
; Inverse of _Layout_ApplyGaps for one rectangle [x, y, w, h]: edges inside
; the area are moved outwards by half the gap again.
; -----------------------------------------------------------------------------
Func _Layout_RemoveGaps($aRect, $aArea, $iGap)
    Local $iHalfA = Int($iGap / 2), $iHalfB = $iGap - $iHalfA
    Local $iL = $aRect[0], $iT = $aRect[1], $iR = $aRect[0] + $aRect[2], $iB = $aRect[1] + $aRect[3]
    If $iGap > 0 Then
        If $iL > $aArea[0] Then $iL -= $iHalfB
        If $iT > $aArea[1] Then $iT -= $iHalfB
        If $iR < $aArea[0] + $aArea[2] Then $iR += $iHalfA
        If $iB < $aArea[1] + $aArea[3] Then $iB += $iHalfA
    EndIf
    Local $aResult[4] = [$iL, $iT, $iR - $iL, $iB - $iT]
    Return $aResult
EndFunc   ;==>_Layout_RemoveGaps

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

; -----------------------------------------------------------------------------
; Finds the tile through which one "enters" a group of tiles (e.g. the tiles
; of the neighbouring monitor) when coming from $aSource ([x, y, w, h]) in a
; direction: for "right" the tile at the left edge, for "left" the one at the
; right edge, for "down" the top one, for "up" the bottom one. Among tiles at
; that edge (1 px tolerance) the one whose centre is closest to the centre of
; the source on the other axis wins. Pure function.
;
;   $aRects  2D array [n][4] of [x, y, w, h]; $iCount valid rows
;   Returns  index of the tile or -1 (no tiles, unknown direction).
; -----------------------------------------------------------------------------
Func _Layout_FindEntryTile($aRects, $iCount, $aSource, $sDirection)
    Local $fSCX = $aSource[0] + $aSource[2] / 2, $fSCY = $aSource[1] + $aSource[3] / 2
    Local $iBest = -1, $fBestEdge = 0, $fBestPerp = 0, $fEdge, $fPerp
    For $i = 0 To $iCount - 1
        Switch $sDirection
            Case "right"
                $fEdge = $aRects[$i][0]
            Case "left"
                $fEdge = -($aRects[$i][0] + $aRects[$i][2])
            Case "down"
                $fEdge = $aRects[$i][1]
            Case "up"
                $fEdge = -($aRects[$i][1] + $aRects[$i][3])
            Case Else
                Return -1
        EndSwitch
        If $sDirection = "left" Or $sDirection = "right" Then
            $fPerp = Abs($aRects[$i][1] + $aRects[$i][3] / 2 - $fSCY)
        Else
            $fPerp = Abs($aRects[$i][0] + $aRects[$i][2] / 2 - $fSCX)
        EndIf
        If $iBest < 0 Or $fEdge < $fBestEdge - 1 Or (Abs($fEdge - $fBestEdge) <= 1 And $fPerp < $fBestPerp) Then
            ; A clearly better edge resets the tie-break; within the tolerance
            ; the edge of the first tile at that edge is kept as reference.
            If $iBest < 0 Or $fEdge < $fBestEdge - 1 Then $fBestEdge = $fEdge
            $iBest = $i
            $fBestPerp = $fPerp
        EndIf
    Next
    Return $iBest
EndFunc   ;==>_Layout_FindEntryTile

; -----------------------------------------------------------------------------
; A window joins a group of $iCount tiled windows (e.g. another monitor),
; coming from $aSource ([x, y, w, h]) in a direction. Finds the position in
; their order at which its tile lies next to the edge it comes from: for
; every position 0 .. $iCount the layout is computed with the new window
; there, and the tile closest to that edge wins (see _Layout_FindEntryTile).
; On a tie the later position wins, so the existing windows move as little
; as possible. The rectangles do not depend on which window is where, so the
; new window at position k simply gets rectangle k of a layout for
; $iCount + 1 windows. Pure function.
;
;   Returns the position (0 = before the first window, $iCount = at the end),
;   or -1 if the layout cannot be computed.
; -----------------------------------------------------------------------------
Func _Layout_FindInsertIndex($iLayout, $aWorkArea, $iCount, $iGap, $iOuterGap, $aParams, $aSource, $sDirection)
    If $iCount < 0 Then Return -1
    Local $aRects = _Layout_Compute($iLayout, $aWorkArea, $iCount + 1, $iGap, $iOuterGap, $aParams)
    If @error Then Return -1
    ; Candidates from the last position to the first, so that a tie (which
    ; keeps the first candidate) prefers the later position.
    Local $aCandidates[$iCount + 1][4]
    For $k = 0 To $iCount
        For $j = 0 To 3
            $aCandidates[$iCount - $k][$j] = $aRects[$k][$j]
        Next
    Next
    Local $iBest = _Layout_FindEntryTile($aCandidates, $iCount + 1, $aSource, $sDirection)
    If $iBest < 0 Then Return -1
    Return $iCount - $iBest
EndFunc   ;==>_Layout_FindInsertIndex

; =============================================================================
; Helpers for layout functions
; =============================================================================

; Writes one rectangle into a result array.
Func _Layout_SetRect(ByRef $aRects, $iIndex, $iX, $iY, $iW, $iH)
    $aRects[$iIndex][0] = $iX
    $aRects[$iIndex][1] = $iY
    $aRects[$iIndex][2] = $iW
    $aRects[$iIndex][3] = $iH
EndFunc   ;==>_Layout_SetRect

Func _Layout_Max($iA, $iB)
    Return ($iA > $iB ? $iA : $iB)
EndFunc   ;==>_Layout_Max

Func _Layout_Min($iA, $iB)
    Return ($iA < $iB ? $iA : $iB)
EndFunc   ;==>_Layout_Min

; Length of the first part when $iTotal is split with $fRatio (both parts >= 1).
Func _Layout_RatioLength($iTotal, $fRatio)
    If $iTotal < 2 Then Return $iTotal
    Return _Layout_Min($iTotal - 1, _Layout_Max(1, Int($iTotal * $fRatio)))
EndFunc   ;==>_Layout_RatioLength

; Places $iCount windows (starting at row $iFirst) on top of each other with
; equal heights in the rectangle; the pixels add up exactly.
Func _Layout_StackVertical(ByRef $aRects, $iFirst, $iCount, $iX, $iY, $iW, $iH)
    Local $iTop, $iBottom
    For $k = 0 To $iCount - 1
        $iTop = $iY + Int($iH * $k / $iCount)
        $iBottom = $iY + Int($iH * ($k + 1) / $iCount)
        _Layout_SetRect($aRects, $iFirst + $k, $iX, $iTop, $iW, $iBottom - $iTop)
    Next
EndFunc   ;==>_Layout_StackVertical

; Places $iCount windows side by side with equal widths in the rectangle.
Func _Layout_StackHorizontal(ByRef $aRects, $iFirst, $iCount, $iX, $iY, $iW, $iH)
    Local $iLeft, $iRight
    For $k = 0 To $iCount - 1
        $iLeft = $iX + Int($iW * $k / $iCount)
        $iRight = $iX + Int($iW * ($k + 1) / $iCount)
        _Layout_SetRect($aRects, $iFirst + $k, $iLeft, $iY, $iRight - $iLeft, $iH)
    Next
EndFunc   ;==>_Layout_StackHorizontal

; Which edges of a rectangle moved by more than the tolerance:
; [left, top, right, bottom] as True/False.
Func _Layout_MovedEdges($aOld, $aNew)
    Local $aMoved[4]
    $aMoved[0] = Abs($aNew[0] - $aOld[0]) > $LAYOUT_RESIZE_TOLERANCE
    $aMoved[1] = Abs($aNew[1] - $aOld[1]) > $LAYOUT_RESIZE_TOLERANCE
    $aMoved[2] = Abs(($aNew[0] + $aNew[2]) - ($aOld[0] + $aOld[2])) > $LAYOUT_RESIZE_TOLERANCE
    $aMoved[3] = Abs(($aNew[1] + $aNew[3]) - ($aOld[1] + $aOld[3])) > $LAYOUT_RESIZE_TOLERANCE
    Return $aMoved
EndFunc   ;==>_Layout_MovedEdges

; =============================================================================
; Layout implementations
; =============================================================================

; -----------------------------------------------------------------------------
; Fibonacci (spiral / dwindle) layout.
;
;   +-------+-------+     The first split is vertical: window 1 gets the left
;   |       |   2   |     part. The remaining space is then split alternately
;   |   1   +---+---+     horizontally and vertically; the current window
;   |       | 3 | 4 |     always gets the top / left part. The last window
;   +-------+---+---+     takes whatever space is left.
;
; Every split has its own ratio (split 0 = master ratio), default 0.5.
; -----------------------------------------------------------------------------
Func _Layout_Fibonacci($aArea, $iCount, $aParams)
    Local $aRects[$iCount][4]
    Local $iX = $aArea[0], $iY = $aArea[1], $iW = $aArea[2], $iH = $aArea[3]
    Local $iPart
    For $i = 0 To $iCount - 1
        If $i = $iCount - 1 Then
            ; Last window: remaining space.
            _Layout_SetRect($aRects, $i, $iX, $iY, $iW, $iH)
        ElseIf Mod($i, 2) = 0 Then
            ; Vertical split: current window left, rest right.
            $iPart = _Layout_RatioLength($iW, _Layout_GetSplitRatio($aParams, $i))
            _Layout_SetRect($aRects, $i, $iX, $iY, $iPart, $iH)
            $iX += $iPart
            $iW -= $iPart
        Else
            ; Horizontal split: current window top, rest bottom.
            $iPart = _Layout_RatioLength($iH, _Layout_GetSplitRatio($aParams, $i))
            _Layout_SetRect($aRects, $i, $iX, $iY, $iW, $iPart)
            $iY += $iPart
            $iH -= $iPart
        EndIf
    Next
    Return $aRects
EndFunc   ;==>_Layout_Fibonacci

; The region that is split at step $i (row $i), for every split of the
; Fibonacci layout. Used to convert a moved edge back into a split ratio.
Func _Layout_FibonacciRegions($aArea, $iCount, $aParams)
    Local $aRegions[$iCount][4]
    Local $iX = $aArea[0], $iY = $aArea[1], $iW = $aArea[2], $iH = $aArea[3]
    Local $iPart
    For $i = 0 To $iCount - 1
        _Layout_SetRect($aRegions, $i, $iX, $iY, $iW, $iH)
        If $i = $iCount - 1 Then ExitLoop
        If Mod($i, 2) = 0 Then
            $iPart = _Layout_RatioLength($iW, _Layout_GetSplitRatio($aParams, $i))
            $iX += $iPart
            $iW -= $iPart
        Else
            $iPart = _Layout_RatioLength($iH, _Layout_GetSplitRatio($aParams, $i))
            $iY += $iPart
            $iH -= $iPart
        EndIf
    Next
    Return $aRegions
EndFunc   ;==>_Layout_FibonacciRegions

; -----------------------------------------------------------------------------
; Window $iIndex was resized. Its edges belong to these splits:
;   right edge  (even index, not the last window)  -> split $iIndex
;   bottom edge (odd index, not the last window)   -> split $iIndex
;   left edge  -> the last vertical split (even) before $iIndex
;   top edge   -> the last horizontal split (odd) before $iIndex
; Earlier splits are applied first, because they change the later regions.
; -----------------------------------------------------------------------------
Func _LayoutResize_Fibonacci($aArea, $iCount, $aParams, $iIndex, $aOld, $aNew)
    Local $aMoved = _Layout_MovedEdges($aOld, $aNew)
    Local $aRegions = _Layout_FibonacciRegions($aArea, $iCount, $aParams)
    Local $iSplit

    ; Left / top edges: earlier splits.
    If $aMoved[0] Then
        $iSplit = (Mod($iIndex - 1, 2) = 0 ? $iIndex - 1 : $iIndex - 2)
        If $iSplit >= 0 Then _Layout_SetSplitRatio($aParams, $iSplit, ($aNew[0] - $aRegions[$iSplit][0]) / $aRegions[$iSplit][2])
    EndIf
    If $aMoved[1] Then
        $iSplit = (Mod($iIndex - 1, 2) = 1 ? $iIndex - 1 : $iIndex - 2)
        If $iSplit >= 1 Then _Layout_SetSplitRatio($aParams, $iSplit, ($aNew[1] - $aRegions[$iSplit][1]) / $aRegions[$iSplit][3])
    EndIf

    ; Right / bottom edges: the window's own split (regions recomputed first).
    If $iIndex < $iCount - 1 And ($aMoved[2] Or $aMoved[3]) Then
        $aRegions = _Layout_FibonacciRegions($aArea, $iCount, $aParams)
        If Mod($iIndex, 2) = 0 And $aMoved[2] Then
            _Layout_SetSplitRatio($aParams, $iIndex, ($aNew[0] + $aNew[2] - $aRegions[$iIndex][0]) / $aRegions[$iIndex][2])
        ElseIf Mod($iIndex, 2) = 1 And $aMoved[3] Then
            _Layout_SetSplitRatio($aParams, $iIndex, ($aNew[1] + $aNew[3] - $aRegions[$iIndex][1]) / $aRegions[$iIndex][3])
        EndIf
    EndIf
    Return $aParams
EndFunc   ;==>_LayoutResize_Fibonacci

; -----------------------------------------------------------------------------
; Master and stack (tall), like dwm "tile" / xmonad "Tall":
;
;   +--------+----+     The master area on the left (master ratio of the
;   |        | 2  |     width) holds the first MasterCount windows on top of
;   |   1    +----+     each other; the other windows are stacked on the
;   |        | 3  |     right with equal heights.
;   +--------+----+
; -----------------------------------------------------------------------------
Func _Layout_MasterStack($aArea, $iCount, $aParams)
    Local $aRects[$iCount][4]
    Local $iMasters = _Layout_Min(_Layout_ClampMasters($aParams[$LAYOUT_P_MASTERS]), $iCount)
    If $iMasters >= $iCount Then
        _Layout_StackVertical($aRects, 0, $iCount, $aArea[0], $aArea[1], $aArea[2], $aArea[3])
        Return $aRects
    EndIf
    Local $iMasterW = _Layout_RatioLength($aArea[2], $aParams[$LAYOUT_P_RATIO])
    _Layout_StackVertical($aRects, 0, $iMasters, $aArea[0], $aArea[1], $iMasterW, $aArea[3])
    _Layout_StackVertical($aRects, $iMasters, $iCount - $iMasters, $aArea[0] + $iMasterW, $aArea[1], $aArea[2] - $iMasterW, $aArea[3])
    Return $aRects
EndFunc   ;==>_Layout_MasterStack

; The border between master and stack moves with the master's right edge or
; a stack window's left edge.
Func _LayoutResize_MasterStack($aArea, $iCount, $aParams, $iIndex, $aOld, $aNew)
    Local $iMasters = _Layout_Min(_Layout_ClampMasters($aParams[$LAYOUT_P_MASTERS]), $iCount)
    If $iMasters >= $iCount Then Return $aParams
    Local $aMoved = _Layout_MovedEdges($aOld, $aNew)
    If $iIndex < $iMasters And $aMoved[2] Then
        $aParams[$LAYOUT_P_RATIO] = _Layout_ClampRatio(($aNew[0] + $aNew[2] - $aArea[0]) / $aArea[2])
    ElseIf $iIndex >= $iMasters And $aMoved[0] Then
        $aParams[$LAYOUT_P_RATIO] = _Layout_ClampRatio(($aNew[0] - $aArea[0]) / $aArea[2])
    EndIf
    Return $aParams
EndFunc   ;==>_LayoutResize_MasterStack

; -----------------------------------------------------------------------------
; Wide, like xmonad "Mirror Tall": master area on top (master ratio of the
; height, masters side by side), the other windows side by side below.
; -----------------------------------------------------------------------------
Func _Layout_Wide($aArea, $iCount, $aParams)
    Local $aRects[$iCount][4]
    Local $iMasters = _Layout_Min(_Layout_ClampMasters($aParams[$LAYOUT_P_MASTERS]), $iCount)
    If $iMasters >= $iCount Then
        _Layout_StackHorizontal($aRects, 0, $iCount, $aArea[0], $aArea[1], $aArea[2], $aArea[3])
        Return $aRects
    EndIf
    Local $iMasterH = _Layout_RatioLength($aArea[3], $aParams[$LAYOUT_P_RATIO])
    _Layout_StackHorizontal($aRects, 0, $iMasters, $aArea[0], $aArea[1], $aArea[2], $iMasterH)
    _Layout_StackHorizontal($aRects, $iMasters, $iCount - $iMasters, $aArea[0], $aArea[1] + $iMasterH, $aArea[2], $aArea[3] - $iMasterH)
    Return $aRects
EndFunc   ;==>_Layout_Wide

Func _LayoutResize_Wide($aArea, $iCount, $aParams, $iIndex, $aOld, $aNew)
    Local $iMasters = _Layout_Min(_Layout_ClampMasters($aParams[$LAYOUT_P_MASTERS]), $iCount)
    If $iMasters >= $iCount Then Return $aParams
    Local $aMoved = _Layout_MovedEdges($aOld, $aNew)
    If $iIndex < $iMasters And $aMoved[3] Then
        $aParams[$LAYOUT_P_RATIO] = _Layout_ClampRatio(($aNew[1] + $aNew[3] - $aArea[1]) / $aArea[3])
    ElseIf $iIndex >= $iMasters And $aMoved[1] Then
        $aParams[$LAYOUT_P_RATIO] = _Layout_ClampRatio(($aNew[1] - $aArea[1]) / $aArea[3])
    EndIf
    Return $aParams
EndFunc   ;==>_LayoutResize_Wide

; -----------------------------------------------------------------------------
; Centered master, like dwm "centeredmaster" (good for wide screens):
;
;   +----+--------+----+    The master area in the middle (master ratio of the
;   | 4  |        | 2  |    width); the other windows alternate between a
;   +----+   1    +----+    column on the right (first) and on the left.
;   | 5  |        | 3  |    With only one other window, the master is on the
;   +----+--------+----+    left and that window on the right.
; -----------------------------------------------------------------------------
Func _Layout_CenteredMaster($aArea, $iCount, $aParams)
    Local $iMasters = _Layout_Min(_Layout_ClampMasters($aParams[$LAYOUT_P_MASTERS]), $iCount)
    Local $iStack = $iCount - $iMasters
    If $iStack <= 1 Then Return _Layout_MasterStack($aArea, $iCount, $aParams)

    Local $aRects[$iCount][4]
    Local $iCenterW = _Layout_RatioLength($aArea[2], $aParams[$LAYOUT_P_RATIO])
    Local $iLeftW = Int(($aArea[2] - $iCenterW) / 2)
    Local $iRightW = $aArea[2] - $iCenterW - $iLeftW
    Local $iRightCount = Ceiling($iStack / 2)
    _Layout_StackVertical($aRects, 0, $iMasters, $aArea[0] + $iLeftW, $aArea[1], $iCenterW, $aArea[3])
    _Layout_StackVertical($aRects, $iMasters, $iRightCount, $aArea[0] + $iLeftW + $iCenterW, $aArea[1], $iRightW, $aArea[3])
    _Layout_StackVertical($aRects, $iMasters + $iRightCount, $iStack - $iRightCount, $aArea[0], $aArea[1], $iLeftW, $aArea[3])
    Return $aRects
EndFunc   ;==>_Layout_CenteredMaster

; Any border of the centre column changes its width symmetrically.
Func _LayoutResize_CenteredMaster($aArea, $iCount, $aParams, $iIndex, $aOld, $aNew)
    Local $iMasters = _Layout_Min(_Layout_ClampMasters($aParams[$LAYOUT_P_MASTERS]), $iCount)
    Local $iStack = $iCount - $iMasters
    If $iStack <= 1 Then Return _LayoutResize_MasterStack($aArea, $iCount, $aParams, $iIndex, $aOld, $aNew)

    Local $aMoved = _Layout_MovedEdges($aOld, $aNew)
    Local $fCenterX = $aArea[0] + $aArea[2] / 2
    Local $iRightCount = Ceiling($iStack / 2)
    ; Coordinates can be negative (monitor left of or above the primary one),
    ; so a flag marks whether an edge was found.
    Local $iEdge = 0, $bEdge = False
    If $iIndex < $iMasters Then
        If $aMoved[0] Then
            $iEdge = $aNew[0]
            $bEdge = True
        EndIf
        If $aMoved[2] Then
            $iEdge = $aNew[0] + $aNew[2]
            $bEdge = True
        EndIf
    ElseIf $iIndex < $iMasters + $iRightCount Then
        If $aMoved[0] Then                              ; right column: its left edge
            $iEdge = $aNew[0]
            $bEdge = True
        EndIf
    Else
        If $aMoved[2] Then                              ; left column: its right edge
            $iEdge = $aNew[0] + $aNew[2]
            $bEdge = True
        EndIf
    EndIf
    If $bEdge Then $aParams[$LAYOUT_P_RATIO] = _Layout_ClampRatio(2 * Abs($iEdge - $fCenterX) / $aArea[2])
    Return $aParams
EndFunc   ;==>_LayoutResize_CenteredMaster

; Columns: all windows side by side with equal widths.
Func _Layout_Columns($aArea, $iCount, $aParams)
    #forceref $aParams
    Local $aRects[$iCount][4]
    _Layout_StackHorizontal($aRects, 0, $iCount, $aArea[0], $aArea[1], $aArea[2], $aArea[3])
    Return $aRects
EndFunc   ;==>_Layout_Columns

; Rows: all windows on top of each other with equal heights.
Func _Layout_Rows($aArea, $iCount, $aParams)
    #forceref $aParams
    Local $aRects[$iCount][4]
    _Layout_StackVertical($aRects, 0, $iCount, $aArea[0], $aArea[1], $aArea[2], $aArea[3])
    Return $aRects
EndFunc   ;==>_Layout_Rows

; -----------------------------------------------------------------------------
; Grid: ceil(sqrt(n)) columns, filled row by row; the windows of an incomplete
; last row share its full width, so there is never an empty cell.
; -----------------------------------------------------------------------------
Func _Layout_Grid($aArea, $iCount, $aParams)
    #forceref $aParams
    Local $aRects[$iCount][4]
    Local $iCols = Ceiling(Sqrt($iCount))
    Local $iRows = Ceiling($iCount / $iCols)
    Local $iTop, $iBottom, $iInRow
    For $r = 0 To $iRows - 1
        $iTop = $aArea[1] + Int($aArea[3] * $r / $iRows)
        $iBottom = $aArea[1] + Int($aArea[3] * ($r + 1) / $iRows)
        $iInRow = _Layout_Min($iCols, $iCount - $r * $iCols)
        _Layout_StackHorizontal($aRects, $r * $iCols, $iInRow, $aArea[0], $iTop, $aArea[2], $iBottom - $iTop)
    Next
    Return $aRects
EndFunc   ;==>_Layout_Grid

; Monocle: every window covers the whole area (the active one is in front).
Func _Layout_Monocle($aArea, $iCount, $aParams)
    #forceref $aParams
    Local $aRects[$iCount][4]
    For $i = 0 To $iCount - 1
        _Layout_SetRect($aRects, $i, $aArea[0], $aArea[1], $aArea[2], $aArea[3])
    Next
    Return $aRects
EndFunc   ;==>_Layout_Monocle
