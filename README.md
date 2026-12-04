# displayctl

A macOS display-control CLI with **no daemon and no menu bar item** — a replacement for the everyday parts of BetterDisplay.

**English** · [简体中文](README.zh-CN.md)

- Display mode (resolution / HiDPI) on external displays
- Refresh rate
- ICC color profile (ColorSync)
- Direct `ioModeID` (the `MODE` column in the mode list)
- Link color mode: list and switch RGB/YCbCr, 8/10/12-bit, chroma, range (QuartzCore `CADisplay`)
- Read-only link diagnostics (IOAV ColorElements / TimingElements / current link)

## Why this exists

Display utilities usually install a background daemon and a menu bar item. On macOS 26/27 that combination triggers a menu bar redraw path which degrades WindowServer over time.

`displayctl` does none of it: no daemon, no listening port, no `NSStatusItem`. It runs, it changes the display, it exits.

## Build

Requires Xcode or Command Line Tools (`swiftc` + `clang`, QuartzCore):

```bash
./build.sh
# output: ./displayctl
```

## Usage

```bash
./displayctl list
# [1] Built-in Retina Display  id=1 ...
#     current: 1800x1169 HiDPI 120.00Hz 8-bit mode=66
# [2] U2879G6  id=3 ...
#     current: 2560x1440 HiDPI 50.00Hz 8-bit mode=125

# List modes (by default only the current logical resolution and HiDPI type)
./displayctl modes --display U2879G6
./displayctl modes --res 2560x1440

# Preview, then apply: 2560x1440 logical, HiDPI (5120x2880 pixels), 50 Hz
./displayctl set --display U2879G6 --res 2560x1440 --hz 50 --hidpi on --dry-run
./displayctl set --display U2879G6 --res 2560x1440 --hz 50 --hidpi on

# Pick a mode by ID (the MODE column from `modes`)
./displayctl set --display U2879G6 --mode-id 125

# ICC profile
./displayctl profile list --display U2879G6
./displayctl profile set --display U2879G6 --name 'Calibrated "U2879G6"'
./displayctl profile set --display U2879G6 --url ~/Library/ColorSync/Profiles/foo.icc
./displayctl profile reset --display U2879G6

# Link color mode (QuartzCore CADisplay)
./displayctl color-mode modes --display U2879G6
./displayctl color-mode modes --display U2879G6 --all
./displayctl color-mode set --display U2879G6 --connection-mode 5800643192036265728 --dry-run
./displayctl color-mode set --display U2879G6 --connection-mode 5800643192036265728
```

- If `--display` is omitted and there is exactly one external display, it is selected automatically.
- `--res` is the **logical** resolution (UI points). HiDPI doubles the pixel count; `--hidpi off` forces LoDPI.
- Without `--hz`, the current refresh rate is kept when possible. With `--hz`, only an exact match is accepted.
- If the target mode is already active, the command returns without touching anything.
- Changes apply immediately. The external display may blink once and come back; the built-in display stays usable throughout.

## GUI and TUI

A native window (AppKit, no Dock icon, no menu bar; closing it quits):

```bash
displayctl gui
```

Three tabs — mode / link color / ICC. Double-click a row or press Apply. The write path is identical to the CLI, including read-back verification.

A full-screen terminal UI (keyboard only):

```bash
displayctl ui
```

`↑↓` select, `←→` switch display, `Tab` change pane, `Enter` apply, `a` toggle all link modes, `r` refresh, `q` quit. Requires an interactive stdin.

## Link color mode

macOS exposes the external display link mode as a QuartzCore `CADisplayMode`. `displayctl` enumerates it via `CADisplay.availableModes` and switches with `setCurrentMode:`. The mode ID is `CADisplayMode.internalRepresentation`, the same number BetterDisplay CLI calls `connectionMode`.

Measured on an external U2879G6 at 3840x2160@50:

- 8-bit RGB Full → `5800643192036265728` (color-id 87)
- 8-bit YCbCr 4:4:4 Limited → `7277823869813788416` (color-id 90)
- 8-bit RGB Limited → `6953564696643112704`
- 8-bit YCbCr 4:2:0 Limited → `2449965069272616704`
- 10-bit YCbCr 4:2:0 Limited → `7097679884718968576` (color-id 106)

These IDs are model-specific. After a reboot or a cable re-plug, macOS may fall back to 8-bit YCbCr 4:4:4 Limited. Always confirm with `--dry-run` or `color-mode modes` before switching.

## What it does not do

- **No EDID override, no virtual displays.** It will not invent a resolution your panel does not support. `modes` lists what the hardware and macOS have already negotiated; the tool only selects.
- **No HDR metadata control.** That switch lives in System Settings; there is no second path here.
- **No daemon, no hot-plug watcher.** After a re-plug, macOS restores the last mode by itself. If it restores the wrong one, run the command again.
- **Link color mode is not guaranteed on every display.** It depends on whether the DCP exposes link modes as `CADisplayMode`. Some displays expose one; then there is one.
- **Not signed or notarized.** Building from source produces no Gatekeeper prompt. If you download a prebuilt binary, right-click to open, or clear the quarantine attribute yourself.

## Notes

- No root required. Writes go through QuartzCore `CADisplay`; a small set of read-only IOAV interfaces is used for diagnostics.
- ICC profiles must be installed and readable. `--name` matches against ColorSync's registry; `--url` takes a path directly.
- Major macOS updates may reset display modes. Re-run the command.
- To apply a mode at login, write your own LaunchAgent that calls the tool once and exits — the tool itself stays out of the way.

## License

MIT. See [LICENSE](LICENSE).
