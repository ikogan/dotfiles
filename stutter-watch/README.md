# stutter-watch

A low-overhead, always-on recorder for correlating intermittent desktop and game-stream stutter with CPU, memory/zram, storage, thermal, GPU, compositor, power-policy, service, wallpaper, and network activity. It keeps a rolling 12-hour window, so it can run all the time and you can investigate after a gaming session. It uses Python's standard library plus read-only system tools.

Notes about a specific host's investigation (hardware baseline, findings, what was changed) go in `~/.local/state/stutter-watch/NOTES.md`, not here. `stutter-watch bundle` includes that file.

## Install / uninstall

Not installed by the main dotfiles `install.sh`. Run from this directory:

```sh
./install.sh            # script, user service, MangoHud profile, GeForce NOW wiring
./install.sh --system   # also the /usr/local/bin/game-performance wrapper (sudo)
./uninstall.sh          # removes all of the above; recorded data is kept
```

`install.sh` also writes the Hyprland binds below to `~/.config/hypr/stutter_watch.lua` and loads it from `hyprland.lua`; `uninstall.sh` removes both.

## Start / check / mark / save

The user service starts at login and records continuously. Anything older than 12 hours is deleted (checked every 5 minutes), so an investigation has to start within 12 hours of the problem. Save the window first if it might take longer.

```sh
systemctl --user status stutter-watch.service
stutter-watch status
stutter-watch mark "brief freeze while scrolling in browser"
stutter-watch bundle             # save the whole window
stutter-watch bundle --hours 3   # or just the last 3 hours
stutter-watch list               # stutters, in-game stalls and marks, grouped by game
stutter-watch list --game silk --hours 4
```

`mark` is especially useful: record a mark as soon as a stutter is noticed, optionally with a short, non-sensitive note. The timestamp lets a later analysis compare the event with samples immediately before and after it.

`stutter-watch list` prints each game's `stutter_detected`, in-game `stall_episode` and `user_mark` events in local time, with your review answers. Older detections that don't fit the current hitch definition, or were logged twice, are skipped. Events recorded before they carried a `game` field get one from GeForce NOW's launch log and stream activity, or from the MangoHud log name.

`stutter-watch bundle` writes a `.tar.gz` of the window (or its last `--hours`) to `~/.local/state/stutter-watch/bundles/`, which isn't pruned; delete bundles yourself. It works while recording. Samples are flushed to disk about once a minute, so the newest minute may be missing.

## Data

The rolling window is under:

```text
~/.local/state/stutter-watch/rolling/
```

- `inventory.json`: host/kernel, CPU, block devices/mounts, running and failed services, selected package versions, Variety settings, initial Btrfs reports, and available telemetry tools. Rewritten each time the recorder starts.
- `samples-<YYYYMMDDTHH>.jsonl`: one compact JSON object every five seconds, one file per UTC hour. Rates are deltas between samples; counters are cumulative where named `*_counters`.
- `events-<YYYYMMDDTHH>.jsonl`: user marks, recorder starts/stops, boots, selected kernel warnings, changes to power/scheduler policy, running/failed services, Hyprland monitor configuration, wallpaper changes, periodic Btrfs usage snapshots, network path reports, and GeForce NOW stream statistics.

A segment is deleted once its whole hour is older than 12 hours, so the window holds 12–13 hours. If the window ever exceeds 2 GiB, the oldest segments go first. MangoHud frame logs (below) follow the same 12 hours. Change `RETENTION_HOURS` at the top of the script.

Captures from the old seven-day sessions stay in `~/.local/state/stutter-watch/sessions/` until you delete them.

Most `*_bytes` fields are bytes; `cpu_frequency_khz` is kHz; `sensors_raw` preserves hwmon units (temperature in millidegrees Celsius, fan speed in RPM, power in microwatts); GPU engine values are percentages. CPU and disk rates are interval deltas. The first sample after a start/reboot has no valid interval delta and may have empty rate fields.

The recorder samples `/proc` CPU/memory/VM/process/disk data, PSI, zram, cpufreq/intel_pstate, RAPL energy, thermal/hwmon sensors, NVMe sysfs health/temperature fields, battery state, Btrfs device counters/free-space reports, power-profiles-daemon and sched-ext state, kernel VM/THP tunables, system and user timers, and Hyprland monitor state. It samples Intel Xe GPU activity using `gputop` every 15 seconds (`intel_gpu_top` doesn't support Xe). Variety's one-hour change interval, wallpaper target metadata, and relevant appended Variety log lines are recorded. Hyprland does not provide direct per-frame presentation timestamps through the queried interface, so this is correlation telemetry rather than a frame-time profiler; use `stutter-watch mark` when you feel a hitch.

Sampling runs as the user, not root. Full NVMe SMART/NVMe error-log data is therefore not queried: `/dev/nvme*` is normally root-only. Readable sysfs counters and temperatures are still captured. Kernel journal messages are included only if the current user has permission to read them; the recorder records a single `sensor_unavailable` event otherwise.

No process command-line arguments, document contents, or network payloads are recorded. Process name/PID, cgroup leaf (usually a systemd unit), CPU, RSS, and read/write rates are recorded to identify responsible workloads. Wallpaper paths are reduced to basenames. Logs are mode 0600 by default; samples are buffered and synced about once per minute to limit filesystem write pressure. The sample log has a 2 GiB safety limit.

## Network and game streams

Every sample has a `network` object:

- `default_route` and `route_kind`: which interface carries traffic (`wifi` or `wired`). Route changes are logged as `network_route_change` events.
- `interfaces`: per physical interface, link state, speed, byte and packet rates, and any errors or drops in the interval.
- `wifi`: for a connected Wi-Fi interface, signal (dBm), TX/RX bitrate and MCS, expected throughput, frequency, power save, and per-interval deltas of TX retries, TX failures, beacon loss, and RX drops (from `iw`). A new access point is logged as `wifi_roam`. Scans, roams, and disconnects from `iw event` are logged as `wifi_event`.
- `ping`: continuous pings, summarized per sample as sent, lost, min, average, p95, max, and jitter (mean change between consecutive replies) in ms:
  - `gateway`: the default gateway, five times a second (the local network and Wi-Fi).
  - `isp`: the ISP's first hop, found by `mtr`, once a second (the connection to the ISP).
  - `anchor`: a public reference, `1.1.1.1`, once a second (the internet in general).
  - `stream`: the stream server while a game stream runs, five times a second. GeForce NOW servers ignore pings, so once an `mtr` report shows that, this pings the hop nearest the server that answers echo requests (for NVIDIA, the transit provider's handoff router) instead; `target` says which.

  Trouble shows up at the first target that has it: only `stream` means the route to the game server; `isp` and everything after it means the ISP connection; `gateway` and everything after it means the local network.

Path reports from `mtr` are logged as `path_report` events, with loss, average, best, worst, and standard deviation for every hop (`label` is `anchor` or `stream`). One to the anchor every 60 seconds, and back-to-back reports of five probes per hop (about 6 s each) to the stream server while a stream runs. A hop with loss that later hops don't have is only rate-limiting its replies to probes; real loss carries on to every hop after it. Stream servers often don't answer probes, so their own hop may show 100% loss.
- `stream_peer`: the GeForce NOW stream server, read from its `server transport:` line in `geronimo.log` (GFN's media sockets aren't connected, so `ss` can't show it). It counts while GFN has logged stream stats in the last 30 seconds, and changes are logged as `stream_peer_change`.
- `udp_delta` and `softnet_delta`: system-wide UDP receive and buffer errors and packets the kernel dropped before processing.

GeForce NOW's own statistics are followed from `geronimo.log` and logged as `gfn_stream` events:

- `frame_stats` (every ~2.5 s): received bitrate (`asr_kbps`), bandwidth use, round trip (`rtd`), frame size, decode, and presentation times, plus frames dropped or skipped.
- `quality` (every ~11 s): GFN's quality, bandwidth, loss, and latency scores, the server's game FPS, and its stream analysis scores, including `wifiscan`.
- `missing_frames`, `jitter_queue` (its jitter buffer depth), and `focus` (the stream window gaining or losing focus; GFN drops to 30 fps when it's unfocused).
- `stream_start` and `stream_end` (GFN's `Streamer_Start` and `Streamer_Exit` telemetry), with the game.
- `game_launch`: the title from the `Launch game <title>` line in GFN's `console.log`. GFN draws its menus and the stream in one window, so the window can't tell them apart.

`stutter_detected`, `stall_episode` and `user_mark` events carry a `game`: the streamed title as `<title> (GeForce NOW)` while a stream is running, otherwise the executable from the live MangoHud log.

`stutter_detected` events include a `network` object for the episode: route kind, pings, path reports that overlap it, Wi-Fi events, and GFN events. `user_mark.diagnostics` and `inventory.json` include a network snapshot.

## Hotkeys and diagnostics

Hotkeys (in `~/.config/hypr/stutter_watch.lua`):

- **Super+Shift+M** → `stutter-watch mark`. Records the keypress time plus a diagnostic snapshot: memory fragmentation (`/proc/buddyinfo`), meminfo, PSI, Hyprland/noctalia/Xwayland/hyprpaper CPU over 1 s plus RSS and **swap**, top processes over 1 s, window/workspace counts, active window class (no titles), blur state, and whether a game is running. A desktop notification confirms it.
- **Super+Shift+B** → `stutter-watch probe`. Turns Hyprland blur off for 2 minutes, then restores it (press again to cancel early). Marks made during a probe show whether the stutter persists without blur. If the probe process dies, the recorder restores blur within about 3 minutes; a Hyprland config reload also restores it.

Per-sample fields for this: `buddyinfo` (free blocks per order; `normal_free_mib_order_ge_9` = free memory in ≥2 MiB contiguous blocks), `desktop_procs` (CPU, RSS, and swap of the desktop stack), `hyprland_layout` (window and workspace counts, refreshed every 15 s), `game_active`, and more vmstat counters (compaction success, THP fallback, allocation stalls, workingset refaults). Events: `game_started`, `game_ended`, `probe_started`, `probe_ended`, and `user_mark.diagnostics`.

Game detection uses a shared flock on `$XDG_RUNTIME_DIR/game-active.lock`, held by `/usr/local/bin/game-performance` (installed by `install.sh --system`).

## Live stutter detector

The recorder runs a detector alongside the 5-second sampler:

- **Kernel stall alerts (PSI triggers, ~2 s latency)** on Hyprland's service cgroup (compositor, noctalia, Xwayland, hyprpaper), on Steam's cgroup (where Steam games run), and system-wide memory. Each alert becomes a `stall_episode` event.
- **Game frame times.** The wrapper runs games under MangoHud with `~/.config/MangoHud/stutter-watch.conf`: a small top-left HUD (FPS, 1% low, frame-time graph, CPU/GPU, RAM, swap), toggled with Shift_R+F12. It also writes a per-frame log to `~/.local/state/stutter-watch/frametimes/`, kept for 12 hours like the rest of the data. The detector reads the log live. A hitch is a frame you can see but that isn't a pause: at least 80 ms (about 5 frames at 60 fps, 10 at 120) and at least twice the recent median, but under 60 s. Longer frames are pauses (menus, minimized, loading) and are ignored. Hitches less than 3 s apart form one `stutter_detected` episode. The first 20 s of each log are ignored. For GeForce NOW, frames only count while a stream is running (GFN logged stream stats in the last 30 s, and no `stream_end` since) and not within 3 s of the window gaining or losing focus, so menus, launch screens and focus changes aren't reported. A frame time is capped at the gap in the log's own `elapsed` clock, because GFN's log sometimes reports a frame "measured from boot" (hours long). A log that was already being written when the recorder started is followed from its end, and a log that goes quiet and resumes is picked up where it stopped, so old episodes aren't reported again.

When it asks:

- **Desktop:** right away, as "Possible stutter just now?" with buttons Yes, stuttered / No / Not sure. At most once every 15 minutes; the notification expires after 45 s.
- **Games:** never while you play. After the game exits (sessions of at least 2 minutes), a notification offers Review / Later / Skip, then steps through the 5 worst detections one at a time, and finally asks "Anything we missed?". "Later" keeps them for `stutter-watch review`. If MangoHud wasn't used, the game's own stall alerts are reviewed instead.

Answers are logged as `stutter_confirmation` events (linked to the detection `id`). `stutter-watch prompts off|on` turns the pop-ups off or on; detections are logged either way. Thresholds are at the top of the script (`PSI_*`, `HITCH_*`, `EPISODE_*`). Tune them against the confirmations.

Opt a game out of MangoHud: `STUTTER_WATCH_MANGOHUD=0 game-performance %command%`. Games whose launch options already use MangoHud keep their own setup. For gamescope launches, MangoHud is inserted after `--`, so it measures the game rather than gamescope.

## GeForce NOW

If the `com.nvidia.geforcenow` user Flatpak is installed, `install.sh` wires it up the same way as Steam games:

- **Performance profile, idle inhibit, game-active lock:** the menu entry `~/.local/share/applications/com.nvidia.geforcenow.desktop` is changed to run `env STUTTER_WATCH_MANGOHUD=0 game-performance "<NVIDIA launcher>"`, with the original saved as `~/.local/state/stutter-watch/com.nvidia.geforcenow.desktop.orig`. The launcher script itself is left alone, because it overwrites itself when it updates.
- **MangoHud:** `flatpak override --user com.nvidia.geforcenow --env=MANGOHUD=1 --env=MANGOHUD_CONFIGFILE=~/.config/MangoHud/stutter-watch.conf`, which applies however GFN is launched. This needs the `org.freedesktop.Platform.VulkanLayer.MangoHud` branch that matches GFN's runtime (`flatpak info com.nvidia.geforcenow`).
- **Frame logs:** the Flatpak keeps a private `~/.local/state`, so its logs land in `~/.var/app/com.nvidia.geforcenow/.local/state/stutter-watch/frametimes/`. The detector watches that folder too (`FRAME_DIRS`).
- In GFN, a "stutter" can also be network jitter or dropped frames from the stream. The recorder follows GFN's `geronimo.log` to tell them apart (see [Network and game streams](#network-and-game-streams)).
