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

; Until the configuration has decided about the log file, lines are kept in
; memory so that early messages (e.g. config warnings) still reach the file.
Global $g_bLogBuffering = True
Global $g_sLogBuffer = ""

; -----------------------------------------------------------------------------
; Writes one log line with timestamp and level.
; -----------------------------------------------------------------------------
Func _Log($sLevel, $sMessage)
    If $sLevel = "DEBUG" And Not $g_bDebug Then Return
    Local $sLine = @YEAR & "-" & @MON & "-" & @MDAY & " " & @HOUR & ":" & @MIN & ":" & @SEC & "." & @MSEC & _
            " [" & $sLevel & "] " & $sMessage
    ConsoleWrite($sLine & @CRLF)
    If $g_bLogBuffering Then
        $g_sLogBuffer &= $sLine & @CRLF
    ElseIf $g_sLogFile <> "" Then
        FileWriteLine($g_sLogFile, $sLine)
    EndIf
EndFunc   ;==>_Log

; -----------------------------------------------------------------------------
; Sets the log file ("" = console only), writes the lines buffered so far and
; ends buffering.
; -----------------------------------------------------------------------------
Func _Log_SetFile($sFile)
    $g_sLogFile = $sFile
    If $g_sLogFile <> "" And $g_sLogBuffer <> "" Then FileWrite($g_sLogFile, $g_sLogBuffer)
    $g_sLogBuffer = ""
    $g_bLogBuffering = False
EndFunc   ;==>_Log_SetFile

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
