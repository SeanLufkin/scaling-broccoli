#include-once
; =============================================================================
; LayoutManual.au3
; Manual layout "manual" (issue #7), modelled on bspwm: the arrangement is a
; binary tree. Leaves are windows, inner nodes are splits with a direction
; (side by side / on top of each other) and a ratio. The user chooses which
; window is split and in which direction ("preselection", see Core.au3).
;
; Everything here is PURE (layout calculation layer): the tree is a plain
; array, all operations take it ByRef or return a new one, and windows are
; only known by their key (_Model_Key).
;
; Tree array [n][$TREE_COLS]:
;   row 0           header: [0][0] = index of the root node, -1 = empty tree
;   rows 1 .. n-1   nodes:
;     [$TREE_KIND]    $TREE_LEAF, $TREE_SPLIT or "" (free row)
;     [$TREE_PARENT]  parent node, -1 for the root
;     [$TREE_FIRST]   split: first child (left / top)
;     [$TREE_SECOND]  split: second child (right / bottom)
;     [$TREE_VALUE]   leaf: window key; split: $TREE_SIDE_BY_SIDE or $TREE_STACKED
;     [$TREE_RATIO]   split: share of the first child (0.1 .. 0.9)
; Removing nodes frees their rows but never moves other rows, so a copy of a
; tree with some leaves removed ("pruned", see _Tree_Prune) has the same node
; indexes as the original. Core uses this to show only the windows that are
; present (not minimized, hidden or on another desktop) and to copy changed
; split ratios back into the full tree.
;
; Sides: "right", "left", "down", "up" - where a new window goes relative to
; the window it splits.
; =============================================================================

Global Const $TREE_KIND = 0
Global Const $TREE_PARENT = 1
Global Const $TREE_FIRST = 2
Global Const $TREE_SECOND = 3
Global Const $TREE_VALUE = 4
Global Const $TREE_RATIO = 5
Global Const $TREE_COLS = 6
Global Const $TREE_LEAF = "leaf"
Global Const $TREE_SPLIT = "split"
Global Const $TREE_SIDE_BY_SIDE = "h" ; children left and right
Global Const $TREE_STACKED = "v"      ; children top and bottom

; =============================================================================
; Layout functions (registered as "manual" in _Layout_RegisterBuiltins)
; =============================================================================

; -----------------------------------------------------------------------------
; Rectangles of the tree's leaves, in tree order (left/top first). Core passes
; a tree whose leaves are exactly the $iCount windows to place; if the counts
; do not match, the fibonacci layout is used so the result is always valid.
; -----------------------------------------------------------------------------
Func _Layout_Manual($aArea, $iCount, $aParams)
    If UBound($aParams) <= $LAYOUT_P_TREE Then Return _Layout_Fibonacci($aArea, $iCount, $aParams)
    Local $aTree = $aParams[$LAYOUT_P_TREE]
    Local $aLeaves = _Tree_LeafNodes($aTree), $iLeaves = @extended
    If $iLeaves <> $iCount Then Return _Layout_Fibonacci($aArea, $iCount, $aParams)
    Local $aRegions = _Tree_Regions($aTree, $aArea)
    Local $aRects[$iCount][4]
    For $i = 0 To $iCount - 1
        For $j = 0 To 3
            $aRects[$i][$j] = $aRegions[$aLeaves[$i]][$j]
        Next
    Next
    Return $aRects
EndFunc   ;==>_Layout_Manual

; -----------------------------------------------------------------------------
; Window $iIndex was resized with the mouse: every moved edge changes the
; nearest split above the window that has this edge as its border.
; -----------------------------------------------------------------------------
Func _LayoutResize_Manual($aArea, $iCount, $aParams, $iIndex, $aOld, $aNew)
    If UBound($aParams) <= $LAYOUT_P_TREE Then Return $aParams
    Local $aTree = $aParams[$LAYOUT_P_TREE]
    Local $aLeaves = _Tree_LeafNodes($aTree), $iLeaves = @extended
    If $iLeaves <> $iCount Or $iIndex < 0 Or $iIndex >= $iLeaves Then Return $aParams
    Local $aRegions = _Tree_Regions($aTree, $aArea)
    Local $aMoved = _Layout_MovedEdges($aOld, $aNew)
    Local $iLeaf = $aLeaves[$iIndex], $iSplit
    If $aMoved[2] Then ; right edge: a side-by-side split where the window is on the left
        $iSplit = __Tree_FindAncestorSplit($aTree, $iLeaf, $TREE_SIDE_BY_SIDE, True)
        If $iSplit >= 0 Then $aTree[$iSplit][$TREE_RATIO] = _Layout_ClampRatio(($aNew[0] + $aNew[2] - $aRegions[$iSplit][0]) / $aRegions[$iSplit][2])
    EndIf
    If $aMoved[0] Then ; left edge
        $iSplit = __Tree_FindAncestorSplit($aTree, $iLeaf, $TREE_SIDE_BY_SIDE, False)
        If $iSplit >= 0 Then $aTree[$iSplit][$TREE_RATIO] = _Layout_ClampRatio(($aNew[0] - $aRegions[$iSplit][0]) / $aRegions[$iSplit][2])
    EndIf
    If $aMoved[3] Then ; bottom edge
        $iSplit = __Tree_FindAncestorSplit($aTree, $iLeaf, $TREE_STACKED, True)
        If $iSplit >= 0 Then $aTree[$iSplit][$TREE_RATIO] = _Layout_ClampRatio(($aNew[1] + $aNew[3] - $aRegions[$iSplit][1]) / $aRegions[$iSplit][3])
    EndIf
    If $aMoved[1] Then ; top edge
        $iSplit = __Tree_FindAncestorSplit($aTree, $iLeaf, $TREE_STACKED, False)
        If $iSplit >= 0 Then $aTree[$iSplit][$TREE_RATIO] = _Layout_ClampRatio(($aNew[1] - $aRegions[$iSplit][1]) / $aRegions[$iSplit][3])
    EndIf
    $aParams[$LAYOUT_P_TREE] = $aTree
    Return $aParams
EndFunc   ;==>_LayoutResize_Manual

; =============================================================================
; Tree queries
; =============================================================================

Func _Tree_New()
    Local $aTree[1][$TREE_COLS]
    $aTree[0][0] = -1
    Return $aTree
EndFunc   ;==>_Tree_New

; Node index of the leaf of a window key, or -1.
Func _Tree_FindLeaf($aTree, $sKey)
    If $sKey = "" Then Return -1
    For $i = 1 To UBound($aTree) - 1
        If $aTree[$i][$TREE_KIND] = $TREE_LEAF And $aTree[$i][$TREE_VALUE] = $sKey Then Return $i
    Next
    Return -1
EndFunc   ;==>_Tree_FindLeaf

; Node indexes of all leaves in tree order (first child before second).
; @extended = number of leaves.
Func _Tree_LeafNodes($aTree)
    Local $iRows = UBound($aTree)
    Local $aLeaves[$iRows], $iCount = 0
    Local $aStack[$iRows + 1], $iTop = 0, $iNode
    If $aTree[0][0] >= 0 Then
        $aStack[0] = $aTree[0][0]
        $iTop = 1
    EndIf
    While $iTop > 0
        $iTop -= 1
        $iNode = $aStack[$iTop]
        If $aTree[$iNode][$TREE_KIND] = $TREE_LEAF Then
            $aLeaves[$iCount] = $iNode
            $iCount += 1
        Else
            ; The second child is pushed first, so the first one comes out first.
            $aStack[$iTop] = $aTree[$iNode][$TREE_SECOND]
            $aStack[$iTop + 1] = $aTree[$iNode][$TREE_FIRST]
            $iTop += 2
        EndIf
    WEnd
    Return SetExtended($iCount, $aLeaves)
EndFunc   ;==>_Tree_LeafNodes

; Window keys of all leaves in tree order. @extended = number of leaves.
Func _Tree_Leaves($aTree)
    Local $aNodes = _Tree_LeafNodes($aTree), $iCount = @extended
    Local $aKeys[_Tree_Max(1, $iCount)]
    For $i = 0 To $iCount - 1
        $aKeys[$i] = $aTree[$aNodes[$i]][$TREE_VALUE]
    Next
    Return SetExtended($iCount, $aKeys)
EndFunc   ;==>_Tree_Leaves

; -----------------------------------------------------------------------------
; Region [x, y, w, h] of every node for the given area, indexed like the
; tree ([n][4]; rows of free nodes stay empty).
; -----------------------------------------------------------------------------
Func _Tree_Regions($aTree, $aArea)
    Local $aRegions[UBound($aTree)][4]
    If $aTree[0][0] >= 0 Then __Tree_FillRegions($aRegions, $aTree, $aTree[0][0], $aArea[0], $aArea[1], $aArea[2], $aArea[3])
    Return $aRegions
EndFunc   ;==>_Tree_Regions

Func __Tree_FillRegions(ByRef $aRegions, ByRef $aTree, $iNode, $iX, $iY, $iW, $iH)
    $aRegions[$iNode][0] = $iX
    $aRegions[$iNode][1] = $iY
    $aRegions[$iNode][2] = $iW
    $aRegions[$iNode][3] = $iH
    If $aTree[$iNode][$TREE_KIND] <> $TREE_SPLIT Then Return
    Local $iPart
    If $aTree[$iNode][$TREE_VALUE] = $TREE_SIDE_BY_SIDE Then
        $iPart = _Layout_RatioLength($iW, $aTree[$iNode][$TREE_RATIO])
        __Tree_FillRegions($aRegions, $aTree, $aTree[$iNode][$TREE_FIRST], $iX, $iY, $iPart, $iH)
        __Tree_FillRegions($aRegions, $aTree, $aTree[$iNode][$TREE_SECOND], $iX + $iPart, $iY, $iW - $iPart, $iH)
    Else
        $iPart = _Layout_RatioLength($iH, $aTree[$iNode][$TREE_RATIO])
        __Tree_FillRegions($aRegions, $aTree, $aTree[$iNode][$TREE_FIRST], $iX, $iY, $iW, $iPart)
        __Tree_FillRegions($aRegions, $aTree, $aTree[$iNode][$TREE_SECOND], $iX, $iY + $iPart, $iW, $iH - $iPart)
    EndIf
EndFunc   ;==>__Tree_FillRegions

; Region of a window's leaf for the given area, or the whole area if the
; window is not in the tree.
Func _Tree_LeafRegion($aTree, $sKey, $aArea)
    Local $iLeaf = _Tree_FindLeaf($aTree, $sKey)
    If $iLeaf < 0 Then Return $aArea
    Local $aRegions = _Tree_Regions($aTree, $aArea)
    Local $aRect[4] = [$aRegions[$iLeaf][0], $aRegions[$iLeaf][1], $aRegions[$iLeaf][2], $aRegions[$iLeaf][3]]
    Return $aRect
EndFunc   ;==>_Tree_LeafRegion

; bspwm's "longest side" scheme: a window wider than high (or square) is
; split side by side (new window right), a higher one on top of each other
; (new window below).
Func _Tree_SideForRect($aRect)
    Return ($aRect[2] >= $aRect[3] ? "right" : "down")
EndFunc   ;==>_Tree_SideForRect

; -----------------------------------------------------------------------------
; Fills in the defaults for inserting a window into $aTree: no $sTarget = the
; last leaf (if the tree is not empty), no $sSide = the longer side of the
; target as it is shown now ($aShown: keys of the $iShown shown windows,
; $aArea: work area). Used by the layout pass and by the drop preview, so
; both place a new window the same way.
; -----------------------------------------------------------------------------
Func _Tree_ResolveInsert($aTree, $aShown, $iShown, $aArea, ByRef $sTarget, ByRef $sSide)
    If $sTarget = "" And $aTree[0][0] >= 0 Then
        Local $aLeaves = _Tree_Leaves($aTree), $iLeaves = @extended
        $sTarget = $aLeaves[$iLeaves - 1]
    EndIf
    ; bspwm's scheme: split the target along its longer side.
    If $sSide = "" Then $sSide = _Tree_SideForRect(_Tree_LeafRegion(_Tree_Prune($aTree, $aShown, $iShown), $sTarget, $aArea))
EndFunc   ;==>_Tree_ResolveInsert

; Text for the log, e.g. h(0.5: 0x..A, v(0.5: 0x..B, 0x..C)).
Func _Tree_Describe($aTree)
    If $aTree[0][0] < 0 Then Return "(empty)"
    Return __Tree_DescribeNode($aTree, $aTree[0][0])
EndFunc   ;==>_Tree_Describe

Func __Tree_DescribeNode(ByRef $aTree, $iNode)
    If $aTree[$iNode][$TREE_KIND] = $TREE_LEAF Then Return $aTree[$iNode][$TREE_VALUE]
    Return $aTree[$iNode][$TREE_VALUE] & "(" & Round($aTree[$iNode][$TREE_RATIO], 2) & ": " & _
            __Tree_DescribeNode($aTree, $aTree[$iNode][$TREE_FIRST]) & ", " & __Tree_DescribeNode($aTree, $aTree[$iNode][$TREE_SECOND]) & ")"
EndFunc   ;==>__Tree_DescribeNode

; =============================================================================
; Tree changes
; =============================================================================

; -----------------------------------------------------------------------------
; Inserts a window: the leaf of $sTarget is split and the new window goes to
; $sSide of it ("right", "left", "down", "up"). An unknown target means the
; last leaf; into an empty tree the window becomes the root. $fRatio is the
; share of the first child (left / top). Returns False if the window is
; already in the tree.
; -----------------------------------------------------------------------------
Func _Tree_Insert(ByRef $aTree, $sKey, $sTarget, $sSide, $fRatio = 0.5)
    If _Tree_FindLeaf($aTree, $sKey) >= 0 Then Return False
    If $aTree[0][0] < 0 Then
        $aTree[0][0] = __Tree_NewNode($aTree, $TREE_LEAF, -1, $sKey, 0)
        Return True
    EndIf
    Local $iTarget = _Tree_FindLeaf($aTree, $sTarget)
    If $iTarget < 0 Then
        Local $aLeaves = _Tree_LeafNodes($aTree), $iLeaves = @extended
        $iTarget = $aLeaves[$iLeaves - 1]
    EndIf
    Local $sDir = (($sSide = "left" Or $sSide = "right") ? $TREE_SIDE_BY_SIDE : $TREE_STACKED)
    Local $iParent = $aTree[$iTarget][$TREE_PARENT]
    Local $iSplit = __Tree_NewNode($aTree, $TREE_SPLIT, $iParent, $sDir, _Layout_ClampRatio($fRatio))
    Local $iNew = __Tree_NewNode($aTree, $TREE_LEAF, $iSplit, $sKey, 0)
    If $sSide = "left" Or $sSide = "up" Then
        $aTree[$iSplit][$TREE_FIRST] = $iNew
        $aTree[$iSplit][$TREE_SECOND] = $iTarget
    Else
        $aTree[$iSplit][$TREE_FIRST] = $iTarget
        $aTree[$iSplit][$TREE_SECOND] = $iNew
    EndIf
    $aTree[$iTarget][$TREE_PARENT] = $iSplit
    __Tree_ReplaceChild($aTree, $iParent, $iTarget, $iSplit)
    Return True
EndFunc   ;==>_Tree_Insert

; Removes a window; its sibling takes over the parent's area. Returns False
; if the window is not in the tree.
Func _Tree_Remove(ByRef $aTree, $sKey)
    Local $iLeaf = _Tree_FindLeaf($aTree, $sKey)
    If $iLeaf < 0 Then Return False
    Local $iParent = $aTree[$iLeaf][$TREE_PARENT]
    If $iParent < 0 Then
        $aTree[0][0] = -1
    Else
        Local $iSibling = $aTree[$iParent][$TREE_FIRST]
        If $iSibling = $iLeaf Then $iSibling = $aTree[$iParent][$TREE_SECOND]
        Local $iGrand = $aTree[$iParent][$TREE_PARENT]
        $aTree[$iSibling][$TREE_PARENT] = $iGrand
        __Tree_ReplaceChild($aTree, $iGrand, $iParent, $iSibling)
        __Tree_FreeNode($aTree, $iParent)
    EndIf
    __Tree_FreeNode($aTree, $iLeaf)
    Return True
EndFunc   ;==>_Tree_Remove

; -----------------------------------------------------------------------------
; Copy of the tree that only contains the given keys ($iCount of them); the
; siblings of removed windows take over their areas. Node indexes stay the
; same (see the header).
; -----------------------------------------------------------------------------
Func _Tree_Prune($aTree, $aKeys, $iCount)
    Local $aLeaves = _Tree_Leaves($aTree), $iLeaves = @extended, $bKeep
    For $i = 0 To $iLeaves - 1
        $bKeep = False
        For $j = 0 To $iCount - 1
            If $aKeys[$j] = $aLeaves[$i] Then
                $bKeep = True
                ExitLoop
            EndIf
        Next
        If Not $bKeep Then _Tree_Remove($aTree, $aLeaves[$i])
    Next
    Return $aTree
EndFunc   ;==>_Tree_Prune

; Copies direction and ratio of every split of $aFrom (e.g. a pruned copy
; that was adjusted) into the same nodes of $aTree.
Func _Tree_CopySplits(ByRef $aTree, $aFrom)
    Local $iRows = _Tree_Min(UBound($aTree), UBound($aFrom))
    For $i = 1 To $iRows - 1
        If $aFrom[$i][$TREE_KIND] = $TREE_SPLIT And $aTree[$i][$TREE_KIND] = $TREE_SPLIT Then
            $aTree[$i][$TREE_VALUE] = $aFrom[$i][$TREE_VALUE]
            $aTree[$i][$TREE_RATIO] = $aFrom[$i][$TREE_RATIO]
        EndIf
    Next
EndFunc   ;==>_Tree_CopySplits

; Swaps the places of two windows (either may be missing: then the other one
; simply gets the new key, e.g. when windows of two monitors swap).
; Returns True if the tree changed.
Func _Tree_SwapKeys(ByRef $aTree, $sKeyA, $sKeyB)
    Local $iA = _Tree_FindLeaf($aTree, $sKeyA), $iB = _Tree_FindLeaf($aTree, $sKeyB)
    If $iA >= 0 Then $aTree[$iA][$TREE_VALUE] = $sKeyB
    If $iB >= 0 Then $aTree[$iB][$TREE_VALUE] = $sKeyA
    Return $iA >= 0 Or $iB >= 0
EndFunc   ;==>_Tree_SwapKeys

; Switches the split that contains the window between side by side and on top
; of each other. Returns False if the window is not in a split.
Func _Tree_ToggleSplit(ByRef $aTree, $sKey)
    Local $iParent = __Tree_ParentOf($aTree, $sKey)
    If $iParent < 0 Then Return False
    $aTree[$iParent][$TREE_VALUE] = ($aTree[$iParent][$TREE_VALUE] = $TREE_SIDE_BY_SIDE ? $TREE_STACKED : $TREE_SIDE_BY_SIDE)
    Return True
EndFunc   ;==>_Tree_ToggleSplit

; Makes the window's share of the split that contains it larger ($fDelta > 0)
; or smaller. Returns False if the window is not in a split.
Func _Tree_AdjustRatio(ByRef $aTree, $sKey, $fDelta)
    Local $iParent = __Tree_ParentOf($aTree, $sKey)
    If $iParent < 0 Then Return False
    If $aTree[$iParent][$TREE_FIRST] <> _Tree_FindLeaf($aTree, $sKey) Then $fDelta = -$fDelta
    $aTree[$iParent][$TREE_RATIO] = _Layout_ClampRatio(Round($aTree[$iParent][$TREE_RATIO] + $fDelta, 3))
    Return True
EndFunc   ;==>_Tree_AdjustRatio

; Direction ($TREE_SIDE_BY_SIDE / $TREE_STACKED) of the split that contains the
; window, or "" if it is not in a split. Pure function.
Func _Tree_SplitDirection($aTree, $sKey)
    Local $iParent = __Tree_ParentOf($aTree, $sKey)
    If $iParent < 0 Then Return ""
    Return $aTree[$iParent][$TREE_VALUE]
EndFunc   ;==>_Tree_SplitDirection

; Share (0..1) of the window in the split that contains it, or -1 if it is
; not in a split. Pure function.
Func _Tree_Share($aTree, $sKey)
    Local $iParent = __Tree_ParentOf($aTree, $sKey)
    If $iParent < 0 Then Return -1
    If $aTree[$iParent][$TREE_FIRST] = _Tree_FindLeaf($aTree, $sKey) Then Return $aTree[$iParent][$TREE_RATIO]
    Return Round(1 - $aTree[$iParent][$TREE_RATIO], 3)
EndFunc   ;==>_Tree_Share

; Sets every split back to 0.5.
Func _Tree_ResetRatios(ByRef $aTree)
    For $i = 1 To UBound($aTree) - 1
        If $aTree[$i][$TREE_KIND] = $TREE_SPLIT Then $aTree[$i][$TREE_RATIO] = 0.5
    Next
EndFunc   ;==>_Tree_ResetRatios

; =============================================================================
; Internal helpers
; =============================================================================

Func __Tree_NewNode(ByRef $aTree, $sKind, $iParent, $vValue, $fRatio)
    Local $iNode = -1
    For $i = 1 To UBound($aTree) - 1
        If $aTree[$i][$TREE_KIND] = "" Then
            $iNode = $i
            ExitLoop
        EndIf
    Next
    If $iNode < 0 Then
        $iNode = UBound($aTree)
        ReDim $aTree[$iNode + 1][$TREE_COLS]
    EndIf
    $aTree[$iNode][$TREE_KIND] = $sKind
    $aTree[$iNode][$TREE_PARENT] = $iParent
    $aTree[$iNode][$TREE_FIRST] = -1
    $aTree[$iNode][$TREE_SECOND] = -1
    $aTree[$iNode][$TREE_VALUE] = $vValue
    $aTree[$iNode][$TREE_RATIO] = $fRatio
    Return $iNode
EndFunc   ;==>__Tree_NewNode

Func __Tree_FreeNode(ByRef $aTree, $iNode)
    For $j = 0 To $TREE_COLS - 1
        $aTree[$iNode][$j] = ""
    Next
EndFunc   ;==>__Tree_FreeNode

; Replaces child $iOld of $iParent by $iNew (-1 = the root).
Func __Tree_ReplaceChild(ByRef $aTree, $iParent, $iOld, $iNew)
    If $iParent < 0 Then
        $aTree[0][0] = $iNew
    ElseIf $aTree[$iParent][$TREE_FIRST] = $iOld Then
        $aTree[$iParent][$TREE_FIRST] = $iNew
    Else
        $aTree[$iParent][$TREE_SECOND] = $iNew
    EndIf
EndFunc   ;==>__Tree_ReplaceChild

; Split that directly contains the window's leaf, or -1.
Func __Tree_ParentOf($aTree, $sKey)
    Local $iLeaf = _Tree_FindLeaf($aTree, $sKey)
    If $iLeaf < 0 Then Return -1
    Return $aTree[$iLeaf][$TREE_PARENT]
EndFunc   ;==>__Tree_ParentOf

; Nearest split above $iNode in direction $sDir whose first child
; ($bFirst = True) or second child contains $iNode, or -1.
Func __Tree_FindAncestorSplit($aTree, $iNode, $sDir, $bFirst)
    Local $iChild = $iNode, $iParent = $aTree[$iNode][$TREE_PARENT], $bIsFirst
    While $iParent >= 0
        $bIsFirst = ($aTree[$iParent][$TREE_FIRST] = $iChild)
        If $aTree[$iParent][$TREE_VALUE] = $sDir And $bIsFirst = $bFirst Then Return $iParent
        $iChild = $iParent
        $iParent = $aTree[$iParent][$TREE_PARENT]
    WEnd
    Return -1
EndFunc   ;==>__Tree_FindAncestorSplit

Func _Tree_Max($iA, $iB)
    Return ($iA > $iB ? $iA : $iB)
EndFunc   ;==>_Tree_Max

Func _Tree_Min($iA, $iB)
    Return ($iA < $iB ? $iA : $iB)
EndFunc   ;==>_Tree_Min
