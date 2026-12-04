# SketchyBar + OmniWM Integration

> **由来:** **Upstream** SketchyBar・OmniWM / **Configuration** workspace・keybinding設定 / **Custom** plugins・Pomodoro・通知連携（[区分](../provenance.md#区分)）

A system that integrates the macOS tiling window manager OmniWM with the status bar SketchyBar to visualize workspaces and applications.

## Overview

- **Workspace Display**: Dynamically shows only active workspaces
- **App Display**: Shows apps in the focused workspace as icons
- **Mode Display**: Visualizes OmniWM key modes (Main/Service/Pomodoro)
- **Pomodoro Timer**: Keyboard-only operable timer feature
- **Layout Popup**: Popup display showing all workspaces
- **Notification Badges**: Displays Claude Code notifications per workspace

## UI Layout

```
┌────────────────────────────────────────────────────────────────┐
│ [MODE] │ [1] [2●] [T] │ [App] [App] [App]                     │
│  MAIN  │ Workspaces   │ Apps in workspace                     │
└────────────────────────────────────────────────────────────────┘
   Left side
```

| Element | Description |
|---------|-------------|
| **Mode Indicator** | Shows current mode (MAIN/SERVICE/POMO) with icon and color |
| **Workspaces** | Shows only non-empty workspaces, highlights focused one, includes notification badges |
| **Apps** | Shows apps in current workspace as icons |

## Mode Display

`init.luau` defines 3 key modes:

### Main Mode (Normal)

```
┌──────────────┐
│ 󰍹  MAIN     │  ← Accent color (blue)
└──────────────┘
```

- Normal operation mode
- Window operations and workspace navigation available

### Service Mode (Settings)

```
┌──────────────┐
│ ⚙  SERVICE  │  ← Warning color (orange)
└──────────────┘
```

When entering Service Mode, the entire UI changes to orange:
- Workspace borders
- App borders
- Focused highlight

Additionally, keybinding help is displayed on the right:

```
┌─────────────────────────────────────────────────────────────┐
│ esc:exit  r:balance  f:float  c:clear-badges  ⌫:close-others │
└─────────────────────────────────────────────────────────────┘
```

### Pomodoro Mode (Timer)

```
┌──────────────┐
│ 󰔛  POMO     │  ← Pomodoro color (green)
└──────────────┘
```

When entering Pomodoro Mode, the entire UI changes to green.
Operate the Pomodoro timer using only the keyboard.

Keybinding help is displayed on the right:

```
┌────────────────────────────────────────────────────────────────┐
│ esc:exit  s:start/pause  r:reset  1:5m 2:15m 3:25m 4:45m 5:60m │
└────────────────────────────────────────────────────────────────┘
```

## Workspace Display

```
┌─────────────────────────┐
│ [1]  [2]  [T]  [C]     │
│      ↑                  │
│   Visible               │
└─────────────────────────┘
```

- Shows **only non-empty workspaces** (empty ones hidden)
- **Visible workspace on each monitor** is highlighted with mode color (not just the focused one)
- **Click to switch workspaces**
- **Badge shows notification count** when notifications exist

### Multi-Monitor Display

When multiple monitors are connected, each monitor's workspace list shows a monitor label:

```
Main monitor:  [メイン  1  2  T]
Sub monitor:   [サブ1   C  F]
```

- Monitor 1 = "メイン", Monitor 2 = "サブ1", Monitor 3 = "サブ2", ...
- Single monitor: no label displayed
- Each monitor independently highlights its visible workspace

### Notification Badges

```
┌───────────┐
│ [1] ●2    │  ← 2 notifications on workspace 1
└───────────┘
```

Notifications from Claude Code (permission, idle, complete) are displayed as badges per workspace.

## App Display

```
┌─────────────────────────────────┐
│ [󰈹]  [󰨞]  [󰙯]  [  Ghostty  ] │
│  ↑    ↑    ↑         ↑         │
│ Firefox VS Code Discord  Focused │
└─────────────────────────────────┘
```

- Shows **all apps in current workspace as icons**
- Focused app shows **icon + label + highlight**
- Apps are ordered by name descending, so this does not always match `alt-h` / `alt-l`
- Icon mapping uses upstream [sketchybar-app-font](https://github.com/kvndrsslr/sketchybar-app-font) `icon_map.sh` (v3.0.28). Keep it in sync with the installed font version; only the shellcheck directive on line 2 is a local patch
- Apps missing from upstream (e.g. Aqua Voice) are mapped in `workspace_apps.sh`

## Layout Popup

Press `alt+shift+/` to show a popup of all workspaces:

```
┌────────────────────────────────────┐
│ 󰄯  1  │  Firefox  VS Code         │  ← Focused
│ 󰄰  2  │  Slack  Discord           │
│ 󰄰  T  │  Ghostty                  │
│ 󰄰  C  │  Cron                     │
└────────────────────────────────────┘
```

- **Shows all workspaces and their apps**
- Focused shown as 󰄯, others as 󰄰
- **Click to switch workspaces**
- **Toggle behavior** (press again to close)

## Key Bindings

### Main Mode

| Key | Action |
|-----|--------|
| `alt+1-9` | Move to workspace 1-9 |
| `alt+t/c/f/b/v` | Move to workspace T/C/F/B/V |
| `alt+r` | Move to workspace R (Rex) |
| `alt+shift+r` | Move window to workspace R |
| `alt+h/j/k/l` | Move focus (left/down/up/right) |
| `alt+shift+h/j/k/l` | Move window |
| `alt+shift+1-9` | Move window to workspace |
| `alt+/` | Toggle split orientation |
| `alt+shift+/` | Show layout popup |
| `alt+s` | Toggle SketchyBar visibility |
| `alt+tab` | Return to previous workspace |
| `alt+shift+;` | Enter Service Mode |
| `alt+shift+p` | Enter Pomodoro Mode |
| `ctrl+alt+←/→` | Move between non-empty workspaces |

Rex windows (`com.superlogical.rex`, including Rex Beta) are automatically assigned to workspace R.
Ghostty windows (`com.mitchellh.ghostty`) are automatically assigned to workspace G, and 1Password windows (`com.1password.1password`) to workspace P.
Use `alt+g` to switch to workspace G and `alt+p` to switch to workspace P. `alt+shift+g` still moves windows to G, and `alt+shift+p` still enters Pomodoro Mode.

### Service Mode

| Key | Action |
|-----|--------|
| `esc` | Return to Main Mode |
| `r` | Balance window sizes |
| `f` | Toggle floating/tiling |
| `c` | Clear all notification badges |
| `backspace` | Close all other windows |

### Pomodoro Mode

| Key | Action |
|-----|--------|
| `esc` | Return to Main Mode |
| `s` | Start/pause timer |
| `r` | Reset timer |
| `1` | Set to 5 minutes |
| `2` | Set to 15 minutes |
| `3` | Set to 25 minutes |
| `4` | Set to 45 minutes |
| `5` | Set to 60 minutes |
| `alt+shift+/` | Show layout popup |

## Configuration Files

### SketchyBar

```
~/.config/sketchybar/
├── sketchybarrc          # Main configuration
└── plugins/
    ├── workspaces.sh     # Workspace display
    ├── workspace_apps.sh # App display
    ├── mode.sh           # Mode display
    ├── space.sh          # Workspace focus
    ├── wm.sh             # OmniWM queries (omniwmctl)
    ├── show_layout.sh    # Layout popup
    ├── claude.sh         # Notification badges
    ├── colors.sh         # Color definitions
    ├── icon_map.sh       # App icon mapping
    ├── toggle_bar.sh     # Bar visibility toggle
    └── pomodoro.sh       # Pomodoro timer display
```

### OmniWM

```
~/.config/omniwm/
├── settings.luau         # Workspaces, gaps, IPC
└── init.luau             # Key bindings, modes, app rules, SketchyBar triggers
```

Workspace IDs in OmniWM are numeric. Letter workspaces are IDs 10-35 with display names A-Z, and SketchyBar and the scripts use the display names.
OmniWM reloads both files when they are saved.

## Event Flow

### On Workspace Change

```
OmniWM (workspace change)
    ↓ workspace.active event (init.luau)
sketchybar --trigger wm_workspace_change
    ↓
workspaces.sh  → Update workspace list
workspace_apps.sh → Update app list
claude.sh → Update badges
```

### On Mode Change

```
OmniWM (alt+shift+;)
    ↓ keybinds.submap event (init.luau)
sketchybar --trigger wm_mode_change MODE=<mode>
    ↓
mode.sh → Update mode display
        → Change all UI colors
        → Show/hide keybinding help
```

### On Focus Change

```
macOS (app focus change)
    ↓ front_app_switched
workspace_apps.sh → Highlight focused app
claude.sh → Clear notifications if editor/terminal
```

## Color Scheme

| Usage | Color | Value |
|-------|-------|-------|
| Accent color (Main Mode) | Blue | `0xff0055bb` |
| Service color (Service Mode) | Orange | `0xffff6600` |
| Pomodoro color (Pomodoro Mode) | Green | `0xff28a745` |
| Background | Transparent/Dark | `0x00000000` / `0xff1e1f29` |
| Text | White | `0xffffffff` |

## Performance Optimization

- **State file-based differential updates**
  - `${XDG_RUNTIME_DIR:-$HOME/.cache}/sketchybar/workspaces_state` - Workspace state
  - `${XDG_RUNTIME_DIR:-$HOME/.cache}/sketchybar/apps_state` - App state
  - Skip UI rebuild if no changes

- **Dynamic item management**
  - Show only non-empty workspaces
  - Update app list only on workspace change

## Troubleshooting

### SketchyBar Not Displaying

```bash
# Restart SketchyBar
brew services restart sketchybar

# Reload configuration
sketchybar --reload
```

### Workspaces Not Updating

```bash
# Check OmniWM state (IPC must be enabled)
omniwmctl query workspaces --format table

# Manual trigger
sketchybar --trigger wm_workspace_change
```

### Icons Not Displaying

```bash
# Check if sketchybar-app-font is installed
ls ~/Library/Fonts/ | grep -i sketchybar
```

### Mode Changes Not Reflected

```bash
# Manual trigger
sketchybar --trigger wm_mode_change MODE=main
```
