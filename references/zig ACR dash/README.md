# Assetto Corsa Rally Sim Dashboard

A lightweight racing telemetry dashboard for **Assetto Corsa Rally**, built
with **Zig 0.17.1** and [raylib](https://www.raylib.com/). It's the sibling
of the [Forza Horizon 6 dash](./fh6-sim-dash) — same author, same
1024×600 dash-first layout — but fed by the game's **shared memory**
instead of UDP, and laid out like a real rally car display: all black,
gear centre, RPM gradients top and bottom.

Designed to live on a small USB-C monitor below your main screen while
ACR runs fullscreen, and stay out of the game's way (~1.6 MB exe, 60 FPS,
single thread, no per-frame allocation).

## Quick start

Prerequisites: Windows, Assetto Corsa Rally installed. (Zig 0.17.1 is only
needed if you build from source.) **No game-side setup is required** — ACR
publishes shared memory by itself.

```bash
# build a release exe
zig build -Doptimize=ReleaseFast -Dtarget=x86_64-windows
zig-out\bin\"ACR dashboard.exe"

# or build + run from source
zig build run
```

Leave the dash running, launch ACR, enter a stage, and it lights up. Quit
ACR and it falls back to a WAITING screen; relaunch ACR and it reconnects
on its own — no restart of the dash needed. Close the dash with the
window's ✕ button, **Esc**, or **Alt+F4**.

## Settings

There is **no config file and no in-app settings menu** — every setting is
a command-line flag passed at launch. Nothing persists between runs; if
you launch from a shortcut, put the flags in the shortcut's *Target*.

Run `zig build run -- --help` to see the same list in your terminal.

| Flag | Default | What it does |
|---|---|---|
| `--imperial` | ✅ default | Speed in **MPH**, tyre temps in **°F** |
| `--metric` | | Speed in **km/h**, tyre temps in **°C** |
| `--font PATH` | `C:/Windows/Fonts/arialbd.ttf` | Font used for all dash text. Quote paths with spaces. Falls back to raylib's built-in font if the file is missing/unreadable |
| `--monitor N` | lowest monitor | Which monitor the window opens on (0-based index). Default is whichever monitor sits lowest in your Windows display arrangement (greatest Y) — i.e. the USB-C dash under the main screen |
| `--pos X,Y` | *(none)* | Exact window position (top-left corner, Windows virtual-desktop coordinates — can be negative). Applied **after** monitor placement, so it overrides it |
| `--help` | | Print usage and exit |

Notes:

- If you pass both `--imperial` and `--metric`, the **last one wins**.
- `--monitor` values are clamped to the monitors you actually have.
- Examples:
  ```bash
  zig build run -- --metric --monitor 1
  zig build run -- --pos 1242,1440
  zig build run -- --font "C:/Windows/Fonts/segoeuib.ttf"
  ```
- Tyre **pressures are always shown in PSI**, in both unit modes (see
  *Units* below).

Build-time options (standard Zig): `-Doptimize=Debug|ReleaseSafe|ReleaseFast|ReleaseSmall`
and `-Dtarget=...`. The dashboard defaults to `ReleaseFast` + stripped in
the documented build command; a plain `zig build` produces a slower debug
binary. If a rebuild fails with *AccessDenied* on `ACR dashboard.exe`,
the dash is still running — close it first, then rebuild.

Zig build steps: `zig build` (installs both exes to `zig-out\bin\`),
`zig build run` (dashboard), `zig build probe` (diagnostic dump, below),
`zig build test`.

## What the dash shows

Fixed 1024×600 layout, all black:

```
┌──────────────┬──────────────────────────────┬─────────────┐
│ RPM gradient strip (full width, top)                          │
├──────────────┬──────────────────────────────┬─────────────┤
│ Tyres FL FR  │                              │ MPH (XL)    │
│      RL RR   │        GEAR (huge)           │ RPM         │
│ TC  ABS lamps│                              │ STAGE %     │
│ STAGE TIME   │   T ────────── throttle      │             │
│ v1.0.0 VK    │   B ────────── brake         │             │
│              │   C ────────── clutch        │             │
├──────────────┴──────────────────────────────┴─────────────┤
│ RPM gradient strip (full width, bottom)                       │
└──────────────────────────────────────────────────────────────┘
```

### RPM gradient strips (top & bottom)

Fill level and colour are fixed by position along the strip
(green → yellow → red), so it reads as one continuous rev indicator
twice. Fill = current RPM ÷ redline, where redline comes from (in order)
the live `currentMaxRpm`, else the static spec `maxRpm`, else 9000.

### Centre gear + shift flash

- Gear encoding: `R` (red), `N`, then 1, 2, 3… (ACR publishes
  0 = reverse, 1 = neutral, 2+ = forward gears)
- Past **90% of redline** the whole centre panel flashes solid
  **#FF0000** (80 ms toggle) and the gear inverts to **black on red**;
  between flashes the panel is black and the gear is white. Above 95%
  the gear digit itself also flashes red in the off-phase.

### T / B / C bars

Pedal positions 0–1 as horizontal bars under the gear: throttle
(green), brake (red), clutch (grey). ACR publishes clutch inverted
(1 = released), so the dash inverts it — all three bars fill as you
press the pedal.

### Tyre boxes (FL / FR / RL / RR)

Each corner shows:

- **PSI** (top-right) — normalised to PSI: a raw value < 5 is treated
  as bar (×14.5038), > 80 as kPa (÷6.895), otherwise taken as psi
- **Temp** with unit suffix (`82F` / `82C`) — box colour follows the
  FH6 heat scale: blue (cold) → cyan → green (~85–105 °C) → yellow → red
- **Upper mini bar** — that corner's **brake temperature**, scaled
  0–800 °C, coloured blue → cyan/green → yellow → red-hot
- **Lower mini bar** — **brake pad wear**, coloured by remaining life
  (green fresh → yellow → red worn). ACR publishes pad life at an odd
  tiny scale, so this bar self-calibrates: it starts full for each
  wheel/car and shrinks as the pads wear within the session

A wheel at **0 PSI in a live session flashes its box red** (~150 ms
toggle). With no telemetry it shows `-- PSI` and doesn't flash.

### TC / ABS lamps

- **Black** = system off
- **Steady colour** = enabled (TC = orange, ABS = red)
- **Flashing** = intervening right now (TC cutting in, ABS firing)

"Enabled" comes from the physics `tc`/`abs` values or the graphics
TC/ABS levels being non-zero; "intervening" from the
`tcInAction`/`absInAction` flags.

### Stage time

Time since stage start, formatted `m:ss.mmm` (`--:--.---` with no live
telemetry). Source priority: the game clock (`iCurrentTime`, if a build
populates it) → the game's `currentTime` string (what ACR actually
populates on stages) → the dash's own clock, which runs while connected
and moving and resets on stage restart (distance rewind), car/track
change, or disconnect.

### Right column

- **Speed** (extra large) in MPH or km/h
- **RPM** numeric
- **STAGE %** — stage progress = `distanceTraveled ÷ trackSplineLength`,
  clamped 0–100%. Until the static block arrives (ACR writes it lazily,
  usually within seconds of loading in) it shows distance travelled in
  km instead

## Units

| | Imperial (default) | Metric |
|---|---|---|
| Speed | MPH (converted from km/h) | km/h (native) |
| Tyre temp | °F (converted) | °C (native, after Kelvin→°C) |
| Tyre pressure | PSI | PSI (always) |
| Stage progress | % (or km) | % (or km) |

## How it works

ACR publishes three Windows named shared-memory blocks —
`Local\acpmf_physics`, `Local\acpmf_graphics`, `Local\acpmf_static` —
using the ACC/Evo binary layout (800 / 1588 / 820 bytes). The dash:

- opens them with `OpenFileMappingW`/`MapViewOfFile` (direct `kernel32`
  externs, no `std.os.windows` dependency) and **polls once per frame on
  the GUI thread** — no network thread, no mutex, no per-frame heap
  allocation; it copies the two dynamic blocks (~2.4 KB) with a
  `packetId` stability check and draws at 60 FPS
- retries opening every ~0.5 s while the game isn't running, re-reads
  the static block ~2×/sec (ACR writes it lazily and zeroes it at
  session start — zero values never overwrite a known spec sheet), and
  detects **stale "ghost" mappings** left behind by a closed game
  (held open by e.g. SimHub): if the graphics `packetId` stops
  advancing for ~2 s it shows the WAITING defaults instead of frozen
  garbage

ACR quirks handled in `src/ac.zig` (cross-checked against three
independent ACR/ACC telemetry tools):

- **Temperatures are in Kelvin** — converted when > 200 (a guard in
  case a patch switches to Celsius)
- `currentMaxRpm` is an **i32** in the binary (the ACC PDF mislabels it
  float; reading it as float pegs the RPM bar at 100%)
- **No handbrake, no live power/torque** in this layout; the `turboBoost`
  field exists but doesn't behave in ACR, so boost isn't displayed
- Most graphics lap/sector timing fields stay 0 on rally stages —
  hence stage time from the `currentTime` string and progress from
  distance ÷ spline length

### Probe tool

`zig build probe` (or `zig-out\bin\"ACR probe.exe"`) prints the raw
shared-memory fields at ~10 Hz — packet ids, gear, RPM, pressures,
temperatures in raw units, distance, timing fields, car/track names.
Launch ACR, enter a stage, and compare against the dash. Ctrl+C stops
it. This is the first thing to run if any value looks wrong.

## Troubleshooting

- **Window on the wrong monitor** — use `--monitor N` (find the index by
  trial, or check your Windows display arrangement; the default picks
  the lowest screen) or `--pos X,Y` for exact placement.
- **Stuck on WAITING FOR TELEMETRY in a stage** — make sure ACR is
  actually in a stage (not just the menu), then run the probe: if
  `pktG` is advancing but the dash still waits, or not advancing at all,
  that tells us where the problem is. Another app holding the mapping
  (SimHub etc.) can also leave a ghost map behind — restarting the dash
  (and the other app) clears it.
- **A value looks wrong by a constant factor** (PSI ~260, temps ~300,
  speed off) — run the probe and compare its raw values; unit
  assumptions live in `src/units.zig` and `src/ac.zig` (`kelvinToC`,
  `pressurePsi`) and are one-line fixes.
- **Rebuild fails with AccessDenied** — close the running dashboard
  first; Windows locks the exe while it runs.
- **Font looks unchanged / wrong** — check the `--font` path exists and
  is quoted if it contains spaces; a missing font silently falls back
  to raylib's built-in font.

## Project layout

| File | Contents |
|---|---|
| `src/main.zig` | CLI flags, main loop (snapshot → draw) |
| `src/ac.zig` | Shared-memory structs (with size/offset asserts), Win32 mapping reader, normalised `Telemetry`, Kelvin + wide-string time parsing |
| `src/gui.zig` | The 1024×600 layout and all drawing |
| `src/display.zig` | Gear formatting, RPM/tyre/brake/wear colour scales, lap-time formatting |
| `src/units.zig` | Imperial/metric conversions (speed, temp, pressure, damage) |
| `src/probe.zig` | Console diagnostic dump (`zig build probe`) |
| `fh6-sim-dash/` | The original Forza Horizon 6 dash this was modelled on (reference only; not built by this project) |

Tests (`zig build test`) cover the shared-memory struct sizes/offsets,
the Kelvin heuristic, gear encoding, wide-string/time parsing, and PSI
normalisation.

## Known limitations

- **Windows only** (Win32 named shared memory), fixed 1024×600 window —
  no scaling/fullscreen option yet.
- No handbrake, boost, or live power/torque readouts (not available /
  not behaved in ACR's layout — see above).
- Pad-wear bars are relative (self-calibrated per session), not an
  absolute remaining-life percentage.
- ACR is early-access software; if a patch reshuffles the shared-memory
  layout, values will read as garbage — the probe plus the offset
  asserts in `src/ac.zig` are the route to a fix.
