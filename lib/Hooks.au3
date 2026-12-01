#include-once
; =============================================================================
; Hooks.au3
; Event sources (no polling):
;
;  1. Shell hook: a hidden GUI window is registered with
;     RegisterShellHookWindow and receives the "SHELLHOOK" message
;     (HSHELL_WINDOWCREATED, _WINDOWDESTROYED, _WINDOWACTIVATED, _REDRAW).
;
;  2. WinEvent hooks (SetWinEventHook, WINEVENT_OUTOFCONTEXT):
;       EVENT_SYSTEM_MOVESIZESTART/END   -> drag & drop / resize by mouse
;       EVENT_SYSTEM_MINIMIZESTART/END   -> minimized windows leave the tiling
;       EVENT_OBJECT_CLOAKED/UNCLOAKED   -> UWP windows becoming visible,
;                                           virtual desktop switches
;       EVENT_OBJECT_LOCATIONCHANGE      -> maximize / restore of managed windows
;                                           (Win+Up, double click on the title bar)
;       EVENT_SYSTEM_FOREGROUND          -> focus changes (border of the active window)
;       EVENT_OBJECT_DESTROY/SHOW/HIDE   -> a managed window is really destroyed,
;                                           shown or hidden. HSHELL_WINDOWDESTROYED
;                                           arrives when the taskbar button goes away,
;                                           which can be before the window itself
;                                           disappears (e.g. Windows 11 Notepad).
;
;  3. Broadcast messages to the hidden window: WM_DISPLAYCHANGE,
;     WM_SETTINGCHANGE (SPI_SETWORKAREA) and WM_DPICHANGED -> the work area
;     changed (resolution, taskbar moved / auto-hide, scaling).
;
; The handlers do nothing but push an event into the queue (EventQueue.au3).
; Everything else happens in the main loop. The only extra work is in the
; LOCATIONCHANGE and DESTROY/SHOW/HIDE handlers: these events fire for every
; object in the system, so they forward only windows that are in the model
; (a read-only dictionary lookup, no Win32 calls) to keep the queue small.
; =============================================================================

#include <GUIConstantsEx.au3>

; --- Shell hook codes -------------------------------------------------------------
Global Const $HOOK_HSHELL_WINDOWCREATED = 1
Global Const $HOOK_HSHELL_WINDOWDESTROYED = 2
Global Const $HOOK_HSHELL_WINDOWACTIVATED = 4
Global Const $HOOK_HSHELL_REDRAW = 6
Global Const $HOOK_HSHELL_RUDEAPPACTIVATED = 0x8004 ; HSHELL_WINDOWACTIVATED | HSHELL_HIGHBIT
Global Const $HOOK_HSHELL_FLASH = 0x8006            ; HSHELL_REDRAW | HSHELL_HIGHBIT

; --- WinEvent constants -----------------------------------------------------------
Global Const $HOOK_EVENT_SYSTEM_FOREGROUND = 0x0003
Global Const $HOOK_EVENT_SYSTEM_MOVESIZESTART = 0x000A
Global Const $HOOK_EVENT_SYSTEM_MOVESIZEEND = 0x000B
Global Const $HOOK_EVENT_SYSTEM_MINIMIZESTART = 0x0016
Global Const $HOOK_EVENT_SYSTEM_MINIMIZEEND = 0x0017
Global Const $HOOK_EVENT_OBJECT_CLOAKED = 0x8017
Global Const $HOOK_EVENT_OBJECT_UNCLOAKED = 0x8018
Global Const $HOOK_EVENT_OBJECT_LOCATIONCHANGE = 0x800B
Global Const $HOOK_EVENT_OBJECT_DESTROY = 0x8001
Global Const $HOOK_EVENT_OBJECT_SHOW = 0x8002
Global Const $HOOK_EVENT_OBJECT_HIDE = 0x8003
Global Const $HOOK_WINEVENT_OUTOFCONTEXT = 0x0000
Global Const $HOOK_WINEVENT_SKIPOWNPROCESS = 0x0002
Global Const $HOOK_OBJID_WINDOW = 0
Global Const $HOOK_CHILDID_SELF = 0

; --- Broadcast messages -------------------------------------------------------------
Global Const $HOOK_WM_SETTINGCHANGE = 0x001A
Global Const $HOOK_WM_DISPLAYCHANGE = 0x007E
Global Const $HOOK_WM_DPICHANGED = 0x02E0
Global Const $HOOK_SPI_SETWORKAREA = 0x002F

; --- State ----------------------------------------------------------------------
Global $g_hHookGui = 0                 ; hidden receiver window for the shell hook
Global $g_iShellHookMsg = 0            ; message id of "SHELLHOOK"
Global $g_bShellHookRegistered = False
Global $g_hWinEventCallback = 0        ; DllCallbackRegister handle
Global $g_hWinEventHookSystem = 0      ; hook for MOVESIZE* .. MINIMIZE*
Global $g_hWinEventHookCloak = 0       ; hook for OBJECT_CLOAKED / UNCLOAKED
Global $g_hWinEventHookLocation = 0    ; hook for OBJECT_LOCATIONCHANGE
Global $g_hWinEventHookLifetime = 0    ; hook for OBJECT_DESTROY .. OBJECT_HIDE
Global $g_hWinEventHookForeground = 0  ; hook for SYSTEM_FOREGROUND
Global $g_bWorkAreaMsgsRegistered = False

; -----------------------------------------------------------------------------
; Installs all hooks. Returns False if an essential hook could not be created.
; -----------------------------------------------------------------------------
Func _Hooks_Init()
    ; --- 1. Shell hook ---------------------------------------------------------
    $g_hHookGui = GUICreate("TilingWM Shell Hook Receiver", 1, 1, -32000, -32000)
    If $g_hHookGui = 0 Then
        _LogError("Could not create the hidden shell hook window.")
        Return False
    EndIf

    Local $aRet = DllCall("user32.dll", "uint", "RegisterWindowMessageW", "wstr", "SHELLHOOK")
    If @error Or $aRet[0] = 0 Then
        _LogError("RegisterWindowMessage('SHELLHOOK') failed.")
        Return False
    EndIf
    $g_iShellHookMsg = $aRet[0]
    GUIRegisterMsg($g_iShellHookMsg, "_Hooks_OnShellMessage")

    $aRet = DllCall("user32.dll", "bool", "RegisterShellHookWindow", "hwnd", $g_hHookGui)
    If @error Or Not $aRet[0] Then
        _LogError("RegisterShellHookWindow failed.")
        Return False
    EndIf
    $g_bShellHookRegistered = True

    ; Work area changes arrive as broadcasts to all top-level windows, which
    ; includes the hidden hook window.
    GUIRegisterMsg($HOOK_WM_DISPLAYCHANGE, "_Hooks_OnWorkAreaMessage")
    GUIRegisterMsg($HOOK_WM_SETTINGCHANGE, "_Hooks_OnWorkAreaMessage")
    GUIRegisterMsg($HOOK_WM_DPICHANGED, "_Hooks_OnWorkAreaMessage")
    $g_bWorkAreaMsgsRegistered = True

    ; --- 2. WinEvent hooks -------------------------------------------------------
    $g_hWinEventCallback = DllCallbackRegister("_Hooks_OnWinEvent", "none", "handle;dword;hwnd;long;long;dword;dword")
    If $g_hWinEventCallback = 0 Then
        _LogError("DllCallbackRegister for the WinEvent hook failed.")
        Return False
    EndIf

    ; One hook for the whole range MOVESIZESTART (0x0A) .. MINIMIZEEND (0x17);
    ; events in between that we do not need are ignored in the callback.
    $g_hWinEventHookSystem = __Hooks_SetWinEventHook($HOOK_EVENT_SYSTEM_MOVESIZESTART, $HOOK_EVENT_SYSTEM_MINIMIZEEND)
    If $g_hWinEventHookSystem = 0 Then
        _LogError("SetWinEventHook (move/size/minimize) failed.")
        Return False
    EndIf

    ; Cloak events are helpful but not essential.
    $g_hWinEventHookCloak = __Hooks_SetWinEventHook($HOOK_EVENT_OBJECT_CLOAKED, $HOOK_EVENT_OBJECT_UNCLOAKED)
    If $g_hWinEventHookCloak = 0 Then _LogWarn("SetWinEventHook (cloak) failed; UWP windows may be detected late.")

    ; Needed to respect maximize / restore done by the user.
    $g_hWinEventHookLocation = __Hooks_SetWinEventHook($HOOK_EVENT_OBJECT_LOCATIONCHANGE, $HOOK_EVENT_OBJECT_LOCATIONCHANGE)
    If $g_hWinEventHookLocation = 0 Then _LogWarn("SetWinEventHook (location) failed; maximizing a tiled window is noticed late.")

    ; Needed to notice windows that disappear after the shell already reported them.
    $g_hWinEventHookLifetime = __Hooks_SetWinEventHook($HOOK_EVENT_OBJECT_DESTROY, $HOOK_EVENT_OBJECT_HIDE)
    If $g_hWinEventHookLifetime = 0 Then _LogWarn("SetWinEventHook (destroy/show/hide) failed; closed windows may keep their tile.")

    ; Focus changes, for the coloured border of the active window.
    $g_hWinEventHookForeground = __Hooks_SetWinEventHook($HOOK_EVENT_SYSTEM_FOREGROUND, $HOOK_EVENT_SYSTEM_FOREGROUND)
    If $g_hWinEventHookForeground = 0 Then _LogWarn("SetWinEventHook (foreground) failed; the active window border may lag.")

    _LogInfo("Hooks installed (shell hook message 0x" & Hex($g_iShellHookMsg, 4) & ").")
    Return True
EndFunc   ;==>_Hooks_Init

Func __Hooks_SetWinEventHook($iEventMin, $iEventMax)
    Local $aRet = DllCall("user32.dll", "handle", "SetWinEventHook", _
            "dword", $iEventMin, "dword", $iEventMax, _
            "handle", 0, "ptr", DllCallbackGetPtr($g_hWinEventCallback), _
            "dword", 0, "dword", 0, _
            "dword", BitOR($HOOK_WINEVENT_OUTOFCONTEXT, $HOOK_WINEVENT_SKIPOWNPROCESS))
    If @error Then Return 0
    Return $aRet[0]
EndFunc   ;==>__Hooks_SetWinEventHook

; -----------------------------------------------------------------------------
; Removes all hooks and frees the callback. Safe to call more than once and
; after a partially failed _Hooks_Init().
; -----------------------------------------------------------------------------
Func _Hooks_Shutdown()
    If $g_hWinEventHookSystem <> 0 Then
        DllCall("user32.dll", "bool", "UnhookWinEvent", "handle", $g_hWinEventHookSystem)
        $g_hWinEventHookSystem = 0
    EndIf
    If $g_hWinEventHookCloak <> 0 Then
        DllCall("user32.dll", "bool", "UnhookWinEvent", "handle", $g_hWinEventHookCloak)
        $g_hWinEventHookCloak = 0
    EndIf
    If $g_hWinEventHookLocation <> 0 Then
        DllCall("user32.dll", "bool", "UnhookWinEvent", "handle", $g_hWinEventHookLocation)
        $g_hWinEventHookLocation = 0
    EndIf
    If $g_hWinEventHookLifetime <> 0 Then
        DllCall("user32.dll", "bool", "UnhookWinEvent", "handle", $g_hWinEventHookLifetime)
        $g_hWinEventHookLifetime = 0
    EndIf
    If $g_hWinEventHookForeground <> 0 Then
        DllCall("user32.dll", "bool", "UnhookWinEvent", "handle", $g_hWinEventHookForeground)
        $g_hWinEventHookForeground = 0
    EndIf
    If $g_hWinEventCallback <> 0 Then
        DllCallbackFree($g_hWinEventCallback)
        $g_hWinEventCallback = 0
    EndIf
    If $g_bShellHookRegistered Then
        DllCall("user32.dll", "bool", "DeregisterShellHookWindow", "hwnd", $g_hHookGui)
        $g_bShellHookRegistered = False
    EndIf
    If $g_bWorkAreaMsgsRegistered Then
        GUIRegisterMsg($HOOK_WM_DISPLAYCHANGE, "")
        GUIRegisterMsg($HOOK_WM_SETTINGCHANGE, "")
        GUIRegisterMsg($HOOK_WM_DPICHANGED, "")
        $g_bWorkAreaMsgsRegistered = False
    EndIf
    If $g_iShellHookMsg <> 0 Then
        GUIRegisterMsg($g_iShellHookMsg, "")
        $g_iShellHookMsg = 0
    EndIf
    If $g_hHookGui <> 0 Then
        GUIDelete($g_hHookGui)
        $g_hHookGui = 0
    EndIf
EndFunc   ;==>_Hooks_Shutdown

; =============================================================================
; Handlers - keep them minimal: translate and enqueue, nothing else.
; =============================================================================

Func _Hooks_OnShellMessage($hGui, $iMsg, $wParam, $lParam)
    #forceref $hGui, $iMsg
    ; HWnd() returns 0 for windows that no longer exist, which is the normal
    ; case for HSHELL_WINDOWDESTROYED. Keep the raw handle value then, so the
    ; closed window can still be found in the model.
    Local $hWnd = HWnd($lParam)
    If @error Or Not IsHWnd($hWnd) Then $hWnd = Ptr($lParam)
    Switch $wParam
        Case $HOOK_HSHELL_WINDOWCREATED
            _Queue_Push($EVT_WINDOW_CREATED, $hWnd)
        Case $HOOK_HSHELL_WINDOWDESTROYED
            _Queue_Push($EVT_WINDOW_DESTROYED, $hWnd)
        Case $HOOK_HSHELL_WINDOWACTIVATED, $HOOK_HSHELL_RUDEAPPACTIVATED
            _Queue_Push($EVT_WINDOW_ACTIVATED, $hWnd)
        Case $HOOK_HSHELL_REDRAW, $HOOK_HSHELL_FLASH
            _Queue_Push($EVT_WINDOW_REDRAW, $hWnd)
    EndSwitch
    Return $GUI_RUNDEFMSG
EndFunc   ;==>_Hooks_OnShellMessage

Func _Hooks_OnWorkAreaMessage($hGui, $iMsg, $wParam, $lParam)
    #forceref $hGui, $lParam
    ; WM_SETTINGCHANGE is broadcast for many settings; only the work area matters.
    If $iMsg <> $HOOK_WM_SETTINGCHANGE Or $wParam = $HOOK_SPI_SETWORKAREA Then _Queue_Push($EVT_WORKAREA_CHANGED, 0)
    Return $GUI_RUNDEFMSG
EndFunc   ;==>_Hooks_OnWorkAreaMessage

Func _Hooks_OnWinEvent($hHook, $iEvent, $hWnd, $iObjectId, $iChildId, $iThreadId, $iEventTime)
    #forceref $hHook, $iThreadId, $iEventTime
    ; Only events about the window itself, not about child objects.
    If $iObjectId <> $HOOK_OBJID_WINDOW Or $iChildId <> $HOOK_CHILDID_SELF Then Return
    Switch $iEvent
        Case $HOOK_EVENT_SYSTEM_FOREGROUND
            _Queue_Push($EVT_FOREGROUND_CHANGED, $hWnd)
        Case $HOOK_EVENT_SYSTEM_MOVESIZESTART
            _Queue_Push($EVT_MOVESIZE_START, $hWnd)
        Case $HOOK_EVENT_SYSTEM_MOVESIZEEND
            _Queue_Push($EVT_MOVESIZE_END, $hWnd)
        Case $HOOK_EVENT_SYSTEM_MINIMIZESTART
            _Queue_Push($EVT_MINIMIZE_START, $hWnd)
        Case $HOOK_EVENT_SYSTEM_MINIMIZEEND
            _Queue_Push($EVT_MINIMIZE_END, $hWnd)
        Case $HOOK_EVENT_OBJECT_CLOAKED, $HOOK_EVENT_OBJECT_UNCLOAKED
            _Queue_Push($EVT_CLOAK_CHANGED, $hWnd)
        Case $HOOK_EVENT_OBJECT_LOCATIONCHANGE
            If _Model_Has($hWnd) Then _Queue_Push($EVT_LOCATION_CHANGED, $hWnd)
        Case $HOOK_EVENT_OBJECT_DESTROY
            If _Model_Has($hWnd) Then _Queue_Push($EVT_OBJECT_DESTROYED, $hWnd)
        Case $HOOK_EVENT_OBJECT_SHOW, $HOOK_EVENT_OBJECT_HIDE
            If _Model_Has($hWnd) Then _Queue_Push($EVT_VISIBILITY_CHANGED, $hWnd)
    EndSwitch
EndFunc   ;==>_Hooks_OnWinEvent
