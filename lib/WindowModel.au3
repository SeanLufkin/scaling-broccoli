#include-once
; =============================================================================
; WindowModel.au3
; Pure data layer: what TilingWM knows about each managed window, plus the
; order in which tiled windows receive layout rectangles.
;
;   $g_oWindows  Scripting.Dictionary, key = window handle as string
;                ("0x..."), value = record (another Scripting.Dictionary).
;   $g_aOrder    Order of the tiled windows. Index 0 receives the first layout
;                rectangle, index 1 the second, and so on.
;
; Status (tiled/floating) lives in the record, position in the layout lives in
; the order array. The two are kept consistent by _Model_SetState().
;
; Record fields:
;   Identity : Key, Process, Class, Title (title only for display/debugging)
;   Status   : State ("tiled"/"floating"/"scratchpad"),
;              StateSource ("auto"/"manual"/"rule"/"error")
;   Geometry : OrigX, OrigY, OrigW, OrigH, HasOrig, WasMaximized
;              (normal/restored rectangle from GetWindowPlacement before tiling,
;              plus the maximized state; used to restore floating windows)
;   Mapping  : Monitor (device name of the monitor the window is tiled on,
;              e.g. "\\.\DISPLAY1"; "" until it is tiled), PlacedOn (monitor
;              of the last tile it was moved to)
;   Runtime  : Dragging, DragStartW, DragStartH,
;              Maximized (last known maximized state; a tiled window that the
;              user maximizes stays maximized and gets no tile meanwhile),
;              Fullscreen (last known fullscreen state, e.g. F11; handled like
;              Maximized)
;   Scratchpad (issue #24, only for State "scratchpad"): ScratchSeq (number in
;              the order the windows were moved to the scratchpad),
;              HasScratchRect, ScratchX/Y/W/H and ScratchMonitor (visible
;              frame when it was hidden the last time), ScratchMargins
;              (invisible border widths, read while the window was visible)
;
; This file contains no Win32 calls except reading the current placement in
; _Model_SaveGeometry() and IsWindow in _Model_PruneDead().
; =============================================================================

Global Const $STATE_TILED = "tiled"
Global Const $STATE_FLOATING = "floating"
Global Const $STATE_SCRATCHPAD = "scratchpad" ; hidden helper window, shown on demand (issue #24)

Global Const $SOURCE_AUTO = "auto"       ; tiled automatically
Global Const $SOURCE_MANUAL = "manual"   ; toggled by the user (hotkey)
Global Const $SOURCE_RULE = "rule"       ; set by a rule from the INI file
Global Const $SOURCE_ERROR = "error"     ; window could not be moved

Global $g_oWindows = 0
Global $g_aOrder[16]
Global $g_iOrderCount = 0

; -----------------------------------------------------------------------------
; Creates the window dictionary. Returns False if COM is unavailable.
; -----------------------------------------------------------------------------
Func _Model_Init()
    $g_oWindows = ObjCreate("Scripting.Dictionary")
    If Not IsObj($g_oWindows) Then Return SetError(1, 0, False)
    $g_oWindows.CompareMode = 1 ; text compare (case-insensitive hex keys)
    $g_iOrderCount = 0
    Return True
EndFunc   ;==>_Model_Init

; =============================================================================
; Keys
; =============================================================================

; -----------------------------------------------------------------------------
; Dictionary key for a window handle, e.g. "0x00000000000A12F4".
;
; IMPORTANT: never use HWnd() to normalise handles here. AutoIt's HWnd()
; checks that the window exists and returns 0 for a window that is already
; destroyed - every closed window would then get the key of the null handle
; and could no longer be found. String() of an HWND or pointer value does not
; check anything.
; -----------------------------------------------------------------------------
Func _Model_Key($hWnd)
    If IsHWnd($hWnd) Or IsPtr($hWnd) Then Return String($hWnd)
    Return String(Ptr(Number($hWnd)))
EndFunc   ;==>_Model_Key

; -----------------------------------------------------------------------------
; Converts a dictionary key back into a window handle: an HWND while the
; window exists, otherwise the raw pointer value (so that a closed window can
; still be removed by its key, see _Model_Key).
; -----------------------------------------------------------------------------
Func _Model_KeyToHwnd($sKey)
    Local $pHandle = Ptr(Dec(StringTrimLeft($sKey, 2), 2))
    Local $hWnd = HWnd($pHandle)
    If @error Or Not IsHWnd($hWnd) Then Return $pHandle
    Return $hWnd
EndFunc   ;==>_Model_KeyToHwnd

; Returns all keys of the dictionary as an array (may be empty).
Func _Model_Keys()
    Return $g_oWindows.Keys()
EndFunc   ;==>_Model_Keys

; =============================================================================
; Records
; =============================================================================

Func _Model_Has($hWnd)
    Return $g_oWindows.Exists(_Model_Key($hWnd))
EndFunc   ;==>_Model_Has

Func _Model_Count()
    Return $g_oWindows.Count
EndFunc   ;==>_Model_Count

; Creates a new record with default values. Returns the record object.
Func _Model_Add($hWnd, $sProcess, $sClass, $sTitle)
    Local $sKey = _Model_Key($hWnd)
    If $g_oWindows.Exists($sKey) Then Return $g_oWindows.Item($sKey)

    Local $oRec = ObjCreate("Scripting.Dictionary")
    $oRec.CompareMode = 1
    ; Identity
    $oRec.Item("Key") = $sKey
    $oRec.Item("Process") = $sProcess
    $oRec.Item("Class") = $sClass
    $oRec.Item("Title") = $sTitle
    ; Status (not in the order array yet; use _Model_SetState)
    $oRec.Item("State") = $STATE_FLOATING
    $oRec.Item("StateSource") = $SOURCE_AUTO
    ; Geometry before tiling
    $oRec.Item("OrigX") = 0
    $oRec.Item("OrigY") = 0
    $oRec.Item("OrigW") = 0
    $oRec.Item("OrigH") = 0
    $oRec.Item("HasOrig") = False
    $oRec.Item("WasMaximized") = False
    ; Assignment to a monitor (see Core.au3). Virtual desktops are the ones of
    ; Windows 11: windows on other desktops are cloaked and get no tile.
    $oRec.Item("Monitor") = ""
    $oRec.Item("PlacedOn") = ""
    ; Runtime
    $oRec.Item("Dragging") = False
    $oRec.Item("DragStartW") = 0
    $oRec.Item("DragStartH") = 0
    $oRec.Item("Maximized") = False
    $oRec.Item("Fullscreen") = False
    ; Scratchpad (issue #24)
    $oRec.Item("ScratchSeq") = 0
    $oRec.Item("HasScratchRect") = False
    $oRec.Item("ScratchX") = 0
    $oRec.Item("ScratchY") = 0
    $oRec.Item("ScratchW") = 0
    $oRec.Item("ScratchH") = 0
    $oRec.Item("ScratchMonitor") = ""
    $oRec.Item("ScratchMargins") = 0

    $g_oWindows.Add($sKey, $oRec)
    Return $oRec
EndFunc   ;==>_Model_Add

; Removes a window from the dictionary and from the order array.
Func _Model_Remove($hWnd)
    _Order_Remove($hWnd)
    Local $sKey = _Model_Key($hWnd)
    If $g_oWindows.Exists($sKey) Then $g_oWindows.Remove($sKey)
EndFunc   ;==>_Model_Remove

; Reads a field; returns $vDefault if the window or the field is unknown.
Func _Model_Get($hWnd, $sField, $vDefault = "")
    Local $sKey = _Model_Key($hWnd)
    If Not $g_oWindows.Exists($sKey) Then Return $vDefault
    Local $oRec = $g_oWindows.Item($sKey)
    If Not $oRec.Exists($sField) Then Return $vDefault
    Return $oRec.Item($sField)
EndFunc   ;==>_Model_Get

; Writes a field. Returns False if the window is unknown.
Func _Model_Set($hWnd, $sField, $vValue)
    Local $sKey = _Model_Key($hWnd)
    If Not $g_oWindows.Exists($sKey) Then Return False
    Local $oRec = $g_oWindows.Item($sKey)
    $oRec.Item($sField) = $vValue
    Return True
EndFunc   ;==>_Model_Set

Func _Model_IsTiled($hWnd)
    Return _Model_Get($hWnd, "State") = $STATE_TILED
EndFunc   ;==>_Model_IsTiled

Func _Model_IsFloating($hWnd)
    Return _Model_Get($hWnd, "State") = $STATE_FLOATING
EndFunc   ;==>_Model_IsFloating

Func _Model_IsScratchpad($hWnd)
    Return _Model_Get($hWnd, "State") = $STATE_SCRATCHPAD
EndFunc   ;==>_Model_IsScratchpad

; -----------------------------------------------------------------------------
; Changes the status and keeps the order array consistent:
; tiled windows are appended to the order, floating and scratchpad windows
; are removed.
; -----------------------------------------------------------------------------
Func _Model_SetState($hWnd, $sState, $sSource)
    If Not _Model_Has($hWnd) Then Return False
    _Model_Set($hWnd, "State", $sState)
    _Model_Set($hWnd, "StateSource", $sSource)
    If $sState = $STATE_TILED Then
        _Order_Append($hWnd)
    Else
        _Order_Remove($hWnd)
        _Model_Set($hWnd, "Dragging", False)
    EndIf
    Return True
EndFunc   ;==>_Model_SetState

; -----------------------------------------------------------------------------
; Remembers the normal (restored) rectangle and the maximized state of a window
; so it can be restored when it becomes floating again. GetWindowPlacement is
; used instead of GetWindowRect so that a window that is maximized right now
; keeps its real normal size, not the maximized bounds.
; -----------------------------------------------------------------------------
Func _Model_SaveGeometry($hWnd)
    Local $aRect = _W32_GetNormalPosition($hWnd)
    If @error Then Return False
    _Model_Set($hWnd, "OrigX", $aRect[0])
    _Model_Set($hWnd, "OrigY", $aRect[1])
    _Model_Set($hWnd, "OrigW", $aRect[2])
    _Model_Set($hWnd, "OrigH", $aRect[3])
    _Model_Set($hWnd, "HasOrig", True)
    _Model_Set($hWnd, "WasMaximized", _W32_IsZoomed($hWnd))
    Return True
EndFunc   ;==>_Model_SaveGeometry

; -----------------------------------------------------------------------------
; Removes all records whose window no longer exists. Returns the number removed.
; -----------------------------------------------------------------------------
Func _Model_PruneDead()
    Local $aKeys = _Model_Keys(), $iRemoved = 0, $hWnd
    For $sKey In $aKeys
        $hWnd = _Model_KeyToHwnd($sKey)
        If Not _W32_IsWindow($hWnd) Then
            _Model_Remove($hWnd)
            $iRemoved += 1
        EndIf
    Next
    Return $iRemoved
EndFunc   ;==>_Model_PruneDead

; =============================================================================
; Order array (tiled windows only)
; =============================================================================

Func _Order_Count()
    Return $g_iOrderCount
EndFunc   ;==>_Order_Count

Func _Order_Get($iIndex)
    If $iIndex < 0 Or $iIndex >= $g_iOrderCount Then Return 0
    Return $g_aOrder[$iIndex]
EndFunc   ;==>_Order_Get

; Returns the index of a window in the order or -1.
Func _Order_IndexOf($hWnd)
    Local $sKey = _Model_Key($hWnd)
    For $i = 0 To $g_iOrderCount - 1
        If _Model_Key($g_aOrder[$i]) = $sKey Then Return $i
    Next
    Return -1
EndFunc   ;==>_Order_IndexOf

; Appends a window at the end (no duplicates).
Func _Order_Append($hWnd)
    If _Order_IndexOf($hWnd) >= 0 Then Return False
    If $g_iOrderCount >= UBound($g_aOrder) Then ReDim $g_aOrder[UBound($g_aOrder) * 2]
    $g_aOrder[$g_iOrderCount] = $hWnd ; stored as given; HWnd() would turn closed windows into 0
    $g_iOrderCount += 1
    Return True
EndFunc   ;==>_Order_Append

; Inserts a window before index $iIndex (appends for an index past the end).
; A window that is already in the order is not added twice.
Func _Order_Insert($iIndex, $hWnd)
    If _Order_IndexOf($hWnd) >= 0 Then Return False
    If $iIndex < 0 Or $iIndex > $g_iOrderCount Then $iIndex = $g_iOrderCount
    If $g_iOrderCount >= UBound($g_aOrder) Then ReDim $g_aOrder[UBound($g_aOrder) * 2]
    For $i = $g_iOrderCount To $iIndex + 1 Step -1
        $g_aOrder[$i] = $g_aOrder[$i - 1]
    Next
    $g_aOrder[$iIndex] = $hWnd
    $g_iOrderCount += 1
    Return True
EndFunc   ;==>_Order_Insert

; Removes a window and closes the gap.
Func _Order_Remove($hWnd)
    Local $iIndex = _Order_IndexOf($hWnd)
    If $iIndex < 0 Then Return False
    For $i = $iIndex To $g_iOrderCount - 2
        $g_aOrder[$i] = $g_aOrder[$i + 1]
    Next
    $g_iOrderCount -= 1
    $g_aOrder[$g_iOrderCount] = 0
    Return True
EndFunc   ;==>_Order_Remove

; Swaps two entries by index.
Func _Order_Swap($iA, $iB)
    If $iA < 0 Or $iB < 0 Or $iA >= $g_iOrderCount Or $iB >= $g_iOrderCount Then Return False
    Local $hTemp = $g_aOrder[$iA]
    $g_aOrder[$iA] = $g_aOrder[$iB]
    $g_aOrder[$iB] = $hTemp
    Return True
EndFunc   ;==>_Order_Swap
