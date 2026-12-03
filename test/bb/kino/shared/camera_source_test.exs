# SPDX-FileCopyrightText: 2026 James Harton
#
# SPDX-License-Identifier: Apache-2.0

defmodule BB.Kino.Shared.CameraSourceTest do
  # The seam is application configuration, and the robot's registry is global.
  use BB.Kino.Test.CameraCase, async: false

  alias BB.Kino.Test.Sighting

  describe "discover/1" do
    test "finds the robot's cameras" do
      assert [camera] = CameraSource.discover(JointRobot)
      assert camera.name == :eye
      assert camera.path == [:sensor, :head, :eye]
      assert camera.topic == [:sensor, :head, :eye]
      assert camera.attached_to == {:link, :head}
      assert camera.status == :running
      assert camera.previewable?
    end

    test "reports nothing a driver wasn't asked for" do
      [camera] = CameraSource.discover(JointRobot)

      refute Map.has_key?(camera, :options)
      refute Map.has_key?(camera, :metadata)
      refute camera |> inspect() |> String.contains?("/dev/video0")
      refute camera |> inspect() |> String.contains?("hunter2")
    end

    test "summarises the stream without the driver's metadata" do
      [camera] = CameraSource.discover(JointRobot)

      assert camera.stream == %{format: {:raw, :I420}, width: 160, height: 120, frame_rate: 10.0}
    end

    @tag cameras: [
           %{
             robot: BB.Kino.Test.JointRobot,
             name: :depth,
             stream: %{format: {:raw, :Y16}, width: 64, height: 48, frame_rate: nil}
           }
         ]
    test "only a raw I420 stream is previewable" do
      assert [%{previewable?: false}] = CameraSource.discover(JointRobot)
    end

    @tag cameras: [%{robot: BB.Kino.Test.JointRobot, name: :eye, stream: nil}]
    test "a camera that hasn't reported a format isn't previewable yet" do
      assert [%{previewable?: false, stream: nil}] = CameraSource.discover(JointRobot)
    end

    test "ignores robots it has no cameras for" do
      assert CameraSource.discover(BB.Kino.Test.PlanarRobot) == []
    end

    test "answers nothing for things that aren't robots" do
      assert CameraSource.discover(NotARobot) == []
      assert CameraSource.discover("MyRobot") == []
      assert CameraSource.discover(nil) == []
    end
  end

  describe "with no camera package installed" do
    @describetag available?: false

    test "nothing is available" do
      refute CameraSource.available?()
      refute CameraSource.webrtc_available?()
    end

    test "every robot has no cameras" do
      assert CameraSource.discover(JointRobot) == []
    end

    test "watching says why rather than crashing" do
      assert {:error, :no_webrtc} = CameraSource.watch(JointRobot, :eye)
    end
  end

  describe "without bb_camera_webrtc" do
    @describetag webrtc?: false

    test "cameras are listed but can't be previewed" do
      assert CameraSource.available?()
      refute CameraSource.webrtc_available?()
      assert [%{name: :eye, previewable?: false}] = CameraSource.discover(JointRobot)
    end

    test "watching says why rather than crashing" do
      assert {:error, :no_webrtc} = CameraSource.watch(JointRobot, :eye)
      refute_received {:synthetic_camera, {:watching, _camera, _stream, _opts}}
    end
  end

  describe "label/1" do
    test "names the camera and where it hangs" do
      [camera] = CameraSource.discover(JointRobot)

      assert CameraSource.label(camera) == "Eye (link Head)"
    end

    test "names a robot-level camera on its own" do
      assert CameraSource.label(%{name: :front_camera, attached_to: :robot}) == "Front camera"
    end
  end

  describe "watch/3" do
    test "streams on behalf of the caller, passing on its options" do
      ice_servers = [%{urls: "stun:stun.example.com"}]

      assert {:ok, watch} = CameraSource.watch(JointRobot, :eye, ice_servers: ice_servers)
      assert_received {:synthetic_camera, {:watching, :eye, ^watch, [ice_servers: ^ice_servers]}}
      assert watch.viewer == self()
    end

    test "the stream's signalling arrives at the caller, and is recognised" do
      {:ok, watch} = CameraSource.watch(JointRobot, :eye)
      offer = %{"type" => "sdp_offer", "data" => %{"type" => "offer", "sdp" => "v=0"}}

      SyntheticCamera.to_browser(watch, offer)

      assert_received {SyntheticCamera, _ref, _event} = message
      assert CameraSource.stream_message?(message)
      assert CameraSource.stream_event(watch, message) == {:signal, offer}
    end

    test "the caller is told when the stream ends" do
      {:ok, watch} = CameraSource.watch(JointRobot, :eye)

      SyntheticCamera.end_stream(watch)

      assert_received {SyntheticCamera, _ref, _event} = message
      assert CameraSource.stream_event(watch, message) == :ended
    end

    test "one stream's messages mean nothing to another" do
      {:ok, first} = CameraSource.watch(JointRobot, :eye)
      {:ok, second} = CameraSource.watch(JointRobot, :eye)

      SyntheticCamera.end_stream(first)

      assert_received {SyntheticCamera, _ref, _event} = message
      assert CameraSource.stream_event(first, message) == :ended
      assert CameraSource.stream_event(second, message) == nil
    end

    test "messages that aren't from a stream aren't claimed" do
      refute CameraSource.stream_message?({:DOWN, make_ref(), :process, self(), :normal})
      refute CameraSource.stream_message?(:refresh)
    end

    test "unwatch/1 stops the stream" do
      {:ok, watch} = CameraSource.watch(JointRobot, :eye)

      assert :ok = CameraSource.unwatch(watch)

      assert_received {:synthetic_camera, {:unwatched, :eye, ^watch}}
    end

    @tag cameras: [%{robot: BB.Kino.Test.JointRobot, name: :eye, status: :declared}]
    test "a camera that can't be watched is an error, not a crash" do
      assert {:error, _reason} = CameraSource.watch(JointRobot, :eye)
    end
  end

  describe "signal/2" do
    setup do
      {:ok, watch} = CameraSource.watch(JointRobot, :eye)
      {:ok, watch: watch}
    end

    test "passes the browser's answer and candidates to the stream", %{watch: watch} do
      answer = %{"type" => "sdp_answer", "data" => %{"type" => "answer", "sdp" => "v=0"}}
      candidate = %{"type" => "ice_candidate", "data" => %{"candidate" => "candidate:1 1 UDP"}}

      CameraSource.signal(watch, Map.merge(answer, %{"camera" => "eye", "session" => 1}))
      CameraSource.signal(watch, candidate)

      assert_received {:synthetic_camera, {:from_browser, :eye, ^answer}}
      assert_received {:synthetic_camera, {:from_browser, :eye, ^candidate}}
    end

    test "drops the end-of-candidates marker and anything that isn't signalling", %{
      watch: watch
    } do
      CameraSource.signal(watch, %{"type" => "ice_candidate", "data" => nil})
      CameraSource.signal(watch, %{"type" => "ice_candidate", "data" => %{"candidate" => ""}})
      CameraSource.signal(watch, %{"type" => "sdp_offer", "data" => %{"sdp" => "v=0"}})
      CameraSource.signal(watch, %{"hello" => "world"})

      refute_received {:synthetic_camera, {:from_browser, :eye, _message}}
    end
  end

  describe "annotation/1" do
    test "describes a drawable payload as data a browser can be handed" do
      assert %{
               width: 320,
               height: 240,
               lifetime: 60_000_000_000,
               primitives: [
                 %{
                   "kind" => "circle",
                   "position" => [1, 2],
                   "diameter" => 8,
                   "fill_color" => %{red: 1.0, green: +0.0, blue: +0.0, alpha: 1.0},
                   "outline_color" => nil,
                   "thickness" => 1.0
                 }
               ]
             } = CameraSource.annotation(%Sighting{at: {1, 2}})
    end

    test "keeps a lifetime of :infinity" do
      assert %{lifetime: :infinity} =
               CameraSource.annotation(%Sighting{at: nil, lifetime: :infinity})
    end

    test "is nil for a payload with no annotation" do
      assert CameraSource.annotation(%BB.Message.Camera.BeginCapture{subscriber_count: 1}) == nil
      assert CameraSource.annotation(:not_a_payload) == nil
    end

    @tag available?: false
    test "is nil for everything without a camera package" do
      assert CameraSource.annotation(%Sighting{at: {1, 2}}) == nil
    end
  end

  describe "time_to_live/3" do
    doctest BB.Kino.Shared.CameraSource, only: [time_to_live: 3]
  end
end
