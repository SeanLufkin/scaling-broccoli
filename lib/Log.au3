#include-once
; =============================================================================
; Log.au3
; Minimal logging facility: writes to the console (visible in SciTE or when
; started from a terminal) and optionally to a log file.
;
; Levels: DEBUG, INFO, WARN, ERROR. DEBUG lines are only written when
; $g_bDebug is True (see [General] Debug in the INI file). The log file is
; only used with Debug=1 (Config.au3); when it grows beyond $LOG_MAX_BYTES it
; is renamed to "<name>.old" (replacing an older one) and a new file starts.
; =============================================================================

Global $g_bDebug = False    ; True: DEBUG messages are written as well
Global $g_sLogFile = ""     ; Full path of the log file, "" = console only
Global Const $LOG_MAX_BYTES = 1048576   ; 1 MB
Global Const $LOG_CHECK_EVERY = 100     ; lines between two size checks
Global $g_iLogLinesSinceCheck = 0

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
        $g_iLogLinesSinceCheck += 1
        If $g_iLogLinesSinceCheck >= $LOG_CHECK_EVERY Then __Log_Rotate()
        FileWriteLine($g_sLogFile, $sLine)
    EndIf
EndFunc   ;==>_Log

; -----------------------------------------------------------------------------
; Sets the log file ("" = console only), writes the lines buffered so far and
; ends buffering.
; -----------------------------------------------------------------------------
Func _Log_SetFile($sFile)
    $g_sLogFile = $sFile
    If $g_sLogFile <> "" Then __Log_Rotate()
    If $g_sLogFile <> "" And $g_sLogBuffer <> "" Then FileWrite($g_sLogFile, $g_sLogBuffer)
    $g_sLogBuffer = ""
    $g_bLogBuffering = False
EndFunc   ;==>_Log_SetFile

; Renames the log file to "<name>.old" once it is larger than $LOG_MAX_BYTES,
; so at most about twice that size is kept on disk.
Func __Log_Rotate()
    $g_iLogLinesSinceCheck = 0
    If FileGetSize($g_sLogFile) < $LOG_MAX_BYTES Then Return
    FileMove($g_sLogFile, $g_sLogFile & ".old", 1) ; 1 = overwrite
EndFunc   ;==>__Log_Rotate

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
