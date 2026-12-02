<!--
SPDX-FileCopyrightText: 2026 James Harton

SPDX-License-Identifier: Apache-2.0
-->

# BB.Kino Usage Rules

`bb_kino` provides `BB.Kino`, a set of [Kino](https://hexdocs.pm/kino)
(Livebook) widgets for driving and monitoring a running [Beam Bots](https://hexdocs.pm/bb)
robot from inside a notebook cell. For BB framework basics, see `bb`'s rules
(`mix usage_rules.sync <file> bb:all`); this file covers only the widgets.

## Core principles

1. **These are Livebook widgets, not a DSL component.** `bb_kino` implements no
   `bb` behaviour, ships no DSL extension, and is never wired into a robot's
   `topology`. You call `BB.Kino.*` functions from a notebook cell; each returns
   a `Kino.JS.Live.t()` that Livebook renders as the cell result.
2. **The robot must already be running on the same node.** Every widget reads
   live runtime state (`BB.Robot.Runtime`, `BB.Safety`) and subscribes to the
   robot's PubSub. Start the robot's supervisor first — a widget built against a
   stopped robot has nothing to talk to.
3. **Pass the robot module, not a struct or a path.** Widgets take the robot
   module (e.g. `MyRobot`), the one that exports `robot/0`. They do not take a
   compiled `%BB.Robot{}` struct or a component path.

## Using it

Start the robot, then build a widget in its own cell:

```elixir
{:ok, _pid} = MyRobot.start_link()

BB.Kino.safety(MyRobot)
```

The available widgets, one per cell:

```elixir
BB.Kino.safety(MyRobot)         # arm/disarm controls + live state
BB.Kino.joints(MyRobot)         # position sliders per movable joint
BB.Kino.events(MyRobot)         # live stream of BB PubSub messages
BB.Kino.commands(MyRobot)       # tabbed forms to run the robot's commands
BB.Kino.visualisation(MyRobot)  # interactive 3D view, live joint updates
BB.Kino.parameters(MyRobot)     # view/edit robot parameters
BB.Kino.camera(MyRobot)         # camera previews over WebRTC, with annotations
```

Compose several into one dashboard with `Kino.Layout`:

```elixir
Kino.Layout.grid(
  [
    BB.Kino.safety(MyRobot),
    BB.Kino.joints(MyRobot),
    BB.Kino.visualisation(MyRobot)
  ],
  columns: 2
)
```

Or skip the code entirely: add the **Manage robot** Smart Cell (**+ Smart** in
Livebook), enter the robot module, and pick which widgets to show.

## Cameras

`BB.Kino.camera/2` discovers every camera the robot declares — a `BB.Sensor`
that also implements `BB.Camera` — and previews them over WebRTC.

```elixir
BB.Kino.camera(MyRobot)
BB.Kino.camera(MyRobot, ice_servers: [%{urls: "stun:stun.example.com:3478"}])
```

1. **Frames do not come through Livebook.** The widget's connection carries
   only metadata and WebRTC signalling; the video goes straight from the
   notebook's runtime to the browser. Never push image data through a widget
   channel.
2. **The browser has to reach the runtime, not just Livebook.** With the
   runtime in a container, on a remote node or behind NAT it may not, and the
   preview never connects. Pass STUN or TURN servers as `:ice_servers`, or set
   them once with `config :bb_kino, :ice_servers, [...]`. None by default.
3. **Opening the widget doesn't switch a camera on.** A camera already
   capturing previews at once; one that isn't waits for the viewer to start
   it.
4. **Annotations are automatic.** Anything published beneath a watched
   camera's topic whose payload implements `BB.Camera.Annotation` is drawn
   over the video, one toggleable layer per publishing path. Nest the
   estimator under the camera; there is nothing to configure in the widget.
5. **`bb_camera` and `bb_camera_webrtc` are optional.** Without `bb_camera`
   there are no cameras and the widget says so; without `bb_camera_webrtc`
   they are listed but not previewed.

The **Manage robot** Smart Cell has a Cameras toggle that adds the same
widget.

## Event stream options

`BB.Kino.events/2` takes these options; all are optional:

```elixir
BB.Kino.events(MyRobot,
  path_filter: [:sensor],
  message_types: [BB.Message.Sensor.JointState]
)
```

| Option | Default | Meaning |
|---|---|---|
| `:path_filter` | `[]` (all) | List of path atoms to include, e.g. `[:sensor]` |
| `:message_types` | `[]` (all) | List of `BB.Message` type modules to include |
| `:max_messages` | `100` | Rows kept in the display buffer |
| `:flush_interval_ms` | `500` | How often buffered messages are rendered |
| `:debounce_window_ms` | `1000` | Window in which repeats of the same path + payload type are dropped |

## Anti-patterns

- **Don't declare it in the DSL.** There is no `BB.Kino` sensor/actuator/
  controller and nothing to supervise — never add it to `topology` or `use
  BB.Kino`. It is a cell-side rendering helper only.
- **Don't build a widget before the robot is started.** The module only has to
  export `robot/0` to pass validation, but the widget immediately queries
  runtime state and subscribes to PubSub — do `MyRobot.start_link()` first.
- **Don't expect output outside Livebook.** The return value is a live Kino
  widget; calling these from plain IEx or a script renders nothing useful.

## Further reading

- [bb_kino docs](https://hexdocs.pm/bb_kino) — including the
  [Interactive Control in Livebook](https://hexdocs.pm/bb_kino/01-interactive-control-in-livebook.html)
  tutorial
- [Kino](https://hexdocs.pm/kino) and [Livebook](https://livebook.dev/)
- `bb`'s rules (`mix usage_rules.sync <file> bb:all`)
