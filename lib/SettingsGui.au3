#include-once
; =============================================================================
; SettingsGui.au3
; Settings window: shows and edits everything from TilingWM.ini.
;
;   General  - gaps, debounce timing, restore on exit, logging,
;              border colours of the active / other windows, start with
;              Windows (a shortcut in the Startup folder, see Autostart.au3)
;   Layout   - layout at startup, default main area share and window count,
;              and the current keys of the split hotkeys (issue #25)
;   Hotkeys  - key combination per action, recorded by pressing it
;   Rules    - list of float / tile / ignore rules (order matters), plus
;              the open windows to create a rule from (issue #9)
;
; The window is non-modal and runs in GUI OnEvent mode, so tiling keeps
; working while it is open. Like every other handler, its event functions do
; not touch the window model: "Save" validates the input, writes the INI file
; via _Config_Save() and pushes the "ReloadConfig" command; the main loop then
; reloads and applies the configuration.
;
; Opened by double clicking the tray icon or via the tray menu, or on the
; Hotkeys tab by OK in the message about duplicate hotkeys (issue #22).
; =============================================================================

#include <GUIConstantsEx.au3>
#include <StaticConstants.au3>
#include <Misc.au3> ; _ChooseColor

; --- Win32 / control constants (literal values to avoid extra includes) -------------
Global Const $SET_ES_NUMBER = 0x2000
Global Const $SET_CBS_DROPDOWNLIST = 0x0003
Global Const $SET_WS_VSCROLL = 0x00200000
Global Const $SET_LVS_EX_GRIDLINES = 0x0001
Global Const $SET_LVS_EX_FULLROWSELECT = 0x0020
Global Const $SET_LVM_GETNEXTITEM = 0x100C
Global Const $SET_LVNI_SELECTED = 0x0002
Global Const $SET_ERROR_COLOR = 0xC00000
Global Const $SET_INFO_COLOR = 0x006000
Global Const $SET_SS_SUNKEN = 0x1000

; --- State --------------------------------------------------------------------------
Global $g_hSettingsGui = 0
Global $g_fSettingsScale = 1.0     ; DPI scale factor for coordinates (fallback only)
Global $g_idSetStatus = 0

; --- Geometry (96-DPI units, scaled by Windows, see __Settings_BeginDpiUnaware) --
; Wide rather than tall (issue #26): two columns on every tab. The window
; must fit on 1366x768 and on 1920x1080 at 150 % (1280x720 units).
Global Const $SET_WIN_WIDTH = 840          ; client width
Global Const $SET_COL1_X = 24              ; left column
Global Const $SET_COL2_X = 432             ; right column
Global Const $SET_COL_WIDTH = 384          ; width of a column
Global Const $SET_FIELD_OFFSET = 186       ; input field after its label
Global Const $SET_TAB_MIN_BOTTOM = 492     ; bottom of the tabs (Rules tab content)
Global Const $SET_RULE_ACTIONS = $RULE_ACTION_FLOAT & "|" & $RULE_ACTION_TILE & "|" & $RULE_ACTION_IGNORE
Global $g_sSetLayoutItems = ""     ; "|"-separated layout names for the combo box

; General tab
Global $g_idSetLayout = 0, $g_idSetGap = 0, $g_idSetOuterGap = 0
Global $g_idSetDebounce = 0, $g_idSetDebounceMax = 0
Global $g_idSetRestoreOnExit = 0, $g_idSetDebug = 0, $g_idSetLogFile = 0, $g_idSetNewWindowFocused = 0
; Border colours: input field, preview label, "Pick..." button
Global $g_idSetActiveColor = 0, $g_idSetActivePreview = 0, $g_idSetActivePick = 0
Global $g_idSetInactiveColor = 0, $g_idSetInactivePreview = 0, $g_idSetInactivePick = 0
Global $g_idSetBorderWidth = 0
Global $g_idSetMasterRatio = 0, $g_idSetMasterCount = 0, $g_idSetDropPreview = 0, $g_idSetShowLayoutHint = 0
Global $g_idSetDropAddModifier = 0
Global $g_idSetScratchWidth = 0, $g_idSetScratchHeight = 0 ; scratchpad window size (issue #24)
; Layout tab: actions whose current keys are listed (issue #25), the label
; that shows the key and the row of the action in $g_aHotkeys (-1 = unknown)
Global Const $SET_LAYOUT_KEY_ACTIONS[9] = ["ShrinkMaster", "GrowMaster", "DecMasters", "IncMasters", "ResetLayout", _
        "PreselectRight", "PreselectDown", "ToggleSplit", "NextLayout"]
Global $g_aSetLayoutKeyLabels[1], $g_aSetLayoutKeyRows[1]
$g_aSetLayoutKeyLabels[0] = 0
$g_aSetLayoutKeyRows[0] = -1
; Start with Windows (issue #11): not stored in the INI; the state is the
; shortcut. Only a click on the checkbox makes Save change the shortcut.
Global $g_idSetAutostart = 0, $g_idSetAutostartNote = 0, $g_bSetAutostartTouched = False

; First-start question about autostart (non-modal, issue #11)
Global $g_hAskAutostartGui = 0
; Message about key combinations assigned to more than one action (non-modal, issue #22)
Global $g_hHotkeyConflictGui = 0, $g_idHotkeyConflictText = 0

; Hotkeys tab: per entry of $g_aHotkeys a button that shows the combination
; (click it, then press the keys), a "Clear" button and the value in
; HotKeySet syntax as it will be saved.
Global $g_aSetHotkeyButtons[1], $g_aSetHotkeyClear[1], $g_aSetHotkeyValues[1]
Global $g_aSetHotkeyLabels[1]         ; action name label of each row
; Groups (column 3 of $g_aHotkeys) with a heading, spread over two columns
; (issue #26): heading label per row, 0 if the row is not the first of its
; group (the heading belongs to the group's first row).
Global $g_aSetHotkeyHeads[1]
Global Const $SET_HOTKEY_TOP = 76     ; y of the first group heading (96 DPI)
Global Const $SET_HOTKEY_ROW = 22     ; height of a row
Global Const $SET_HOTKEY_HEAD = 24    ; height of a group heading
; Search field above the rows (issue #23): only the matching rows are shown.
; The field is polled by _Settings_Tick; rows are hidden and moved up, the
; values of hidden rows are kept. Groups without a match are hidden.
Global $g_idSetHotkeySearch = 0, $g_idSetHotkeyNoMatch = 0
Global $g_sSetHotkeySearch = ""       ; search text the rows are filtered by
Global $g_idSetFindAccel = 0          ; dummy control for Ctrl+F
; Recording a combination (issue #3): while a row records, a low-level
; keyboard hook swallows ALL key presses (so neither TilingWM's own hotkeys
; nor Windows shortcuts such as the start menu react) and only remembers the
; first non-modifier key with the modifiers held. The main loop
; (_Settings_Tick) then finishes the recording.
Global Const $SET_RECORD_TIMEOUT_MS = 15000
Global $g_iSetRecordRow = -1          ; row that is recording, -1 = none
Global $g_hSetRecordTimer = 0
Global $g_hSetKeyHook = 0             ; WH_KEYBOARD_LL hook while recording
Global $g_hSetKeyCallback = 0         ; DllCallbackRegister handle (kept)
Global $g_bSetRecCtrl = False, $g_bSetRecAlt = False, $g_bSetRecShift = False, $g_bSetRecWin = False
Global $g_iSetRecordVk = 0            ; recorded key (0 = none yet)
Global $g_iSetRecordMods = 0          ; modifiers held then: 1 Ctrl, 2 Alt, 4 Shift, 8 Win

; Rules tab: working copy of the rules, edited in the window and saved at once
Global $g_aSetRules[1][3], $g_iSetRuleCount = 0
Global $g_aSetRuleItems[1]           ; list view item control IDs
Global $g_idSetRuleList = 0, $g_idSetRuleProcess = 0, $g_idSetRuleClass = 0, $g_idSetRuleAction = 0
; Rules tab: open windows (format of _Filter_ListRuleTargets) and their items
Global $g_aSetWindows[1][3]
$g_aSetWindows[0][0] = 0
Global $g_aSetWindowItems[1]         ; list view item control IDs
Global $g_idSetWindowList = 0
Global $g_idSetTab = 0
Global $g_aSetTabItems[4]               ; tab item control IDs, in this order:
Global Const $SET_HOTKEYS_TAB_INDEX = 2 ; General, Layout, Hotkeys, Rules
Global Const $SET_RULES_TAB_INDEX = 3

; =============================================================================
; Opening / closing
; =============================================================================

; Opens the settings window, or brings it to the front if it is already open.
; $iTab (e.g. $SET_HOTKEYS_TAB_INDEX) selects a tab, -1 keeps the current one.
Func _Settings_Open($iTab = -1)
    If $g_hSettingsGui <> 0 Then
        _Settings_SelectTab($iTab)
        WinActivate($g_hSettingsGui)
        Return
    EndIf

    ; The tabs are as high as their content needs, at least $SET_TAB_MIN_BOTTOM
    ; (the Rules tab); more hotkeys make the window taller (issue #26).
    Local $iTabBottom = _Settings_Max($SET_TAB_MIN_BOTTOM, __Settings_HotkeysBottom() + 12)
    Local $iW = $SET_WIN_WIDTH, $iButtonY = $iTabBottom + 32

    Local $hDpiPrev = __Settings_BeginDpiUnaware()
    $g_hSettingsGui = GUICreate("TilingWM Settings", __Settings_Px($iW), __Settings_Px($iButtonY + 38))
    GUISetOnEvent($GUI_EVENT_CLOSE, "_Settings_OnCancel", $g_hSettingsGui)

    $g_idSetTab = GUICtrlCreateTab(__Settings_Px(8), __Settings_Px(8), __Settings_Px($iW - 16), __Settings_Px($iTabBottom - 8))
    GUICtrlSetOnEvent($g_idSetTab, "_Settings_OnTabChange")
    _Settings_CreateGeneralTab()
    _Settings_CreateLayoutTab()
    _Settings_CreateHotkeysTab()
    _Settings_CreateRulesTab()
    GUICtrlCreateTabItem("") ; end of tab definitions

    $g_idSetStatus = GUICtrlCreateLabel("", __Settings_Px(8), __Settings_Px($iTabBottom + 2), __Settings_Px($iW - 16), __Settings_Px(28)) ; two lines

    Local $idOpenIni = GUICtrlCreateButton("Open INI file", __Settings_Px(8), __Settings_Px($iButtonY), __Settings_Px(100), __Settings_Px(28))
    GUICtrlSetOnEvent($idOpenIni, "_Settings_OnOpenIni")
    GUICtrlSetTip($idOpenIni, "Open TilingWM.ini in the default text editor")
    Local $idDefaults = GUICtrlCreateButton("Defaults", __Settings_Px(116), __Settings_Px($iButtonY), __Settings_Px(80), __Settings_Px(28))
    GUICtrlSetOnEvent($idDefaults, "_Settings_OnDefaults")
    GUICtrlSetTip($idDefaults, "Reset General, Layout and Hotkeys to their default values (rules and autostart stay unchanged)")
    ; Version, small and grey next to the buttons ($APP_VERSION: TilingWM.au3)
    Local $idVersion = GUICtrlCreateLabel("v" & $APP_VERSION, __Settings_Px(204), __Settings_Px($iButtonY + 7), __Settings_Px(60), __Settings_Px(16))
    GUICtrlSetFont($idVersion, 7.5)
    GUICtrlSetColor($idVersion, 0x808080)
    GUICtrlSetTip($idVersion, $APP_NAME & " " & $APP_VERSION)
    Local $idSave = GUICtrlCreateButton("Save", __Settings_Px($iW - 260), __Settings_Px($iButtonY), __Settings_Px(78), __Settings_Px(28))
    GUICtrlSetOnEvent($idSave, "_Settings_OnSave")
    GUICtrlSetTip($idSave, "Save and apply the settings, then close the window")
    Local $idApply = GUICtrlCreateButton("Apply", __Settings_Px($iW - 174), __Settings_Px($iButtonY), __Settings_Px(78), __Settings_Px(28))
    GUICtrlSetOnEvent($idApply, "_Settings_OnApply")
    GUICtrlSetTip($idApply, "Save and apply the settings, keep the window open")
    GUICtrlSetState($idSave, $GUI_DEFBUTTON)
    Local $idCancel = GUICtrlCreateButton("Cancel", __Settings_Px($iW - 88), __Settings_Px($iButtonY), __Settings_Px(78), __Settings_Px(28))
    GUICtrlSetOnEvent($idCancel, "_Settings_OnCancel")

    ; Ctrl+F jumps to the search field of the Hotkeys tab (issue #23).
    $g_idSetFindAccel = GUICtrlCreateDummy()
    GUICtrlSetOnEvent($g_idSetFindAccel, "_Settings_OnFind")
    Local $aAccel[1][2] = [["^f", $g_idSetFindAccel]]
    GUISetAccelerators($aAccel, $g_hSettingsGui)

    _W32_RestoreThreadDpiAwareness($hDpiPrev) ; all windows and controls exist now

    $g_sSetHotkeySearch = ""
    _Settings_LoadCurrentValues()
    _Settings_SelectTab($iTab)
    GUISetState(@SW_SHOW, $g_hSettingsGui)
    _LogDebug("Settings window opened.")
EndFunc   ;==>_Settings_Open

; Shows a tab of the open settings window (-1 = do nothing).
Func _Settings_SelectTab($iTab)
    If $g_hSettingsGui = 0 Or $iTab < 0 Or $iTab >= UBound($g_aSetTabItems) Then Return
    If GUICtrlRead($g_idSetTab) = $iTab Then Return
    _Settings_StopRecording()
    GUICtrlSetState($g_aSetTabItems[$iTab], $GUI_SHOW)
    _Settings_OnTabChange() ; not sent when the tab is changed by code
EndFunc   ;==>_Settings_SelectTab

; Opens the settings window on the Hotkeys tab (OK in the message about
; duplicate hotkeys, issue #22) and says what to do there.
Func _Settings_OpenHotkeysTab()
    _Settings_Open($SET_HOTKEYS_TAB_INDEX)
    _Settings_ClearHotkeySearch() ; all rows visible (issue #23)
    If $g_sHotkeyConflicts <> "" Then _Settings_SetStatus("Some key combinations are assigned to more than one action. " & _
            "Choose another one for one of them, then click Save.", $SET_ERROR_COLOR)
EndFunc   ;==>_Settings_OpenHotkeysTab

Func _Settings_Close()
    _Settings_StopRecording()
    If $g_hSettingsGui = 0 Then Return
    GUIDelete($g_hSettingsGui) ; also destroys all controls
    $g_hSettingsGui = 0
    $g_idSetHotkeySearch = 0
    $g_sSetHotkeySearch = ""
    $g_iSetRuleCount = 0
    ; Forget the control IDs, they are invalid now and may be reused.
    ReDim $g_aSetRuleItems[1]
    $g_aSetRuleItems[0] = 0
    ReDim $g_aSetWindowItems[1]
    $g_aSetWindowItems[0] = 0
    ReDim $g_aSetWindows[1][3]
    $g_aSetWindows[0][0] = 0
    ReDim $g_aSetLayoutKeyLabels[1]
    $g_aSetLayoutKeyLabels[0] = 0
    ReDim $g_aSetLayoutKeyRows[1]
    $g_aSetLayoutKeyRows[0] = -1
EndFunc   ;==>_Settings_Close

; =============================================================================
; Tabs
; =============================================================================

Func _Settings_CreateGeneralTab()
    $g_aSetTabItems[0] = GUICtrlCreateTabItem("General")
    Local $iL = $SET_COL1_X, $iR = $SET_COL2_X, $iW = $SET_COL_WIDTH

    ; Left column: gaps, timing, exit, logging
    $g_idSetGap = _Settings_CreateNumber("Gap between windows (px):", $iL, 48, $CFG_MIN_GAP, $CFG_MAX_GAP)
    $g_idSetOuterGap = _Settings_CreateNumber("Gap to the screen edge (px):", $iL, 82, $CFG_MIN_OUTERGAP, $CFG_MAX_OUTERGAP)
    $g_idSetDebounce = _Settings_CreateNumber("Re-layout delay (ms):", $iL, 116, $CFG_MIN_DEBOUNCE, $CFG_MAX_DEBOUNCE)
    GUICtrlSetTip($g_idSetDebounce, "Quiet time before several window events are merged into one re-layout")
    $g_idSetDebounceMax = _Settings_CreateNumber("Maximum re-layout delay (ms):", $iL, 150, $CFG_MIN_DEBOUNCEMAX, $CFG_MAX_DEBOUNCEMAX)
    GUICtrlSetTip($g_idSetDebounceMax, "Upper limit for the delay while events keep arriving")

    $g_idSetRestoreOnExit = GUICtrlCreateCheckbox("Move tiled windows back to their original position on exit", _
            __Settings_Px($iL), __Settings_Px(190), __Settings_Px($iW), __Settings_Px(20))
    $g_idSetDebug = GUICtrlCreateCheckbox("Debug logging (detailed messages)", __Settings_Px($iL), __Settings_Px(218), __Settings_Px($iW), __Settings_Px(20))

    GUICtrlCreateLabel("Log file:", __Settings_Px($iL), __Settings_Px(256), __Settings_Px($SET_FIELD_OFFSET - 6), __Settings_Px(20))
    $g_idSetLogFile = GUICtrlCreateInput("", __Settings_Px($iL + $SET_FIELD_OFFSET), __Settings_Px(252), __Settings_Px($iW - $SET_FIELD_OFFSET), __Settings_Px(22))
    GUICtrlCreateLabel("Only written with debug logging. File name only (.log/.txt), e.g. TilingWM.log.", _
            __Settings_Px($iL), __Settings_Px(282), __Settings_Px($iW), __Settings_Px(32))

    ; Right column: border colours (issue #2)
    _Settings_CreateColorRow("Active window border:", $iR, 48, $g_idSetActiveColor, $g_idSetActivePreview, $g_idSetActivePick)
    GUICtrlSetTip($g_idSetActiveColor, "Colour of the border around the active window, e.g. #3B82F6. Empty = off.")
    _Settings_CreateColorRow("Other windows border:", $iR, 82, $g_idSetInactiveColor, $g_idSetInactivePreview, $g_idSetInactivePick)
    GUICtrlSetTip($g_idSetInactiveColor, "Border colour of the other managed windows (thin Windows 11 border). Empty = Windows default.")
    $g_idSetBorderWidth = _Settings_CreateNumber("Active border width (px):", $iR, 116, $CFG_MIN_BORDERWIDTH, $CFG_MAX_BORDERWIDTH)
    GUICtrlSetTip($g_idSetBorderWidth, "Frame drawn in the gap around the active window; keep it <= the gap. 0 = only the thin Windows 11 border.")
    GUICtrlCreateLabel("Colours as #RRGGBB. Empty: active = no border, other = Windows default.", _
            __Settings_Px($iR), __Settings_Px(150), __Settings_Px($iW), __Settings_Px(32))

    ; Monitor of new windows (issue #8)
    $g_idSetNewWindowFocused = GUICtrlCreateCheckbox("Open new windows on the monitor of the active window", _
            __Settings_Px($iR), __Settings_Px(190), __Settings_Px($iW), __Settings_Px(20))
    GUICtrlSetTip($g_idSetNewWindowFocused, "Windows that open while TilingWM runs go to the monitor of the last active tiled window, " & _
            "or to an empty monitor chosen with the focus hotkeys or a click on its desktop. " & _
            "Off = where the application opens them.")

    ; Start with Windows (issue #11)
    $g_idSetAutostart = GUICtrlCreateCheckbox("Start TilingWM with Windows", __Settings_Px($iR), __Settings_Px(218), __Settings_Px($iW), __Settings_Px(20))
    GUICtrlSetOnEvent($g_idSetAutostart, "_Settings_OnAutostartClick")
    GUICtrlSetTip($g_idSetAutostart, "Creates the shortcut " & $AUTOSTART_LINK_NAME & " in your Startup folder (shell:startup); " & _
            "unchecking deletes it. No admin rights or registry entries needed.")
    $g_idSetAutostartNote = GUICtrlCreateLabel("", __Settings_Px($iR), __Settings_Px(242), __Settings_Px($iW), __Settings_Px(46))
EndFunc   ;==>_Settings_CreateGeneralTab

; Layout tab (issue #4): layout at startup and the default split parameters.
Func _Settings_CreateLayoutTab()
    $g_aSetTabItems[1] = GUICtrlCreateTabItem("Layout")
    Local $iL = $SET_COL1_X, $iR = $SET_COL2_X, $iW = $SET_COL_WIDTH

    ; Left column: the settings and what the layouts are
    GUICtrlCreateLabel("Layout at startup:", __Settings_Px($iL), __Settings_Px(52), __Settings_Px($SET_FIELD_OFFSET - 6), __Settings_Px(20))
    $g_idSetLayout = GUICtrlCreateCombo("", __Settings_Px($iL + $SET_FIELD_OFFSET), __Settings_Px(48), __Settings_Px(160), __Settings_Px(220), _
            BitOR($SET_CBS_DROPDOWNLIST, $SET_WS_VSCROLL))
    $g_idSetMasterRatio = _Settings_CreateNumber("Main area share (%):", $iL, 82, $CFG_MIN_MASTERRATIO, $CFG_MAX_MASTERRATIO)
    GUICtrlSetTip($g_idSetMasterRatio, "Share of the main area in master-stack, wide and centered-master, and of the first split in fibonacci")
    $g_idSetMasterCount = _Settings_CreateNumber("Windows in the main area:", $iL, 116, $CFG_MIN_MASTERCOUNT, $CFG_MAX_MASTERCOUNT)
    GUICtrlSetTip($g_idSetMasterCount, "Number of windows in the main area of master-stack, wide and centered-master")
    ; On-screen hint (issue #15)
    $g_idSetShowLayoutHint = GUICtrlCreateCheckbox("Show the layout name briefly when it changes", _
            __Settings_Px($iL), __Settings_Px(150), __Settings_Px($iW), __Settings_Px(20))
    GUICtrlSetTip($g_idSetShowLayoutHint, "Shows the new layout, main area share, number of main windows or split direction " & _
            "for about a second in the middle of the monitor.")
    ; Drop preview (issue #10)
    $g_idSetDropPreview = GUICtrlCreateCheckbox("Show where a dragged window will go", _
            __Settings_Px($iL), __Settings_Px(176), __Settings_Px($iW), __Settings_Px(20))
    GUICtrlSetTip($g_idSetDropPreview, "While a tiled window is dragged, highlight the tile it would swap with, " & _
            "or the monitor it would join, if the mouse is released there.")
    ; Add to another monitor instead of swapping (issue #20)
    GUICtrlCreateLabel("Key to add instead of swap:", __Settings_Px($iL), __Settings_Px(210), __Settings_Px($SET_FIELD_OFFSET - 6), __Settings_Px(20))
    $g_idSetDropAddModifier = GUICtrlCreateCombo("", __Settings_Px($iL + $SET_FIELD_OFFSET), __Settings_Px(206), __Settings_Px(100), __Settings_Px(120), $SET_CBS_DROPDOWNLIST)
    GUICtrlSetTip($g_idSetDropAddModifier, "Hold this key while releasing a dragged window over a window on another monitor: " & _
            "the dragged window is added to that monitor by its layout instead of swapping places. Off = always swap.")
    ; Scratchpad window size (issue #24)
    $g_idSetScratchWidth = _Settings_CreateNumber("Scratchpad width (%):", $iL, 240, $CFG_MIN_SCRATCHWIDTH, $CFG_MAX_SCRATCHWIDTH)
    GUICtrlSetTip($g_idSetScratchWidth, "Width of a shown scratchpad window in percent of the work area " & _
            "(it is always centred on the monitor of the active window)")
    $g_idSetScratchHeight = _Settings_CreateNumber("Scratchpad height (%):", $iL, 274, $CFG_MIN_SCRATCHHEIGHT, $CFG_MAX_SCRATCHHEIGHT)
    GUICtrlSetTip($g_idSetScratchHeight, "Height of a shown scratchpad window in percent of the work area")

    GUICtrlCreateLabel( _
            "Layouts: fibonacci, master-stack (main area left), wide (main area on top), centered-master " & _
            "(main area in the middle), columns, rows, grid, monocle (one window at a time, full size) and " & _
            "manual (you choose where the next window goes)." & @CRLF & @CRLF & _
            "The main area share and the number of windows in it are used at startup and when the split is reset.", _
            __Settings_Px($iL), __Settings_Px(316), __Settings_Px($iW), __Settings_Px(150))

    ; Right column: current keys of the split and manual-layout actions
    ; (issue #25). They follow the Hotkeys tab, including unsaved changes
    ; (_Settings_SetHotkey).
    GUICtrlCreateLabel("While TilingWM runs, the split can be changed with these hotkeys or by resizing " & _
            "a tiled window with the mouse:", __Settings_Px($iR), __Settings_Px(48), __Settings_Px($iW), __Settings_Px(32))
    Local $iCount = UBound($SET_LAYOUT_KEY_ACTIONS), $iY
    ReDim $g_aSetLayoutKeyLabels[$iCount]
    ReDim $g_aSetLayoutKeyRows[$iCount]
    For $i = 0 To $iCount - 1
        $iY = __Settings_Px(88 + $i * 21)
        $g_aSetLayoutKeyRows[$i] = __Settings_HotkeyActionRow($SET_LAYOUT_KEY_ACTIONS[$i])
        GUICtrlCreateLabel(($g_aSetLayoutKeyRows[$i] >= 0 ? $g_aHotkeys[$g_aSetLayoutKeyRows[$i]][2] : $SET_LAYOUT_KEY_ACTIONS[$i]), _
                __Settings_Px($iR + 12), $iY, __Settings_Px(214), __Settings_Px(18))
        $g_aSetLayoutKeyLabels[$i] = GUICtrlCreateLabel("", __Settings_Px($iR + 230), $iY, __Settings_Px($iW - 230), __Settings_Px(18))
    Next
    GUICtrlCreateLabel("Change the keys in the Hotkeys tab.", __Settings_Px($iR), __Settings_Px(88 + $iCount * 21 + 8), __Settings_Px($iW), __Settings_Px(18))
EndFunc   ;==>_Settings_CreateLayoutTab

; Label + colour input + preview + "Pick..." button (IDs returned via ByRef).
; $iX, $iY: column and row in 96-DPI units (not yet scaled).
Func _Settings_CreateColorRow($sLabel, $iX, $iY, ByRef $idInput, ByRef $idPreview, ByRef $idPick)
    Local $iF = $iX + $SET_FIELD_OFFSET
    GUICtrlCreateLabel($sLabel, __Settings_Px($iX), __Settings_Px($iY + 4), __Settings_Px($SET_FIELD_OFFSET - 6), __Settings_Px(20))
    $idInput = GUICtrlCreateInput("", __Settings_Px($iF), __Settings_Px($iY), __Settings_Px(84), __Settings_Px(22))
    GUICtrlSetOnEvent($idInput, "_Settings_OnColorEdited")
    $idPreview = GUICtrlCreateLabel("", __Settings_Px($iF + 92), __Settings_Px($iY), __Settings_Px(32), __Settings_Px(22), $SET_SS_SUNKEN)
    $idPick = GUICtrlCreateButton("Pick...", __Settings_Px($iF + 132), __Settings_Px($iY - 1), __Settings_Px(66), __Settings_Px(24))
    GUICtrlSetOnEvent($idPick, "_Settings_OnPickColor")
EndFunc   ;==>_Settings_CreateColorRow

; Label + number input with up/down control. Returns the input control ID.
; $iX, $iY: column and row in 96-DPI units (not yet scaled).
Func _Settings_CreateNumber($sLabel, $iX, $iY, $iMin, $iMax)
    GUICtrlCreateLabel($sLabel, __Settings_Px($iX), __Settings_Px($iY + 4), __Settings_Px($SET_FIELD_OFFSET - 6), __Settings_Px(20))
    Local $idInput = GUICtrlCreateInput("", __Settings_Px($iX + $SET_FIELD_OFFSET), __Settings_Px($iY), __Settings_Px(90), __Settings_Px(22), $SET_ES_NUMBER)
    Local $idUpDown = GUICtrlCreateUpdown($idInput)
    GUICtrlSetLimit($idUpDown, $iMax, $iMin)
    Return $idInput
EndFunc   ;==>_Settings_CreateNumber

Func _Settings_CreateHotkeysTab()
    $g_aSetTabItems[2] = GUICtrlCreateTabItem("Hotkeys")
    ; Search (issue #23); created first, so Tab moves on to the first visible row.
    GUICtrlCreateLabel("Search:", __Settings_Px($SET_COL1_X), __Settings_Px(44), __Settings_Px(50), __Settings_Px(20))
    $g_idSetHotkeySearch = GUICtrlCreateInput("", __Settings_Px($SET_COL1_X + 52), __Settings_Px(40), __Settings_Px($SET_COL_WIDTH - 52), __Settings_Px(22))
    GUICtrlSetTip($g_idSetHotkeySearch, "Shows only the actions whose name, key combination or group contains all words, " & _
            "e.g. ""float"" or ""ctrl+alt+f"". Ctrl+F jumps here, Esc clears the field.")
    _Settings_SetCueBanner($g_idSetHotkeySearch, "Search actions or keys (Ctrl+F)")
    GUICtrlCreateLabel("Click a field and press the new key combination (Esc cancels, Backspace or " & _
            """Clear"" disables the hotkey).", __Settings_Px($SET_COL2_X), __Settings_Px(38), __Settings_Px($SET_COL_WIDTH), __Settings_Px(30))
    Local $iHotkeyCount = UBound($g_aHotkeys)
    ReDim $g_aSetHotkeyButtons[$iHotkeyCount]
    ReDim $g_aSetHotkeyClear[$iHotkeyCount]
    ReDim $g_aSetHotkeyValues[$iHotkeyCount]
    ReDim $g_aSetHotkeyLabels[$iHotkeyCount]
    ReDim $g_aSetHotkeyHeads[$iHotkeyCount]
    For $i = 0 To $iHotkeyCount - 1
        ; Group heading before the first row of a group (issue #26)
        $g_aSetHotkeyHeads[$i] = 0
        If $i = 0 Or $g_aHotkeys[$i][3] <> $g_aHotkeys[$i - 1][3] Then
            $g_aSetHotkeyHeads[$i] = GUICtrlCreateLabel($g_aHotkeys[$i][3], 0, 0, 1, 1)
            GUICtrlSetFont($g_aSetHotkeyHeads[$i], 8.5, 700)
        EndIf
        $g_aSetHotkeyLabels[$i] = GUICtrlCreateLabel(__Settings_HotkeyLabel($g_aHotkeys[$i][2], $g_aHotkeys[$i][3]) & ":", 0, 0, 1, 1)
        $g_aSetHotkeyButtons[$i] = GUICtrlCreateButton("", 0, 0, 1, 1)
        GUICtrlSetOnEvent($g_aSetHotkeyButtons[$i], "_Settings_OnHotkeyClick")
        $g_aSetHotkeyClear[$i] = GUICtrlCreateButton("Clear", 0, 0, 1, 1)
        GUICtrlSetOnEvent($g_aSetHotkeyClear[$i], "_Settings_OnHotkeyClear")
        $g_aSetHotkeyValues[$i] = ""
    Next
    $g_idSetHotkeyNoMatch = GUICtrlCreateLabel("", __Settings_Px($SET_COL1_X), __Settings_Px($SET_HOTKEY_TOP + 4), __Settings_Px($SET_WIN_WIDTH - 48), __Settings_Px(18))
    GUICtrlSetColor($g_idSetHotkeyNoMatch, $SET_ERROR_COLOR)
    __Settings_PlaceHotkeyRows() ; all rows; the filter runs again when the tab is shown
EndFunc   ;==>_Settings_CreateHotkeysTab

; Description without a prefix that repeats the group heading
; ("Manual: next window below" under "Manual layout").
Func __Settings_HotkeyLabel($sText, $sGroup)
    Local $sPrefix = StringRegExpReplace($sGroup, " .*", "") & ": "
    If StringLeft($sText, StringLen($sPrefix)) <> $sPrefix Then Return $sText
    Local $sRest = StringMid($sText, StringLen($sPrefix) + 1)
    Return StringUpper(StringLeft($sRest, 1)) & StringMid($sRest, 2)
EndFunc   ;==>__Settings_HotkeyLabel

; Bottom of the hotkey columns with all rows shown (96-DPI units), the same
; arithmetic as __Settings_PlaceHotkeyRows. Decides the height of the window.
Func __Settings_HotkeysBottom()
    Local $iRows = UBound($g_aHotkeys)
    Local $iSecond = _Hotkey_SecondColumnStart($g_aHotkeys, $SET_HOTKEY_ROW, $SET_HOTKEY_HEAD)
    Local $iLeft = $iSecond * $SET_HOTKEY_ROW + _Hotkey_GroupCount($g_aHotkeys, 0, $iSecond) * $SET_HOTKEY_HEAD
    Local $iRight = ($iRows - $iSecond) * $SET_HOTKEY_ROW + _Hotkey_GroupCount($g_aHotkeys, $iSecond, $iRows) * $SET_HOTKEY_HEAD
    Return $SET_HOTKEY_TOP + _Settings_Max($iLeft, $iRight)
EndFunc   ;==>__Settings_HotkeysBottom

; Places the rows matching $g_sSetHotkeySearch (all if it is empty) in their
; groups, spread over two columns (issues #23, #26). Only moves controls;
; returns the number of rows placed.
Func __Settings_PlaceHotkeyRows()
    Local $iCount = UBound($g_aHotkeys)
    Local $aVisible[_Settings_Max(1, $iCount)][4], $aRow[_Settings_Max(1, $iCount)], $n = 0
    For $i = 0 To $iCount - 1
        If Not _Hotkey_MatchesSearch($g_sSetHotkeySearch, $g_aHotkeys[$i][0], $g_aHotkeys[$i][2], $g_aSetHotkeyValues[$i], $g_aHotkeys[$i][3]) Then ContinueLoop
        $aVisible[$n][3] = $g_aHotkeys[$i][3]
        $aRow[$n] = $i
        $n += 1
    Next
    If $n > 0 Then ReDim $aVisible[$n][4]
    Local $iSecond = ($n > 0 ? _Hotkey_SecondColumnStart($aVisible, $SET_HOTKEY_ROW, $SET_HOTKEY_HEAD) : 0)
    Local $iX = $SET_COL1_X, $iY = $SET_HOTKEY_TOP, $iW = $SET_COL_WIDTH, $iRow, $iHead
    For $k = 0 To $n - 1
        $iRow = $aRow[$k]
        If $k = $iSecond Then
            $iX = $SET_COL2_X
            $iY = $SET_HOTKEY_TOP
        EndIf
        If $k = 0 Or $aVisible[$k][3] <> $aVisible[$k - 1][3] Then
            ; Heading of this group: it belongs to the group's first row.
            $iHead = $iRow
            While $iHead > 0 And $g_aSetHotkeyHeads[$iHead] = 0
                $iHead -= 1
            WEnd
            GUICtrlSetPos($g_aSetHotkeyHeads[$iHead], __Settings_Px($iX), __Settings_Px($iY + 6), __Settings_Px($iW), __Settings_Px(16))
            $iY += $SET_HOTKEY_HEAD
        EndIf
        GUICtrlSetPos($g_aSetHotkeyLabels[$iRow], __Settings_Px($iX + 8), __Settings_Px($iY + 3), __Settings_Px($iW - 196), __Settings_Px(18))
        GUICtrlSetPos($g_aSetHotkeyButtons[$iRow], __Settings_Px($iX + $iW - 182), __Settings_Px($iY), __Settings_Px(132), __Settings_Px(20))
        GUICtrlSetPos($g_aSetHotkeyClear[$iRow], __Settings_Px($iX + $iW - 46), __Settings_Px($iY), __Settings_Px(46), __Settings_Px(20))
        $iY += $SET_HOTKEY_ROW
    Next
    Return $n
EndFunc   ;==>__Settings_PlaceHotkeyRows

; Shows only the rows matching $g_sSetHotkeySearch, without gaps (issue #23).
; Only hides and moves controls; the values of hidden rows are kept.
Func _Settings_ApplyHotkeyFilter()
    If $g_hSettingsGui = 0 Then Return
    Local $bOnTab = (GUICtrlRead($g_idSetTab) = $SET_HOTKEYS_TAB_INDEX)
    Local $iSlots = __Settings_PlaceHotkeyRows()
    Local $iCount = UBound($g_aHotkeys), $iState, $iHead = 0
    Local $aHeadShow[_Settings_Max(1, $iCount)] ; per heading row: a row of its group is shown
    For $i = 0 To $iCount - 1
        If $g_aSetHotkeyHeads[$i] <> 0 Then $iHead = $i
        $iState = $GUI_HIDE
        If $bOnTab And _Hotkey_MatchesSearch($g_sSetHotkeySearch, $g_aHotkeys[$i][0], $g_aHotkeys[$i][2], $g_aSetHotkeyValues[$i], $g_aHotkeys[$i][3]) Then
            $iState = $GUI_SHOW
            $aHeadShow[$iHead] = True
        EndIf
        GUICtrlSetState($g_aSetHotkeyLabels[$i], $iState)
        GUICtrlSetState($g_aSetHotkeyButtons[$i], $iState)
        GUICtrlSetState($g_aSetHotkeyClear[$i], $iState)
    Next
    ; Group headings (issue #26): only groups with a shown row.
    For $i = 0 To $iCount - 1
        If $g_aSetHotkeyHeads[$i] <> 0 Then GUICtrlSetState($g_aSetHotkeyHeads[$i], ($aHeadShow[$i] ? $GUI_SHOW : $GUI_HIDE))
    Next
    If $iSlots = 0 Then
        GUICtrlSetData($g_idSetHotkeyNoMatch, "No hotkey matches """ & StringStripWS($g_sSetHotkeySearch, 7) & """.")
    Else
        GUICtrlSetData($g_idSetHotkeyNoMatch, "")
    EndIf
EndFunc   ;==>_Settings_ApplyHotkeyFilter

; Called by _Settings_Tick: filters the rows when the search text changed.
Func _Settings_CheckHotkeySearch()
    If $g_hSettingsGui = 0 Or $g_idSetHotkeySearch = 0 Then Return
    Local $sSearch = GUICtrlRead($g_idSetHotkeySearch)
    If $sSearch == $g_sSetHotkeySearch Then Return
    $g_sSetHotkeySearch = $sSearch
    _Settings_StopRecording()
    _Settings_ApplyHotkeyFilter()
EndFunc   ;==>_Settings_CheckHotkeySearch

; Empties the search field and shows all rows.
Func _Settings_ClearHotkeySearch()
    If $g_hSettingsGui = 0 Then Return
    GUICtrlSetData($g_idSetHotkeySearch, "")
    $g_sSetHotkeySearch = ""
    _Settings_ApplyHotkeyFilter()
EndFunc   ;==>_Settings_ClearHotkeySearch

; Ctrl+F: Hotkeys tab, focus and select the search text.
Func _Settings_OnFind()
    _Settings_StopRecording()
    _Settings_SelectTab($SET_HOTKEYS_TAB_INDEX)
    GUICtrlSetState($g_idSetHotkeySearch, $GUI_FOCUS)
    GUICtrlSendMsg($g_idSetHotkeySearch, 0x00B1, 0, -1) ; EM_SETSEL: select all
EndFunc   ;==>_Settings_OnFind

; Grey hint text shown in an empty input field (EM_SETCUEBANNER).
Func _Settings_SetCueBanner($idInput, $sText)
    DllCall("user32.dll", "lresult", "SendMessageW", "hwnd", GUICtrlGetHandle($idInput), "uint", 0x1501, "wparam", 1, "wstr", $sText)
EndFunc   ;==>_Settings_SetCueBanner

Func _Settings_CreateRulesTab()
    $g_aSetTabItems[3] = GUICtrlCreateTabItem("Rules")
    Local $iL = $SET_COL1_X, $iW = $SET_WIN_WIDTH - 48 ; full width
    GUICtrlCreateLabel("Rules are checked from top to bottom, the first match wins. " & _
            "Wildcards * and ? are allowed, case is ignored. Changes apply to open windows too.", _
            __Settings_Px($iL), __Settings_Px(40), __Settings_Px($iW), __Settings_Px(30))

    $g_idSetRuleList = GUICtrlCreateListView("Process|Class|Action", __Settings_Px($iL), __Settings_Px(72), __Settings_Px($iW), __Settings_Px(140))
    GUICtrlSendMsg($g_idSetRuleList, 0x1036, 0, BitOR($SET_LVS_EX_GRIDLINES, $SET_LVS_EX_FULLROWSELECT)) ; LVM_SETEXTENDEDLISTVIEWSTYLE
    GUICtrlSendMsg($g_idSetRuleList, 0x101E, 0, __Settings_Px(300)) ; LVM_SETCOLUMNWIDTH column 0
    GUICtrlSendMsg($g_idSetRuleList, 0x101E, 1, __Settings_Px(370)) ; column 1
    GUICtrlSendMsg($g_idSetRuleList, 0x101E, 2, __Settings_Px(90))  ; column 2

    ; Fields of a rule in one row, the buttons below
    GUICtrlCreateLabel("Process:", __Settings_Px($iL), __Settings_Px(226), __Settings_Px(54), __Settings_Px(20))
    $g_idSetRuleProcess = GUICtrlCreateInput("", __Settings_Px($iL + 56), __Settings_Px(222), __Settings_Px(220), __Settings_Px(22))
    GUICtrlSetTip($g_idSetRuleProcess, "Executable name, e.g. firefox.exe (empty = any)")
    GUICtrlCreateLabel("Class:", __Settings_Px($iL + 290), __Settings_Px(226), __Settings_Px(42), __Settings_Px(20))
    $g_idSetRuleClass = GUICtrlCreateInput("", __Settings_Px($iL + 334), __Settings_Px(222), __Settings_Px(260), __Settings_Px(22))
    GUICtrlSetTip($g_idSetRuleClass, "Window class, e.g. MozillaWindowClass (empty = any)")
    GUICtrlCreateLabel("Action:", __Settings_Px($iL + 608), __Settings_Px(226), __Settings_Px(46), __Settings_Px(20))
    $g_idSetRuleAction = GUICtrlCreateCombo("", __Settings_Px($iL + 656), __Settings_Px(222), __Settings_Px($iW - 656), __Settings_Px(120), $SET_CBS_DROPDOWNLIST)
    _Settings_SetComboItems($g_idSetRuleAction, $SET_RULE_ACTIONS, $RULE_ACTION_FLOAT)

    Local $idAdd = GUICtrlCreateButton("Add", __Settings_Px($iL), __Settings_Px(254), __Settings_Px(76), __Settings_Px(26))
    GUICtrlSetOnEvent($idAdd, "_Settings_OnRuleAdd")
    Local $idUpdate = GUICtrlCreateButton("Update", __Settings_Px($iL + 82), __Settings_Px(254), __Settings_Px(76), __Settings_Px(26))
    GUICtrlSetOnEvent($idUpdate, "_Settings_OnRuleUpdate")
    GUICtrlSetTip($idUpdate, "Replace the selected rule with the values above")
    Local $idRemove = GUICtrlCreateButton("Remove", __Settings_Px($iL + 164), __Settings_Px(254), __Settings_Px(76), __Settings_Px(26))
    GUICtrlSetOnEvent($idRemove, "_Settings_OnRuleRemove")
    Local $idUp = GUICtrlCreateButton("Move up", __Settings_Px($iL + 262), __Settings_Px(254), __Settings_Px(80), __Settings_Px(26))
    GUICtrlSetOnEvent($idUp, "_Settings_OnRuleUp")
    Local $idDown = GUICtrlCreateButton("Move down", __Settings_Px($iL + 348), __Settings_Px(254), __Settings_Px(80), __Settings_Px(26))
    GUICtrlSetOnEvent($idDown, "_Settings_OnRuleDown")

    ; Open windows (issue #9): pick a window instead of typing its names.
    GUICtrlCreateLabel("Open windows - select one to fill in its process and class:", _
            __Settings_Px($iL), __Settings_Px(296), __Settings_Px($iW), __Settings_Px(18))
    $g_idSetWindowList = GUICtrlCreateListView("Window|Process|Class", __Settings_Px($iL), __Settings_Px(316), __Settings_Px($iW), __Settings_Px(130))
    GUICtrlSendMsg($g_idSetWindowList, 0x1036, 0, BitOR($SET_LVS_EX_GRIDLINES, $SET_LVS_EX_FULLROWSELECT)) ; LVM_SETEXTENDEDLISTVIEWSTYLE
    GUICtrlSendMsg($g_idSetWindowList, 0x101E, 0, __Settings_Px(330)) ; LVM_SETCOLUMNWIDTH column 0
    GUICtrlSendMsg($g_idSetWindowList, 0x101E, 1, __Settings_Px(190)) ; column 1
    GUICtrlSendMsg($g_idSetWindowList, 0x101E, 2, __Settings_Px(240)) ; column 2
    Local $idAddWindow = GUICtrlCreateButton("Add as rule", __Settings_Px($iL), __Settings_Px(454), __Settings_Px(100), __Settings_Px(26))
    GUICtrlSetOnEvent($idAddWindow, "_Settings_OnWindowAddRule")
    GUICtrlSetTip($idAddWindow, "Add a rule for the selected window with the action chosen above (float by default)")
    Local $idRefresh = GUICtrlCreateButton("Refresh", __Settings_Px($iL + 106), __Settings_Px(454), __Settings_Px(80), __Settings_Px(26))
    GUICtrlSetOnEvent($idRefresh, "_Settings_OnWindowRefresh")
    GUICtrlSetTip($idRefresh, "Read the list of open windows again")
EndFunc   ;==>_Settings_CreateRulesTab

; =============================================================================
; Filling the controls
; =============================================================================

; Copies the configuration currently in use into the controls.
Func _Settings_LoadCurrentValues()
    $g_sSetLayoutItems = ""
    For $i = 0 To _Layout_Count() - 1
        $g_sSetLayoutItems &= ($i > 0 ? "|" : "") & _Layout_GetName($i)
    Next
    Local $sCurrent = _Layout_GetName($g_iLayoutIndex)
    If _Layout_Find($g_sLayoutName) >= 0 Then $sCurrent = $g_sLayoutName
    _Settings_SetComboItems($g_idSetLayout, $g_sSetLayoutItems, $sCurrent)
    GUICtrlSetData($g_idSetMasterRatio, $g_iMasterRatioPct)
    GUICtrlSetData($g_idSetMasterCount, $g_iMasterCount)
    GUICtrlSetState($g_idSetDropPreview, ($g_bDropPreview ? $GUI_CHECKED : $GUI_UNCHECKED))
    GUICtrlSetState($g_idSetShowLayoutHint, ($g_bShowLayoutHint ? $GUI_CHECKED : $GUI_UNCHECKED))
    _Settings_SetComboItems($g_idSetDropAddModifier, $CFG_DROPMOD_LABELS, _Config_DropModifierLabel($g_sDropAddModifier))
    GUICtrlSetData($g_idSetScratchWidth, $g_iScratchWidthPct)
    GUICtrlSetData($g_idSetScratchHeight, $g_iScratchHeightPct)

    GUICtrlSetState($g_idSetNewWindowFocused, ($g_sNewWindowMonitor = $CFG_NEWWINDOW_FOCUSED ? $GUI_CHECKED : $GUI_UNCHECKED))
    _Settings_LoadAutostart()
    _Settings_SetGeneral($g_iGap, $g_iOuterGap, $g_iDebounceMs, $g_iDebounceMaxMs, $g_bRestoreOnExit, $g_bDebug, $g_sLogFileSetting, _
            $g_sActiveBorderColor, $g_sInactiveBorderColor, $g_iBorderWidth)
    For $i = 0 To UBound($g_aHotkeys) - 1
        _Settings_SetHotkey($i, $g_aHotkeys[$i][1])
    Next

    ; Working copy of the rules.
    $g_iSetRuleCount = 0
    ReDim $g_aSetRules[_Settings_Max(1, $g_iRuleCount)][3]
    For $i = 0 To $g_iRuleCount - 1
        $g_aSetRules[$i][0] = $g_aRules[$i][0]
        $g_aSetRules[$i][1] = $g_aRules[$i][1]
        $g_aSetRules[$i][2] = $g_aRules[$i][2]
    Next
    $g_iSetRuleCount = $g_iRuleCount
    _Settings_RefreshRuleList(-1)
    _Settings_RefreshWindowList()
    _Settings_SetStatus("", $SET_INFO_COLOR)
EndFunc   ;==>_Settings_LoadCurrentValues

; Shows whether the autostart shortcut exists, and a note if it starts
; another copy of TilingWM (e.g. after moving the folder).
Func _Settings_LoadAutostart()
    Local $bEnabled = _Autostart_IsEnabled()
    GUICtrlSetState($g_idSetAutostart, ($bEnabled ? $GUI_CHECKED : $GUI_UNCHECKED))
    $g_bSetAutostartTouched = False
    Local $sNote = ""
    If $bEnabled And Not _Autostart_PointsHere() Then
        $sNote = "The shortcut starts another copy: " & _Autostart_Target() & _
                ". Uncheck and check the box, then Save, to start this copy."
    EndIf
    GUICtrlSetColor($g_idSetAutostartNote, $SET_ERROR_COLOR)
    GUICtrlSetData($g_idSetAutostartNote, $sNote)
EndFunc   ;==>_Settings_LoadAutostart

Func _Settings_OnAutostartClick()
    $g_bSetAutostartTouched = True
    _Settings_SetStatus("Click Save or Apply to " & _
            (BitAND(GUICtrlRead($g_idSetAutostart), $GUI_CHECKED) ? "create" : "delete") & " the autostart shortcut.", $SET_INFO_COLOR)
EndFunc   ;==>_Settings_OnAutostartClick

Func _Settings_SetGeneral($iGap, $iOuterGap, $iDebounce, $iDebounceMax, $bRestoreOnExit, $bDebug, $sLogFile, $sActiveColor, $sInactiveColor, $iBorderWidth)
    GUICtrlSetData($g_idSetGap, $iGap)
    GUICtrlSetData($g_idSetOuterGap, $iOuterGap)
    GUICtrlSetData($g_idSetDebounce, $iDebounce)
    GUICtrlSetData($g_idSetDebounceMax, $iDebounceMax)
    GUICtrlSetState($g_idSetRestoreOnExit, ($bRestoreOnExit ? $GUI_CHECKED : $GUI_UNCHECKED))
    GUICtrlSetState($g_idSetDebug, ($bDebug ? $GUI_CHECKED : $GUI_UNCHECKED))
    GUICtrlSetData($g_idSetLogFile, $sLogFile)
    GUICtrlSetData($g_idSetActiveColor, $sActiveColor)
    GUICtrlSetData($g_idSetInactiveColor, $sInactiveColor)
    GUICtrlSetData($g_idSetBorderWidth, $iBorderWidth)
    _Settings_UpdateColorPreviews()
EndFunc   ;==>_Settings_SetGeneral

; Shows the entered colours in the preview boxes (empty/invalid = no colour).
Func _Settings_UpdateColorPreviews()
    _Settings_UpdateColorPreview($g_idSetActiveColor, $g_idSetActivePreview)
    _Settings_UpdateColorPreview($g_idSetInactiveColor, $g_idSetInactivePreview)
EndFunc   ;==>_Settings_UpdateColorPreviews

Func _Settings_UpdateColorPreview($idInput, $idPreview)
    Local $sColor = _Config_NormalizeColor(GUICtrlRead($idInput))
    Local $bInvalid = (@error <> 0)
    If $bInvalid Or $sColor = "" Then
        GUICtrlSetBkColor($idPreview, $GUI_BKCOLOR_TRANSPARENT)
        GUICtrlSetData($idPreview, ($bInvalid ? "?" : ""))
    Else
        GUICtrlSetBkColor($idPreview, _Config_ColorToRgb($sColor))
        GUICtrlSetData($idPreview, "")
    EndIf
EndFunc   ;==>_Settings_UpdateColorPreview

; Rebuilds the rule list view from the working copy and selects $iSelect.
Func _Settings_RefreshRuleList($iSelect)
    For $i = 0 To UBound($g_aSetRuleItems) - 1
        If $g_aSetRuleItems[$i] Then GUICtrlDelete($g_aSetRuleItems[$i])
    Next
    ReDim $g_aSetRuleItems[_Settings_Max(1, $g_iSetRuleCount)]
    $g_aSetRuleItems[0] = 0
    For $i = 0 To $g_iSetRuleCount - 1
        $g_aSetRuleItems[$i] = GUICtrlCreateListViewItem($g_aSetRules[$i][0] & "|" & $g_aSetRules[$i][1] & "|" & $g_aSetRules[$i][2], $g_idSetRuleList)
        GUICtrlSetOnEvent($g_aSetRuleItems[$i], "_Settings_OnRuleSelected")
    Next
    If $iSelect >= 0 And $iSelect < $g_iSetRuleCount Then GUICtrlSetState($g_aSetRuleItems[$iSelect], $GUI_FOCUS)
EndFunc   ;==>_Settings_RefreshRuleList

; Reads the open windows again and rebuilds their list view.
Func _Settings_RefreshWindowList()
    For $i = 0 To UBound($g_aSetWindowItems) - 1
        If $g_aSetWindowItems[$i] Then GUICtrlDelete($g_aSetWindowItems[$i])
    Next
    $g_aSetWindows = _Filter_ListRuleTargets()
    Local $iCount = $g_aSetWindows[0][0]
    ReDim $g_aSetWindowItems[_Settings_Max(1, $iCount)]
    $g_aSetWindowItems[0] = 0
    Local $sTitle
    For $i = 1 To $iCount
        ; "|" separates the columns of a list view item.
        $sTitle = StringReplace($g_aSetWindows[$i][0], "|", "/")
        If StringLen($sTitle) > 100 Then $sTitle = StringLeft($sTitle, 97) & "..."
        $g_aSetWindowItems[$i - 1] = GUICtrlCreateListViewItem($sTitle & "|" & $g_aSetWindows[$i][1] & "|" & $g_aSetWindows[$i][2], $g_idSetWindowList)
        GUICtrlSetOnEvent($g_aSetWindowItems[$i - 1], "_Settings_OnWindowSelected")
    Next
EndFunc   ;==>_Settings_RefreshWindowList

; Row in $g_aSetWindows (1-based) of the selected open window, or 0.
Func _Settings_GetSelectedWindow()
    Local $iIndex = GUICtrlSendMsg($g_idSetWindowList, $SET_LVM_GETNEXTITEM, -1, $SET_LVNI_SELECTED)
    If $iIndex < 0 Or $iIndex >= $g_aSetWindows[0][0] Then Return 0
    Return $iIndex + 1
EndFunc   ;==>_Settings_GetSelectedWindow

; Index of the selected rule or -1.
Func _Settings_GetSelectedRule()
    Return GUICtrlSendMsg($g_idSetRuleList, $SET_LVM_GETNEXTITEM, -1, $SET_LVNI_SELECTED)
EndFunc   ;==>_Settings_GetSelectedRule

; Replaces all items of a combo box and selects one. (GUICtrlSetData without
; the leading "|" would ADD items instead of replacing them.)
Func _Settings_SetComboItems($idCombo, $sItems, $sSelect)
    GUICtrlSetData($idCombo, "|" & $sItems, $sSelect)
EndFunc   ;==>_Settings_SetComboItems

Func _Settings_SetStatus($sText, $iColor)
    GUICtrlSetColor($g_idSetStatus, $iColor)
    GUICtrlSetData($g_idSetStatus, $sText)
EndFunc   ;==>_Settings_SetStatus

; =============================================================================
; Event handlers - rules
; =============================================================================

Func _Settings_OnRuleSelected()
    Local $iIndex = _Settings_GetSelectedRule()
    If $iIndex < 0 Or $iIndex >= $g_iSetRuleCount Then Return
    GUICtrlSetData($g_idSetRuleProcess, $g_aSetRules[$iIndex][0])
    GUICtrlSetData($g_idSetRuleClass, $g_aSetRules[$iIndex][1])
    _Settings_SetComboItems($g_idSetRuleAction, $SET_RULE_ACTIONS, $g_aSetRules[$iIndex][2])
EndFunc   ;==>_Settings_OnRuleSelected

; Reads and validates the rule fields. Returns [process, class, action] or sets @error.
Func _Settings_ReadRuleFields()
    Local $aRule[3]
    $aRule[0] = StringStripWS(GUICtrlRead($g_idSetRuleProcess), 3)
    $aRule[1] = StringStripWS(GUICtrlRead($g_idSetRuleClass), 3)
    $aRule[2] = GUICtrlRead($g_idSetRuleAction)
    If $aRule[0] = "" And $aRule[1] = "" Then
        _Settings_SetStatus("A rule needs a process name and/or a window class.", $SET_ERROR_COLOR)
        Return SetError(1, 0, 0)
    EndIf
    If StringInStr($aRule[0] & $aRule[1], "|") Then
        _Settings_SetStatus("The character | is not allowed in rules.", $SET_ERROR_COLOR)
        Return SetError(2, 0, 0)
    EndIf
    Return $aRule
EndFunc   ;==>_Settings_ReadRuleFields

Func _Settings_OnRuleAdd()
    Local $aRule = _Settings_ReadRuleFields()
    If @error Then Return
    _Settings_AddRule($aRule)
EndFunc   ;==>_Settings_OnRuleAdd

; Appends a rule [process, class, action] to the working copy. A rule with
; the same process and class is not added twice: it is selected instead.
Func _Settings_AddRule($aRule)
    Local $iSame = _Rules_FindSame($g_aSetRules, $g_iSetRuleCount, $aRule[0], $aRule[1])
    If $iSame >= 0 Then
        _Settings_RefreshRuleList($iSame)
        _Settings_OnRuleSelected()
        _Settings_SetStatus("A rule for this process and class already exists (action: " & $g_aSetRules[$iSame][2] & _
                "). Change it with Update.", $SET_ERROR_COLOR)
        Return False
    EndIf
    If $g_iSetRuleCount >= UBound($g_aSetRules, 1) Then ReDim $g_aSetRules[$g_iSetRuleCount * 2][3]
    For $j = 0 To 2
        $g_aSetRules[$g_iSetRuleCount][$j] = $aRule[$j]
    Next
    $g_iSetRuleCount += 1
    _Settings_RefreshRuleList($g_iSetRuleCount - 1)
    _Settings_SetStatus("Rule added (" & $aRule[2] & "). Click Save or Apply.", $SET_INFO_COLOR)
    Return True
EndFunc   ;==>_Settings_AddRule

; An open window was selected: fill in its names and preselect "float".
Func _Settings_OnWindowSelected()
    Local $iRow = _Settings_GetSelectedWindow()
    If $iRow = 0 Then Return
    GUICtrlSetData($g_idSetRuleProcess, $g_aSetWindows[$iRow][1])
    GUICtrlSetData($g_idSetRuleClass, $g_aSetWindows[$iRow][2])
    _Settings_SetComboItems($g_idSetRuleAction, $SET_RULE_ACTIONS, $RULE_ACTION_FLOAT)
    _Settings_SetStatus("Process and class filled in. Click 'Add as rule', or edit the fields " & _
            "and click Add (e.g. empty Class to match every window of the process).", $SET_INFO_COLOR)
EndFunc   ;==>_Settings_OnWindowSelected

; Adds a rule for the selected open window with the action from the combo box.
Func _Settings_OnWindowAddRule()
    Local $iRow = _Settings_GetSelectedWindow()
    If $iRow = 0 Then
        _Settings_SetStatus("Select a window in the list of open windows first.", $SET_ERROR_COLOR)
        Return
    EndIf
    Local $aRule[3]
    $aRule[0] = $g_aSetWindows[$iRow][1]
    $aRule[1] = $g_aSetWindows[$iRow][2]
    $aRule[2] = GUICtrlRead($g_idSetRuleAction)
    If $aRule[2] = "" Then $aRule[2] = $RULE_ACTION_FLOAT
    If StringInStr($aRule[0] & $aRule[1], "|") Then
        _Settings_SetStatus("The character | is not allowed in rules.", $SET_ERROR_COLOR)
        Return
    EndIf
    _Settings_AddRule($aRule)
EndFunc   ;==>_Settings_OnWindowAddRule

Func _Settings_OnWindowRefresh()
    _Settings_RefreshWindowList()
    _Settings_SetStatus($g_aSetWindows[0][0] & " open window(s) found.", $SET_INFO_COLOR)
EndFunc   ;==>_Settings_OnWindowRefresh

; Reads the open windows again whenever the Rules tab is shown. The hotkey
; filter is applied again, as switching tabs shows all controls of a tab.
Func _Settings_OnTabChange()
    If GUICtrlRead($g_idSetTab) = $SET_RULES_TAB_INDEX Then _Settings_RefreshWindowList()
    _Settings_ApplyHotkeyFilter()
EndFunc   ;==>_Settings_OnTabChange

Func _Settings_OnRuleUpdate()
    Local $iIndex = _Settings_GetSelectedRule()
    If $iIndex < 0 Or $iIndex >= $g_iSetRuleCount Then
        _Settings_SetStatus("Select a rule in the list first.", $SET_ERROR_COLOR)
        Return
    EndIf
    Local $aRule = _Settings_ReadRuleFields()
    If @error Then Return
    For $j = 0 To 2
        $g_aSetRules[$iIndex][$j] = $aRule[$j]
    Next
    _Settings_RefreshRuleList($iIndex)
    _Settings_SetStatus("Rule updated. Click Save or Apply.", $SET_INFO_COLOR)
EndFunc   ;==>_Settings_OnRuleUpdate

Func _Settings_OnRuleRemove()
    Local $iIndex = _Settings_GetSelectedRule()
    If $iIndex < 0 Or $iIndex >= $g_iSetRuleCount Then
        _Settings_SetStatus("Select a rule in the list first.", $SET_ERROR_COLOR)
        Return
    EndIf
    For $i = $iIndex To $g_iSetRuleCount - 2
        For $j = 0 To 2
            $g_aSetRules[$i][$j] = $g_aSetRules[$i + 1][$j]
        Next
    Next
    $g_iSetRuleCount -= 1
    _Settings_RefreshRuleList(_Settings_Min($iIndex, $g_iSetRuleCount - 1))
    _Settings_SetStatus("Rule removed. Click Save or Apply.", $SET_INFO_COLOR)
EndFunc   ;==>_Settings_OnRuleRemove

Func _Settings_OnRuleUp()
    _Settings_MoveRule(-1)
EndFunc   ;==>_Settings_OnRuleUp

Func _Settings_OnRuleDown()
    _Settings_MoveRule(1)
EndFunc   ;==>_Settings_OnRuleDown

Func _Settings_MoveRule($iDirection)
    Local $iIndex = _Settings_GetSelectedRule()
    Local $iTarget = $iIndex + $iDirection
    If $iIndex < 0 Or $iTarget < 0 Or $iTarget >= $g_iSetRuleCount Then Return
    Local $sTemp
    For $j = 0 To 2
        $sTemp = $g_aSetRules[$iIndex][$j]
        $g_aSetRules[$iIndex][$j] = $g_aSetRules[$iTarget][$j]
        $g_aSetRules[$iTarget][$j] = $sTemp
    Next
    _Settings_RefreshRuleList($iTarget)
    _Settings_SetStatus("Rule order changed. Click Save or Apply.", $SET_INFO_COLOR)
EndFunc   ;==>_Settings_MoveRule

; =============================================================================
; Event handlers - buttons
; =============================================================================

Func _Settings_OnDefaults()
    _Settings_SetComboItems($g_idSetLayout, $g_sSetLayoutItems, $CFG_DEFAULT_LAYOUT)
    GUICtrlSetData($g_idSetMasterRatio, $CFG_DEFAULT_MASTERRATIO)
    GUICtrlSetData($g_idSetMasterCount, $CFG_DEFAULT_MASTERCOUNT)
    GUICtrlSetState($g_idSetDropPreview, ($CFG_DEFAULT_DROPPREVIEW = 1 ? $GUI_CHECKED : $GUI_UNCHECKED))
    GUICtrlSetState($g_idSetShowLayoutHint, ($CFG_DEFAULT_SHOWLAYOUTHINT = 1 ? $GUI_CHECKED : $GUI_UNCHECKED))
    _Settings_SetComboItems($g_idSetDropAddModifier, $CFG_DROPMOD_LABELS, _Config_DropModifierLabel($CFG_DEFAULT_DROPADDMODIFIER))
    GUICtrlSetData($g_idSetScratchWidth, $CFG_DEFAULT_SCRATCHWIDTH)
    GUICtrlSetData($g_idSetScratchHeight, $CFG_DEFAULT_SCRATCHHEIGHT)
    GUICtrlSetState($g_idSetNewWindowFocused, ($CFG_DEFAULT_NEWWINDOWMONITOR = $CFG_NEWWINDOW_FOCUSED ? $GUI_CHECKED : $GUI_UNCHECKED))
    _Settings_SetGeneral($CFG_DEFAULT_GAP, $CFG_DEFAULT_OUTERGAP, $CFG_DEFAULT_DEBOUNCE, $CFG_DEFAULT_DEBOUNCEMAX, _
            $CFG_DEFAULT_RESTOREONEXIT = 1, $CFG_DEFAULT_DEBUG = 1, $CFG_DEFAULT_LOGFILE, _
            $CFG_DEFAULT_ACTIVEBORDER, $CFG_DEFAULT_INACTIVEBORDER, $CFG_DEFAULT_BORDERWIDTH)
    _Settings_StopRecording()
    For $i = 0 To UBound($CFG_HOTKEY_DEFAULTS) - 1
        _Settings_SetHotkey($i, $CFG_HOTKEY_DEFAULTS[$i][1])
    Next
    _Settings_SetStatus("Defaults loaded for General, Layout and Hotkeys (rules and autostart unchanged). Click Save or Apply.", $SET_INFO_COLOR)
EndFunc   ;==>_Settings_OnDefaults

; A colour field was edited (fires on Enter or when the field loses focus).
Func _Settings_OnColorEdited()
    _Settings_UpdateColorPreviews()
EndFunc   ;==>_Settings_OnColorEdited

; Opens the Windows colour picker for the field next to the clicked button.
Func _Settings_OnPickColor()
    Local $idInput = (@GUI_CtrlId = $g_idSetActivePick ? $g_idSetActiveColor : $g_idSetInactiveColor)
    Local $sCurrent = _Config_NormalizeColor(GUICtrlRead($idInput))
    Local $iStart = 0x3B82F6
    If Not @error And $sCurrent <> "" Then $iStart = _Config_ColorToRgb($sCurrent)
    ; Return type 2 / reference type 2 = RGB values; returns "0xRRGGBB" or -1 (cancelled).
    Local $vPicked = _ChooseColor(2, $iStart, 2, $g_hSettingsGui)
    If @error Or $vPicked = -1 Then Return
    Local $sPicked = _Config_NormalizeColor($vPicked)
    If @error Then Return
    GUICtrlSetData($idInput, $sPicked)
    _Settings_UpdateColorPreviews()
    _Settings_SetStatus("Colour selected. Click Save or Apply.", $SET_INFO_COLOR)
EndFunc   ;==>_Settings_OnPickColor

Func _Settings_OnOpenIni()
    If Not FileExists($g_sConfigFile) Then _Config_WriteDefault($g_sConfigFile)
    ShellExecute($g_sConfigFile)
    _Settings_SetStatus("Changes made in the text editor are applied with 'Reload settings' in the tray menu.", $SET_INFO_COLOR)
EndFunc   ;==>_Settings_OnOpenIni

; Cancel button, close button and Esc. Esc in a non-empty search field of
; the Hotkeys tab only clears the search (issue #23).
Func _Settings_OnCancel()
    If @GUI_CtrlId = $GUI_EVENT_CLOSE And _IsPressed("1B") And $g_sSetHotkeySearch <> "" And _
            _Settings_HasFocus($g_idSetHotkeySearch) Then
        _Settings_ClearHotkeySearch()
        Return
    EndIf
    _Settings_Close()
EndFunc   ;==>_Settings_OnCancel

Func _Settings_HasFocus($idControl)
    Local $aFocus = DllCall("user32.dll", "hwnd", "GetFocus")
    If @error Then Return False
    Return $aFocus[0] = GUICtrlGetHandle($idControl)
EndFunc   ;==>_Settings_HasFocus

Func _Settings_OnSave()
    If _Settings_SaveAndApply() Then _Settings_Close()
EndFunc   ;==>_Settings_OnSave

; Like Save, but the window stays open.
Func _Settings_OnApply()
    If _Settings_SaveAndApply() Then _Settings_SetStatus("Settings saved and applied.", $SET_INFO_COLOR)
EndFunc   ;==>_Settings_OnApply

; -----------------------------------------------------------------------------
; Validates all fields, writes the INI file and lets the main loop apply it.
; Returns False (with the reason in the status line) if nothing was saved.
; -----------------------------------------------------------------------------
Func _Settings_SaveAndApply()
    Local $sError = ""
    $sError &= _Settings_CheckNumber($g_idSetGap, "Gap between windows", $CFG_MIN_GAP, $CFG_MAX_GAP)
    $sError &= _Settings_CheckNumber($g_idSetOuterGap, "Gap to the screen edge", $CFG_MIN_OUTERGAP, $CFG_MAX_OUTERGAP)
    $sError &= _Settings_CheckNumber($g_idSetDebounce, "Re-layout delay", $CFG_MIN_DEBOUNCE, $CFG_MAX_DEBOUNCE)
    $sError &= _Settings_CheckNumber($g_idSetDebounceMax, "Maximum re-layout delay", $CFG_MIN_DEBOUNCEMAX, $CFG_MAX_DEBOUNCEMAX)
    $sError &= _Settings_CheckNumber($g_idSetBorderWidth, "Active border width", $CFG_MIN_BORDERWIDTH, $CFG_MAX_BORDERWIDTH)
    $sError &= _Settings_CheckNumber($g_idSetMasterRatio, "Main area share", $CFG_MIN_MASTERRATIO, $CFG_MAX_MASTERRATIO)
    $sError &= _Settings_CheckNumber($g_idSetMasterCount, "Windows in the main area", $CFG_MIN_MASTERCOUNT, $CFG_MAX_MASTERCOUNT)
    $sError &= _Settings_CheckNumber($g_idSetScratchWidth, "Scratchpad width", $CFG_MIN_SCRATCHWIDTH, $CFG_MAX_SCRATCHWIDTH)
    $sError &= _Settings_CheckNumber($g_idSetScratchHeight, "Scratchpad height", $CFG_MIN_SCRATCHHEIGHT, $CFG_MAX_SCRATCHHEIGHT)
    Local $sActiveColor = _Config_NormalizeColor(GUICtrlRead($g_idSetActiveColor))
    If @error Then $sError &= "Active window border must be a colour like #3B82F6 or empty. "
    Local $sInactiveColor = _Config_NormalizeColor(GUICtrlRead($g_idSetInactiveColor))
    If @error Then $sError &= "Other windows border must be a colour like #808080 or empty. "
    _Config_ResolveLogFile(GUICtrlRead($g_idSetLogFile), @ScriptDir)
    If @error Then $sError &= "Log file must be a file name ending in .log or .txt (no folder), e.g. TilingWM.log, or empty. "

    ; Hotkeys: no key combination may be used twice (compared in readable
    ; form, so "^!x" and "!^x" count as the same; the same rule as the check
    ; at startup, issue #22).
    _Settings_StopRecording()
    Local $iHotkeyCount = UBound($g_aHotkeys)
    Local $aHotkeys[$iHotkeyCount][2]
    For $i = 0 To $iHotkeyCount - 1
        $aHotkeys[$i][0] = $g_aHotkeys[$i][0]
        $aHotkeys[$i][1] = $g_aSetHotkeyValues[$i]
    Next
    Local $aFirst = _Hotkey_FindDuplicates($aHotkeys)
    For $i = 0 To $iHotkeyCount - 1
        If $aFirst[$i] <> -1 Then $sError &= "Hotkey " & _Hotkey_ToText($aHotkeys[$i][1]) & " is used twice. "
    Next

    If $sError <> "" Then
        _Settings_SetStatus($sError, $SET_ERROR_COLOR)
        Return False
    EndIf

    Local $oGeneral = ObjCreate("Scripting.Dictionary")
    $oGeneral.Item("Layout") = GUICtrlRead($g_idSetLayout)
    $oGeneral.Item("Gap") = Int(GUICtrlRead($g_idSetGap))
    $oGeneral.Item("OuterGap") = Int(GUICtrlRead($g_idSetOuterGap))
    $oGeneral.Item("DebounceMs") = Int(GUICtrlRead($g_idSetDebounce))
    $oGeneral.Item("DebounceMaxMs") = Int(GUICtrlRead($g_idSetDebounceMax))
    $oGeneral.Item("RestoreOnExit") = (BitAND(GUICtrlRead($g_idSetRestoreOnExit), $GUI_CHECKED) ? 1 : 0)
    $oGeneral.Item("NewWindowMonitor") = (BitAND(GUICtrlRead($g_idSetNewWindowFocused), $GUI_CHECKED) ? $CFG_NEWWINDOW_FOCUSED : $CFG_NEWWINDOW_APPLICATION)
    $oGeneral.Item("Debug") = (BitAND(GUICtrlRead($g_idSetDebug), $GUI_CHECKED) ? 1 : 0)
    $oGeneral.Item("LogFile") = StringStripWS(GUICtrlRead($g_idSetLogFile), 3)
    $oGeneral.Item("ActiveBorderColor") = $sActiveColor
    $oGeneral.Item("InactiveBorderColor") = $sInactiveColor
    $oGeneral.Item("BorderWidth") = Int(GUICtrlRead($g_idSetBorderWidth))
    $oGeneral.Item("MasterRatio") = Int(GUICtrlRead($g_idSetMasterRatio))
    $oGeneral.Item("MasterCount") = Int(GUICtrlRead($g_idSetMasterCount))
    $oGeneral.Item("DropPreview") = (BitAND(GUICtrlRead($g_idSetDropPreview), $GUI_CHECKED) ? 1 : 0)
    $oGeneral.Item("ShowLayoutHint") = (BitAND(GUICtrlRead($g_idSetShowLayoutHint), $GUI_CHECKED) ? 1 : 0)
    $oGeneral.Item("DropAddModifier") = _Config_DropModifierFromLabel(GUICtrlRead($g_idSetDropAddModifier))
    $oGeneral.Item("ScratchpadWidth") = Int(GUICtrlRead($g_idSetScratchWidth))
    $oGeneral.Item("ScratchpadHeight") = Int(GUICtrlRead($g_idSetScratchHeight))

    If Not _Config_Save($oGeneral, $aHotkeys, $g_aSetRules, $g_iSetRuleCount) Then
        _Settings_SetStatus("Could not write " & $g_sConfigFile & " (file read-only?).", $SET_ERROR_COLOR)
        Return False
    EndIf
    ; Autostart: only when the checkbox was clicked, so saving from another
    ; copy of TilingWM does not silently redirect the shortcut.
    If $g_bSetAutostartTouched Then
        _Queue_PushCommand(0, (BitAND(GUICtrlRead($g_idSetAutostart), $GUI_CHECKED) ? "EnableAutostart" : "DisableAutostart"))
        $g_bSetAutostartTouched = False
        GUICtrlSetData($g_idSetAutostartNote, "")
    EndIf
    _Queue_PushCommand(0, "ReloadConfig") ; applied by the main loop
    Return True
EndFunc   ;==>_Settings_SaveAndApply

; Returns "" if the input holds a valid number, otherwise an error text.
Func _Settings_CheckNumber($idInput, $sName, $iMin, $iMax)
    If _Config_IsValidInt(GUICtrlRead($idInput), $iMin, $iMax) Then Return ""
    Return $sName & " must be between " & $iMin & " and " & $iMax & ". "
EndFunc   ;==>_Settings_CheckNumber

; =============================================================================
; Hotkeys tab: recording key combinations (issue #3)
; =============================================================================

; Sets the value of a hotkey row (HotKeySet syntax) and shows it readably.
Func _Settings_SetHotkey($iRow, $sHotkey)
    $g_aSetHotkeyValues[$iRow] = StringStripWS($sHotkey, 3)
    Local $sText = _Hotkey_ToText($g_aSetHotkeyValues[$iRow])
    GUICtrlSetData($g_aSetHotkeyButtons[$iRow], ($sText = "" ? "(none)" : $sText))
    ; Keep the list on the Layout tab in step (issue #25).
    For $i = 0 To UBound($g_aSetLayoutKeyRows) - 1
        If $g_aSetLayoutKeyRows[$i] = $iRow And $g_aSetLayoutKeyLabels[$i] <> 0 Then _
                GUICtrlSetData($g_aSetLayoutKeyLabels[$i], ($sText = "" ? "not assigned" : $sText))
    Next
EndFunc   ;==>_Settings_SetHotkey

; Row of an action (column 0 of $g_aHotkeys), or -1.
Func __Settings_HotkeyActionRow($sAction)
    For $i = 0 To UBound($g_aHotkeys) - 1
        If $g_aHotkeys[$i][0] = $sAction Then Return $i
    Next
    Return -1
EndFunc   ;==>__Settings_HotkeyActionRow

Func __Settings_HotkeyRow($idControl, ByRef $aControls)
    For $i = 0 To UBound($aControls) - 1
        If $aControls[$i] = $idControl Then Return $i
    Next
    Return -1
EndFunc   ;==>__Settings_HotkeyRow

; A hotkey field was clicked: start recording (a second click cancels).
Func _Settings_OnHotkeyClick()
    Local $iRow = __Settings_HotkeyRow(@GUI_CtrlId, $g_aSetHotkeyButtons)
    If $iRow < 0 Then Return
    Local $bSame = ($iRow = $g_iSetRecordRow)
    _Settings_StopRecording()
    If $bSame Then Return
    If Not _Settings_StartRecording($iRow) Then
        _Settings_SetStatus("Could not record keys. Use 'Open INI file' to change the hotkey by hand.", $SET_ERROR_COLOR)
        Return
    EndIf
    GUICtrlSetData($g_aSetHotkeyButtons[$iRow], "Press keys...")
    _Settings_SetStatus("Press the new key combination for """ & $g_aHotkeys[$iRow][2] & """ (Esc cancels).", $SET_INFO_COLOR)
EndFunc   ;==>_Settings_OnHotkeyClick

Func _Settings_OnHotkeyClear()
    Local $iRow = __Settings_HotkeyRow(@GUI_CtrlId, $g_aSetHotkeyClear)
    If $iRow < 0 Then Return
    _Settings_StopRecording()
    _Settings_SetHotkey($iRow, "")
    _Settings_SetStatus("""" & $g_aHotkeys[$iRow][2] & """ has no hotkey now. Click Save or Apply.", $SET_INFO_COLOR)
EndFunc   ;==>_Settings_OnHotkeyClear

; Installs the keyboard hook for a row. Returns False if that failed.
Func _Settings_StartRecording($iRow)
    If $g_hSetKeyCallback = 0 Then
        $g_hSetKeyCallback = DllCallbackRegister("__Settings_OnKeyboard", "lresult", "int;wparam;lparam")
        If $g_hSetKeyCallback = 0 Then Return False
    EndIf
    Local $aModule = DllCall("kernel32.dll", "handle", "GetModuleHandleW", "ptr", 0)
    If @error Then Return False
    Local $aHook = DllCall("user32.dll", "handle", "SetWindowsHookExW", "int", 13, _ ; WH_KEYBOARD_LL
            "ptr", DllCallbackGetPtr($g_hSetKeyCallback), "handle", $aModule[0], "dword", 0)
    If @error Or $aHook[0] = 0 Then
        _LogWarn("Could not install the keyboard hook for recording a hotkey.")
        Return False
    EndIf
    $g_hSetKeyHook = $aHook[0]
    $g_bSetRecCtrl = False
    $g_bSetRecAlt = False
    $g_bSetRecShift = False
    $g_bSetRecWin = False
    $g_iSetRecordVk = 0
    $g_iSetRecordMods = 0
    $g_iSetRecordRow = $iRow
    $g_hSetRecordTimer = TimerInit()
    Return True
EndFunc   ;==>_Settings_StartRecording

; Removes the hook; the row being recorded shows its value again.
Func _Settings_StopRecording()
    If $g_hSetKeyHook <> 0 Then DllCall("user32.dll", "bool", "UnhookWindowsHookEx", "handle", $g_hSetKeyHook)
    $g_hSetKeyHook = 0
    Local $iRow = $g_iSetRecordRow
    $g_iSetRecordRow = -1
    If $iRow >= 0 And $g_hSettingsGui <> 0 Then _Settings_SetHotkey($iRow, $g_aSetHotkeyValues[$iRow])
EndFunc   ;==>_Settings_StopRecording

; -----------------------------------------------------------------------------
; Low-level keyboard hook, only installed while recording. Must return
; quickly: it only tracks the modifiers and remembers the first other key.
; Every key press is swallowed (return 1).
; -----------------------------------------------------------------------------
Func __Settings_OnKeyboard($iCode, $wParam, $lParam)
    If $iCode < 0 Or $g_iSetRecordRow < 0 Then
        Local $aNext = DllCall("user32.dll", "lresult", "CallNextHookEx", "handle", 0, "int", $iCode, "wparam", $wParam, "lparam", $lParam)
        If @error Then Return 0
        Return $aNext[0]
    EndIf
    Local $tKey = DllStructCreate("dword vkCode;dword scanCode;dword flags;dword time;ulong_ptr extra", $lParam)
    Local $iVk = DllStructGetData($tKey, "vkCode")
    Local $bDown = ($wParam = 0x0100 Or $wParam = 0x0104) ; WM_KEYDOWN, WM_SYSKEYDOWN
    Switch $iVk
        Case 0x11, 0xA2, 0xA3
            $g_bSetRecCtrl = $bDown
        Case 0x12, 0xA4, 0xA5
            $g_bSetRecAlt = $bDown
        Case 0x10, 0xA0, 0xA1
            $g_bSetRecShift = $bDown
        Case 0x5B, 0x5C
            $g_bSetRecWin = $bDown
        Case Else
            If $bDown And $g_iSetRecordVk = 0 Then
                $g_iSetRecordMods = ($g_bSetRecCtrl ? 1 : 0) + ($g_bSetRecAlt ? 2 : 0) + ($g_bSetRecShift ? 4 : 0) + ($g_bSetRecWin ? 8 : 0)
                $g_iSetRecordVk = $iVk
            EndIf
    EndSwitch
    Return 1
EndFunc   ;==>__Settings_OnKeyboard

; -----------------------------------------------------------------------------
; Called by the main loop: finishes a recording once a key was pressed, and
; cancels it after a timeout or when the settings window lost the focus (so
; the keyboard can never stay blocked).
; -----------------------------------------------------------------------------
Func _Settings_Tick()
    _Settings_CheckHotkeySearch() ; search on the Hotkeys tab (issue #23)
    If $g_iSetRecordRow < 0 Then Return
    Local $iRow = $g_iSetRecordRow
    If $g_iSetRecordVk = 0 Then
        If TimerDiff($g_hSetRecordTimer) > $SET_RECORD_TIMEOUT_MS Or _W32_GetForegroundWindow() <> $g_hSettingsGui Then
            _Settings_StopRecording()
            _Settings_SetStatus("Recording cancelled.", $SET_INFO_COLOR)
        EndIf
        Return
    EndIf
    Local $iVk = $g_iSetRecordVk, $iMods = $g_iSetRecordMods
    _Settings_StopRecording()
    _Settings_ApplyRecorded($iRow, $iVk, BitAND($iMods, 1) <> 0, BitAND($iMods, 2) <> 0, BitAND($iMods, 4) <> 0, BitAND($iMods, 8) <> 0)
EndFunc   ;==>_Settings_Tick

; Turns a recorded key press into the row's new hotkey, with warnings.
Func _Settings_ApplyRecorded($iRow, $iVk, $bCtrl, $bAlt, $bShift, $bWin)
    Local $bNoModifier = Not ($bCtrl Or $bAlt Or $bShift Or $bWin)
    If $bNoModifier And $iVk = 0x1B Then ; Esc
        _Settings_SetStatus("Recording cancelled.", $SET_INFO_COLOR)
        Return
    EndIf
    If $bNoModifier And ($iVk = 0x08 Or $iVk = 0x2E) Then ; Backspace, Del
        _Settings_SetHotkey($iRow, "")
        _Settings_SetStatus("""" & $g_aHotkeys[$iRow][2] & """ has no hotkey now. Click Save or Apply.", $SET_INFO_COLOR)
        Return
    EndIf
    Local $sHotkey = _Hotkey_FromKey($iVk, $bCtrl, $bAlt, $bShift, $bWin, _W32_VkToChar($iVk))
    If $sHotkey = "" Then
        _Settings_SetStatus("This key cannot be used for a hotkey.", $SET_ERROR_COLOR)
        Return
    EndIf
    Local $sProblem = _Hotkey_CheckUsable($sHotkey)
    If $sProblem <> "" Then
        _Settings_SetStatus(_Hotkey_ToText($sHotkey) & ": " & $sProblem, $SET_ERROR_COLOR)
        Return
    EndIf
    _Settings_SetHotkey($iRow, $sHotkey)
    Local $sText = _Hotkey_ToText($sHotkey)

    ; Warnings: the hotkey is set anyway, the user decides.
    Local $sWarning = ""
    For $i = 0 To UBound($g_aSetHotkeyValues) - 1
        If $i <> $iRow And _Hotkey_ToText($g_aSetHotkeyValues[$i]) = $sText Then
            $sWarning = $sText & " is already used for """ & $g_aHotkeys[$i][2] & """; change one of them before saving."
            ExitLoop
        EndIf
    Next
    If $sWarning = "" And $bCtrl And $bAlt And Not $bShift And Not $bWin Then
        Local $sAltGr = _W32_AltGrChar($iVk)
        If $sAltGr <> "" Then $sWarning = $sText & " is AltGr+" & StringTrimLeft($sText, 9) & " on your keyboard: """ & $sAltGr & _
                """ could no longer be typed. Add Shift or choose another key."
    EndIf
    If $sWarning = "" Then $sWarning = _Hotkey_ReservedWarning($sHotkey)
    If $sWarning <> "" Then
        _Settings_SetStatus($sWarning, $SET_ERROR_COLOR)
    Else
        _Settings_SetStatus("""" & $g_aHotkeys[$iRow][2] & """: " & $sText & ". Click Save or Apply.", $SET_INFO_COLOR)
    EndIf
EndFunc   ;==>_Settings_ApplyRecorded

; =============================================================================
; First-start question about autostart (issue #11)
; =============================================================================

; Asks once, after the first start, whether TilingWM should start with
; Windows. Non-modal (tiling keeps working); the answer only pushes a command.
Func _Settings_AskAutostart()
    If $g_hAskAutostartGui <> 0 Then Return
    Local $hDpiPrev = __Settings_BeginDpiUnaware()
    $g_hAskAutostartGui = GUICreate("TilingWM", __Settings_Px(420), __Settings_Px(150), -1, -1, -1, 0x00000008) ; WS_EX_TOPMOST
    GUISetOnEvent($GUI_EVENT_CLOSE, "_Settings_OnAskAutostartNo", $g_hAskAutostartGui)
    GUICtrlCreateLabel("Start TilingWM automatically when you sign in to Windows?" & @CRLF & @CRLF & _
            "You can change this at any time in the settings window (double click the tray icon, " & _
            "General tab, 'Start TilingWM with Windows').", __Settings_Px(16), __Settings_Px(14), __Settings_Px(388), __Settings_Px(80))
    Local $idYes = GUICtrlCreateButton("Yes", __Settings_Px(220), __Settings_Px(108), __Settings_Px(88), __Settings_Px(28))
    GUICtrlSetOnEvent($idYes, "_Settings_OnAskAutostartYes")
    Local $idNo = GUICtrlCreateButton("No", __Settings_Px(316), __Settings_Px(108), __Settings_Px(88), __Settings_Px(28))
    GUICtrlSetOnEvent($idNo, "_Settings_OnAskAutostartNo")
    GUICtrlSetState($idNo, $GUI_DEFBUTTON)
    _W32_RestoreThreadDpiAwareness($hDpiPrev)
    GUISetState(@SW_SHOW, $g_hAskAutostartGui)
    _LogInfo("First start: asking whether to start TilingWM with Windows.")
EndFunc   ;==>_Settings_AskAutostart

Func _Settings_OnAskAutostartYes()
    _Settings_CloseAskAutostart()
    _Queue_PushCommand(0, "EnableAutostart") ; done by the main loop
EndFunc   ;==>_Settings_OnAskAutostartYes

Func _Settings_OnAskAutostartNo()
    _Settings_CloseAskAutostart()
    _LogInfo("Autostart not enabled (first-start question answered with No).")
EndFunc   ;==>_Settings_OnAskAutostartNo

Func _Settings_CloseAskAutostart()
    If $g_hAskAutostartGui = 0 Then Return
    GUIDelete($g_hAskAutostartGui)
    $g_hAskAutostartGui = 0
EndFunc   ;==>_Settings_CloseAskAutostart

; =============================================================================
; Message about duplicate hotkeys (issue #22)
; =============================================================================

; Shows the key combinations of a hand-edited TilingWM.ini that are assigned
; to more than one action ($sText from _Hotkey_DuplicatesText). Non-modal, so
; tiling and the other hotkeys keep working; if it is already open (e.g.
; after a reload), only its text is updated. OK only pushes a command.
Func _Settings_ShowHotkeyConflicts($sText)
    _LogWarn("Duplicate hotkeys: " & StringReplace($sText, @CRLF & @CRLF, " "))
    If $g_hHotkeyConflictGui <> 0 Then
        GUICtrlSetData($g_idHotkeyConflictText, $sText)
        Return
    EndIf
    Local $hDpiPrev = __Settings_BeginDpiUnaware()
    $g_hHotkeyConflictGui = GUICreate("TilingWM: duplicate hotkeys", __Settings_Px(460), __Settings_Px(270), -1, -1, -1, 0x00000008) ; WS_EX_TOPMOST
    GUISetOnEvent($GUI_EVENT_CLOSE, "_Settings_OnHotkeyConflictClose", $g_hHotkeyConflictGui)
    GUICtrlCreateLabel("Some key combinations in TilingWM.ini are assigned to more than one action:", _
            __Settings_Px(16), __Settings_Px(14), __Settings_Px(428), __Settings_Px(20))
    ; Read-only edit box: scrolls if there are many conflicts.
    $g_idHotkeyConflictText = GUICtrlCreateEdit($sText, __Settings_Px(16), __Settings_Px(38), __Settings_Px(428), __Settings_Px(150), _
            BitOR(0x0004, 0x0040, 0x0800, $SET_WS_VSCROLL)) ; ES_MULTILINE, ES_AUTOVSCROLL, ES_READONLY
    GUICtrlCreateLabel("Click OK to choose other keys in the settings window.", _
            __Settings_Px(16), __Settings_Px(198), __Settings_Px(428), __Settings_Px(20))
    Local $idOk = GUICtrlCreateButton("OK", __Settings_Px(356), __Settings_Px(228), __Settings_Px(88), __Settings_Px(28))
    GUICtrlSetOnEvent($idOk, "_Settings_OnHotkeyConflictOk")
    GUICtrlSetState($idOk, $GUI_DEFBUTTON)
    _W32_RestoreThreadDpiAwareness($hDpiPrev)
    GUISetState(@SW_SHOW, $g_hHotkeyConflictGui)
    GUICtrlSetState($idOk, $GUI_FOCUS) ; not the text, so Enter clicks OK
EndFunc   ;==>_Settings_ShowHotkeyConflicts

Func _Settings_OnHotkeyConflictOk()
    _Settings_CloseHotkeyConflicts()
    _Queue_PushCommand(0, "OpenHotkeySettings") ; done by the main loop
EndFunc   ;==>_Settings_OnHotkeyConflictOk

Func _Settings_OnHotkeyConflictClose()
    _Settings_CloseHotkeyConflicts()
EndFunc   ;==>_Settings_OnHotkeyConflictClose

Func _Settings_CloseHotkeyConflicts()
    If $g_hHotkeyConflictGui = 0 Then Return
    GUIDelete($g_hHotkeyConflictGui)
    $g_hHotkeyConflictGui = 0
    $g_idHotkeyConflictText = 0
EndFunc   ;==>_Settings_CloseHotkeyConflicts

; =============================================================================
; Helpers
; =============================================================================

; The settings windows are created while the thread is DPI unaware: they are
; laid out at 96 DPI and Windows scales them to the DPI of the monitor they
; are on (also when they are moved to another monitor). The system DPI is
; not used, because it is fixed at sign-in and is wrong after docking or
; changing the scaling. Must be followed by _W32_RestoreThreadDpiAwareness
; once the window and all its controls exist, because the rest of TilingWM
; works with physical pixels.
; Fallback (API not available): scale coordinates to the system DPI, which
; the fonts follow as well.
Func __Settings_BeginDpiUnaware()
    Local $hPrevious = _W32_BeginThreadDpiUnaware()
    $g_fSettingsScale = ($hPrevious = 0 ? _Settings_GetDpiScale() : 1.0)
    Return $hPrevious
EndFunc   ;==>__Settings_BeginDpiUnaware

; Scales a coordinate from 96 DPI by $g_fSettingsScale (1.0 unless the
; fallback above is active).
Func __Settings_Px($iValue)
    Return Round($iValue * $g_fSettingsScale)
EndFunc   ;==>_S

Func _Settings_GetDpiScale()
    Local $aRet = DllCall("user32.dll", "uint", "GetDpiForSystem")
    If @error Or $aRet[0] = 0 Then Return 1.0
    Return $aRet[0] / 96
EndFunc   ;==>_Settings_GetDpiScale

Func _Settings_Max($iA, $iB)
    Return ($iA > $iB ? $iA : $iB)
EndFunc   ;==>_Settings_Max

Func _Settings_Min($iA, $iB)
    Return ($iA < $iB ? $iA : $iB)
EndFunc   ;==>_Settings_Min
