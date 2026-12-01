#include-once
; =============================================================================
; WorkArea.au3
; Determines the area available for tiling (monitor minus taskbar).
;
; The monitor index parameter is part of the interface already so that
; multi-monitor support can be added later without changing callers.
; Version 1 always uses the primary monitor.
; =============================================================================

; -----------------------------------------------------------------------------
; Returns the work area of a monitor as [x, y, width, height] in physical pixels.
; -----------------------------------------------------------------------------
Func _WorkArea_Get($iMonitor = 0)
    #forceref $iMonitor ; v1: only the primary monitor (index 0) is supported
    Local $aArea = _W32_GetPrimaryWorkArea()
    If @error Then
        _LogWarn("SystemParametersInfo(SPI_GETWORKAREA) failed, using full desktop size.")
        Local $aFallback[4] = [0, 0, @DesktopWidth, @DesktopHeight]
        Return $aFallback
    EndIf
    Return $aArea
EndFunc   ;==>_WorkArea_Get

; Number of monitors managed. Always 1 in version 1.
Func _WorkArea_MonitorCount()
    Return 1
EndFunc   ;==>_WorkArea_MonitorCount
