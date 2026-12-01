#include-once
; =============================================================================
; EventQueue.au3
; Ring buffer that decouples the hook callbacks / hotkeys (producers) from
; the main loop (consumer).
;
; Hook handlers and hotkey handlers ONLY push events here. All real work
; (filtering, layout, moving windows) happens in the main loop, which avoids
; reentrancy problems when AutoIt interrupts the script to run a callback.
;
; Each entry: [0] event type ($EVT_*), [1] window handle, [2] data string.
; =============================================================================

; --- Event types ----------------------------------------------------------------
Global Const $EVT_WINDOW_CREATED = 1      ; HSHELL_WINDOWCREATED
Global Const $EVT_WINDOW_DESTROYED = 2    ; HSHELL_WINDOWDESTROYED
Global Const $EVT_WINDOW_ACTIVATED = 3    ; HSHELL_WINDOWACTIVATED / RUDEAPPACTIVATED
Global Const $EVT_WINDOW_REDRAW = 4       ; HSHELL_REDRAW (e.g. title changed)
Global Const $EVT_MOVESIZE_START = 5      ; EVENT_SYSTEM_MOVESIZESTART
Global Const $EVT_MOVESIZE_END = 6        ; EVENT_SYSTEM_MOVESIZEEND
Global Const $EVT_MINIMIZE_START = 7      ; EVENT_SYSTEM_MINIMIZESTART
Global Const $EVT_MINIMIZE_END = 8        ; EVENT_SYSTEM_MINIMIZEEND
Global Const $EVT_CLOAK_CHANGED = 9       ; EVENT_OBJECT_CLOAKED / UNCLOAKED
Global Const $EVT_COMMAND = 10            ; Hotkey command, data = command name

; Names for debug output, indexed by event type.
Global Const $EVT_NAMES[11] = ["?", "WindowCreated", "WindowDestroyed", "WindowActivated", "WindowRedraw", _
        "MoveSizeStart", "MoveSizeEnd", "MinimizeStart", "MinimizeEnd", "CloakChanged", "Command"]

; --- Ring buffer ----------------------------------------------------------------
Global Const $QUEUE_SIZE = 512
Global $g_aQueue[$QUEUE_SIZE][3]
Global $g_iQueueHead = 0          ; next entry to read (consumer)
Global $g_iQueueTail = 0          ; next free slot (producer)
Global $g_bQueueOverflow = False  ; set when events were dropped -> full rescan

; -----------------------------------------------------------------------------
; Adds an event. Called from hook callbacks and hotkey handlers; must stay tiny.
; -----------------------------------------------------------------------------
Func _Queue_Push($iType, $hWnd, $sData = "")
    Local $iNext = Mod($g_iQueueTail + 1, $QUEUE_SIZE)
    If $iNext = $g_iQueueHead Then
        $g_bQueueOverflow = True
        Return False
    EndIf
    ; Write the entry first, then publish it by advancing the tail.
    $g_aQueue[$g_iQueueTail][0] = $iType
    $g_aQueue[$g_iQueueTail][1] = $hWnd
    $g_aQueue[$g_iQueueTail][2] = $sData
    $g_iQueueTail = $iNext
    Return True
EndFunc   ;==>_Queue_Push

; -----------------------------------------------------------------------------
; Removes the oldest event. Returns False if the queue is empty.
; -----------------------------------------------------------------------------
Func _Queue_Pop(ByRef $iType, ByRef $hWnd, ByRef $sData)
    If $g_iQueueHead = $g_iQueueTail Then Return False
    $iType = $g_aQueue[$g_iQueueHead][0]
    $hWnd = $g_aQueue[$g_iQueueHead][1]
    $sData = $g_aQueue[$g_iQueueHead][2]
    $g_aQueue[$g_iQueueHead][1] = 0
    $g_iQueueHead = Mod($g_iQueueHead + 1, $QUEUE_SIZE)
    Return True
EndFunc   ;==>_Queue_Pop

; -----------------------------------------------------------------------------
; Returns True (once) if events were dropped since the last call.
; -----------------------------------------------------------------------------
Func _Queue_TakeOverflow()
    If Not $g_bQueueOverflow Then Return False
    $g_bQueueOverflow = False
    Return True
EndFunc   ;==>_Queue_TakeOverflow

Func _Queue_EventName($iType)
    If $iType < 0 Or $iType >= UBound($EVT_NAMES) Then Return "Unknown(" & $iType & ")"
    Return $EVT_NAMES[$iType]
EndFunc   ;==>_Queue_EventName
