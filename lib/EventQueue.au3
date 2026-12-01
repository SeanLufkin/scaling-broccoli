#include-once
; =============================================================================
; EventQueue.au3
; Ring buffers that decouple the producers (hook callbacks, hotkeys) from the
; consumer (the main loop).
;
; Hook handlers and hotkey handlers ONLY push entries here. All real work
; (filtering, layout, moving windows) happens in the main loop.
;
; There are two queues:
;   Event queue   : window events from the shell hook and the WinEvent hooks.
;                   Entry: [0] event type ($EVT_*), [1] window handle.
;   Command queue : hotkey commands. Entry: [0] active window, [1] action name.
; Keeping hotkeys separate means a burst of window events can never collide
; with (and swallow) a hotkey press.
;
; Reentrancy: AutoIt may run a message handler, callback or hotkey function
; between two statements of another one. A push that is interrupted before it
; has advanced the tail must not be overwritten, so each queue has a busy flag.
; A push that finds its queue busy (or full) is dropped and counted; the main
; loop then recovers with a full rescan (events) or logs a warning (commands).
; Checking the flag and setting it are two statements, but an interruption
; between them is harmless: the interrupting push completes entirely before
; the interrupted one reads the tail.
; =============================================================================

; --- Event types ----------------------------------------------------------------
Global Const $EVT_WINDOW_CREATED = 1      ; HSHELL_WINDOWCREATED
Global Const $EVT_WINDOW_DESTROYED = 2    ; HSHELL_WINDOWDESTROYED (destroyed OR hidden)
Global Const $EVT_WINDOW_ACTIVATED = 3    ; HSHELL_WINDOWACTIVATED / RUDEAPPACTIVATED
Global Const $EVT_WINDOW_REDRAW = 4       ; HSHELL_REDRAW (e.g. title changed)
Global Const $EVT_MOVESIZE_START = 5      ; EVENT_SYSTEM_MOVESIZESTART
Global Const $EVT_MOVESIZE_END = 6        ; EVENT_SYSTEM_MOVESIZEEND
Global Const $EVT_MINIMIZE_START = 7      ; EVENT_SYSTEM_MINIMIZESTART
Global Const $EVT_MINIMIZE_END = 8        ; EVENT_SYSTEM_MINIMIZEEND
Global Const $EVT_CLOAK_CHANGED = 9       ; EVENT_OBJECT_CLOAKED / UNCLOAKED
Global Const $EVT_LOCATION_CHANGED = 10   ; EVENT_OBJECT_LOCATIONCHANGE (managed windows only)
Global Const $EVT_WORKAREA_CHANGED = 11   ; WM_DISPLAYCHANGE / WM_SETTINGCHANGE(SPI_SETWORKAREA) / WM_DPICHANGED
Global Const $EVT_OBJECT_DESTROYED = 12   ; EVENT_OBJECT_DESTROY (managed windows only)
Global Const $EVT_VISIBILITY_CHANGED = 13 ; EVENT_OBJECT_SHOW / HIDE (managed windows only)
Global Const $EVT_FOREGROUND_CHANGED = 14 ; EVENT_SYSTEM_FOREGROUND (focus moved to another window)

; Names for debug output, indexed by event type.
Global Const $EVT_NAMES[15] = ["?", "WindowCreated", "WindowDestroyed", "WindowActivated", "WindowRedraw", _
        "MoveSizeStart", "MoveSizeEnd", "MinimizeStart", "MinimizeEnd", "CloakChanged", "LocationChanged", _
        "WorkAreaChanged", "ObjectDestroyed", "VisibilityChanged", "ForegroundChanged"]

; --- Event queue ----------------------------------------------------------------
Global Const $QUEUE_SIZE = 512
Global $g_aQueue[$QUEUE_SIZE][2]
Global $g_iQueueHead = 0          ; next entry to read (consumer)
Global $g_iQueueTail = 0          ; next free slot (producers)
Global $g_bQueueBusy = False      ; a push is in progress
Global $g_iQueueDropped = 0       ; events lost since the last check

; --- Command queue --------------------------------------------------------------
Global Const $COMMAND_QUEUE_SIZE = 32
Global $g_aCommandQueue[$COMMAND_QUEUE_SIZE][2]
Global $g_iCommandHead = 0
Global $g_iCommandTail = 0
Global $g_bCommandBusy = False
Global $g_iCommandDropped = 0

; =============================================================================
; Event queue
; =============================================================================

; -----------------------------------------------------------------------------
; Adds a window event. Called from hook handlers; must stay tiny.
; Returns False if the event had to be dropped.
; -----------------------------------------------------------------------------
Func _Queue_Push($iType, $hWnd)
    If $g_bQueueBusy Then
        $g_iQueueDropped += 1
        Return False
    EndIf
    $g_bQueueBusy = True
    Local $bAdded = False
    Local $iNext = Mod($g_iQueueTail + 1, $QUEUE_SIZE)
    If $iNext <> $g_iQueueHead Then
        ; Write the entry first, then publish it by advancing the tail.
        $g_aQueue[$g_iQueueTail][0] = $iType
        $g_aQueue[$g_iQueueTail][1] = $hWnd
        $g_iQueueTail = $iNext
        $bAdded = True
    Else
        $g_iQueueDropped += 1 ; queue full
    EndIf
    $g_bQueueBusy = False
    Return $bAdded
EndFunc   ;==>_Queue_Push

; -----------------------------------------------------------------------------
; Removes the oldest event (main loop only). Returns False if the queue is empty.
; -----------------------------------------------------------------------------
Func _Queue_Pop(ByRef $iType, ByRef $hWnd)
    If $g_iQueueHead = $g_iQueueTail Then Return False
    $iType = $g_aQueue[$g_iQueueHead][0]
    $hWnd = $g_aQueue[$g_iQueueHead][1]
    $g_aQueue[$g_iQueueHead][1] = 0
    $g_iQueueHead = Mod($g_iQueueHead + 1, $QUEUE_SIZE)
    Return True
EndFunc   ;==>_Queue_Pop

; Returns the number of dropped events since the last call (main loop only).
Func _Queue_TakeDropped()
    Local $iDropped = $g_iQueueDropped
    If $iDropped > 0 Then $g_iQueueDropped -= $iDropped
    Return $iDropped
EndFunc   ;==>_Queue_TakeDropped

Func _Queue_EventName($iType)
    If $iType < 0 Or $iType >= UBound($EVT_NAMES) Then Return "Unknown(" & $iType & ")"
    Return $EVT_NAMES[$iType]
EndFunc   ;==>_Queue_EventName

; =============================================================================
; Command queue
; =============================================================================

; Adds a hotkey command. Called from hotkey handlers; must stay tiny.
Func _Queue_PushCommand($hWnd, $sAction)
    If $g_bCommandBusy Then
        $g_iCommandDropped += 1
        Return False
    EndIf
    $g_bCommandBusy = True
    Local $bAdded = False
    Local $iNext = Mod($g_iCommandTail + 1, $COMMAND_QUEUE_SIZE)
    If $iNext <> $g_iCommandHead Then
        $g_aCommandQueue[$g_iCommandTail][0] = $hWnd
        $g_aCommandQueue[$g_iCommandTail][1] = $sAction
        $g_iCommandTail = $iNext
        $bAdded = True
    Else
        $g_iCommandDropped += 1
    EndIf
    $g_bCommandBusy = False
    Return $bAdded
EndFunc   ;==>_Queue_PushCommand

; Removes the oldest command (main loop only). Returns False if empty.
Func _Queue_PopCommand(ByRef $hWnd, ByRef $sAction)
    If $g_iCommandHead = $g_iCommandTail Then Return False
    $hWnd = $g_aCommandQueue[$g_iCommandHead][0]
    $sAction = $g_aCommandQueue[$g_iCommandHead][1]
    $g_aCommandQueue[$g_iCommandHead][0] = 0
    $g_iCommandHead = Mod($g_iCommandHead + 1, $COMMAND_QUEUE_SIZE)
    Return True
EndFunc   ;==>_Queue_PopCommand

; Returns the number of dropped commands since the last call (main loop only).
Func _Queue_TakeDroppedCommands()
    Local $iDropped = $g_iCommandDropped
    If $iDropped > 0 Then $g_iCommandDropped -= $iDropped
    Return $iDropped
EndFunc   ;==>_Queue_TakeDroppedCommands
