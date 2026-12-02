<!--
SPDX-FileCopyrightText: 2026 James Harton

SPDX-License-Identifier: Apache-2.0
-->

# Preview cameras in Livebook

`BB.Kino.camera/2` lists every camera a robot declares, previews them over
WebRTC, and draws what the robot's estimators see over the picture.

```elixir
{:ok, _pid} = MyRobot.start_link()

BB.Kino.camera(MyRobot)
```

A camera is an ordinary `BB.Sensor` that also implements `BB.Camera`, declared
like any other sensor. Nothing has to be listed by hand.

## What you need

```elixir
Mix.install([
  {:bb_kino, "~> 0.5"},
  {:bb_camera, "~> 0.4"},
  {:bb_camera_webrtc, "~> 0.1"},
  # ...and a driver: bb_camera_v4l, bb_camera_libcamera, bb_camera_avf
])
```

Both camera packages are optional dependencies of `bb_kino`. Without
`bb_camera` a robot can't declare a camera, and the widget says so. Without
`bb_camera_webrtc` the cameras are listed, with their status and format, but
not played.

## When a preview starts

Opening the notebook doesn't switch a camera on. A camera that is already
**capturing** — because something else on the robot is using it — previews
straight away. One that is only **running** waits until you press *Start
capturing*, because watching it is what starts the capture. *Pause* lets it
go again, and your choice holds while the robot carries on.

| Status | Meaning |
|---|---|
| `Capturing` | The driver is producing frames |
| `Idle` | The camera is alive, but nobody is consuming its frames, so it isn't capturing |
| `Offline` | In the robot's DSL, but not alive — robot stopped, sensor crashed, or hardware missing |

An offline camera is shown rather than hidden on purpose: "this robot has no
camera" and "this robot's camera is broken" should not look the same.

## Annotations

An estimator nested under a camera publishes beneath the camera's topic, and
anything it publishes whose payload implements `BB.Camera.Annotation` — an
object detector's boxes, an ArUco estimator's marker outlines — is drawn over
the video. Each publishing path is its own layer, with a toggle under the
picture to hide it. A layer disappears when its lifetime runs out, counted
from when the frame it describes was captured, so boxes don't linger after the
thing they marked has gone.

There is nothing to configure in the widget: nest the estimator under the
camera, and it appears.

A payload defined in the notebook itself needs one more thing. `Mix.install/2`
consolidates protocols, so a `defimpl BB.Camera.Annotation` evaluated in a
cell is never dispatched to — Livebook warns that the protocol "has already
been consolidated", and nothing is drawn. Install with consolidation off:

```elixir
Mix.install([...], consolidate_protocols: false)
```

Payloads that come from a package, such as `bb_estimator_object_detection`'s,
don't need this.

## When the browser can't reach the robot

The video does not go through Livebook. The widget's connection carries only
the signalling that sets each stream up; the video itself goes directly
between **your browser** and the machine running the notebook's **runtime** —
where the robot is.

That machine isn't necessarily one your browser can reach. It works without
configuration when the browser and the runtime are on the same network. It
doesn't when the runtime is:

* in a container, which advertises addresses only the host can reach;
* on a remote host, or a cloud Livebook;
* behind NAT, as a robot on a mobile connection is.

The preview then stays on *connecting* and never plays. Give the browser a
way through with STUN or TURN servers, per widget:

```elixir
BB.Kino.camera(MyRobot,
  ice_servers: [
    %{urls: "stun:stun.example.com:3478"},
    %{urls: "turn:turn.example.com:3478", username: "robot", credential: "secret"}
  ]
)
```

or once, for every camera widget in the notebook:

```elixir
Application.put_env(:bb_kino, :ice_servers, [%{urls: "stun:stun.example.com:3478"}])
```

The same servers are given to the robot's end of the stream and to the
browser. There are none by default.

Setting up a stream logs a great deal at `:debug` — Membrane's pipeline and
every ICE binding request — and Livebook shows it under the widget. Raise the
level to keep the notebook readable:

```elixir
Logger.configure(level: :info)
```

## Several browsers

Every browser with the notebook open is its own viewer, with its own stream
and its own choices: pausing a preview in one tab doesn't pause it in
another. A browser that closes the notebook stops its streams, and the camera
stops capturing once nobody — in Livebook or anywhere else — is watching.

## Trying it without hardware

`bb_camera` ships `BB.Camera.Synthetic`, a camera that draws a test pattern:

```elixir
defmodule Demo.Robot do
  use BB

  topology do
    link :base do
      sensor(:eye, {BB.Camera.Synthetic, width: 320, height: 240, clock: {:rate, 30}})
    end
  end
end

{:ok, _} = Demo.Robot.start_link()
BB.Kino.camera(Demo.Robot)
```
