#include-once
; =============================================================================
; Log.au3
; Minimal logging facility: writes to the console (visible in SciTE or when
; started from a terminal) and optionally to a log file.
;
; Levels: DEBUG, INFO, WARN, ERROR. DEBUG lines are only written when
; $g_bDebug is True (see [General] Debug in the INI file).
; =============================================================================

Global $g_bDebug = False    ; True: DEBUG messages are written as well
Global $g_sLogFile = ""     ; Full path of the log file, "" = console only

; -----------------------------------------------------------------------------
; Writes one log line with timestamp and level.
; -----------------------------------------------------------------------------
Func _Log($sLevel, $sMessage)
    If $sLevel = "DEBUG" And Not $g_bDebug Then Return
    Local $sLine = @YEAR & "-" & @MON & "-" & @MDAY & " " & @HOUR & ":" & @MIN & ":" & @SEC & "." & @MSEC & _
            " [" & $sLevel & "] " & $sMessage
    ConsoleWrite($sLine & @CRLF)
    If $g_sLogFile <> "" Then FileWriteLine($g_sLogFile, $sLine)
EndFunc   ;==>_Log

; Convenience wrappers ---------------------------------------------------------
Func _LogDebug($sMessage)
    _Log("DEBUG", $sMessage)
EndFunc   ;==>_LogDebug

Func _LogInfo($sMessage)
    _Log("INFO", $sMessage)
EndFunc   ;==>_LogInfo

Func _LogWarn($sMessage)
    _Log("WARN", $sMessage)
EndFunc   ;==>_LogWarn

Func _LogError($sMessage)
    _Log("ERROR", $sMessage)
EndFunc   ;==>_LogError
