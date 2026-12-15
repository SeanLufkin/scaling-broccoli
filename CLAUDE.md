# CLAUDE.md

Guidance for Claude Code sessions working on this repository.

## Project

TilingWM is a dynamic tiling window manager for Windows 11, written in
AutoIt 3.3.16.x (64-bit). See `README.md` for features, configuration and
architecture. Open work is tracked as GitHub issues; closed issues have a
summary comment describing what was implemented.

## Language

- **Everything in the repository is English:** code, identifiers, comments,
  log messages, UI texts, INI file and comments, README, commit messages,
  issues, issue comments and PR texts.
- **Replies in the chat are German.** The maintainer writes in German; keep
  explanations short and non-technical unless asked for details.

## Workflow

1. Work on the session's development branch, never directly on `main`.
   **Always work on top of the current `main`:** other sessions may have
   pushed to `main` in the meantime, and a session starts with the state it
   was given at its start.
   - Before starting a task: `git fetch origin` and base the development
     branch on `origin/main` (reset it to `origin/main` if all its commits
     are already on `main`, otherwise rebase it onto `origin/main`).
   - Before asking the maintainer to test and before fast-forwarding
     `main`: fetch again and check
     `git merge-base --is-ancestor origin/main HEAD`. If `main` has moved,
     rebase onto `origin/main` first, so the build under test contains
     everything and `main` stays linear.
   - Never create merge commits; `main` must stay a linear history. If a
     rebased branch cannot be force-pushed, continue on a new branch
     (`claude/<topic>-<n>`) instead of merging.
2. Claude cannot run AutoIt in its Linux container. **Every change is
   untested until the maintainer runs it on Windows** - say so plainly.
   Ask the maintainer to run `tests/Tests.au3` and to test the feature;
   for bugs, ask for the log (enable `Debug=1` and `LogFile` in the
   settings window).
3. Bump `$APP_VERSION` in `TilingWM.au3` for every change that is meant to
   be tested (minor for features, patch for fixes), so test logs show which
   build was used (`TilingWM x.y.z starting`).
4. Only after the maintainer confirms that it works: fast-forward `main` to
   the branch (`git push origin HEAD:main`, no merge commit) and, for an
   issue, post an English summary comment and close it as completed.
   Do not push to `main` or close issues without the maintainer's OK.
5. Commit messages: English, imperative subject, body explaining why;
   reference issues with `Refs #n` (not `Closes`).
6. Create GitHub issues in English with the labels `enhancement`, `bug` or
   `question`.

## Architecture rules

- Three strictly separated layers: detection (`Hooks`, `Filter`,
  `WindowModel`), layout calculation (`Layouts` - pure functions only) and
  applying (`Apply`, `Border`). `Core.au3` connects them, `Commands.au3`
  holds the `_Cmd_<Action>` functions.
- Hook callbacks, hotkey, tray and settings-window handlers must only push
  into the queues (`EventQueue.au3`); all real work happens in the main loop.
- New layouts: pure function `_Layout_<Name>($aArea, $iCount, $aParams)`
  registered in `_Layout_RegisterBuiltins()`, optionally with a pure resize
  handler `_LayoutResize_<Name>(...)` that turns a mouse resize into new
  parameters (see README). Layout parameters live per monitor and layout in
  Core (`_Core_GetParams` / `_Core_SetParams`); layout functions only ever see
  the work area and the windows of one monitor.
- New hotkey actions: add a row to `$CFG_HOTKEY_DEFAULTS` (`Config.au3`) and
  a `_Cmd_<Action>` function; the settings window picks it up automatically
  (column 3 is the group heading; keep the rows of a group together).
- New settings: default/range constants in `Config.au3`, loading in
  `_Config_Load`, the commented line in `_Config_DefaultText`, a field in
  `SettingsGui.au3`, and the README.
- Add tests for pure functions to `tests/Tests.au3`. Failed tests list their
  names and values in the result message box, so include actual values in
  test names.

## AutoIt / Windows pitfalls (learned the hard way)

- **Never use `HWnd()` to convert or normalise handles of windows that may
  be closed:** it returns 0 for windows that no longer exist. Use
  `_Model_Key()` / `_Model_KeyToHwnd()` (raw pointer values) and
  `_Core_IsNullHandle()`.
- **Ctrl+Alt is AltGr on German keyboards:** a hotkey `Ctrl+Alt+<key>` also
  catches `AltGr+<key>`. Never use keys with AltGr characters
  (Q = @, E = €, M = µ, 2 3 7 8 9 0 ß + <) with plain Ctrl+Alt.
- `@error` / `@extended` are reset by the next function call: store them in
  a variable before calling anything else (including GUI functions).
  A user function that returns another function's result with a plain
  `Return` loses its `@error`: use `Return SetError(@error, 0, $result)`.
- `GUICtrlSetData` on a combo box adds items; use a leading `|` to replace
  the list (`_Settings_SetComboItems`).
- Window moves must be asynchronous (`SWP_ASYNCWINDOWPOS`,
  `ShowWindowAsync`) so busy applications cannot freeze TilingWM, and must
  not activate windows.
- Some applications (e.g. Windows 11 Notepad) report "destroyed" before the
  window is gone, or only hide their window; rely on `EVENT_OBJECT_DESTROY`
  / `HIDE` and re-tile on every close/hide event.
- Windows 11 windows have rounded corners (8 px at 100 %); the process is
  per-monitor DPI aware, so all coordinates are physical pixels.
- Exception: the settings windows are created while the thread is DPI
  unaware (`__Settings_BeginDpiUnaware`), so Windows scales them to the
  monitor they are on. Do not use the system DPI for sizing: it is fixed at
  sign-in and wrong after docking a laptop or changing the scaling.
- Own windows (settings, border frame) are never managed (`own process`
  filter). Overlay windows must be click-through, non-activating tool
  windows; use alpha 254, not 255, so applications that pause painting when
  covered do not treat them as covering.
