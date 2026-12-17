# simdash

Universal sim-racing dashboard for **Forza Horizon 6**, **Assetto Corsa**, and **Assetto Corsa Rally**.
One executable provides a launcher, a dashboard runtime, a telemetry probe, and a widget-based layout editor.

## Universal dashboard model

Layouts are `.sdash.json` files that bind widgets to **canonical telemetry channels**
(`speed`, `rpm`, `gear`, `throttle`, `brake`, `tyre_temp_fl`, `lap_delta`, ...), not to a game.
Two backends feed the same canonical dataset:

- **Forza** — UDP Data Out, default `127.0.0.1:20067` (324-byte packet).
- **Assetto** — shared memory for AC (`ac`) and ACR (`acr`), with an `auto` variant that picks by
  block size (AC1 physics is the 580-byte prefix of ACR's 800-byte block).
- **Demo** — animated values for previews and editor work, no game required.

Canonical units are km/h, °C, PSI, W, Nm, and bar; the launcher's unit setting converts for display.
Gears are normalised to `-1` reverse, `0` neutral, `1..` forward. Unsupported channels are NaN;
each widget chooses whether to show a placeholder, hide itself, or draw zero.

The renderer is shared by the runtime and editor. The built-in ACR and FH6 dashboards are
recreated as editable layouts (`acr-rally`, `fh6-track`) written to `data/layouts/` on first run.

## Modes

```
simdash                       Launcher window
simdash run --profile <id>    Dashboard window
simdash editor [--layout <id|path>]
simdash probe --profile <id>  Telemetry dump (use simdash-console.exe on Windows)
```

Only one dashboard runs at a time; starting another stops the previous one. The dashboard
writes a heartbeat to `data/logs/status.json` so the launcher can show running state.
There is no telemetry hub: the active dashboard owns the backend connection.

## Data folder

`data/` lives next to the executable and is created on first run:

```
data/config.json            global settings + profile list
data/layouts/*.sdash.json   editable layouts
data/assets/ui.ttf          optional launcher/editor font (falls back to Segoe UI / Arial / raylib default)
data/assets/font.ttf        optional dashboard font (falls back to Arial Bold / raylib default)
data/assets/images/         custom image widget assets (PNG/JPG/BMP/TGA/GIF/QOI)
data/logs/status.json       dashboard heartbeat
```

## Editor

The editor is a separate window/process (`simdash editor`). It has a widget palette, a
pan/zoom/snap canvas with drag-to-move and corner resize handles, and an inspector with
Widget/Colors/Layout tabs. Widgets can be duplicated, deleted, reordered, nudged with arrow
keys, and previewed with demo telemetry. Undo/redo uses layout snapshots (64 deep).
Save writes to `data/layouts/<id>.sdash.json`.

The inspector includes whole-box alignment buttons (left / center H / right / top /
center V / bottom relative to the layout). Channel, layout, corner, alignment and asset
selectors open searchable dropdowns: type to filter, use arrow keys, `Enter` or click to
pick, `Esc` or click outside to close.

**Widget & Colors tabs show only fields relevant to the selected widget kind** — no more
dead controls. Hover any button, field, or checkbox for a concise tooltip explaining what
it does.

Add an **Image** widget to show custom images. Put files in `data/assets/images/`, pick an
**Off image** and optional **On image**, then bind a trigger channel and threshold. The on
image is shown while the channel is at or above the threshold, otherwise the off image is
shown (preserving the image's aspect ratio inside the widget box).

Shortcuts: `Ctrl+S` save, `Ctrl+Z` / `Ctrl+Y` undo/redo, `Ctrl+D` duplicate,
`Ctrl+N` new layout, `Del` delete, `G` grid, `N` snap, `P` preview, `[`/`]` draw order,
arrows nudge (`Shift` = 10 units), wheel zoom, middle-mouse pan, `Esc` deselect/cancel.

## Game setup

- **Forza Horizon 6** — enable Data Out in HUD/Gameplay settings, IP `127.0.0.1`, port `20067`
  (matching the profile's telemetry port).
- **Assetto Corsa** — select the `ac` profile; shared memory is read automatically while the game
  or its launcher is running.
- **Assetto Corsa Rally** — select the `acr` profile; same shared-memory interface with ACR sizes.

## Building

Requires Zig 0.17.1. raylib-zig 6.2.0 is vendored in `zig-pkg/`.

```
zig build          # build zig-out/bin/simdash.exe (+ simdash-console.exe)
zig build test     # run unit tests
zig build dist     # install distributable executables
zig build run -- editor
zig build probe -- probe --profile demo
```

Unit tests cover packet parsing, Assetto struct offsets, config/layout validation, unit
conversions, formatting, and built-in layouts.
