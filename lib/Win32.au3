#include-once
; =============================================================================
; Win32.au3
; Thin wrappers around the Win32 API functions used by TilingWM.
;
; Every function here is a plain DllCall with error handling and contains no
; TilingWM-specific logic. Rectangles are always returned as 1D arrays in the
; format [x, y, width, height].
; =============================================================================

; --- GetWindowLong indices / GetWindow commands -------------------------------
Global Const $W32_GWL_STYLE = -16
Global Const $W32_GWL_EXSTYLE = -20
Global Const $W32_GW_OWNER = 4

; --- Window styles --------------------------------------------------------------
Global Const $W32_WS_CHILD = 0x40000000
Global Const $W32_WS_POPUP = 0x80000000
Global Const $W32_WS_CAPTION = 0x00C00000
Global Const $W32_WS_THICKFRAME = 0x00040000
Global Const $W32_WS_EX_TOOLWINDOW = 0x00000080
Global Const $W32_WS_EX_NOACTIVATE = 0x08000000

; --- ShowWindow commands --------------------------------------------------------
Global Const $W32_SW_HIDE = 0
Global Const $W32_SW_MAXIMIZE = 3          ; = SW_SHOWMAXIMIZED
Global Const $W32_SW_SHOWNOACTIVATE = 4
Global Const $W32_SW_RESTORE = 9

; --- SetWindowPos flags ---------------------------------------------------------
Global Const $W32_SWP_NOZORDER = 0x0004
Global Const $W32_SWP_NOACTIVATE = 0x0010
Global Const $W32_SWP_SHOWWINDOW = 0x0040
Global Const $W32_SWP_NOOWNERZORDER = 0x0200
Global Const $W32_SWP_ASYNCWINDOWPOS = 0x4000
; Synchronous move (used where the result is needed right away).
Global Const $W32_SWP_MOVE_FLAGS = BitOR($W32_SWP_NOZORDER, $W32_SWP_NOACTIVATE, $W32_SWP_NOOWNERZORDER)
; Asynchronous move: the request is posted to the window's thread, so a busy
; application can never block TilingWM.
Global Const $W32_SWP_MOVE_ASYNC_FLAGS = BitOR($W32_SWP_MOVE_FLAGS, $W32_SWP_ASYNCWINDOWPOS)

; --- DWM window attributes ------------------------------------------------------
Global Const $W32_DWMWA_EXTENDED_FRAME_BOUNDS = 9
Global Const $W32_DWMWA_CLOAKED = 14
Global Const $W32_DWMWA_BORDER_COLOR = 34          ; Windows 11 (build 22000) and later
Global Const $W32_DWMWA_COLOR_DEFAULT = 0xFFFFFFFF ; system default border colour

; --- Misc -----------------------------------------------------------------------
Global Const $W32_SPI_GETWORKAREA = 0x0030
Global Const $W32_MONITOR_DEFAULTTONEAREST = 2
Global Const $W32_MONITORINFOF_PRIMARY = 1
Global Const $W32_PROCESS_QUERY_LIMITED_INFORMATION = 0x1000
Global Const $W32_DPI_AWARENESS_CONTEXT_UNAWARE = -1
Global Const $W32_DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 = -4
Global Const $W32_DPI_AWARENESS_CONTEXT_UNAWARE_GDISCALED = -5
Global Const $W32_tagRECT = "long Left;long Top;long Right;long Bottom"
Global Const $W32_tagPOINT = "long X;long Y"
Global Const $W32_tagWINDOWPLACEMENT = "uint Length;uint Flags;uint ShowCmd;long MinX;long MinY;long MaxX;long MaxY;" & _
        "long Left;long Top;long Right;long Bottom"
Global Const $W32_VK_LBUTTON = 0x01
Global Const $W32_VK_RBUTTON = 0x02
Global Const $W32_SM_SWAPBUTTON = 23
Global Const $W32_TOKEN_QUERY = 0x0008
Global Const $W32_TokenElevation = 20

; =============================================================================
; Internal helpers
; =============================================================================

; Calls a user32 function of the form BOOL Func(HWND) and returns True/False.
Func __W32_UserBool($sFunction, $hWnd)
    Local $aRet = DllCall("user32.dll", "bool", $sFunction, "hwnd", $hWnd)
    If @error Then Return False
    Return $aRet[0] <> 0
EndFunc   ;==>__W32_UserBool

; Converts a RECT structure (left/top/right/bottom) into [x, y, w, h].
Func __W32_RectToXYWH($tRect)
    Local $aRect[4]
    $aRect[0] = DllStructGetData($tRect, "Left")
    $aRect[1] = DllStructGetData($tRect, "Top")
    $aRect[2] = DllStructGetData($tRect, "Right") - $aRect[0]
    $aRect[3] = DllStructGetData($tRect, "Bottom") - $aRect[1]
    Return $aRect
EndFunc   ;==>__W32_RectToXYWH

; =============================================================================
; Window state queries
; =============================================================================

Func _W32_IsWindow($hWnd)
    Return __W32_UserBool("IsWindow", $hWnd)
EndFunc   ;==>_W32_IsWindow

Func _W32_IsWindowVisible($hWnd)
    Return __W32_UserBool("IsWindowVisible", $hWnd)
EndFunc   ;==>_W32_IsWindowVisible

; True if the window is minimized.
Func _W32_IsIconic($hWnd)
    Return __W32_UserBool("IsIconic", $hWnd)
EndFunc   ;==>_W32_IsIconic

; True if the window is maximized.
Func _W32_IsZoomed($hWnd)
    Return __W32_UserBool("IsZoomed", $hWnd)
EndFunc   ;==>_W32_IsZoomed

; True if the window does not respond to messages (moving it would block).
Func _W32_IsHungAppWindow($hWnd)
    Return __W32_UserBool("IsHungAppWindow", $hWnd)
EndFunc   ;==>_W32_IsHungAppWindow

; Returns the 32-bit window style value for GWL_STYLE / GWL_EXSTYLE.
Func _W32_GetWindowLong($hWnd, $iIndex)
    Local $aRet = DllCall("user32.dll", "long", "GetWindowLongW", "hwnd", $hWnd, "int", $iIndex)
    If @error Then Return 0
    Return $aRet[0]
EndFunc   ;==>_W32_GetWindowLong

; True if the window has an owner window (GetWindow with GW_OWNER <> 0).
Func _W32_HasOwner($hWnd)
    Local $aRet = DllCall("user32.dll", "hwnd", "GetWindow", "hwnd", $hWnd, "uint", $W32_GW_OWNER)
    If @error Then Return False
    Return $aRet[0] <> 0
EndFunc   ;==>_W32_HasOwner

; Returns the window class name or "".
Func _W32_GetClassName($hWnd)
    Local $aRet = DllCall("user32.dll", "int", "GetClassNameW", "hwnd", $hWnd, "wstr", "", "int", 256)
    If @error Or $aRet[0] = 0 Then Return ""
    Return $aRet[2]
EndFunc   ;==>_W32_GetClassName

; Returns the executable name (e.g. "firefox.exe") of the window's process or "".
; Uses PROCESS_QUERY_LIMITED_INFORMATION, which also works for most elevated processes.
Func _W32_GetProcessName($hWnd)
    Local $iPid = WinGetProcess($hWnd)
    If $iPid <= 0 Then Return ""
    Local $aOpen = DllCall("kernel32.dll", "handle", "OpenProcess", _
            "dword", $W32_PROCESS_QUERY_LIMITED_INFORMATION, "bool", False, "dword", $iPid)
    If @error Or $aOpen[0] = 0 Then Return ""
    Local $sPath = ""
    Local $aRet = DllCall("kernel32.dll", "bool", "QueryFullProcessImageNameW", _
            "handle", $aOpen[0], "dword", 0, "wstr", "", "dword*", 4096)
    If Not @error And $aRet[0] Then $sPath = $aRet[3]
    DllCall("kernel32.dll", "bool", "CloseHandle", "handle", $aOpen[0])
    Return StringRegExpReplace($sPath, "^.*\\", "")
EndFunc   ;==>_W32_GetProcessName

; =============================================================================
; Geometry
; =============================================================================

; Outer window rectangle (includes the invisible resize borders on Windows 10/11).
; Returns [x, y, w, h] or sets @error.
Func _W32_GetWindowRect($hWnd)
    Local $tRect = DllStructCreate($W32_tagRECT)
    Local $aRet = DllCall("user32.dll", "bool", "GetWindowRect", "hwnd", $hWnd, "struct*", $tRect)
    If @error Or Not $aRet[0] Then Return SetError(1, 0, 0)
    Return __W32_RectToXYWH($tRect)
EndFunc   ;==>_W32_GetWindowRect

; Visible window rectangle as drawn by DWM (DWMWA_EXTENDED_FRAME_BOUNDS).
; Returns [x, y, w, h] or sets @error.
Func _W32_GetExtendedFrameBounds($hWnd)
    Local $tRect = DllStructCreate($W32_tagRECT)
    Local $aRet = DllCall("dwmapi.dll", "long", "DwmGetWindowAttribute", "hwnd", $hWnd, _
            "dword", $W32_DWMWA_EXTENDED_FRAME_BOUNDS, "struct*", $tRect, "dword", DllStructGetSize($tRect))
    If @error Or $aRet[0] <> 0 Then Return SetError(1, 0, 0)
    Return __W32_RectToXYWH($tRect)
EndFunc   ;==>_W32_GetExtendedFrameBounds

; True if DWM reports the window as cloaked (hidden UWP frames, other virtual desktops, ...).
Func _W32_IsCloaked($hWnd)
    Local $tValue = DllStructCreate("dword Value")
    Local $aRet = DllCall("dwmapi.dll", "long", "DwmGetWindowAttribute", "hwnd", $hWnd, _
            "dword", $W32_DWMWA_CLOAKED, "struct*", $tValue, "dword", DllStructGetSize($tValue))
    If @error Or $aRet[0] <> 0 Then Return False
    Return DllStructGetData($tValue, "Value") <> 0
EndFunc   ;==>_W32_IsCloaked

; -----------------------------------------------------------------------------
; Sets the colour of the window border drawn by DWM (Windows 11 only).
; $iColorRef is a COLORREF (0x00BBGGRR) or $W32_DWMWA_COLOR_DEFAULT.
; Works for windows of other processes and does not block on them (the call
; goes to DWM, not to the window). Returns True on success; on failure
; @extended holds the HRESULT (E_INVALIDARG on Windows 10).
; -----------------------------------------------------------------------------
Func _W32_SetBorderColor($hWnd, $iColorRef)
    Local $tColor = DllStructCreate("dword Value")
    DllStructSetData($tColor, "Value", $iColorRef)
    Local $aRet = DllCall("dwmapi.dll", "long", "DwmSetWindowAttribute", "hwnd", $hWnd, _
            "dword", $W32_DWMWA_BORDER_COLOR, "struct*", $tColor, "dword", DllStructGetSize($tColor))
    If @error Then Return SetError(1, 0, False)
    Return SetError(0, $aRet[0], $aRet[0] = 0)
EndFunc   ;==>_W32_SetBorderColor

; Moves/resizes a window. Returns True on success.
Func _W32_SetWindowPos($hWnd, $iX, $iY, $iW, $iH, $iFlags)
    Local $aRet = DllCall("user32.dll", "bool", "SetWindowPos", "hwnd", $hWnd, "hwnd", 0, _
            "int", $iX, "int", $iY, "int", $iW, "int", $iH, "uint", $iFlags)
    If @error Then Return False
    Return $aRet[0] <> 0
EndFunc   ;==>_W32_SetWindowPos

; Like ShowWindow, but only posts the request (never blocks on a busy window).
Func _W32_ShowWindowAsync($hWnd, $iCmd)
    Local $aRet = DllCall("user32.dll", "bool", "ShowWindowAsync", "hwnd", $hWnd, "int", $iCmd)
    If @error Then Return False
    Return $aRet[0] <> 0
EndFunc   ;==>_W32_ShowWindowAsync

Func _W32_ShowWindow($hWnd, $iCmd)
    Local $aRet = DllCall("user32.dll", "bool", "ShowWindow", "hwnd", $hWnd, "int", $iCmd)
    If @error Then Return False
    Return $aRet[0] <> 0
EndFunc   ;==>_W32_ShowWindow

; Reads the window placement. Returns the structure or sets @error.
Func __W32_GetPlacement($hWnd)
    Local $tPlacement = DllStructCreate($W32_tagWINDOWPLACEMENT)
    DllStructSetData($tPlacement, "Length", DllStructGetSize($tPlacement))
    Local $aRet = DllCall("user32.dll", "bool", "GetWindowPlacement", "hwnd", $hWnd, "struct*", $tPlacement)
    If @error Or Not $aRet[0] Then Return SetError(1, 0, 0)
    Return $tPlacement
EndFunc   ;==>__W32_GetPlacement

; -----------------------------------------------------------------------------
; "Normal" (restored) rectangle of a window as [x, y, w, h], also for windows
; that are currently maximized or minimized. The values are in workspace
; coordinates and are meant to be given back to _W32_SetNormalPosition().
; -----------------------------------------------------------------------------
Func _W32_GetNormalPosition($hWnd)
    Local $tPlacement = __W32_GetPlacement($hWnd)
    If @error Then Return SetError(1, 0, 0)
    Local $aRect[4]
    $aRect[0] = DllStructGetData($tPlacement, "Left")
    $aRect[1] = DllStructGetData($tPlacement, "Top")
    $aRect[2] = DllStructGetData($tPlacement, "Right") - $aRect[0]
    $aRect[3] = DllStructGetData($tPlacement, "Bottom") - $aRect[1]
    Return $aRect
EndFunc   ;==>_W32_GetNormalPosition

; -----------------------------------------------------------------------------
; Sets the normal rectangle (from _W32_GetNormalPosition) and the show state
; (e.g. $W32_SW_SHOWNOACTIVATE or $W32_SW_MAXIMIZE) in one step.
; -----------------------------------------------------------------------------
Func _W32_SetNormalPosition($hWnd, $iX, $iY, $iW, $iH, $iShowCmd)
    Local $tPlacement = __W32_GetPlacement($hWnd)
    If @error Then Return False
    DllStructSetData($tPlacement, "Flags", 0)
    DllStructSetData($tPlacement, "ShowCmd", $iShowCmd)
    DllStructSetData($tPlacement, "Left", $iX)
    DllStructSetData($tPlacement, "Top", $iY)
    DllStructSetData($tPlacement, "Right", $iX + $iW)
    DllStructSetData($tPlacement, "Bottom", $iY + $iH)
    Local $aRet = DllCall("user32.dll", "bool", "SetWindowPlacement", "hwnd", $hWnd, "struct*", $tPlacement)
    If @error Then Return False
    Return $aRet[0] <> 0
EndFunc   ;==>_W32_SetNormalPosition

; Work area of the primary monitor (screen without taskbar) as [x, y, w, h].
Func _W32_GetPrimaryWorkArea()
    Local $tRect = DllStructCreate($W32_tagRECT)
    Local $aRet = DllCall("user32.dll", "bool", "SystemParametersInfoW", "uint", $W32_SPI_GETWORKAREA, _
            "uint", 0, "struct*", $tRect, "uint", 0)
    If @error Or Not $aRet[0] Then Return SetError(1, 0, 0)
    Return __W32_RectToXYWH($tRect)
EndFunc   ;==>_W32_GetPrimaryWorkArea

; =============================================================================
; Monitors
; =============================================================================

; Monitor handles collected by the EnumDisplayMonitors callback.
Global $__g_aW32Monitors[1]
Global $__g_iW32MonitorCount = 0

; -----------------------------------------------------------------------------
; Returns the handles (HMONITOR) of all display monitors as a 1D array, or
; sets @error. The callback runs synchronously inside EnumDisplayMonitors.
; -----------------------------------------------------------------------------
Func _W32_EnumMonitors()
    $__g_iW32MonitorCount = 0
    ReDim $__g_aW32Monitors[8]
    Local $hCallback = DllCallbackRegister("__W32_OnEnumMonitor", "bool", "handle;handle;ptr;lparam")
    If $hCallback = 0 Then Return SetError(1, 0, 0)
    Local $aRet = DllCall("user32.dll", "bool", "EnumDisplayMonitors", "handle", 0, "ptr", 0, _
            "ptr", DllCallbackGetPtr($hCallback), "lparam", 0)
    Local $iError = @error
    DllCallbackFree($hCallback)
    If $iError Or Not $aRet[0] Or $__g_iW32MonitorCount = 0 Then Return SetError(2, 0, 0)
    Local $aMonitors[$__g_iW32MonitorCount]
    For $i = 0 To $__g_iW32MonitorCount - 1
        $aMonitors[$i] = $__g_aW32Monitors[$i]
    Next
    Return $aMonitors
EndFunc   ;==>_W32_EnumMonitors

Func __W32_OnEnumMonitor($hMonitor, $hDC, $pRect, $lParam)
    #forceref $hDC, $pRect, $lParam
    If $__g_iW32MonitorCount >= UBound($__g_aW32Monitors) Then ReDim $__g_aW32Monitors[UBound($__g_aW32Monitors) * 2]
    $__g_aW32Monitors[$__g_iW32MonitorCount] = $hMonitor
    $__g_iW32MonitorCount += 1
    Return True
EndFunc   ;==>__W32_OnEnumMonitor

; -----------------------------------------------------------------------------
; Information about one monitor (GetMonitorInfo with MONITORINFOEX):
;   [0] device name, e.g. "\\.\DISPLAY1"
;   [1..4] work area (without taskbar) as x, y, w, h
;   [5..8] whole monitor as x, y, w, h
;   [9] True for the primary monitor
; Sets @error on failure.
; -----------------------------------------------------------------------------
Func _W32_GetMonitorInfo($hMonitor)
    Local $tInfo = DllStructCreate("dword Size;long MonLeft;long MonTop;long MonRight;long MonBottom;" & _
            "long WorkLeft;long WorkTop;long WorkRight;long WorkBottom;dword Flags;wchar Device[32]")
    DllStructSetData($tInfo, "Size", DllStructGetSize($tInfo))
    Local $aRet = DllCall("user32.dll", "bool", "GetMonitorInfoW", "handle", $hMonitor, "struct*", $tInfo)
    If @error Or Not $aRet[0] Then Return SetError(1, 0, 0)
    Local $aInfo[10]
    $aInfo[0] = DllStructGetData($tInfo, "Device")
    $aInfo[1] = DllStructGetData($tInfo, "WorkLeft")
    $aInfo[2] = DllStructGetData($tInfo, "WorkTop")
    $aInfo[3] = DllStructGetData($tInfo, "WorkRight") - $aInfo[1]
    $aInfo[4] = DllStructGetData($tInfo, "WorkBottom") - $aInfo[2]
    $aInfo[5] = DllStructGetData($tInfo, "MonLeft")
    $aInfo[6] = DllStructGetData($tInfo, "MonTop")
    $aInfo[7] = DllStructGetData($tInfo, "MonRight") - $aInfo[5]
    $aInfo[8] = DllStructGetData($tInfo, "MonBottom") - $aInfo[6]
    $aInfo[9] = BitAND(DllStructGetData($tInfo, "Flags"), $W32_MONITORINFOF_PRIMARY) <> 0
    Return $aInfo
EndFunc   ;==>_W32_GetMonitorInfo

; Monitor (HMONITOR) that contains the largest part of a window, or the
; nearest one. Returns 0 on failure.
Func _W32_MonitorFromWindow($hWnd)
    Local $aRet = DllCall("user32.dll", "handle", "MonitorFromWindow", "hwnd", $hWnd, "dword", $W32_MONITOR_DEFAULTTONEAREST)
    If @error Then Return 0
    Return $aRet[0]
EndFunc   ;==>_W32_MonitorFromWindow

; -----------------------------------------------------------------------------
; DPI of the monitor that contains most of $aRect [x, y, w, h] (physical
; pixels), e.g. 144 at 150 % scaling. 96 if it cannot be determined.
; -----------------------------------------------------------------------------
Func _W32_GetDpiForRect($aRect)
    Local $tRect = DllStructCreate("long left;long top;long right;long bottom")
    DllStructSetData($tRect, "left", $aRect[0])
    DllStructSetData($tRect, "top", $aRect[1])
    DllStructSetData($tRect, "right", $aRect[0] + $aRect[2])
    DllStructSetData($tRect, "bottom", $aRect[1] + $aRect[3])
    Local $aMonitor = DllCall("user32.dll", "handle", "MonitorFromRect", "struct*", $tRect, "dword", $W32_MONITOR_DEFAULTTONEAREST)
    If @error Or $aMonitor[0] = 0 Then Return 96
    ; GetDpiForMonitor(MDT_EFFECTIVE_DPI = 0), Windows 8.1 and later.
    Local $aDpi = DllCall("shcore.dll", "long", "GetDpiForMonitor", "handle", $aMonitor[0], "int", 0, "uint*", 0, "uint*", 0)
    If @error Or $aDpi[0] <> 0 Or $aDpi[3] <= 0 Then Return 96
    Return $aDpi[3]
EndFunc   ;==>_W32_GetDpiForRect

; =============================================================================
; Input / focus / process
; =============================================================================

; Current mouse position in physical screen coordinates as [x, y].
Func _W32_GetCursorPos()
    Local $tPoint = DllStructCreate($W32_tagPOINT)
    Local $aRet = DllCall("user32.dll", "bool", "GetCursorPos", "struct*", $tPoint)
    If @error Or Not $aRet[0] Then Return SetError(1, 0, 0)
    Local $aPos[2] = [DllStructGetData($tPoint, "X"), DllStructGetData($tPoint, "Y")]
    Return $aPos
EndFunc   ;==>_W32_GetCursorPos

; -----------------------------------------------------------------------------
; Top-level window at a point in physical screen coordinates (the window
; under the mouse), or 0. WindowFromPoint takes the POINT by value: it is
; passed as one 64-bit value with x in the low and y in the high half.
; -----------------------------------------------------------------------------
Func _W32_RootWindowFromPoint($iX, $iY)
    Local $tPoint = DllStructCreate($W32_tagPOINT)
    DllStructSetData($tPoint, "X", $iX)
    DllStructSetData($tPoint, "Y", $iY)
    Local $tValue = DllStructCreate("int64 Value", DllStructGetPtr($tPoint))
    Local $aRet = DllCall("user32.dll", "hwnd", "WindowFromPoint", "int64", DllStructGetData($tValue, "Value"))
    If @error Or $aRet[0] = 0 Then Return 0
    Local $aRoot = DllCall("user32.dll", "hwnd", "GetAncestor", "hwnd", $aRet[0], "uint", 2) ; GA_ROOT
    If @error Or $aRoot[0] = 0 Then Return $aRet[0]
    Return $aRoot[0]
EndFunc   ;==>_W32_RootWindowFromPoint

; Opacity of a layered window: 0..255, or -1 if the window is not layered or
; uses no alpha value. (Some apps "hide" windows by making them transparent.)
Func _W32_GetLayeredAlpha($hWnd)
    If Not BitAND(_W32_GetWindowLong($hWnd, $W32_GWL_EXSTYLE), 0x00080000) Then Return -1 ; WS_EX_LAYERED
    Local $aRet = DllCall("user32.dll", "bool", "GetLayeredWindowAttributes", "hwnd", $hWnd, _
            "dword*", 0, "byte*", 0, "dword*", 0)
    If @error Or Not $aRet[0] Then Return -1
    If Not BitAND($aRet[4], 0x2) Then Return -1 ; LWA_ALPHA not set
    Return $aRet[3]
EndFunc   ;==>_W32_GetLayeredAlpha

; True while the primary mouse button is held down. GetAsyncKeyState reads the
; physical buttons, so for swapped buttons (left-handed setting) the right
; button is the primary one.
Func _W32_IsPrimaryMouseButtonDown()
    Local $iKey = $W32_VK_LBUTTON
    Local $aSwap = DllCall("user32.dll", "int", "GetSystemMetrics", "int", $W32_SM_SWAPBUTTON)
    If Not @error And $aSwap[0] <> 0 Then $iKey = $W32_VK_RBUTTON
    Local $aRet = DllCall("user32.dll", "short", "GetAsyncKeyState", "int", $iKey)
    If @error Then Return False
    Return BitAND($aRet[0], 0x8000) <> 0
EndFunc   ;==>_W32_IsPrimaryMouseButtonDown

; True while the key with the virtual-key code $iVk is held down (left or
; right key for the generic VK_CONTROL / VK_SHIFT / VK_MENU). False for 0.
Func _W32_IsKeyDown($iVk)
    If $iVk = 0 Then Return False
    Local $aRet = DllCall("user32.dll", "short", "GetAsyncKeyState", "int", $iVk)
    If @error Then Return False
    Return BitAND($aRet[0], 0x8000) <> 0
EndFunc   ;==>_W32_IsKeyDown

; -----------------------------------------------------------------------------
; Elevation of the process that owns a window: 1 = elevated ("run as
; administrator"), 0 = not elevated, -1 = unknown (access denied etc.).
; -----------------------------------------------------------------------------
Func _W32_IsWindowProcessElevated($hWnd)
    Local $iPid = WinGetProcess($hWnd)
    If $iPid <= 0 Then Return -1
    Local $aProc = DllCall("kernel32.dll", "handle", "OpenProcess", _
            "dword", $W32_PROCESS_QUERY_LIMITED_INFORMATION, "bool", False, "dword", $iPid)
    If @error Or $aProc[0] = 0 Then Return -1
    Local $iResult = -1
    Local $aToken = DllCall("advapi32.dll", "bool", "OpenProcessToken", "handle", $aProc[0], _
            "dword", $W32_TOKEN_QUERY, "handle*", 0)
    If Not @error And $aToken[0] Then
        Local $tElevation = DllStructCreate("dword TokenIsElevated")
        Local $aInfo = DllCall("advapi32.dll", "bool", "GetTokenInformation", "handle", $aToken[3], _
                "int", $W32_TokenElevation, "struct*", $tElevation, "dword", DllStructGetSize($tElevation), "dword*", 0)
        If Not @error And $aInfo[0] Then $iResult = (DllStructGetData($tElevation, "TokenIsElevated") <> 0 ? 1 : 0)
        DllCall("kernel32.dll", "bool", "CloseHandle", "handle", $aToken[3])
    EndIf
    DllCall("kernel32.dll", "bool", "CloseHandle", "handle", $aProc[0])
    Return $iResult
EndFunc   ;==>_W32_IsWindowProcessElevated

Func _W32_GetForegroundWindow()
    Local $aRet = DllCall("user32.dll", "hwnd", "GetForegroundWindow")
    If @error Then Return 0
    Return $aRet[0]
EndFunc   ;==>_W32_GetForegroundWindow

; -----------------------------------------------------------------------------
; Makes the process per-monitor DPI aware so that all coordinates are physical
; pixels. Must be called before any window is created.
; Returns True if the process ends up DPI aware (also when the awareness was
; already set by the executable's manifest, in which case the Set* calls fail).
; -----------------------------------------------------------------------------
Func _W32_EnableDpiAwareness()
    Local $aRet = DllCall("user32.dll", "bool", "SetProcessDpiAwarenessContext", _
            "int_ptr", $W32_DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)
    If Not @error And $aRet[0] Then Return True
    If _W32_GetDpiAwareness() > 0 Then Return True
    ; Fallback for older systems: system DPI awareness.
    $aRet = DllCall("user32.dll", "bool", "SetProcessDPIAware")
    If Not @error And $aRet[0] Then Return True
    Return _W32_GetDpiAwareness() > 0
EndFunc   ;==>_W32_EnableDpiAwareness

; Current DPI awareness of this thread: 0 = unaware, 1 = system aware,
; 2 = per-monitor aware, -1 = unknown (API not available).
Func _W32_GetDpiAwareness()
    Local $aContext = DllCall("user32.dll", "handle", "GetThreadDpiAwarenessContext")
    If @error Then Return -1
    Local $aRet = DllCall("user32.dll", "int", "GetAwarenessFromDpiAwarenessContext", "handle", $aContext[0])
    If @error Then Return -1
    Return $aRet[0]
EndFunc   ;==>_W32_GetDpiAwareness

; Makes this thread DPI unaware, so that windows created from now on are laid
; out at 96 DPI and scaled by Windows to the DPI of whichever monitor they are
; on. Prefers the GDI-scaled mode (Windows 10 1809+), which keeps text sharp.
; Returns the previous context for _W32_RestoreThreadDpiAwareness, or 0 if the
; thread awareness could not be changed (API not available).
Func _W32_BeginThreadDpiUnaware()
    Local $aRet = DllCall("user32.dll", "handle", "SetThreadDpiAwarenessContext", _
            "int_ptr", $W32_DPI_AWARENESS_CONTEXT_UNAWARE_GDISCALED)
    If Not @error And $aRet[0] Then Return $aRet[0]
    $aRet = DllCall("user32.dll", "handle", "SetThreadDpiAwarenessContext", _
            "int_ptr", $W32_DPI_AWARENESS_CONTEXT_UNAWARE)
    If Not @error And $aRet[0] Then Return $aRet[0]
    Return 0
EndFunc   ;==>_W32_BeginThreadDpiUnaware

; Restores the thread DPI awareness returned by _W32_BeginThreadDpiUnaware.
Func _W32_RestoreThreadDpiAwareness($hPrevious)
    If $hPrevious = 0 Then Return
    DllCall("user32.dll", "handle", "SetThreadDpiAwarenessContext", "handle", $hPrevious)
EndFunc   ;==>_W32_RestoreThreadDpiAwareness

; -----------------------------------------------------------------------------
; Keyboard (settings window, issue #3)
; -----------------------------------------------------------------------------

; Current keyboard layout of this thread (follows the input language).
Func __W32_KeyboardLayout()
    Local $aRet = DllCall("user32.dll", "handle", "GetKeyboardLayout", "dword", 0)
    If @error Then Return 0
    Return $aRet[0]
EndFunc   ;==>__W32_KeyboardLayout

; Character a key types without modifiers on the current keyboard layout
; (e.g. "," or "#"), "" if none.
Func _W32_VkToChar($iVk)
    Local $aRet = DllCall("user32.dll", "uint", "MapVirtualKeyExW", "uint", $iVk, "uint", 2, "handle", __W32_KeyboardLayout()) ; MAPVK_VK_TO_CHAR
    If @error Then Return ""
    Local $iChar = BitAND($aRet[0], 0xFFFF) ; the high bit marks dead keys
    If $iChar = 0 Then Return ""
    Return ChrW($iChar)
EndFunc   ;==>_W32_VkToChar

; -----------------------------------------------------------------------------
; Character that AltGr (= Ctrl+Alt) plus this key types on the current
; keyboard layout, e.g. "@" for Q on a German keyboard; "" if none. A hotkey
; Ctrl+Alt+<key> would make this character impossible to type.
; -----------------------------------------------------------------------------
Func _W32_AltGrChar($iVk)
    Local $tState = DllStructCreate("byte[256]")
    Local $aDown[4] = [0x11, 0x12, 0xA2, 0xA5] ; Ctrl, Alt, left Ctrl, right Alt
    For $i = 0 To 3
        DllStructSetData($tState, 1, 0x80, $aDown[$i] + 1)
    Next
    Local $tBuffer = DllStructCreate("wchar[8]")
    ; Flag 4: do not change the keyboard state (dead keys).
    Local $aRet = DllCall("user32.dll", "int", "ToUnicodeEx", "uint", $iVk, "uint", 0, "struct*", $tState, _
            "struct*", $tBuffer, "int", 8, "uint", 4, "handle", __W32_KeyboardLayout())
    If @error Or $aRet[0] = 0 Then Return ""
    Local $sChar = StringLeft(DllStructGetData($tBuffer, 1), 1)
    ; Control characters (e.g. Ctrl+Alt+letters on US layouts) are no AltGr characters.
    If $sChar = "" Or AscW($sChar) < 32 Then Return ""
    Return $sChar
EndFunc   ;==>_W32_AltGrChar
