# Sim Dash — Implementation Plan

Universal sim-racing dashboards for **Forza Horizon 6**, **Assetto Corsa**, and **Assetto Corsa Rally**,
with a launcher and a widget-based dashboard editor.

## Locked decisions

- Windows-first.
- One executable, four modes: launcher, dashboard runtime, editor, probe.
- Universal layouts: a layout binds to canonical telemetry channels, never to a game.
- Two telemetry backends: Forza (FH6 UDP) and Assetto (AC/ACR shared memory), plus a demo backend.
- Unsupported channels are NaN; widgets choose placeholder / hide / zero.
- Widget-based editor first, scripting later.
- Existing ACR and FH6 dashboards are recreated as editable layouts that preserve their look.
- Only one dashboard runs at a time. No telemetry hub.
- Data lives in `data/` next to the executable.
- raylib + raygui for launcher, editor, and dashboard windows.
- Editor runs in its own process/window.

## Phase 0 — Repo setup

- [x] Create `todo.md`.
- [x] Adopt `references/zig fh6 dash/fh6-sim-dash` as the canonical FH6 source (already copied into `src/backends`).
- [x] Switch project to raylib-zig 6.2.0 (same revision as the ACR dashboard).
- [x] Single `simdash.exe` with mode dispatch.
- [x] Add `data/` tree (`config.json`, `layouts/`, `assets/`, `logs/`).
- [ ] Note the duplicate `references/zig ACR dash/fh6-sim-dash` for later removal.
- [x] Add README describing the universal-dashboard/backend model.

## Phase 1 — FH6 on Zig 0.17.1

- [x] Port the 324-byte packet parser (`src/backends/forza.zig`).
- [x] Packet tests: size, field offsets, gear encoding, speed conversion, pedal normalisation.
- [x] Port the UDP receive thread and bind/socket setup to the backend interface.
- [x] `probe` mode prints raw FH6 fields.
- [ ] Verify live telemetry against FH6 Data Out.
- [ ] Document FH6 Data Out setup (port 20067, `127.0.0.1`).

## Phase 2 — Canonical telemetry and backends

- [x] Canonical `Telemetry` struct (`src/telemetry.zig`).
- [x] `Channel` enum + string parsing for layouts.
- [x] Canonical units: km/h, °C, PSI, W, Nm, bar; display conversion per unit system.
- [x] Gear encoding normalised to reverse / neutral / 1..n.
- [x] Forza backend (UDP).
- [x] Assetto backend with `ac` / `acr` / `auto` variants.
- [x] AC1 vs ACR struct handling (580-byte prefix, Kelvin vs Celsius, missing delta/pad life).
- [x] Demo backend with animated values.
- [x] Backend registry/factory (`src/backend.zig`).
- [x] Assetto struct size/offset asserts and unit tests.
- [ ] Add recorded-packet replay backend.
- [ ] AC/ACR probe verification against running games.

## Phase 3 — Config and persistence

- [x] `data/config.json` schema with global settings + profile list.
- [x] Default profiles for FH6, AC, ACR on first run.
- [x] Load/save with atomic write (temp file + rename).
- [x] Validation and readable errors.
- [ ] Config backups and migration.
- [ ] File logging.

## Phase 4 — Layout schema and renderer

- [x] Versioned `.sdash.json` schema.
- [x] Widget kinds covering both existing dashboards.
- [x] Shared renderer used by runtime, editor, and launcher previews.
- [x] Font cache (arbitrary sizes, TTF fallback to raylib default).
- [x] Base-resolution rendering with fit/cover/stretch scaling.
- [x] Demo telemetry preview.
- [x] Layout validation with readable errors.
- [x] Recreate ACR dashboard as an editable layout (`data/layouts/acr-rally.sdash.json`).
- [x] Recreate FH6 dashboard as an editable layout (`data/layouts/fh6-track.sdash.json`).
- [ ] Screenshot comparison against the original dashboards.

## Phase 5 — Dashboard runtime

- [x] `simdash run --profile <id>`.
- [x] Window settings: monitor, size, position, borderless, always-on-top, FPS, cursor.
- [x] Waiting / connected states.
- [x] Clean shutdown (Esc, window close).
- [x] Single-instance guard for the dashboard.
- [x] Status heartbeat file for the launcher (`data/logs/status.json`).
- [x] `simdash probe --profile <id>`.
- [ ] Avoid per-frame heap allocation (audit pass).

## Phase 6 — Launcher

- [x] Profile list with running/stopped status.
- [x] Launch / stop / edit actions.
- [x] Per-game settings: display, telemetry, units, layout, font.
- [x] Monitor enumeration and position helpers.
- [x] UDP port validation.
- [x] Add / duplicate / delete profile.
- [x] Save/cancel with unsaved-change handling.
- [ ] Open data folder / open logs buttons.
- [ ] Start with Windows.
- [ ] Optional game launching.

## Phase 7 — Editor

- [x] Editor shell: palette, canvas, inspector, toolbar.
- [x] Add / select / move / resize / delete / duplicate widgets.
- [x] Inspector: position, size, channel, colors, font size, text.
- [x] Grid, snapping, zoom, pan.
- [x] Undo/redo.
- [x] Save / open layouts (data/layouts).
- [x] Preview with demo telemetry.
- [x] Keyboard shortcuts.
- [x] Box alignment controls (edges + center H/V relative to layout).
- [x] Searchable dropdown pickers for channels, layouts, enums, and images.
- [x] Normal UI font for launcher and editor (system font fallback).
- [x] Image widgets with off/on images driven by channel threshold.
- [x] Hover tooltips on all editor controls (toolbar, palette, inspector).
- [x] Per-kind field filtering in Widget & Colors tabs (no dead controls).
- [ ] Layer reorder and multi-select.
- [ ] Native Windows open/save dialogs.
- [x] In-app image file browser for picking/importing image assets.
- [x] Custom text inputs in launcher and editor (typing, selection, cursor, scroll).
- [x] Larger UI text and fonts (launcher 1440x920 layout, scaled editor text).
- [x] Launcher searchable dropdowns for Game, Units, Layout, Monitor.
- [x] Editable aspect-ratio lock for dashboard display size (with 16:9/4:3/21:9/1:1 presets).
- [x] Themes (shared font, background/panel/border/text/muted/accent/good/bad colours) in launcher and editor.
- [x] Color picker on every theme and widget color field.
- [x] Generic shapes (rect, rounded, circle) and widget rotation; circular tach/bars with arc, start angle, and thickness.
- [x] Per-widget color/border/label fixes (value/gear borders, tach borders, lamp on/off colors and solid mode, tyre colors, shift light constant mode, tach gradient).
- [x] Removed composite lap, delta, progress, power-bar, and pedal widgets (recreatable from value/bar/text widgets).
- [x] Editor field layout/overflow audit.
- [ ] Thresholds, blink rules, visibility conditions.
- [ ] Custom scripting.

## Phase 8 — Packaging and hardening

- [x] `zig build test` green (all modules).
- [x] `zig build dist` with `simdash.exe` + `data/` (data is created next to the exe on first run).
- [ ] Multi-monitor and DPI testing.
- [ ] Config corruption recovery.
- [ ] Missing font/layout/asset handling.
- [ ] Docs: FH6 setup, AC setup, ACR setup, editor guide, troubleshooting.
- [ ] Installer / tray / autostart.

## Low priority / future ideas

- [ ] **Lowest priority:** run a small web server so the dashboard can be viewed on a phone.
