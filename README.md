# aerogaze

Focuses the [AeroSpace](https://github.com/nikitabobko/AeroSpace) monitor you are looking at. The built-in camera feeds Apple's Vision framework, which reports head yaw and pitch for every frame. aerogaze matches that against a per-monitor calibration and runs `aerospace focus-monitor` once a new monitor has won for the dwell time.

It tracks head direction, not eye gaze. That is enough to tell monitors apart as long as you turn your head toward the one you use.

## Install

Requires macOS 14+, Swift (Command Line Tools are enough) and AeroSpace.

```
make agent
```

This builds `~/Applications/Aerogaze.app`, links `bin/aerogaze` into `$PREFIX/bin` (default `~/.local/bin`, override with `make agent PREFIX=/usr/local`), and installs a LaunchAgent (`io.github.toledompm.aerogaze`) that starts the menu bar app at login and logs to `~/Library/Logs/aerogaze.log`. macOS asks for camera access on first use. `make unagent` removes the LaunchAgent. `make install` alone builds the app and the CLI link without the LaunchAgent.

## Use

The first launch runs calibration: a dark "Look here" overlay appears on one monitor at a time; face it and hold still until it moves on. The result is saved to `~/.config/aerogaze/calibration.json`.

The eye in the menu bar has these settings, saved across launches:

- *Track gaze*: camera on or off. The icon becomes an eye with a slash when off.
- *Switch AeroSpace focus*: off keeps tracking (and the overlay) without changing focus.
- *Overlay*: *Highlight only* draws a click-through border on the detected monitor (yellow while dwelling, green once chosen). *Highlight and label* adds a label on each monitor with the distance to its calibration, the head angles and the eye readings.
- *Learn from mouse*: while the mouse is in active use, the monitor under the pointer pulls its calibration toward your current head pose. This absorbs posture changes, which shift pitch by as much as the gap between stacked monitors.
- *Dwell*: how long a new monitor must win before focus switches.
- *Recalibrate…*

Sending `SIGUSR1` toggles tracking, which makes an AeroSpace binding possible:

```toml
ctrl-alt-e = 'exec-and-forget pkill -USR1 -x aerogaze'
```

Focus never switches within 0.5 s of a key press, so glancing at another screen while typing does not move focus.

## Commands

`aerogaze` with no arguments prints the usage. Commands that use the camera go through `open` so macOS attributes camera access to Aerogaze.app instead of the terminal.

- `aerogaze calibrate`: calibrate without the menu bar app.
- `aerogaze watch`: debug view with the overlay always on and one line per frame in the terminal; it never changes focus.
- `aerogaze run`: the menu bar app in the foreground of the terminal.
- `aerogaze cameras`: list usable cameras; pick one with `--camera <name>`.

Tuning flags: `--margin <degrees>` (how much closer a new monitor must be than the current one, default 4), `--dwell <seconds>` (overrides the menu setting), `--typing-holdoff <seconds>`, `--fps <n>`.

## Limits

- The camera light stays on while tracking.
- Monitors are matched by name, so two identical monitors cannot be told apart.
- The app is ad-hoc signed, so macOS sees every rebuild as a new app and asks for camera access again. Until you allow it, the app waits at startup and logs nothing. Run `make agent` after a rebuild so the menu bar app restarts and shows the prompt.
