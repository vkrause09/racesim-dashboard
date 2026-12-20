# simdash

Universal sim-racing dashboard for **Forza Horizon 6**, **Assetto Corsa**, and **Assetto Corsa Rally**.
One executable provides a launcher, a dashboard runtime, a telemetry probe, and a widget-based layout editor.

![simdash dashboard — built-in ACR Rally layout running on demo telemetry](docs/images/dashboard.png)

![simdash dashboard — built-in FH6 Track layout running on demo telemetry](docs/images/dashboard-fh6.png)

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

## Launcher

The launcher window lists profiles on the left and has **Profile** and **Theme** tabs on the
right.

![simdash launcher](docs/images/launcher.png)

- Game, Units, Layout, and Monitor are searchable dropdowns: type to filter, use arrow keys,
  `Enter` or click to pick, `Esc` or click outside to close.
- Display size supports an **aspect-ratio lock**: enable it, edit the ratio (or pick a preset
  16:9 / 4:3 / 21:9 / 1:1), and changing width or height keeps the ratio.
- Every text/number field supports normal typing, click-to-select, cursor movement, and
  backspace/delete.

## Themes

The launcher's **Theme** tab edits the shared UI/editor theme live:

- Presets: Default, Midnight, Light, Amber.
- Colors: background, panel, border, text, muted, accent, good, and bad. Click a swatch to open
  a color picker or edit the hex value directly.
- UI font path (absolute or relative to `data/`); leave empty for the built-in/system UI font.

Theme settings are stored in `data/config.json` under `theme` and apply to both the launcher and
the editor. Use **Save** to persist changes.

## Data folder

`data/` lives next to the executable and is created on first run:

```
data/config.json            global settings, theme, and profile list
data/layouts/*.sdash.json   editable layouts
data/assets/ui.ttf          optional launcher/editor font (or set a font path in the Theme tab)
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

![simdash layout editor](docs/images/editor.png)

The inspector includes whole-box alignment buttons (left / center H / right / top /
center V / bottom relative to the layout). Channel, layout, corner, alignment and asset
selectors open searchable dropdowns: type to filter, use arrow keys, `Enter` or click to
pick, `Esc` or click outside to close.

**Widget & Colors tabs show only fields relevant to the selected widget kind** — no more
dead controls. Hover any button, field, or checkbox for a concise tooltip explaining what
it does.

Widgets support **shapes** (rect, rounded, circle), **rotation**, border width/color, horizontal
and vertical alignment, and per-widget colors with a color picker on every color field. Tach and
bar widgets can render as **circular gauges**: set Shape to Circle and configure arc degrees,
start angle, bar thickness, and optional Fill→Secondary gradient. Lamps support on/off text,
fill, and border colors plus a solid (no-flash) mode; tyres support color-coded temperatures;
shift lights treat a blink interval of 0 as solid.

The composite lap, delta, progress, power-bar, and pedal widgets were removed; the same
displays are built from Value, Bar, and Text widgets.

Add an **Image** widget to show custom images. Use the **Pick** button to open the in-app file
browser, choose an image (PNG/JPG/BMP/TGA/GIF/QOI), and it is imported into
`data/assets/images/`. Bind a trigger channel and threshold to switch between the off image and
optional on image (preserving the image's aspect ratio inside the widget box).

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
