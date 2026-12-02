# SPDX-FileCopyrightText: 2026 James Harton
#
# SPDX-License-Identifier: Apache-2.0

defmodule BB.Kino.CameraTest do
  # The seam is application configuration, and the robot's registry is global.
  use BB.Kino.Test.CameraCase, async: false

  import BB.Unit
  import Kino.Test

  alias BB.Kino.Camera
  alias BB.Kino.Test.Sighting

  # An upper bound on events that must arrive, not a guess at how long
  # anything takes.
  @within 2_000

  @offer %{"type" => "sdp_offer", "data" => %{"type" => "offer", "sdp" => "v=0"}}
  @answer %{"type" => "sdp_answer", "data" => %{"type" => "answer", "sdp" => "v=0"}}

  @capturing [
    %{
      robot: BB.Kino.Test.JointRobot,
      name: :eye,
      path: [:sensor, :head, :eye],
      attached_to: {:link, :head},
      status: :capturing
    }
  ]

  @markers [:sensor, :head, :eye, :markers]
  @layer "sensor/head/eye/markers"

  setup :configure_livebook_bridge

  describe "discovery" do
    test "finds the robot's cameras without being told about them" do
      assert %{cameras: [camera]} = connect_camera()

      assert camera.name == "eye"
      assert camera.label == "Eye (link Head)"
      assert camera.status == "running"
      assert camera.status_text == "Idle"
      assert camera.stream == "{:raw, :I420} 160×120 @ 10.0 fps"
    end

    test "sends nothing about the driver's options" do
      payload = connect_camera() |> inspect()

      refute String.contains?(payload, "/dev/video0")
      refute String.contains?(payload, "hunter2")
      refute String.contains?(payload, "SN-0001")
    end

    test "sends no image data, only metadata" do
      %{cameras: [camera]} = connect_camera()

      assert Map.keys(camera) |> Enum.sort() == [
               :label,
               :name,
               :placeholder,
               :session,
               :status,
               :status_text,
               :stream,
               :toggle
             ]
    end

    @tag cameras: []
    test "says so when the robot has no cameras" do
      assert %{cameras: [], message: "This robot declares no cameras."} = connect_camera()
    end

    @tag cameras: [%{robot: BB.Kino.Test.JointRobot, name: :eye, status: :declared}]
    test "an offline camera is listed, not hidden, and can't be previewed" do
      assert %{cameras: [camera]} = connect_camera()

      assert camera.status == "declared"
      assert camera.placeholder == "Offline — declared in the robot but not running"
      assert camera.toggle == nil
    end

    @tag cameras: [
           %{
             robot: BB.Kino.Test.JointRobot,
             name: :depth,
             stream: %{format: {:raw, :Y16}, width: 64, height: 48, frame_rate: nil}
           }
         ]
    test "a camera the browser can't play says why" do
      assert %{cameras: [camera]} = connect_camera()

      assert camera.placeholder == "{:raw, :Y16} can't be previewed; only raw :I420 streams can"
      assert camera.toggle == nil
      assert camera.stream == "{:raw, :Y16} 64×48"
    end

    @tag webrtc?: false
    test "without bb_camera_webrtc the cameras are listed with a reason they don't play" do
      assert %{cameras: [camera]} = connect_camera()

      assert camera.placeholder ==
               "Previews need bb_camera_webrtc — add it to the notebook's dependencies"

      assert camera.toggle == nil
    end

    @tag available?: false
    test "with no camera package there are no cameras, and the widget says why" do
      assert %{cameras: [], message: message} = connect_camera()
      assert message =~ "No camera package installed"
    end

    test "subscribes to camera lifecycle events only, not to every sensor" do
      kino = Camera.new(JointRobot)
      connect(kino, nil, @within)

      assert [{_pid, message_types}] =
               Enum.filter(BB.PubSub.subscribers(JointRobot, [:sensor]), fn {pid, _types} ->
                 pid == kino.pid
               end)

      assert message_types == [
               BB.Message.Camera.BeginCapture,
               BB.Message.Camera.EndCapture
             ]
    end

    test "a camera lifecycle event refreshes every client's view" do
      kino = Camera.new(JointRobot)
      connect(kino, nil, @within)

      SyntheticCamera.set_status(:eye, :capturing)
      send(kino.pid, {:bb, [:sensor, :head, :eye], begin_capture()})

      assert_send_event(kino, "view", %{cameras: [%{status: "capturing"}]}, @within)
    end

    test "a lifecycle event that changes nothing tells nobody" do
      kino = Camera.new(JointRobot)
      connect(kino, nil, @within)

      send(kino.pid, {:bb, [:sensor, :head, :eye], begin_capture()})
      :sys.get_state(kino.pid)

      refute_received {:event, "view", _payload, _info}
    end

    test "a robot that isn't one is an error, not a crash" do
      assert %{error: error} = NotARobot |> Camera.new() |> connect(nil, @within)
      assert error =~ "NotARobot"
    end
  end

  describe "opening the widget" do
    test "does not start a capture nobody asked for" do
      assert %{cameras: [camera]} = connect_camera()

      refute_received {:synthetic_camera, {:watching, _camera, _stream, _opts}}
      assert camera.session == nil
      assert camera.placeholder == "Idle — nothing is capturing. Start a preview to begin."
      assert camera.toggle == "Start capturing"
    end

    @tag cameras: @capturing
    test "previews a camera that is already capturing" do
      assert %{cameras: [camera]} = connect_camera()

      assert_received {:synthetic_camera, {:watching, :eye, _stream, [ice_servers: []]}}
      assert is_integer(camera.session)
      assert camera.placeholder == nil
      assert camera.toggle == "Pause"
    end
  end

  describe "ICE servers" do
    @describetag cameras: @capturing

    test "are passed to the camera and the browser" do
      ice_servers = [%{urls: "turn:turn.example.com", username: "u", credential: "p"}]

      assert %{ice_servers: ^ice_servers} = connect_camera(ice_servers: ice_servers)
      assert_received {:synthetic_camera, {:watching, :eye, _stream, [ice_servers: ^ice_servers]}}
    end

    test "fall back to the application's" do
      ice_servers = [%{urls: "stun:stun.example.com"}]
      Application.put_env(:bb_kino, :ice_servers, ice_servers)
      on_exit(fn -> Application.delete_env(:bb_kino, :ice_servers) end)

      assert %{ice_servers: ^ice_servers} = connect_camera()
      assert_received {:synthetic_camera, {:watching, :eye, _stream, [ice_servers: ^ice_servers]}}
    end

    test "are none by default" do
      assert %{ice_servers: []} = connect_camera()
    end
  end

  describe "the viewer's choice" do
    test "starting a preview watches the camera" do
      kino = Camera.new(JointRobot)
      connect(kino, nil, @within)

      push_event(kino, "toggle_preview", %{"camera" => "eye"})

      assert_receive {:synthetic_camera, {:watching, :eye, _stream, _opts}}, @within
      assert_send_event(kino, "view", %{cameras: [%{session: session, toggle: "Pause"}]}, @within)
      assert is_integer(session)
    end

    @tag cameras: @capturing
    test "pausing a preview lets the camera go, even one that is capturing" do
      kino = Camera.new(JointRobot)
      connect(kino, nil, @within)
      assert_received {:synthetic_camera, {:watching, :eye, stream, _opts}}

      push_event(kino, "toggle_preview", %{"camera" => "eye"})

      assert_receive {:synthetic_camera, {:unwatched, :eye, ^stream}}, @within

      assert_send_event(
        kino,
        "view",
        %{cameras: [%{session: nil, placeholder: "Paused", toggle: "Resume"}]},
        @within
      )
    end
  end

  describe "signalling" do
    @describetag cameras: @capturing

    setup do
      kino = Camera.new(JointRobot)
      %{cameras: [%{session: session}]} = connect(kino, nil, @within)
      assert_received {:synthetic_camera, {:watching, :eye, stream, _opts}}
      {:ok, kino: kino, session: session, stream: stream}
    end

    test "the camera's offer is sent to the browser, tagged with its session", %{
      kino: kino,
      session: session,
      stream: stream
    } do
      SyntheticCamera.to_browser(stream, @offer)

      assert_send_event(
        kino,
        "signal",
        %{camera: "eye", session: ^session, message: @offer},
        @within
      )
    end

    test "the browser's answer is passed to the camera", %{kino: kino, session: session} do
      push_event(kino, "signal", Map.merge(@answer, %{"camera" => "eye", "session" => session}))

      assert_receive {:synthetic_camera, {:from_browser, :eye, @answer}}, @within
    end

    test "a reply from an old session is dropped", %{kino: kino, session: session} do
      push_event(
        kino,
        "signal",
        Map.merge(@answer, %{"camera" => "eye", "session" => session - 1})
      )

      :sys.get_state(kino.pid)

      refute_received {:synthetic_camera, {:from_browser, :eye, _message}}
    end

    test "a stream that ends after signalling is watched again at once, as a new session", %{
      kino: kino,
      session: session,
      stream: stream
    } do
      SyntheticCamera.to_browser(stream, @offer)
      SyntheticCamera.end_stream(stream)

      assert_receive {:synthetic_camera, {:watching, :eye, _stream, _opts}}, @within
      assert_send_event(kino, "view", %{cameras: [%{session: new_session}]}, @within)
      assert new_session > session
    end

    test "a stream that ends before signalling is retried later", %{
      kino: kino,
      session: session,
      stream: stream
    } do
      SyntheticCamera.end_stream(stream)

      assert_send_event(
        kino,
        "view",
        %{
          cameras: [
            %{session: nil, placeholder: "The stream stopped — trying again shortly"}
          ]
        },
        @within
      )

      refute_received {:synthetic_camera, {:watching, :eye, _stream, _opts}}

      send(kino.pid, {Camera, :retry, inspect(self()), "eye", session})

      assert_receive {:synthetic_camera, {:watching, :eye, _stream, _opts}}, @within
      assert_send_event(kino, "view", %{cameras: [%{session: new_session}]}, @within)
      assert new_session > session
    end
  end

  describe "several clients" do
    @describetag cameras: @capturing

    test "each watches for itself, and hears only its own signalling" do
      kino = Camera.new(JointRobot)
      %{cameras: [%{session: mine}]} = connect(kino, nil, @within)
      assert_received {:synthetic_camera, {:watching, :eye, my_stream, _opts}}

      other = start_client(kino)
      assert_receive {:client, ^other, {:connect_reply, %{cameras: [%{session: theirs}]}, _}}
      assert_received {:synthetic_camera, {:watching, :eye, their_stream, _opts}}
      assert mine != theirs

      SyntheticCamera.to_browser(their_stream, @offer)

      assert_receive {:client, ^other,
                      {:event, "signal", %{session: ^theirs, message: @offer}, _info}},
                     @within

      :sys.get_state(kino.pid)
      refute_received {:event, "signal", _payload, _info}

      SyntheticCamera.to_browser(my_stream, @offer)
      assert_send_event(kino, "signal", %{session: ^mine}, @within)
    end

    test "one client pausing doesn't pause another" do
      kino = Camera.new(JointRobot)
      connect(kino, nil, @within)
      assert_received {:synthetic_camera, {:watching, :eye, my_stream, _opts}}

      other = start_client(kino)
      assert_receive {:client, ^other, {:connect_reply, _view, _info}}, @within

      push_event(kino, "toggle_preview", %{"camera" => "eye"})

      assert_receive {:synthetic_camera, {:unwatched, :eye, ^my_stream}}, @within
      assert_send_event(kino, "view", %{cameras: [%{toggle: "Resume"}]}, @within)

      :sys.get_state(kino.pid)
      refute_received {:client, ^other, {:event, "view", _view, _info}}
    end

    test "a client that leaves is unwatched" do
      kino = Camera.new(JointRobot)
      connect(kino, nil, @within)
      assert_received {:synthetic_camera, {:watching, :eye, stream, _opts}}

      send(kino.pid, {:client_leave, inspect(self())})

      assert_receive {:synthetic_camera, {:unwatched, :eye, ^stream}}, @within
    end

    test "a client that connects again starts from nothing" do
      kino = Camera.new(JointRobot)
      %{cameras: [%{session: first}]} = connect(kino, nil, @within)
      assert_received {:synthetic_camera, {:watching, :eye, stream, _opts}}

      %{cameras: [%{session: second}]} = connect(kino, nil, @within)

      assert_received {:synthetic_camera, {:unwatched, :eye, ^stream}}
      assert_received {:synthetic_camera, {:watching, :eye, _stream, _opts}}
      assert second > first
    end
  end

  describe "annotations" do
    @describetag cameras: @capturing

    setup do
      kino = Camera.new(JointRobot)
      %{cameras: [%{session: session}]} = connect(kino, nil, @within)
      {:ok, kino: kino, session: session}
    end

    test "a drawable message beneath a watched camera is sent as a layer", %{
      kino: kino,
      session: session
    } do
      publish(@markers, at: {10, 20})

      assert_send_event(
        kino,
        "annotation",
        %{
          camera: "eye",
          session: ^session,
          layer: @layer,
          label: "markers",
          width: 320,
          height: 240,
          primitives: [%{"kind" => "circle", "position" => [10, 20], "diameter" => 8}]
        },
        @within
      )
    end

    test "is one layer per publishing path", %{kino: kino} do
      publish(@markers, at: nil)
      publish([:sensor, :head, :eye, :faces], at: nil)

      assert_send_event(kino, "annotation", %{layer: @layer, label: "markers"}, @within)

      assert_send_event(
        kino,
        "annotation",
        %{layer: "sensor/head/eye/faces", label: "faces"},
        @within
      )
    end

    test "with nothing to draw clears the layer", %{kino: kino} do
      publish(@markers, at: nil)

      assert_send_event(kino, "annotation", %{layer: @layer, primitives: []}, @within)
    end

    test "a layer's time to live counts from the frame's capture time", %{kino: kino} do
      captured_at =
        System.monotonic_time(:nanosecond) - System.convert_time_unit(10, :second, :nanosecond)

      publish(@markers, [at: {1, 1}, lifetime: ~u(60 second)], monotonic_time: captured_at)

      assert_send_event(kino, "annotation", %{ttl: ttl}, @within)
      assert ttl > 0 and ttl <= 50_000
    end

    test "a message older than its lifetime clears the layer", %{kino: kino} do
      captured_at =
        System.monotonic_time(:nanosecond) - System.convert_time_unit(2, :second, :nanosecond)

      publish(@markers, [at: {1, 1}, lifetime: ~u(1 second)], monotonic_time: captured_at)

      assert_send_event(kino, "annotation", %{ttl: 0, primitives: []}, @within)
    end

    test "a layer that never expires has no time to live", %{kino: kino} do
      publish(@markers, at: {1, 1}, lifetime: :infinity)

      assert_send_event(kino, "annotation", %{ttl: nil, primitives: [_circle]}, @within)
    end

    test "a message from another node is dropped", %{kino: kino} do
      remote = %{BB.Message.new!(Sighting, :eye, at: {1, 1}) | node: :elsewhere@nohost}
      BB.publish(JointRobot, @markers, remote)
      :sys.get_state(kino.pid)

      refute_received {:event, "annotation", _payload, _info}
    end

    test "a message that can't be drawn isn't", %{kino: kino} do
      BB.publish(
        JointRobot,
        [:sensor, :head, :eye, :state],
        BB.Message.new!(BB.Message.Camera.CaptureState, :eye,
          capture_state: :capturing,
          frames: 0,
          measured_frame_rate: nil,
          requested_frame_rate: nil,
          subscriber_count: 1
        )
      )

      :sys.get_state(kino.pid)

      refute_received {:event, "annotation", _payload, _info}
    end

    test "the camera's own topic is its lifecycle, not a layer", %{kino: kino} do
      publish([:sensor, :head, :eye], at: {1, 1})
      :sys.get_state(kino.pid)

      refute_received {:event, "annotation", _payload, _info}
    end

    test "are heard only while somebody is watching", %{kino: kino} do
      assert watching_topic?(kino)

      push_event(kino, "toggle_preview", %{"camera" => "eye"})
      assert_send_event(kino, "view", %{cameras: [%{session: nil}]}, @within)

      refute watching_topic?(kino)
    end

    test "go only to the clients watching the camera", %{kino: kino} do
      other = start_client(kino)
      assert_receive {:client, ^other, {:connect_reply, _view, _info}}, @within
      push_event(kino, "toggle_preview", %{"camera" => "eye"})
      assert_send_event(kino, "view", %{cameras: [%{session: nil}]}, @within)

      publish(@markers, at: {1, 1})

      assert_receive {:client, ^other, {:event, "annotation", %{layer: @layer}, _info}}, @within
      :sys.get_state(kino.pid)
      refute_received {:event, "annotation", _payload, _info}
    end
  end

  # Built by hand: only the payload's type matters to the widget, and a real
  # `BeginCapture` needs a whole `BB.Camera.StreamInfo`.
  defp begin_capture do
    %BB.Message{
      frame_id: :eye,
      robot: JointRobot,
      payload: %BB.Message.Camera.BeginCapture{subscriber_count: 1}
    }
  end

  defp connect_camera(opts \\ []) do
    JointRobot
    |> Camera.new(opts)
    |> connect(nil, @within)
  end

  defp publish(path, attrs, opts \\ []) do
    BB.publish(JointRobot, path, BB.Message.new!(Sighting, :eye, attrs, opts))
  end

  # A second browser on the same widget: its own client, whose messages from
  # the widget are passed on to the test.
  defp start_client(kino) do
    test = self()

    spawn_link(fn ->
      send(kino.pid, {:connect, self(), %{ref: kino.ref, origin: inspect(self())}})
      forward(test)
    end)
  end

  defp forward(test) do
    receive do
      message ->
        send(test, {:client, self(), message})
        forward(test)
    end
  end

  defp watching_topic?(kino) do
    JointRobot
    |> BB.PubSub.subscribers([:sensor, :head, :eye])
    |> Enum.any?(fn {pid, _types} -> pid == kino.pid end)
  end
end
