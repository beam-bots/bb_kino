# SPDX-FileCopyrightText: 2026 James Harton
#
# SPDX-License-Identifier: Apache-2.0

defmodule BB.Kino.Camera do
  @moduledoc """
  A Kino widget listing a robot's cameras and previewing them over WebRTC,
  with estimator annotations drawn over the video.

  Cameras are discovered from the robot itself — a `BB.Sensor` that also
  implements `BB.Camera` — so there is nothing to list by hand. A camera that
  is declared but not running is shown as offline rather than hidden.

  ## Usage

      BB.Kino.camera(MyRobot)

  Previews need `bb_camera_webrtc` in the notebook's dependencies; without it
  the cameras are listed but not played.

  ## How a preview plays

  The video travels from the robot to the notebook's browser over WebRTC. The
  Kino connection carries only the signalling that sets each stream up, so
  Livebook never touches a frame. This process is the stream's peer: it calls
  `BB.Kino.Shared.CameraSource.watch/3`, sends the camera's half of the
  signalling to the browser as `signal` events, and hands the browser's
  replies back.

  ## Every browser is its own viewer

  A widget can be open in several browsers at once — two tabs, a colleague
  reading the same notebook — and each needs its own peer connection. So
  every watch belongs to a client, and everything about it — which cameras it
  is watching, its signalling, its annotations, its view of the widget — is
  sent only to that client. A client that leaves is unwatched, which is what
  `Kino.Bridge.monitor_clients/1` is for.

  Each watch is a numbered session. A stream that ends after signalling is
  watched again at once, under a new session, which gives the browser a new
  `<video>` and a new peer connection; signalling for an old session has
  nowhere to go there, and replies from one are dropped here. A stream that
  ends before it said anything — a camera that can't be streamed right now —
  is retried a couple of seconds later, so a camera that keeps failing isn't
  restarted in a tight loop. So is a watch that fails to start.

  ## Opening the notebook does not switch a camera on

  Watching is what creates demand, and demand is what starts the capture. A
  camera that is merely *running* — its driver alive, nothing capturing — is
  not watched until someone asks for it. A camera that is already *capturing*
  previews straight away, since the frames are already being paid for. What
  the viewer chooses — starting a preview, or pausing one — outranks both.

  ## Annotations

  Estimators nested under a camera publish beneath its topic. While a camera
  is being watched, this process subscribes to its topic, and a message whose
  payload `BB.Kino.Shared.CameraSource.annotation/1` can draw becomes a layer
  over the video: one layer per publishing path, labelled with the path's last
  element, replaced whole by each message, cleared by one with nothing to
  draw. Each has a toggle under the video, which is the browser's business
  alone.

  A layer expires its lifetime after the message's capture time. The browser
  can't read the BEAM's clock, so it is sent the time left (`ttl`, in
  milliseconds, or `nil` for a layer that doesn't expire) and counts down from
  when it hears. A message stamped by another node is dropped: its
  `monotonic_time` is from that node's clock, so its time left can't be known.

  ## When the browser can't reach the robot

  The media goes directly between the browser and the machine running this
  notebook's runtime, which is not necessarily the machine serving Livebook,
  nor one the browser can reach — a runtime in a container, or on a robot
  behind NAT. Give such a browser a way through with STUN or TURN servers:

      BB.Kino.camera(MyRobot,
        ice_servers: [%{urls: "turn:turn.example.com:3478", username: "u", credential: "p"}]
      )

  or once, for every camera widget:

      config :bb_kino, :ice_servers, [%{urls: "stun:stun.example.com:3478"}]
  """
  use Kino.JS
  use Kino.JS.Live

  alias BB.Kino.Shared.CameraSource
  alias BB.Kino.Shared.PubSubHandler
  alias BB.Kino.Shared.RobotContext
  alias Kino.JS.Live, as: KinoLive

  @camera_events [
    BB.Message.Camera.BeginCapture,
    BB.Message.Camera.EndCapture
  ]

  @retry_ms 2_000

  @doc """
  Creates a camera widget for the given robot.

  ## Options

  * `:ice_servers` — STUN and TURN servers, for browsers that can't reach the
    notebook's runtime directly. Falls back to `config :bb_kino, :ice_servers`,
    and to none.
  """
  @spec new(module(), keyword()) :: KinoLive.t()
  def new(robot_module, opts \\ []) do
    KinoLive.new(__MODULE__, {robot_module, opts})
  end

  @impl true
  def init({robot_module, opts}, ctx) do
    case RobotContext.validate_robot(robot_module) do
      {:ok, robot} ->
        PubSubHandler.subscribe(robot, [[:sensor]], message_types: @camera_events)

        # Outside Livebook - in a test, say - there are no clients to monitor,
        # and none will leave.
        Kino.Bridge.monitor_clients(self())

        ice_servers =
          Keyword.get_lazy(opts, :ice_servers, fn ->
            Application.get_env(:bb_kino, :ice_servers, [])
          end)

        {:ok,
         ctx
         |> assign(
           robot: robot,
           ice_servers: ice_servers,
           clients: %{},
           next_session: 1,
           watched_topics: []
         )
         |> discover()}

      {:error, reason} ->
        {:ok, assign(ctx, error: reason)}
    end
  end

  @impl true
  def handle_connect(%{assigns: %{error: error}} = ctx) do
    {:ok, %{error: error}, ctx}
  end

  # A client connecting again - its iframe re-rendered - has no player left
  # for any stream it had, so it starts again from nothing.
  def handle_connect(ctx) do
    origin = ctx.origin
    ctx = ctx |> remove_client(origin) |> put_client(origin, new_client()) |> settle(origin)

    {:ok, view(ctx, origin), ctx}
  end

  @impl true
  def handle_event("toggle_preview", %{"camera" => name}, ctx) do
    origin = ctx.origin
    client = client(ctx, origin)
    choice = if showing?(ctx, client, name), do: :off, else: :on
    client = %{client | choices: Map.put(client.choices, name, choice)}

    {:noreply, ctx |> put_client(origin, client) |> settle(origin) |> send_view(origin)}
  end

  def handle_event("signal", %{"camera" => name, "session" => session} = message, ctx) do
    case ctx |> client(ctx.origin) |> get_in([:watches, name]) do
      %{session: ^session, watch: watch} -> CameraSource.signal(watch, message)
      _stale_or_unwatched -> :ok
    end

    {:noreply, ctx}
  end

  @impl true
  def handle_info({:client_join, _origin}, ctx), do: {:noreply, ctx}

  def handle_info({:client_leave, origin}, ctx) do
    {:noreply, ctx |> remove_client(origin) |> sync_topics()}
  end

  def handle_info({__MODULE__, :retry, origin, name, session}, ctx) do
    case ctx.assigns.clients do
      %{^origin => %{watches: %{^name => {:retrying, ^session}}}} ->
        {:noreply, ctx |> drop_watch(origin, name) |> settle(origin) |> send_view(origin)}

      _replaced_or_gone ->
        {:noreply, ctx}
    end
  end

  # The camera's lifecycle arrives twice while it is being watched - once for
  # each subscription - and only a change is worth telling anyone about.
  def handle_info({:bb, [:sensor | _rest], %BB.Message{payload: %module{}}}, ctx)
      when module in @camera_events do
    cameras = ctx.assigns.cameras
    ctx = discover(ctx)

    if ctx.assigns.cameras == cameras do
      {:noreply, ctx}
    else
      {:noreply,
       Enum.reduce(Map.keys(ctx.assigns.clients), ctx, &(&2 |> settle(&1) |> send_view(&1)))}
    end
  end

  def handle_info({:bb, _path, %BB.Message{node: node}}, ctx) when node != node(),
    do: {:noreply, ctx}

  def handle_info({:bb, path, %BB.Message{} = message}, ctx) do
    annotate(ctx, path, message)
    {:noreply, ctx}
  end

  def handle_info(message, ctx) do
    if CameraSource.stream_message?(message) do
      {:noreply, handle_stream_event(ctx, find_stream_event(ctx, message))}
    else
      {:noreply, ctx}
    end
  end

  defp annotate(ctx, path, message) do
    with {camera, viewers} <- watched_camera_above(ctx, path),
         %{} = annotation <- CameraSource.annotation(message.payload) do
      ttl =
        CameraSource.time_to_live(
          annotation.lifetime,
          message.monotonic_time,
          System.monotonic_time(:nanosecond)
        )

      layer = annotation_event(path, annotation, ttl)

      Enum.each(viewers, fn {origin, session} ->
        send_event(
          ctx,
          origin,
          "annotation",
          Map.merge(layer, %{camera: Atom.to_string(camera.name), session: session})
        )
      end)
    end
  end

  defp annotation_event(path, annotation, :infinity),
    do: layer_event(path, annotation, nil, annotation.primitives)

  defp annotation_event(path, annotation, ttl) when ttl > 0,
    do: layer_event(path, annotation, ttl, annotation.primitives)

  defp annotation_event(path, annotation, _expired),
    do: layer_event(path, annotation, 0, [])

  defp choice(camera, choices), do: Map.get(choices, Atom.to_string(camera.name))

  defp client(ctx, origin), do: Map.get(ctx.assigns.clients, origin, new_client())

  defp describe_camera(camera, client, webrtc?) do
    session = watch_session(camera, client.watches)

    %{
      name: Atom.to_string(camera.name),
      label: CameraSource.label(camera),
      status: Atom.to_string(camera.status),
      status_text: status_text(camera.status),
      stream: stream_text(camera.stream),
      session: session,
      placeholder: if(session == nil, do: placeholder_message(camera, client, webrtc?)),
      toggle: toggle_label(camera, client.choices)
    }
  end

  defp discover(ctx) do
    assign(ctx,
      cameras: CameraSource.discover(ctx.assigns.robot),
      webrtc?: CameraSource.webrtc_available?()
    )
  end

  defp drop_watch(ctx, origin, name) do
    client = client(ctx, origin)
    put_client(ctx, origin, %{client | watches: Map.delete(client.watches, name)})
  end

  defp empty_message do
    if CameraSource.available?() do
      "This robot declares no cameras."
    else
      "No camera package installed — add bb_camera and a driver to see cameras here."
    end
  end

  # A message for a stream this widget has already stopped or replaced
  # belongs to no watch, and is dropped.
  defp find_stream_event(ctx, message) do
    Enum.find_value(ctx.assigns.clients, fn {origin, client} ->
      Enum.find_value(client.watches, &stream_event(origin, &1, message))
    end)
  end

  defp handle_stream_event(ctx, nil), do: ctx

  defp handle_stream_event(ctx, {origin, name, entry, {:signal, message}}) do
    send_event(ctx, origin, "signal", %{camera: name, session: entry.session, message: message})
    put_watch(ctx, origin, name, %{entry | signalled?: true})
  end

  defp handle_stream_event(ctx, {origin, name, %{signalled?: true}, :ended}) do
    ctx |> drop_watch(origin, name) |> settle(origin) |> send_view(origin)
  end

  defp handle_stream_event(ctx, {origin, name, entry, :ended}) do
    ctx |> retry_later(origin, name, entry.session) |> send_view(origin)
  end

  defp layer_event(path, annotation, ttl, primitives) do
    %{
      layer: Enum.join(path, "/"),
      label: path |> List.last() |> Atom.to_string(),
      width: annotation.width,
      height: annotation.height,
      ttl: ttl,
      primitives: primitives
    }
  end

  defp new_client, do: %{choices: %{}, watches: %{}}

  defp placeholder_message(%{status: :declared}, _client, _webrtc?),
    do: "Offline — declared in the robot but not running"

  defp placeholder_message(_camera, _client, false),
    do: "Previews need bb_camera_webrtc — add it to the notebook's dependencies"

  defp placeholder_message(%{previewable?: false, stream: nil}, _client, _webrtc?),
    do: "Waiting for the driver to report a stream format"

  defp placeholder_message(%{previewable?: false, stream: stream}, _client, _webrtc?),
    do: "#{inspect(stream.format)} can't be previewed; only raw :I420 streams can"

  defp placeholder_message(camera, client, _webrtc?) do
    cond do
      match?({:retrying, _session}, Map.get(client.watches, Atom.to_string(camera.name))) ->
        "The stream stopped — trying again shortly"

      previewing?(camera, client.choices) ->
        "Connecting…"

      choice(camera, client.choices) == :off ->
        "Paused"

      true ->
        "Idle — nothing is capturing. Start a preview to begin."
    end
  end

  # Watching is free when something else is already paying for the frames, and
  # costs a capture when nothing is. The viewer's own choice beats both.
  defp previewing?(camera, choices) do
    camera.previewable? and camera.status != :declared and
      case choice(camera, choices) do
        :off -> false
        :on -> true
        nil -> camera.status == :capturing
      end
  end

  defp put_client(ctx, origin, client) do
    assign(ctx, clients: Map.put(ctx.assigns.clients, origin, client))
  end

  defp put_watch(ctx, origin, name, watch) do
    client = client(ctx, origin)
    put_client(ctx, origin, %{client | watches: Map.put(client.watches, name, watch)})
  end

  defp remove_client(ctx, origin) do
    {client, clients} = Map.pop(ctx.assigns.clients, origin)
    if client, do: client.watches |> Map.values() |> Enum.each(&stop_watch/1)
    assign(ctx, clients: clients)
  end

  defp retry_later(ctx, origin, name, session) do
    Process.send_after(self(), {__MODULE__, :retry, origin, name, session}, @retry_ms)
    put_watch(ctx, origin, name, {:retrying, session})
  end

  defp send_view(ctx, origin) do
    send_event(ctx, origin, "view", view(ctx, origin))
    ctx
  end

  # Watches what this client should be playing, and stops what it shouldn't,
  # then makes sure this process hears the annotations for exactly the
  # cameras somebody is watching.
  defp settle(ctx, origin) do
    client = client(ctx, origin)
    wanted = Enum.filter(ctx.assigns.cameras, &previewing?(&1, client.choices))
    wanted_names = MapSet.new(wanted, &Atom.to_string(&1.name))

    {keep, drop} =
      Map.split_with(client.watches, fn {name, _watch} -> MapSet.member?(wanted_names, name) end)

    Enum.each(drop, fn {_name, watch} -> stop_watch(watch) end)

    wanted
    |> Enum.reject(&Map.has_key?(keep, Atom.to_string(&1.name)))
    |> Enum.reduce(
      put_client(ctx, origin, %{client | watches: keep}),
      &start_watch(&2, origin, &1)
    )
    |> sync_topics()
  end

  defp showing?(ctx, client, name) do
    ctx.assigns.cameras
    |> Enum.find(&(Atom.to_string(&1.name) == name))
    |> case do
      nil -> false
      camera -> previewing?(camera, client.choices)
    end
  end

  defp start_watch(ctx, origin, camera) do
    name = Atom.to_string(camera.name)
    session = ctx.assigns.next_session
    ctx = assign(ctx, next_session: session + 1)

    case CameraSource.watch(ctx.assigns.robot, camera.name, ice_servers: ctx.assigns.ice_servers) do
      {:ok, watch} ->
        put_watch(ctx, origin, name, %{watch: watch, session: session, signalled?: false})

      {:error, _reason} ->
        retry_later(ctx, origin, name, session)
    end
  end

  defp status_text(:capturing), do: "Capturing"
  defp status_text(:running), do: "Idle"
  defp status_text(:declared), do: "Offline"

  defp stop_watch(%{watch: watch}), do: CameraSource.unwatch(watch)
  defp stop_watch({:retrying, _session}), do: :ok

  defp stream_event(origin, {name, %{watch: watch} = entry}, message) do
    case CameraSource.stream_event(watch, message) do
      nil -> nil
      event -> {origin, name, entry, event}
    end
  end

  defp stream_event(_origin, {_name, {:retrying, _session}}, _message), do: nil

  defp stream_text(nil), do: "Format unknown"

  defp stream_text(%{format: format, width: width, height: height, frame_rate: nil}),
    do: "#{inspect(format)} #{width}×#{height}"

  defp stream_text(%{format: format, width: width, height: height, frame_rate: rate}),
    do: "#{inspect(format)} #{width}×#{height} @ #{rate} fps"

  # The [:sensor] subscription carries only lifecycle events, so annotations
  # need one on each watched camera's own topic - held for exactly as long as
  # somebody is watching that camera.
  defp sync_topics(ctx) do
    topics = for camera <- ctx.assigns.cameras, viewers(ctx, camera) != [], do: camera.topic

    current = ctx.assigns.watched_topics
    Enum.each(topics -- current, &BB.subscribe(ctx.assigns.robot, &1))
    Enum.each(current -- topics, &BB.unsubscribe(ctx.assigns.robot, &1))

    assign(ctx, watched_topics: topics)
  end

  defp toggle_label(camera, choices) do
    cond do
      not camera.previewable? or camera.status == :declared -> nil
      previewing?(camera, choices) -> "Pause"
      choice(camera, choices) == :off -> "Resume"
      true -> "Start capturing"
    end
  end

  defp view(ctx, origin) do
    client = client(ctx, origin)

    %{
      error: nil,
      message: empty_message(),
      ice_servers: ctx.assigns.ice_servers,
      cameras: Enum.map(ctx.assigns.cameras, &describe_camera(&1, client, ctx.assigns.webrtc?))
    }
  end

  # Each client watching `camera`, and the session it is watching under.
  defp viewers(ctx, camera) do
    for {origin, client} <- ctx.assigns.clients,
        session = watch_session(camera, client.watches),
        do: {origin, session}
  end

  # The camera being watched whose topic `path` lies strictly beneath - an
  # estimator nested under it, rather than the camera's own lifecycle - and
  # the session each client is watching it under.
  defp watched_camera_above(ctx, path) do
    ctx.assigns.cameras
    |> Enum.filter(&(length(path) > length(&1.topic) and List.starts_with?(path, &1.topic)))
    |> Enum.find_value(fn camera ->
      case viewers(ctx, camera) do
        [] -> nil
        viewers -> {camera, viewers}
      end
    end)
  end

  defp watch_session(camera, watches) do
    case Map.get(watches, Atom.to_string(camera.name)) do
      %{session: session} -> session
      _unwatched_or_retrying -> nil
    end
  end

  asset "main.js" do
    File.read!(Path.join([__DIR__, "..", "..", "..", "priv", "static", "camera.js"]))
  end

  asset "main.css" do
    """
    .bb-cameras {
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
      padding: 16px;
      border: 1px solid #e0e0e0;
      border-radius: 8px;
      background: #fafafa;
    }

    .bb-cameras.error {
      color: #c62828;
    }

    .camera-grid {
      display: grid;
      grid-template-columns: repeat(auto-fit, minmax(260px, 1fr));
      gap: 12px;
    }

    .camera {
      display: flex;
      flex-direction: column;
      border: 1px solid #e0e0e0;
      border-radius: 6px;
      overflow: hidden;
      background: #fff;
    }

    .camera-header,
    .camera-footer {
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 8px;
      padding: 6px 10px;
    }

    .camera-footer {
      border-top: 1px solid #eee;
    }

    .camera-label {
      font-weight: 600;
      font-size: 14px;
      color: #333;
    }

    .camera-status {
      font-size: 11px;
      text-transform: uppercase;
      letter-spacing: 0.03em;
      padding: 2px 8px;
      border-radius: 999px;
      background: #eee;
      color: #666;
    }

    .camera-status.capturing {
      background: #e8f5e9;
      color: #2e7d32;
    }

    .camera-status.declared {
      background: #ffebee;
      color: #c62828;
    }

    .camera-view {
      display: flex;
      align-items: center;
      justify-content: center;
      min-height: 120px;
      background: #111;
    }

    .camera-stage {
      position: relative;
      width: 100%;
    }

    .camera-video {
      display: block;
      width: 100%;
      height: auto;
      object-fit: contain;
      background: #000;
    }

    /* Exactly the video's box. Each layer is an <svg> whose
       preserveAspectRatio follows the video's object-fit, so it lands on the
       picture inside the box. */
    .camera-overlay {
      position: absolute;
      inset: 0;
      pointer-events: none;
    }

    .camera-overlay svg {
      position: absolute;
      inset: 0;
      width: 100%;
      height: 100%;
    }

    .camera-layers {
      display: flex;
      flex-wrap: wrap;
      align-items: center;
      gap: 6px;
      padding: 6px 10px;
      border-top: 1px solid #eee;
      font-size: 12px;
    }

    .camera-layers:empty {
      display: none;
    }

    .bb-camera-layers-label {
      color: #777;
    }

    .bb-camera-layer-toggle {
      font-size: 12px;
      padding: 2px 8px;
      border: 1px solid #ddd;
      border-radius: 999px;
      background: #fff;
      color: #777;
      text-decoration: line-through;
      cursor: pointer;
    }

    .bb-camera-layer-toggle[aria-pressed="true"] {
      background: #eee;
      color: #333;
      text-decoration: none;
    }

    .camera-placeholder {
      margin: 0;
      padding: 16px;
      text-align: center;
      font-size: 13px;
      color: #aaa;
    }

    .camera-stream {
      font-size: 12px;
      color: #777;
      font-variant-numeric: tabular-nums;
    }

    .camera-playback:not(:empty)::before {
      content: " · ";
    }

    .camera-toggle {
      font-size: 12px;
      padding: 3px 10px;
      border: 1px solid #ddd;
      border-radius: 4px;
      background: #fff;
      cursor: pointer;
    }

    .camera-toggle[hidden] {
      display: none;
    }

    .empty {
      margin: 0;
      color: #777;
      font-size: 14px;
    }
    """
  end
end
