# TilingWM

A dynamic tiling window manager for Windows 11, written in AutoIt.

TilingWM automatically arranges all suitable top-level windows on the work area
of each monitor (the screen without the taskbar). It reacts to windows
being opened, closed, minimized and restored through Windows hooks (no
polling), and lets you rearrange windows by mouse (drag & drop) or by hotkey.

Features: eight layouts with adjustable splits, floating windows (manual and
by rule), a scratchpad for helper windows, drag & drop and hotkey reordering,
directional focus, a coloured frame around the active window, a settings
window and multiple monitors.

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
   default values, and TilingWM asks once whether it should start with
   Windows (see [Start with Windows](#start-with-windows)).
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
| `Ctrl+Alt+S`         | `ToggleScratchpad` | Show the next scratchpad window, or hide the active one (see "Scratchpad") |
| `Ctrl+Alt+Shift+S`   | `MoveToScratchpad` | Move the active window to the scratchpad (it is hidden)    |
| `Ctrl+Alt+L`         | `NextLayout`  | Switch to the next layout                                       |
| `Ctrl+Alt+Shift+L`   | `PrevLayout`  | Switch to the previous layout                                   |
| `Ctrl+Alt+,`         | `ShrinkMaster`| Make the main area smaller (5 % steps)                          |
| `Ctrl+Alt+.`         | `GrowMaster`  | Make the main area larger                                       |
| `Ctrl+Alt+Shift+,`   | `DecMasters`  | Fewer windows in the main area                                  |
| `Ctrl+Alt+Shift+.`   | `IncMasters`  | More windows in the main area                                   |
| `Ctrl+Alt+Backspace` | `ResetLayout` | Reset the split of the current layout to the defaults           |
| `Ctrl+Alt+H`         | `PreselectRight` | `manual` layout: the next window goes to the right of the active one |
| `Ctrl+Alt+V`         | `PreselectDown`  | `manual` layout: the next window goes below the active one     |
| `Ctrl+Alt+Esc`       | `CancelPreselect`| `manual` layout: cancel the preselection                       |
| `Ctrl+Alt+P`         | `MoveToPreselection` | `manual` layout: move the active window into the preselected area |
| `Ctrl+Alt+T`         | `ToggleSplit` | `manual` layout: turn the split next to the active window (side by side / on top of each other) |
| `Ctrl+Alt+R`         | `Retile`      | Rescan all windows, retry unmovable ones, re-apply the layout (also resumes a paused tiling) |
| `Ctrl+Alt+Shift+P`   | `TogglePause` | Pause / resume tiling (see [Pausing](#pausing))                 |
| `Ctrl+Alt+D`         | `DumpState`   | Write the internal state to the log (debugging)                 |
| `Ctrl+Alt+Shift+Q`   | `Quit`        | Exit TilingWM (all hooks are removed cleanly)                   |

The easiest way to change a hotkey is the *Hotkeys* tab of the settings
window: click the field of an action and press the new key combination
(`Esc` cancels; `Backspace`, `Del` or *Clear* disables the hotkey). While a
field is recording, all key presses go to it, so TilingWM's own hotkeys and
Windows shortcuts do not react. Recording stops after 15 seconds or when the
settings window loses the focus. The settings window warns about a
combination that is already used for another action, that would block an
AltGr character on your keyboard layout, or that Windows uses itself
(e.g. `Alt+Tab`, `Win+L`). A key without Ctrl, Alt or Win is only accepted
for keys that do not type anything (e.g. `F1`-`F24`).

In `TilingWM.ini` the hotkeys are stored in the `[Hotkeys]` section using
AutoIt `HotKeySet` syntax: `^` = Ctrl, `!` = Alt, `+` = Shift, `#` = Win,
e.g. `^!{LEFT}` = `Ctrl+Alt+Left`. An empty value disables a hotkey.

If a hand-edited `TilingWM.ini` assigns the same key combination to more
than one action, TilingWM shows a message at every start and after
*Reload settings* until it is fixed. Combinations are compared like in the
settings window, so `^!f`, `!^f` and `^!F` count as the same. Only the first
action in the order of the `[Hotkeys]` defaults gets the hotkey; the message
says which one works. Tiling and the other hotkeys keep working while the
message is open; *OK* opens the settings window on the *Hotkeys* tab.

The focus and move hotkeys find the neighbouring window by the position of
the tiles on the screen, so they work with every layout. If the active window is not
tiled (floating, or no managed window is active), the first tile gets the
focus. At the edge of a monitor they continue on the neighbouring monitor
(see "Multiple monitors"). As in most tiling window managers, the arrow keys
move the focus and Shift + arrow keys move the window. (Before version 0.5.0, `Ctrl+Alt+Left/Right`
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
(Combinations assigned to two actions of TilingWM itself are reported by the
message described above, not by the notification.)

## Layouts

| Layout | Arrangement | Adjustable |
|---|---|---|
| `fibonacci` | Spiral: each window takes the left/top part of the remaining space | every split (mouse); first split also by hotkey |
| `master-stack` | Main area on the left, the other windows stacked on the right | main area share and window count |
| `wide` | Main area on top, the other windows side by side below | main area share and window count |
| `centered-master` | Main area in the middle, the other windows in columns left and right (wide screens) | main area share and window count |
| `columns` | All windows side by side, equal widths | - |
| `rows` | All windows on top of each other, equal heights | - |
| `grid` | All windows in an even grid | - |
| `monocle` | Every window covers the whole area; the active one is in front | - |
| `manual` | You decide where each new window goes (binary split tree, see below) | every split (mouse and hotkeys) |

Switch layouts with `Ctrl+Alt+L` / `Ctrl+Alt+Shift+L`; the layout at startup
is chosen in the settings window (*Layout* tab).

**Adjusting the split** (adjustable layouts):

- **Mouse:** resize a tiled window at the border to its neighbour; the new
  size becomes the new split, the neighbours adapt. In the other layouts the
  window snaps back.
- **Hotkeys:** `Ctrl+Alt+,` / `Ctrl+Alt+.` make the main area smaller / larger,
  `Ctrl+Alt+Shift+,` / `Ctrl+Alt+Shift+.` change the number of windows in it,
  `Ctrl+Alt+Backspace` resets the split.
- The main area share is limited to 10-90 %, the number of main windows to
  1-10. Every layout keeps its own split on every monitor while TilingWM
  runs; the hotkeys change the split on the monitor of the active window.
  After a restart the defaults (`MasterRatio`, `MasterCount`) apply.

**On-screen hint:** after a layout change (hotkey or settings window) the
name of the new layout is shown for about a second in the middle of the
monitor of the active window, then it fades out. The split hotkeys show the
new value the same way ("Main area 55 %", "Main area: 2 windows",
"Split reset"; in the manual layout "Window 60 %" and the new split
direction). The hint never takes the focus and cannot be clicked. Switch it
off in the settings window (*Layout* tab) or with `ShowLayoutHint=0`.

### Manual layout

In the `manual` layout (modelled on bspwm) every new window **splits an
existing window** into two halves, and you decide which window and in which
direction:

1. Activate the window that should be split.
2. Press `Ctrl+Alt+H` (new window to the right) or `Ctrl+Alt+V` (new window
   below). The window gets an orange frame, and the half where the new window
   will appear is shown in orange (the *preselection*).
3. Open the new window: it takes that half.

Pressing the same hotkey again or `Ctrl+Alt+Esc` cancels the preselection.
A new window goes to the preselected area even if its application opens it
on another monitor (it may show up there for a moment).

**Existing windows** can be put into the preselected area as well, also from
another monitor: activate the window and press `Ctrl+Alt+P`, or drag it with
the mouse and drop it onto the preselected window (without a preselection,
dropping onto a window swaps the two as usual). Its old place goes to its
neighbour.

Without a preselection the active window is split along its longer side: a
window wider than high (or square) to the right, a higher one downwards
(windows that are open when TilingWM starts are arranged the same way, each
one splitting the previous one).

- `Ctrl+Alt+T` turns the split next to the active window: side by side
  becomes on top of each other and vice versa.
- `Ctrl+Alt+,` / `Ctrl+Alt+.` make the active window smaller / larger within
  its split (10-90 %); resizing with the mouse moves the split at that border.
  `Ctrl+Alt+Backspace` sets all splits back to 50 %.
- Closing or floating a window, or moving it to another monitor, gives its
  space to its neighbour in the split. A minimized, hidden or maximized window
  keeps its place and gets it back when it is shown again.
- The focus and move hotkeys work as in the other layouts; moving swaps two
  windows. A window moved to another monitor with the move hotkeys splits the
  window next to the edge it comes from.
- Every monitor has its own arrangement. It is kept while TilingWM runs, also
  when switching to another layout and back, but not across restarts.

## Mouse

- **Drag & drop:** drag a tiled window by its title bar and release the mouse
  over another tile: the two windows swap places. What counts is the **mouse
  position**, not the window position. Released over its own tile or outside
  any tile, the window simply snaps back.
- **Drop preview:** while you drag, the tile under the mouse that the window
  would swap with is highlighted (translucent, in the active border colour).
  Over another monitor but not over a tile there, the window would be added
  to that monitor: the tile it would get there is highlighted, as its layout
  would place it. In the manual layout, over the preselected window, the
  preselected half is highlighted in orange; a window added to a monitor
  with a preselection goes into the preselected half as well, so that half
  is shown in orange then, too. No highlight means the window snaps back. The preview uses the
  same rules as the drop itself, so what is highlighted is what happens on
  release. Switch it off in the settings window (*Layout* tab) or with
  `DropPreview=0`.
- **Add instead of swap:** hold `Ctrl` while releasing a window over a tile on
  **another monitor**: the window is added to that monitor and placed by its
  layout, instead of swapping places. The preview then highlights the tile
  it would get there. In the manual layout, over the preselected window, it still goes
  into the preselected half. On the window's own monitor the key changes
  nothing. Choose another key (`Shift`, `Alt`) or *Off (always swap)* in the
  settings window (*Layout* tab), or set `DropAddModifier` (`ctrl`, `shift`,
  `alt`, `off`).
- While a window is being dragged, the layout never moves it.
- **Resizing** a tiled window with the mouse changes the split in the
  adjustable layouts (see "Layouts"); in the others it snaps back.

## Floating windows

`Ctrl+Alt+F` takes the active window out of the tiling. It returns to the
position, size and maximized state it had before TilingWM tiled it. Pressing
`Ctrl+Alt+F` again tiles it again (appended at the end of the order); this
also works for windows that are floating because of a `float` rule.

Windows that are minimized, hidden (e.g. minimized to the tray) or moved to
another virtual desktop keep their place in the order. They get no tile while
they are away and return to the same place when they come back.

## Scratchpad

Some windows are needed often but only briefly: a terminal, notes, a
calculator, a password manager, a music player. As tiled windows they would
take a tile all the time. The **scratchpad** hides them and shows them on
demand, floating in front of the tiles:

- `Ctrl+Alt+Shift+S` moves the active window to the scratchpad: it leaves the
  tiling and is hidden (also from the taskbar and Alt+Tab). The other windows
  take its space. The on-screen hint (if switched on) names the window, e.g.
  "Moved to the scratchpad: Untitled - Notepad", and from the second window
  on how many windows the scratchpad holds.
- `Ctrl+Alt+S` shows a scratchpad window, centred on the monitor of the active
  window, in front of the tiles, and activates it. Pressing `Ctrl+Alt+S`
  again while it is active hides it again.
- The scratchpad holds any number of windows. Each time `Ctrl+Alt+S` shows a
  window, it is the next one, in the order they were moved to the scratchpad
  (after the last one it starts again with the first).
- If a scratchpad window is shown but not active (e.g. you clicked a tile),
  `Ctrl+Alt+S` brings it to the front first; the next press hides it.
- A scratchpad window is always shown in the same size: by default half the
  width and 60 % of the height of the work area (*Scratchpad width / height*
  on the *Layout* tab of the settings window, 20-100 %). A size or position
  you give it is not kept; the next time it is centred again.
- `Ctrl+Alt+F` on a shown scratchpad window tiles it again, which takes it
  out of the scratchpad. A scratchpad window that is closed leaves the
  scratchpad.
- When the tiling is paused and when TilingWM exits, all hidden scratchpad
  windows are shown (without taking the focus), so no window gets lost.
- Windows of elevated programs cannot be hidden by TilingWM unless it runs
  as administrator itself.
- The scratchpad is not saved: after a restart all windows are normal
  windows again.

## Maximized windows

Windows that are already maximized when TilingWM starts (or when they are
tiled with `Ctrl+Alt+F`) are restored and tiled. If you maximize a tiled
window yourself (`Win+Up`, double click on the title bar, maximize button),
TilingWM respects that: the window stays maximized and the other windows share
the screen behind it. As soon as you restore it, it returns to its tile.

Fullscreen windows are handled the same way: if you switch a tiled window to
fullscreen (`F11` in a browser or Windows Terminal, the fullscreen button of a
video), TilingWM does not move it and hides the active window frame. A window
counts as fullscreen when it has no title bar and covers the whole monitor
(not just the work area). When it leaves fullscreen, it returns to its tile.

## Active window border

The active window gets a coloured frame (default: blue `#3B82F6`, 4 pixels),
so you can see at a glance which window has the focus.

- The frame is drawn **around** the window, in the gap between tiles, with
  rounded corners that match Windows 11 windows (square on Windows 10). Keep
  `BorderWidth` less than or equal to `Gap`, otherwise it overlaps the
  neighbouring window (it is click-through, though). It follows the window
  while you drag it and disappears while the window is minimized,
  maximized or fullscreen.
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

## Multiple monitors

Every monitor is tiled on its own, with its own windows and its own split;
all monitors use the same layout and the same gaps. The primary monitor is
not special.

- **New windows** that open while TilingWM runs are tiled on the monitor of
  the last active tiled window, wherever the application opens them (it may
  show up on the other monitor for a moment). With a preselection in the
  `manual` layout, the preselection's monitor wins. Windows that are already
  open at startup stay on their monitor. To keep the application's choice,
  switch this off in the settings window (*General* tab) or set
  `NewWindowMonitor=application`.
- **New window on an empty monitor:** choose the empty monitor first, then
  start the program (e.g. from the Start menu). Either move the focus there
  with the focus hotkeys (`Ctrl+Alt+arrow keys`), or click the desktop of
  that monitor. The monitor gets a frame in the active border colour, and the
  next new window opens there and fills it; the other monitors are not
  rearranged. The choice ends when a window is activated or a window is
  moved there. A preselection
  in the `manual` layout still wins. This only works while new windows follow
  the active window (not with `NewWindowMonitor=application`). With two empty
  monitors, a second click on the desktop of the other one is not noticed
  (the desktop is already active); use the focus hotkeys to switch between
  them.
- **Mouse:** drag a window to another monitor. Released over a tile there, the
  two windows swap places (and monitors); released anywhere else on that
  monitor, or over a tile with `Ctrl` held (`DropAddModifier`), the window is
  added to it.
- **Keyboard:** the move hotkeys (`Ctrl+Alt+Shift+arrow keys`) move the window
  to the neighbouring monitor when there is no other window in that direction
  on its own monitor. An empty monitor in between is not skipped. It lands on
  the side it comes from (coming from the right it is placed on the right
  side), and the windows already there move as little as possible; on an
  empty monitor it gets the whole monitor. The focus hotkeys work the same
  way and also stop at an empty monitor (see above; with
  `NewWindowMonitor=application` they skip it).
  There is no separate "move to next monitor" hotkey.
- Moving a window with the Windows shortcut `Win+Shift+Left/Right` works too:
  it is tiled on the new monitor from then on.
- When a monitor is disconnected, its windows are tiled on the monitor that
  Windows moves them to. Connecting or rearranging monitors re-tiles
  everything.
- Gaps and border widths are in physical pixels on every monitor; they are
  not scaled with the monitor's display scaling.

## Virtual desktops

TilingWM has no workspaces of its own; use the virtual desktops of Windows 11
(`Win+Ctrl+D`, `Win+Tab`, `Win+Ctrl+Left/Right`). Windows on other desktops
are hidden by Windows: they get no tile and keep their place, so every desktop
effectively has its own arrangement. A window moved to another desktop
(`Win+Tab` → *Move to*) leaves the tiling of the current desktop; windows that
are shown on all desktops are tiled on every desktop.

## Screen changes

Changing the resolution or scaling, moving the taskbar or switching taskbar
auto-hide re-tiles all windows to the new work area automatically.

## Settings window

Double click the TilingWM tray icon (or right click → *Settings...*) to open
the settings window. The TilingWM version is shown small between the buttons
at the bottom. The window is wide rather than tall, so it also fits on small
or scaled screens; the tabs show their settings in two columns. It has four
tabs:

- **General** – gaps, re-layout delays, restore on exit, debug logging,
  log file, border colours, the monitor of new windows and *Start TilingWM
  with Windows*
- **Layout** – layout at startup, main area share, windows in the main area,
  the on-screen hint, the drop preview while dragging and the size of
  scratchpad windows, with a short explanation of the layouts; on the right,
  the keys that change the split, as currently set in the Hotkeys tab (also
  before saving; "not assigned" for cleared hotkeys)
- **Hotkeys** – the key combination of every action, shown readably
  (`Ctrl+Alt+Left`) and changed by pressing the new combination. The
  actions are grouped (focus, swap windows, windows, layout and split,
  manual layout, other) and the groups are spread over two columns. The
  **search field** at the top shows only the actions whose name, INI name,
  key combination or group heading contains all typed words (e.g. `float`,
  `manual split`, `other` or `ctrl+alt+f`). `Ctrl+F` jumps to the search field from every tab, `Esc`
  clears it, `Tab` moves on to the first result; groups without a match are
  hidden. The search only hides rows:
  *Save*, *Apply* and *Defaults* still apply to all hotkeys.
- **Rules** – add, change, remove and reorder rules (first match wins).
  Below the rules, the list of **open windows** shows title, process and
  class of every window a rule can apply to. Select a window (e.g. Firefox)
  and click *Add as rule* to let it float from now on - no need to know its
  process or class name. Selecting a window also fills in the fields, so you
  can change the action or empty the class first and then click *Add*.
  A rule with the same process and class is not added twice.

*Save* and *Apply* validate the input, write `TilingWM.ini` and apply the
changes immediately, without restarting TilingWM; *Save* then closes the
window, *Apply* keeps it open. Changed rules also apply to windows
that are already open (except windows you toggled manually). *Defaults* resets
the General and Hotkeys tabs, *Open INI file* opens the file in your text
editor.

The tray menu (right click) offers:

| Item              | Description                                                   |
|-------------------|---------------------------------------------------------------|
| *Settings...*     | Open the settings window (same as a double click)             |
| *Reload settings* | Re-read `TilingWM.ini` after editing it in a text editor      |
| *Retile*          | Rescan all windows and re-apply the layout (also resumes)     |
| *Pause tiling*    | Pause / resume tiling; checked while paused (see [Pausing](#pausing)) |
| *Exit*            | Quit TilingWM                                                 |

## Pausing

Sometimes TilingWM should leave all windows alone for a while (a
presentation, a game, arranging windows by hand) without quitting, which
would lose the order, the floating states and the layout adjustments.
`Ctrl+Alt+Shift+P` or *Pause tiling* in the tray menu pauses the tiling;
the same hotkey or menu item resumes it.

While paused:

- No window is moved or resized: no layout passes, dragging a window does
  nothing special, a maximized window that is opened stays maximized.
- The wide frame, the preselection and the drop preview are hidden, and the
  thin border colours are reset to the system default. A preselection is
  cancelled.
- The hotkeys that move or focus windows or change the layout do nothing.
  *Retile*, *Pause / resume*, *DumpState*, *Quit* and the settings window keep
  working.
- TilingWM still keeps track of the windows, so new windows are tiled and
  closed ones are gone once the tiling is resumed. A window you moved to
  another monitor by hand is tiled on that monitor.
- The tray icon shows a warning sign and its tooltip says
  "TilingWM - paused".
- Hidden scratchpad windows are shown, as the scratchpad hotkeys do nothing
  while paused.

Resuming (also with *Retile*) rescans all windows and tiles them again. The
pause is not saved: TilingWM always starts unpaused.

## Start with Windows

Check *Start TilingWM with Windows* in the settings window (*General* tab)
and click *Save* or *Apply*: TilingWM creates the shortcut `TilingWM.lnk` in
your Startup folder (`shell:startup`), so it starts when you sign in.
Unchecking deletes the shortcut again. This needs no admin rights and writes
nothing to the registry; the setting is not stored in `TilingWM.ini`, the
checkbox simply shows whether the shortcut exists.

- On the very first start (no `TilingWM.ini` yet) TilingWM asks once whether
  it should start with Windows. It is off unless you answer *Yes*.
- If you move the TilingWM folder, the shortcut still starts the old copy;
  the settings window then shows a note. Uncheck and check the box again and
  click *Save* to point it to the current copy. Saving the settings without
  touching the checkbox never changes the shortcut.
- To remove TilingWM, uncheck the box first, or delete `TilingWM.lnk` from
  `shell:startup` afterwards.
- If you disable TilingWM in Task Manager → *Startup apps*, Windows keeps the
  shortcut but does not run it; the checkbox still shows it as checked.

## Configuration (`TilingWM.ini`)

All settings of the settings window are stored in `TilingWM.ini` and can also
be edited with a text editor (use *Reload settings* in the tray menu
afterwards). A key combination that is assigned to more than one action is
reported in a message (see "Default hotkeys").

```ini
[General]
Layout=fibonacci      ; layout at startup (see "Layouts")
Gap=8                 ; pixels between adjacent tiles
OuterGap=8            ; pixels between tiles and the screen edge
DebounceMs=120        ; quiet time before a burst of events triggers one re-layout
DebounceMaxMs=500     ; maximum delay of a re-layout while events keep arriving
RestoreOnExit=0       ; 1 = move tiled windows back to their original place on exit
NewWindowMonitor=focused ; focused = monitor of the active window; application = where the app opens it
Debug=0               ; 1 = verbose DEBUG logging
LogFile=              ; file name only, e.g. TilingWM.log; only written with Debug=1
ActiveBorderColor=#3B82F6  ; border of the active window; empty = off
InactiveBorderColor=  ; border of the other managed windows; empty = default
BorderWidth=4         ; frame around the active window in px; 0 = thin border only
MasterRatio=50        ; default main area share in % (adjustable layouts)
MasterCount=1         ; default number of windows in the main area
DropPreview=1         ; 1 = highlight the drop target while dragging a window
ShowLayoutHint=1      ; 1 = show the new layout / split briefly on screen
DropAddModifier=ctrl  ; key to add a window to another monitor instead of swapping: ctrl, shift, alt, off
ScratchpadWidth=50    ; width of a shown scratchpad window in % of the work area (20-100)
ScratchpadHeight=60   ; height of a shown scratchpad window in % of the work area (20-100)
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

Tip: the easiest way to create a rule is the list of open windows in the
*Rules* tab of the settings window. Alternatively, press `Ctrl+Alt+D` with
`Debug=1` to see process and class names of all managed windows in the log,
or use the *AutoIt Window Info* tool.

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

Log lines go to the console (visible when the script is run from SciTE).
With `Debug=1` they also go to the file `LogFile` (if set), with detailed
messages about every event, filter decision and layout pass; without it no
log file is written, even if a name is set. `LogFile` is a file name only
(ending in `.log` or `.txt`, e.g. `TilingWM.log`); it is always written to the
TilingWM folder. Values with a folder, drive, `..` or another extension are
ignored with a warning, so a changed INI file cannot make an elevated
TilingWM write to or rename files elsewhere. When the log file grows beyond
1 MB it is renamed to `<name>.old` (replacing the previous one) and a new file
is started, so at most about 2 MB are kept. `Ctrl+Alt+D` dumps the window model,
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
  Autostart.au3       start with Windows (shortcut in shell:startup)
  EventQueue.au3      ring buffer between callbacks and the main loop
  WindowModel.au3     window dictionary + order array            (detection)
  Filter.au3          tileability filter + rules                 (detection)
  Hooks.au3           shell hook + WinEvent hooks                (detection)
  Layouts.au3         layout registry + pure layout functions    (layout)
  LayoutManual.au3    split tree of the manual layout (pure)     (layout)
  WorkArea.au3        monitors and their work areas             (layout input)
  Apply.au3           moving windows, Windows 11 frame correction (apply)
  Border.au3          frame around the active window, overlays       (apply)
  Drop.au3            drag & drop decision and preview area (pure)
  Scratchpad.au3      scratchpad: size, position and cycling order (pure)
  Osd.au3             short on-screen hint (layout name, split)      (apply)
  Core.au3            glue: events -> model -> layout -> apply, drag & drop
  Commands.au3        hotkeys and _Cmd_* command functions
  SettingsGui.au3     settings window (writes the INI, then ReloadConfig)
  HotkeyText.au3      hotkey text <-> HotKeySet syntax, hotkey columns (pure)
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
The settings window is the exception: it is created DPI unaware and scaled by
Windows to the monitor it is on, so it has the right size even after docking
a laptop or changing the display scaling without signing in again.

## Adding a new layout

1. Write a pure function in `lib/Layouts.au3` with the standard signature. It
   receives the usable area (outer gap already removed), the number of
   windows (always ≥ 1) and the layout parameters (master ratio, master count,
   Fibonacci splits - ignore them if the layout has nothing to adjust), and
   returns a `[$iCount][4]` array of touching rectangles. Inner gaps are
   applied automatically afterwards. Helpers such as `_Layout_StackVertical`,
   `_Layout_StackHorizontal` and `_Layout_RatioLength` make the pixels add up
   exactly.

   ```autoit
   ; Two columns of equal width, filled top to bottom.
   Func _Layout_TwoColumns($aArea, $iCount, $aParams)
       #forceref $aParams
       Local $aRects[$iCount][4]
       Local $iLeft = Ceiling($iCount / 2), $iHalf = Int($aArea[2] / 2)
       _Layout_StackVertical($aRects, 0, $iLeft, $aArea[0], $aArea[1], $iHalf, $aArea[3])
       If $iCount > $iLeft Then _Layout_StackVertical($aRects, $iLeft, $iCount - $iLeft, _
               $aArea[0] + $iHalf, $aArea[1], $aArea[2] - $iHalf, $aArea[3])
       Return $aRects
   EndFunc
   ```

   (With one window, that window takes the left column only; a real layout
   would handle that case.)

2. Register it in `_Layout_RegisterBuiltins()`:

   ```autoit
   _Layout_Register("two-columns", "_Layout_TwoColumns")
   ```

3. Optional: to make the layout adjustable by resizing windows with the
   mouse, write a pure handler
   `_LayoutResize_<Name>($aArea, $iCount, $aParams, $iIndex, $aOld, $aNew)`
   that returns the new parameters, and pass its name as the third argument
   of `_Layout_Register`. See `_LayoutResize_MasterStack` for an example.

4. Done. Select it with `Layout=two-columns` in `[General]` (or in the
   settings window), or cycle to it with `Ctrl+Alt+L`. The core never needs
   to change: layouts are resolved by name and called via `Call()`.

Add a test for the new function to `tests/Tests.au3`.

## Not implemented yet

Per-monitor settings (a different layout or different gaps per monitor).
