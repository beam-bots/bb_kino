# SPDX-FileCopyrightText: 2026 James Harton
#
# SPDX-License-Identifier: Apache-2.0

defmodule BB.Kino.Shared.CameraSource.BBCameraTest do
  # The robot and `bb_camera_webrtc`'s pipeline registry are global.
  use ExUnit.Case, async: false

  import Kino.Test

  alias BB.Kino.Camera
  alias BB.Kino.Shared.CameraSource
  alias BB.Kino.Shared.CameraSource.BBCamera
  alias BB.Kino.Test.WebRTCRobot

  # An upper bound on events that must happen — a pipeline starting, an
  # encoder producing its first keyframe — not a guess at how long they take.
  @within 15_000

  setup :configure_livebook_bridge

  setup do
    # A pipeline outlives its last viewer briefly. Joining one on its way out
    # ends the stream at once, which the widget answers by watching again,
    # but a test wants to start from nothing.
    await_no_pipeline()
    start_supervised!(WebRTCRobot)
    assert CameraSource.implementation() == BBCamera
    :ok
  end

  test "both packages are available" do
    assert BBCamera.available?()
    assert BBCamera.webrtc_available?()
  end

  test "discovers the robot's camera as previewable" do
    assert [%{name: :eye, previewable?: true, stream: %{format: {:raw, :I420}}}] =
             CameraSource.discover(WebRTCRobot)
  end

  test "finds no cameras on a robot without any" do
    assert CameraSource.discover(BB.Kino.Test.PlanarRobot) == []
  end

  test "the camera's offer reaches the caller as JSON-shaped signalling" do
    {:ok, watch} = CameraSource.watch(WebRTCRobot, :eye)

    assert {:signal, %{"type" => "sdp_offer", "data" => %{"sdp" => _}}} = next_event(watch)
  end

  test "unwatching stops the camera's pipeline, and the stream says nothing more" do
    {:ok, watch} = CameraSource.watch(WebRTCRobot, :eye)
    assert {:signal, _offer} = next_event(watch)
    monitor = Process.monitor(pipeline())

    assert :ok = CameraSource.unwatch(watch)

    assert_receive {:DOWN, ^monitor, :process, _pipeline, _reason}, @within
    refute :ended in events_received(watch)
  end

  test "the camera going away ends the stream" do
    {:ok, watch} = CameraSource.watch(WebRTCRobot, :eye)
    assert {:signal, _offer} = next_event(watch)

    stop_supervised!(WebRTCRobot)

    assert next_end(watch) == :ended
  end

  test "a watch that can't start is an error, not a crash" do
    assert {:error, _reason} = CameraSource.watch(WebRTCRobot, :eye, ice_servers: :not_a_list)
  end

  test "the widget plays the camera: its offer is sent to the client that asked" do
    kino = Camera.new(WebRTCRobot)
    connect(kino)

    push_event(kino, "toggle_preview", %{"camera" => "eye"})

    assert_send_event(kino, "view", %{cameras: [%{name: "eye", session: session}]})
    assert is_integer(session)

    assert_send_event(
      kino,
      "signal",
      %{camera: "eye", session: ^session, message: %{"type" => "sdp_offer"}},
      @within
    )
  end

  test "the widget going away stops the camera's pipeline" do
    kino = Camera.new(WebRTCRobot)
    connect(kino)
    push_event(kino, "toggle_preview", %{"camera" => "eye"})
    assert_send_event(kino, "signal", %{message: %{"type" => "sdp_offer"}}, @within)
    monitor = Process.monitor(pipeline())

    Process.exit(kino.pid, :kill)

    assert_receive {:DOWN, ^monitor, :process, _pipeline, _reason}, @within
  end

  # Every event already in the mailbox for `watch`, without waiting for more.
  defp events_received(watch) do
    receive do
      message ->
        case CameraSource.stream_event(watch, message) do
          nil -> events_received(watch)
          event -> [event | events_received(watch)]
        end
    after
      0 -> []
    end
  end

  # The stream's end, passing over the signalling still on its way.
  defp next_end(watch) do
    case next_event(watch) do
      {:signal, _message} -> next_end(watch)
      :ended -> :ended
    end
  end

  # The next message from `watch`'s stream, whatever its shape.
  defp next_event(watch) do
    receive do
      message ->
        case CameraSource.stream_event(watch, message) do
          nil -> next_event(watch)
          event -> event
        end
    after
      @within -> flunk("the stream sent nothing")
    end
  end

  defp await_no_pipeline do
    case Registry.lookup(BB.Camera.WebRTC.Registry, {WebRTCRobot, :eye}) do
      [] ->
        :ok

      [{pipeline, _value}] ->
        monitor = Process.monitor(pipeline)
        assert_receive {:DOWN, ^monitor, :process, _pid, _reason}, @within
    end
  end

  defp pipeline do
    [{pipeline, _value}] = Registry.lookup(BB.Camera.WebRTC.Registry, {WebRTCRobot, :eye})
    pipeline
  end
end
