# SPDX-FileCopyrightText: 2026 James Harton
#
# SPDX-License-Identifier: Apache-2.0

defmodule BB.Kino.Test.CameraCase do
  @moduledoc """
  Test case for the camera widget and its seam.

  Starts `BB.Kino.Test.SyntheticCamera`, points the
  `BB.Kino.Shared.CameraSource` seam at it for the duration of the test, and
  has it report to the test process — so every test can wait for the thing it
  cares about (a stream being watched, a signalling message arriving) instead
  of waiting a length of time.

  The cameras belong to `BB.Kino.Test.JointRobot`, which is started too: a
  real robot, so that annotations can be published beneath a camera's topic.

  Override the cameras for a test with `@tag cameras: [...]`, and stand in for
  an application without `bb_camera_webrtc` with `@tag webrtc?: false`, or
  without `bb_camera` at all with `@tag available?: false`.
  """

  use ExUnit.CaseTemplate

  alias BB.Kino.Test.SyntheticCamera

  using do
    quote do
      alias BB.Kino.Shared.CameraSource
      alias BB.Kino.Test.JointRobot
      alias BB.Kino.Test.SyntheticCamera
    end
  end

  setup tags do
    cameras =
      Map.get(tags, :cameras, [
        %{
          robot: BB.Kino.Test.JointRobot,
          name: :eye,
          path: [:sensor, :head, :eye],
          attached_to: {:link, :head}
        }
      ])

    start_supervised!(BB.Kino.Test.JointRobot)

    start_supervised!(
      {SyntheticCamera,
       available?: Map.get(tags, :available?, true),
       cameras: cameras,
       report_to: self(),
       webrtc?: Map.get(tags, :webrtc?, true)}
    )

    previous = Application.fetch_env(:bb_kino, :camera)
    Application.put_env(:bb_kino, :camera, SyntheticCamera)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:bb_kino, :camera, value)
        :error -> Application.delete_env(:bb_kino, :camera)
      end
    end)

    :ok
  end
end
