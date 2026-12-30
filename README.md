# Thermo

A menu bar temperature gauge for Apple Silicon Macs. Shows SoC temperature,
hottest core, SSD, battery, CPU load and fan RPM — with no root, no password,
and no kernel extension.

![The panel, cool and hot](design-diagnostics.png)

![Desktop widget at three sizes](design-widget.png)

## Build and run

```bash
./build.sh
open build/Thermo.app
```

Requires only the Xcode command line tools (`swiftc`). There is no Xcode
project and no package manifest — `build.sh` compiles `Sources/*.swift`
straight into an app bundle.

## Install

```bash
cp -R build/Thermo.app /Applications/
codesign --force --sign - /Applications/Thermo.app   # ad-hoc sigs are path-sensitive
THERMO_LOGIN=on /Applications/Thermo.app/Contents/MacOS/Thermo
open /Applications/Thermo.app
```

`THERMO_LOGIN` takes `on`, `off` or `status` and manages the login item
without opening the menu. Install to `/Applications` first — macOS frequently
refuses to register a login item for an app running elsewhere.

## What it reads, and how

| Data | Source | Privileges |
|---|---|---|
| Temperatures (63 sensors on M1 Pro) | `IOHIDEventSystemClient`, AppleSensors usage page `0xff00`, usage `5` | none |
| Fan RPM | `AppleSMC` keys `FNum`, `F0Ac`, `F1Ac`, `F0Mn/Mx` | none |
| CPU load | `host_statistics(HOST_CPU_LOAD_INFO)` tick deltas | none |
| Thermal pressure | `ProcessInfo.thermalState` | none |

`powermetrics` is the usual way to read Mac temperatures and it needs `sudo`
on every launch. The HID sensor interface above does not, which is the whole
reason this app can just sit in the menu bar.

### Two things that will bite anyone editing this

1. **`SMCKeyData` must be exactly 80 bytes.** Swift packs trailing struct
   padding differently from C, which silently produced a 76-byte struct and
   made every SMC call fail with `kIOReturnBadArgument`. The explicit `pad`
   fields in `SMC.swift` are load-bearing; a `precondition` enforces the size.
2. **SMC type codes are space-padded.** The type for a float key is `"flt "`,
   not `"flt"`. Comparing without trimming makes fan reads silently return
   nil. `SMC.read` trims before returning.

Also: `PMU tcal` is a calibration sensor that reads several degrees above the
real die temperature. It is excluded from the average in `SensorGroup.isCore`.

## Interface

Left click the menu bar item for the glass panel. **Right click (or
control-click) for settings** — units, refresh rate, menu bar style, login
item, quit. There is also a gear in the panel's top-right corner.

### "I can't find the app"

It is an agent app: no Dock icon, no window, no Launchpad behaviour when
opened. Running it only puts an item in the menu bar. On a notched MacBook
with a crowded menu bar, a newly added item is placed leftmost and can land
*behind the notch*, where it is invisible.

Fixes, in order of ease:
- **Command-drag** menu bar items to reorder; pull Thermo right of the notch.
- Settings → **Menu bar → Icon only** makes it much narrower.
- The panel opens automatically on first launch so its position is obvious.
  Reset that with `defaults delete com.biglos.thermo hasLaunchedBefore`.

## Heat-source diagnostics

The panel ends with **SUSTAINED CPU · LAST 60s** — the apps working the chip
hardest, ranked. The leader's bar is tinted with the current heat colour. If
the machine is actually hot (>= 82 °C or the OS reports throttling) and the
leader is a quittable app, a line appears: *"Quitting X should cool it down."*

Click the desktop widget to open the same panel.

### What this measures, honestly

**macOS exposes no per-application thermal attribution.** Nothing in the
system can say "Chrome produced 12 degrees". What it can say is which
processes are burning CPU, and on a laptop sustained CPU work is
overwhelmingly what heats the SoC. So the section is labelled as CPU, not as
heat, and the number is a 60-second rolling average — a one-second spike does
not warm a chip, sustained load does.

Known blind spots: GPU, Neural Engine, display brightness and battery
charging all produce heat and none of them are attributed here. An app heavy
on GPU rather than CPU will be under-ranked.

### Two traps in the implementation

1. **`ri_user_time` / `ri_system_time` are mach ticks, not nanoseconds**,
   despite the documentation. Measured against a deliberately busy-spun
   thread, treating them as nanoseconds reports 2.2% where the true figure is
   93.7% — a 42x under-count on this M1 Pro (timebase 125/3). They must be
   scaled by `mach_timebase_info`.
2. **`rusage_info_t` is `void *`**, so `proc_pid_rusage` wants the address of
   the *struct*, rebound. Passing the address of a separate pointer variable
   compiles cleanly and then corrupts the stack.

Helper processes are folded into their parent bundle by taking the
*outermost* `.app` in the executable path, so Chrome's many helper processes
report as one "Google Chrome" rather than scattering the real total. System
daemons (`bird`, `swcd`) are shown when they rank, but are flagged
`isApp: false` and never suggested for quitting, because you cannot quit them.

Sampling costs about 1.2 ms per sweep over ~450 readable processes.

## Desktop widget

Settings → **Desktop widget → Show on desktop** puts a square glass tile on
the desktop: ring, thermometer glyph, temperature.

**Drag it wherever you want it.** The tile is draggable out of the box —
hovering it brightens the rim and shows a move glyph, and the cursor turns
into a hand. It can go anywhere on any display, not just the corners.

- Dragging **snaps** to each screen's edges and centre lines when you come
  within 14 pt, so "roughly in the corner" lands exactly in the corner. Hold
  **⌥** while dragging for no snapping at all.
- A drag is **clamped** to the screen under the cursor, so the tile can never
  be pushed somewhere you cannot reach it.
- Drag it onto a **second display** and it belongs to that display, including
  for the snapping.
- The position survives relaunch. It is stored against the display it was
  left on, with its position as a fraction of that screen alongside, so
  unplugging a monitor or changing resolution puts the tile in the
  corresponding spot rather than off the edge of nowhere.

Other options: sizes Small/Medium/Large/Extra large, **Opacity**
(100/80/60/40%), a **Move to** submenu for the four corners and centre,
**Lock in place** (freezes it where it is — off by default) and **Click opens
diagnostics** (on by default — turn it off to make the widget pure decoration
that ignores every mouse event).

It is pinned to the desktop window level — above the wallpaper, below every
application window. So it is there when you look at the desktop and covered
the instant anything is in front of it.

Position can also be set without the menu:

```bash
THERMO_WIDGET=topleft /Applications/Thermo.app/Contents/MacOS/Thermo
```

Accepts `topleft`, `topright`, `bottomleft`, `bottomright`, `centre` or
`off`. Quit the running copy first — it persists its own position on exit and
would overwrite the new one.

### Why this is not a WidgetKit widget

A real macOS widget (the kind you drag out of Notification Center) runs in a
sandboxed extension, and that breaks this app twice over:

1. **Refresh is budgeted by the system.** WidgetKit timelines are measured in
   minutes, not seconds. You cannot run a 2-second sampling loop. A
   temperature readout that lags several minutes is worse than none, because
   it looks live and is not.
2. **The sandbox blocks the sensors.** The IOKit HID sensor interface and
   AppleSMC access this app depends on are not available to a widget
   extension, so it could only display numbers the main app had already
   written to a shared container — stale ones, per point 1.

A desktop-level window has neither limit: it updates as fast as the app
samples, reads sensors directly, and still stays out of the way.

## Visual design

The only colour in the app is the heat gradient — blue (cool) through cyan
and amber to red (hot). All text is white at varying opacity. Anything that
is not a temperature (CPU load, fan speed) is drawn in plain white, so colour
always means heat and nothing else. `Theme.swift` owns this rule.

**On "Liquid Glass":** macOS 15 has no Liquid Glass API — `NSGlassEffectView`
arrived in macOS 26. The look here is assembled by hand: a real blur from an
`NSVisualEffectView` behind the content, plus a tint, a specular sheen along
the top and a bright rim drawn in `PanelView`. An `NSMenu` cannot host this,
because it paints its own background behind any view you give it, which is
why the panel is a borderless `NSPanel` instead.

AppKit has no conic gradient, so the arc is stroked as ~130 short segments,
each tinted for its own position on the scale. Row bars use a multi-stop
gradient sampled through the same stops — a plain two-stop blue-to-red
gradient passes through purple, which the arc never does.

## Reading the numbers

Apple Silicon runs hot by design. On an M1 Pro:

- **30–50 °C** idle or light work
- **50–70 °C** normal activity, browsing, a build
- **70–85 °C** sustained load — long Claude Code sessions land here
- **85–95 °C** heavy sustained load, fans ramping
- **95 °C+** approaching throttle; the pill reads *Throttling*

Nothing in this range is damaging the machine. The number that matters for
"is it actually being held back" is the thermal-pressure pill, not the
temperature itself.

## Self-test

```bash
THERMO_SELFTEST=1 build/Thermo.app/Contents/MacOS/Thermo
```

Prints what the menu bar is showing, panel size, and sensor/fan availability,
then exits. Useful because the menu bar cannot be screenshotted without
Screen Recording permission.

## Layout

```
Sources/
  main.swift         entry point, accessory (menu bar only) app
  AppDelegate.swift  status item, sampling timer, menu, preferences
  Monitor.swift      samples every source into one Reading per tick
  Sensors.swift      AppleSensors HID temperature interface
  SMC.swift          AppleSMC fan access
  Stats.swift        CPU load, thermal pressure
  PanelView.swift    the dropdown panel, drawn with Core Graphics
  Theme.swift        colour thresholds and formatting
build.sh             compile + bundle + ad-hoc sign
Info.plist           LSUIElement agent bundle
```
