<!--
SPDX-FileCopyrightText: 2026 James Harton

SPDX-License-Identifier: Apache-2.0
-->

# AGENTS.md

Guidance for coding assistants working on `bb_kino`.

## What this package is

Kino widgets for driving a Beam Bots robot from Livebook — safety, joints,
events, commands, parameters, a 3D visualisation and cameras — plus the
**Manage robot** Smart Cell that lays them out. `usage-rules.md` is the
user-facing summary; this file is about working on the code.

## Build and test

```bash
BB_VERSION=local mix check --no-retry
BB_VERSION=local mix test
mix assets.setup && mix assets.build   # rebuild priv/static/*.js
cd assets/camera && npm test           # the camera widget's JS helpers
```

## How a widget is built

Each widget is `use Kino.JS` + `use Kino.JS.Live`: `init/2` validates the
robot with `BB.Kino.Shared.RobotContext` and subscribes through
`BB.Kino.Shared.PubSubHandler`, `handle_connect/1` returns the first payload,
and updates go to the browser as events. Small widgets write their JS and CSS
inline as `asset` heredocs. Two need a bundle — `Visualisation` (Three.js) and
`Camera` — each an npm project under `assets/<name>/` that esbuild builds into
`priv/static/<name>.js`, which is committed and read into `asset "main.js"`.
Rebuild and commit the bundle with any change to its source; CI builds both
and runs `assets/camera`'s `node --test` suite.

## Cameras

`BB.Kino.Camera` previews a robot's cameras over WebRTC through
`bb_camera_webrtc`, and draws annotations from any message beneath a watched
camera's topic whose payload implements `BB.Camera.Annotation`. Both camera
packages are optional dependencies, reached only through
`BB.Kino.Shared.CameraSource` (`config :bb_kino, :camera`), whose default
implementation calls them via `Module.concat/1` behind `Code.ensure_loaded?/1`.
The tests drive the widget through `BB.Kino.Test.SyntheticCamera`, and test the
default implementation against the real packages with
`BB.Kino.Test.WebRTCRobot`.

What differs from `bb_liveview`, and why:

- **Every client is its own viewer.** A Kino widget can be open in several
  browsers at once, so watches, signalling, annotations and the rendered view
  are all per client: `send_event/4` to `ctx.origin`, never
  `broadcast_event/3`. `Kino.JS.Live` drops a client that leaves without
  telling the widget, so the widget calls `Kino.Bridge.monitor_clients/1` and
  unwatches on `{:client_leave, origin}`. A client that connects again starts
  from nothing — its old players went with its old iframe.
- **The server sends the view whole.** Each client gets its cameras with
  session, placeholder and toggle already decided; the browser reconciles
  cards rather than re-rendering, so a refresh never interrupts a playing
  video.
- **Annotations come from a subscription per watched camera.** The widget's
  `[:sensor]` subscription is filtered to capture begin/end, so it subscribes
  to each watched camera's own topic for as long as someone watches it.
- **The player is written for Kino's `ctx`,** not as a LiveView hook:
  `createPlayer(video, {iceServers, send})` returns `receive` and `close`.

## Copied from `bb_liveview`

`bb_kino` duplicates the camera code it needs rather than sharing it with
`bb_liveview` — a deliberate choice, to avoid a release sequence across
`bb_camera_webrtc`, `bb_liveview` and `bb_kino` for a secondary surface. When
one side changes, check whether its counterpart should too:

| `bb_kino` | Copied from (`bb_liveview`, unless stated) | How closely |
|---|---|---|
| `lib/bb/kino/shared/camera_source.ex` | `lib/bb/live_view/camera.ex` | Same contract and functions; config key `:bb_kino` |
| `lib/bb/kino/shared/camera_source/bb_camera.ex` | `lib/bb/live_view/camera/bb_camera.ex` | Identical apart from names |
| `lib/bb/kino/camera.ex` | `lib/bb/live_view/components/cameras.ex` | Same preview rules, retry, annotation encoding (`annotate`, `layer_event`, `time_to_live`, other-node drop); per-client rather than per-socket |
| `assets/camera/src/annotations.js` + `test/annotations.test.js` | `assets/js/camera/annotations.js` + `assets/test/camera/annotations.test.js` | Identical |
| `assets/camera/src/playback.js` | `assets/js/camera/playback.js` | `lowerLatency`, `framesPerSecond`, `describePlayback` only |
| `assets/camera/src/player.js` | `bb_camera_webrtc`'s `assets/player.js` | Same signalling, rewritten without the LiveView hook |
| `assets/camera/src/main.js` | `assets/js/hooks/camera_player.js` | Overlay drawing, frame-rate meter and layer toggles; rest is Kino-specific |
| `test/support/synthetic_camera.ex` | `test/support/synthetic_camera.ex` | Same double, behaviour renamed |
| CSS in `BB.Kino.Camera` | `assets/css/dashboard.css` (camera rules) | Stage, overlay and layer-toggle rules |

## Licensing headers

Every source file carries an SPDX header — `#` for Elixir, `//` for
JavaScript, an HTML comment for Markdown, a `<file>.license` sidecar for
binaries, JSON, lockfiles and built bundles. `mix check` runs `reuse lint`. A
new file credits the user you're working for, from `git config user.name`,
with the current year.
