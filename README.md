# TilingWM

A dynamic tiling window manager for Windows 11, written in AutoIt.

TilingWM automatically arranges all suitable top-level windows on the work area
of the primary monitor (the screen without the taskbar). It reacts to windows
being opened, closed, minimized and restored through Windows hooks (no
polling), and lets you rearrange windows by mouse (drag & drop) or by hotkey.

Version 1 scope: primary monitor, Fibonacci layout, floating windows (manual
and by rule), drag & drop and hotkey reordering. The data structures are
already prepared for multiple monitors, workspaces, more layouts and a drop
preview.

## Requirements

- Windows 11 (Windows 10 works as well)
- [AutoIt](https://www.autoitscript.com/) 3.3.16.x, run as 64-bit
  (`AutoIt3_x64.exe`, or compile with `#AutoIt3Wrapper_UseX64=y`, which is set
  in the main script)

## Getting started

1. Clone or copy this folder.
2. Start `TilingWM.au3` (double click, or right click → *Run Script (x64)*),
   or compile it with Aut2Exe / SciTE (`F7`) and run `TilingWM.exe`.
3. On the first start `TilingWM.ini` is created next to the script with
   default values. `TilingWM.example.ini` shows the same content.
4. All visible application windows are tiled immediately.
5. Double click the tray icon to open the **settings window**. Quit with
   `Ctrl+Alt+Shift+Q` or via the tray menu (right click) → *Exit*.

Windows of elevated programs (started "as administrator") cannot be moved by a
non-elevated process. TilingWM detects them, logs a warning and leaves them
floating (`Ctrl+Alt+R` tries again). Run TilingWM itself as administrator if
you want to tile those windows too.

## Default hotkeys

| Hotkey               | Action        | Description                                                     |
|----------------------|---------------|-----------------------------------------------------------------|
| `Ctrl+Alt+Left`      | `FocusLeft`   | Focus the window to the left                                    |
| `Ctrl+Alt+Right`     | `FocusRight`  | Focus the window to the right                                   |
| `Ctrl+Alt+Up`        | `FocusUp`     | Focus the window above                                          |
| `Ctrl+Alt+Down`      | `FocusDown`   | Focus the window below                                          |
| `Ctrl+Alt+Shift+Left`  | `MoveLeft`  | Swap the active window with the window to the left           |
| `Ctrl+Alt+Shift+Right` | `MoveRight` | Swap the active window with the window to the right          |
| `Ctrl+Alt+Shift+Up`    | `MoveUp`    | Swap the active window with the window above                 |
| `Ctrl+Alt+Shift+Down`  | `MoveDown`  | Swap the active window with the window below                 |
| `Ctrl+Alt+F`         | `ToggleFloat` | Toggle the active window between tiled and floating             |
| `Ctrl+Alt+L`         | `NextLayout`  | Switch to the next registered layout                            |
| `Ctrl+Alt+R`         | `Retile`      | Rescan all windows, retry unmovable ones, re-apply the layout   |
| `Ctrl+Alt+D`         | `DumpState`   | Write the internal state to the log (debugging)                 |
| `Ctrl+Alt+Shift+Q`   | `Quit`        | Exit TilingWM (all hooks are removed cleanly)                   |

Hotkeys are configured in the `[Hotkeys]` section using AutoIt `HotKeySet`
syntax: `^` = Ctrl, `!` = Alt, `+` = Shift, `#` = Win. An empty value disables
a hotkey.

The focus and move hotkeys find the neighbouring window by the position of
the tiles on the screen, so they work with every layout. If the active window is not
tiled (floating, or no managed window is active), the first tile gets the
focus. As in most tiling window managers, the arrow keys move the focus and
Shift + arrow keys move the window. (Before version 0.5.0, `Ctrl+Alt+Left/Right`
moved the window; an existing `TilingWM.ini` with these old defaults is
updated automatically once.)

Note: some applications use `Ctrl+Alt+Up/Down` themselves (e.g. VS Code: add
cursor above/below), and some older Intel graphics drivers use
`Ctrl+Alt+arrow keys` to rotate the screen. TilingWM takes these combinations
while it runs; change them in the settings window if needed.

**Keyboard layouts with AltGr (e.g. German):** Windows treats AltGr as
Ctrl+Alt. A hotkey `Ctrl+Alt+<key>` therefore also catches `AltGr+<key>`, and
the character on that key can no longer be typed. The defaults avoid such
keys. When changing hotkeys, do not use Ctrl+Alt with keys that have an AltGr
character on your layout (German: `Q` = @, `E` = €, `M` = µ, `2 3 7 8 9 0 ß + <`).
Adding Shift (e.g. `Ctrl+Alt+Shift+Q`) avoids the conflict.

If a key combination is already taken by another program, TilingWM cannot
register it. It then shows a notification at the tray icon (and writes a
warning to the log); choose a different combination in the settings window.

## Mouse

- **Drag & drop:** drag a tiled window by its title bar and release the mouse
  over another tile: the two windows swap places. What counts is the **mouse
  position**, not the window position. Released over its own tile or outside
  any tile, the window simply snaps back.
- While a window is being dragged, the layout never moves it.
- **Resizing** a tiled window with the mouse snaps it back to its tile
  (version 1 has no resizable splits).

## Floating windows

`Ctrl+Alt+F` takes the active window out of the tiling. It returns to the
position, size and maximized state it had before TilingWM tiled it. Pressing
`Ctrl+Alt+F` again tiles it again (appended at the end of the order); this
also works for windows that are floating because of a `float` rule.

Windows that are minimized, hidden (e.g. minimized to the tray) or moved to
another virtual desktop keep their place in the order. They get no tile while
they are away and return to the same place when they come back.

## Maximized windows

Windows that are already maximized when TilingWM starts (or when they are
tiled with `Ctrl+Alt+F`) are restored and tiled. If you maximize a tiled
window yourself (`Win+Up`, double click on the title bar, maximize button),
TilingWM respects that: the window stays maximized and the other windows share
the screen behind it. As soon as you restore it, it returns to its tile.

## Active window border

The active window gets a coloured frame (default: blue `#3B82F6`, 4 pixels),
so you can see at a glance which window has the focus.

- The frame is drawn **around** the window, in the gap between tiles, with
  rounded corners that match Windows 11 windows (square on Windows 10). Keep
  `BorderWidth` less than or equal to `Gap`, otherwise it overlaps the
  neighbouring window (it is click-through, though). It follows the window
  while you drag it and disappears while the window is minimized or
  maximized.
- On Windows 11 the window's own (1 pixel) border is coloured as well. With
  `BorderWidth=0` only this thin border is shown.
- All other managed windows keep the Windows default border, or get
  `InactiveBorderColor` (thin Windows 11 border only).

All settings are in the settings window (*General* tab, with a colour
picker) or in `TilingWM.ini`:

```ini
ActiveBorderColor=#3B82F6
InactiveBorderColor=
BorderWidth=4
```

An empty `ActiveBorderColor` turns the frame off. Only windows managed by
TilingWM are coloured; when TilingWM exits, all borders get their normal
colour back. The frame does not change the window size, so the tiling is not
affected.

## Screen changes

Changing the resolution or scaling, moving the taskbar or switching taskbar
auto-hide re-tiles all windows to the new work area automatically.

## Settings window

Double click the TilingWM tray icon (or right click → *Settings...*) to open
the settings window. It has three tabs:

- **General** – layout, gaps, re-layout delays, restore on exit, debug logging,
  log file and border colours
- **Hotkeys** – the key combination of every action
- **Rules** – add, change, remove and reorder rules (first match wins)

*Save* validates the input, writes `TilingWM.ini` and applies the changes
immediately, without restarting TilingWM. Changed rules also apply to windows
that are already open (except windows you toggled manually). *Defaults* resets
the General and Hotkeys tabs, *Open INI file* opens the file in your text
editor.

The tray menu (right click) offers:

| Item              | Description                                                   |
|-------------------|---------------------------------------------------------------|
| *Settings...*     | Open the settings window (same as a double click)             |
| *Reload settings* | Re-read `TilingWM.ini` after editing it in a text editor      |
| *Retile*          | Rescan all windows and re-apply the layout                    |
| *Exit*            | Quit TilingWM                                                 |

## Configuration (`TilingWM.ini`)

All settings of the settings window are stored in `TilingWM.ini` and can also
be edited with a text editor (use *Reload settings* in the tray menu
afterwards).

```ini
[General]
Layout=fibonacci      ; layout at startup
Gap=8                 ; pixels between adjacent tiles
OuterGap=8            ; pixels between tiles and the screen edge
DebounceMs=120        ; quiet time before a burst of events triggers one re-layout
DebounceMaxMs=500     ; maximum delay of a re-layout while events keep arriving
RestoreOnExit=0       ; 1 = move tiled windows back to their original place on exit
Debug=0               ; 1 = verbose DEBUG logging
LogFile=              ; e.g. TilingWM.log; empty = console only
ActiveBorderColor=#3B82F6  ; border of the active window; empty = off
InactiveBorderColor=  ; border of the other managed windows; empty = default
BorderWidth=4         ; frame around the active window in px; 0 = thin border only
```

(Inline comments are shown here for documentation only. In the real INI file,
comments must be on their own line starting with `;`.)

### Rules

Each rule is its own section named `[Rule.<something>]`. Rules are evaluated
from top to bottom; the first match wins.

```ini
[Rule.firefox]
Process=firefox.exe
Class=MozillaWindowClass
Action=float
```

- `Process` – executable name; `Class` – window class name.
- Matching is case-insensitive. `*` and `?` are wildcards; without wildcards
  the comparison is exact. An empty field matches everything, but at least one
  of the two must be set.
- Window titles are deliberately **not** used, because they change constantly.
- `Action`:
  - `float` – never tile; the window stays where you put it
  - `tile` – tile even if the window looks like a tool window, dialog or popup
  - `ignore` – do not manage the window at all

Tip: press `Ctrl+Alt+D` with `Debug=1` to see process and class names of all
managed windows in the log, or use the *AutoIt Window Info* tool.

## Which windows are tiled?

A window is tiled only if all of these conditions hold (`_Filter_Check` /
`_IsTileable` in `lib/Filter.au3`):

- visible and not minimized
- top-level window without owner (`GetWindow(GW_OWNER) = 0`), not a child
- has a title
- not cloaked (`DWMWA_CLOAKED`) – excludes hidden UWP frames and windows on
  other virtual desktops
- not a window of TilingWM itself, not a shell window (taskbar, desktop, start
  menu, tooltips, the "Not Responding" stand-in of hung apps, …)
- not a tool window, no-activate window, dialog (`#32770`) or caption-less
  popup – unless a `tile` rule matches
- not floating (manually toggled or by a `float` rule)

## Logging and debugging

Log lines go to the console (visible when the script is run from SciTE) and,
if `LogFile` is set, to that file. `Debug=1` adds detailed messages about every
event, filter decision and layout pass. `Ctrl+Alt+D` dumps the window model,
the tiling order and the last computed tiles.

`tests/Tests.au3` contains unit tests for the side-effect free parts (layout
calculation, gaps, rule matching). Run it like any AutoIt script.

## Architecture

```
TilingWM.au3          main script: startup, main loop, shutdown
lib/
  Log.au3             logging (console / file)
  Win32.au3           thin DllCall wrappers (user32, dwmapi, kernel32)
  Config.au3          INI reading, defaults, default file creation
  EventQueue.au3      ring buffer between callbacks and the main loop
  WindowModel.au3     window dictionary + order array            (detection)
  Filter.au3          tileability filter + rules                 (detection)
  Hooks.au3           shell hook + WinEvent hooks                (detection)
  Layouts.au3         layout registry + pure layout functions    (layout)
  WorkArea.au3        work area per monitor                      (layout input)
  Apply.au3           moving windows, Windows 11 frame correction (apply)
  Border.au3          coloured frame around the active window      (apply)
  Core.au3            glue: events -> model -> layout -> apply, drag & drop
  Commands.au3        hotkeys and _Cmd_* command functions
  SettingsGui.au3     settings window (writes the INI, then ReloadConfig)
  Tray.au3            tray icon and menu
tests/Tests.au3       unit tests for pure functions
```

The three layers only communicate through plain data:

1. **Detection** produces the window model (`$g_oWindows`, a
   `Scripting.Dictionary` keyed by window handle) and the order array
   (`$g_aOrder`) of tiled windows.
2. **Layout** receives a work-area rectangle `[x, y, w, h]` and a window count
   and returns a 2D array of rectangles. It knows nothing about windows.
3. **Apply** moves the n-th window of the order to the n-th rectangle.

Event flow: hook callbacks only push window events into an event queue, and
hotkeys only push commands into a separate command queue. The main loop drains
both queues, updates the model, and triggers a **debounced** re-layout, so a
burst of events (e.g. an application opening several windows) results in a
single layout pass. This also avoids reentrancy problems. The queues are
guarded against being interrupted by another handler; if an event is ever
dropped, the main loop recovers with a full rescan of all windows.

Windows are moved asynchronously (`SWP_ASYNCWINDOWPOS`, `ShowWindowAsync`):
a busy or hung application can never freeze TilingWM, and tiling never
activates a window or steals the focus.

Windows 11 draws invisible resize borders around windows. `Apply.au3` measures
them by comparing `GetWindowRect` with `DWMWA_EXTENDED_FRAME_BOUNDS` and
enlarges the target rectangle accordingly, so tiles line up exactly. The
process is per-monitor DPI aware, so all coordinates are physical pixels.

## Adding a new layout

1. Write a pure function in `lib/Layouts.au3` with the standard signature. It
   receives the usable area (outer gap already removed) and the number of
   windows (always ≥ 1), and returns a `[$iCount][4]` array of touching
   rectangles. Inner gaps are applied automatically afterwards.

   ```autoit
   ; Monocle: every window covers the whole area.
   Func _Layout_Monocle($aArea, $iCount)
       Local $aRects[$iCount][4]
       For $i = 0 To $iCount - 1
           _Layout_SetRect($aRects, $i, $aArea[0], $aArea[1], $aArea[2], $aArea[3])
       Next
       Return $aRects
   EndFunc
   ```

2. Register it in `_Layout_RegisterBuiltins()`:

   ```autoit
   _Layout_Register("monocle", "_Layout_Monocle")
   ```

3. Done. Select it with `Layout=monocle` in `[General]`, or cycle to it with
   `Ctrl+Alt+L`. The core never needs to change: layouts are resolved by
   name and called via `Call()`.

Optionally add a test for the new function to `tests/Tests.au3`.

## Not part of version 1

Multiple monitors, virtual workspaces, a drop preview while dragging, and
layouts other than Fibonacci. The model
already contains `Monitor` and `Workspace` fields, `_WorkArea_Get()` takes a
monitor index, and the last computed tiles are kept in `$g_aLastTiles` for a
future preview.
