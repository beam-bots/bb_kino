# SPDX-FileCopyrightText: 2026 James Harton
#
# SPDX-License-Identifier: Apache-2.0

defmodule BB.Kino.Test.WebRTCRobot do
  @moduledoc """
  A real robot with a real `bb_camera` camera, for testing the default camera
  implementation against `bb_camera` and `bb_camera_webrtc` themselves.
  """
  use BB

  settings do
    name(:kino_web_rtc_robot)
  end

  topology do
    link :base do
      sensor(:eye, {BB.Camera.Synthetic, width: 160, height: 120, clock: {:rate, 30}})
    end
  end
end

defmodule BB.Kino.Test.Sighting do
  @moduledoc """
  A payload that draws itself over a camera's video: a circle at `at`, or
  nothing when `at` is `nil`, which clears the layer. `lifetime` is a field
  only so the tests can choose it; a real payload fixes it.
  """

  import BB.Unit

  defstruct [:at, lifetime: ~u(60 second)]

  use BB.Message,
    schema: [
      at: [type: :any, default: nil, doc: "Where it was seen, or nil"],
      lifetime: [type: :any, default: ~u(60 second), doc: "How long it is drawn for"]
    ]

  @type t :: %__MODULE__{at: {number, number} | nil, lifetime: Localize.Unit.t() | :infinity}

  defimpl BB.Camera.Annotation do
    alias BB.Camera.Annotation.{Circle, Layer}

    @red %{red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0}

    def layer(%{at: at, lifetime: lifetime}) do
      Layer.new!(width: 320, height: 240, lifetime: lifetime, primitives: circles(at))
    end

    defp circles(nil), do: []

    defp circles(at),
      do: [Circle.new!(position: at, diameter: 8, fill_color: @red)]
  end
end
