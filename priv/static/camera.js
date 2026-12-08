// src/annotations.js
var HTML_NS = "http://www.w3.org/1999/xhtml";
var SVG_NS = "http://www.w3.org/2000/svg";
var LABEL_FONT = "ui-monospace, SFMono-Regular, Menlo, monospace";
var LABEL_ADVANCE = 0.6;
var LABEL_DESCENT = 0.25;
function applyLayer(layers, { layer, label, width, height, ttl, primitives }, now) {
  const next = new Map(layers);
  if (primitives.length === 0 || ttl !== null && ttl <= 0) {
    next.delete(layer);
  } else {
    next.set(layer, { label, width, height, primitives, expiresAt: ttl === null ? Infinity : now + ttl });
  }
  return next;
}
function expireLayers(layers, now) {
  return new Map([...layers].filter(([, { expiresAt }]) => expiresAt > now));
}
function nextExpiry(layers) {
  return Math.min(Infinity, ...[...layers.values()].map(({ expiresAt }) => expiresAt));
}
function expiryTimer(onExpire, clock = globalThis.performance) {
  let timeout;
  return {
    schedule(layers) {
      clearTimeout(timeout);
      const at = nextExpiry(layers);
      timeout = at === Infinity ? void 0 : setTimeout(onExpire, Math.max(0, at - clock.now()));
    },
    cancel() {
      clearTimeout(timeout);
    }
  };
}
function toggleHidden(hidden, layer) {
  const next = new Set(hidden);
  if (next.has(layer)) next.delete(layer);
  else next.add(layer);
  return next;
}
function overlayShapes(layers, hidden, objectFit) {
  return [...layers].filter(([name]) => !hidden.has(name)).map(([name, layer]) => layerShape(layer, name, objectFit));
}
function toggleShapes(layers, hidden) {
  if (layers.size === 0) return [];
  const label = { tag: "span", attributes: { class: "bb-camera-layers-label" }, text: "Overlays" };
  const toggles = [...layers].map(([name, layer]) => ({
    tag: "button",
    attributes: {
      type: "button",
      class: "bb-camera-layer-toggle",
      "data-role": "annotation-toggle",
      "data-layer": name,
      "aria-pressed": String(!hidden.has(name))
    },
    text: layer.label
  }));
  return [label, ...toggles];
}
function preserveAspectRatio(objectFit) {
  switch (objectFit) {
    case "fill":
      return "none";
    case "cover":
      return "xMidYMid slice";
    default:
      return "xMidYMid meet";
  }
}
function layerShape(layer, name, objectFit) {
  return {
    tag: "svg",
    attributes: {
      "data-layer": name,
      viewBox: `0 0 ${layer.width} ${layer.height}`,
      preserveAspectRatio: preserveAspectRatio(objectFit)
    },
    children: layer.primitives.flatMap(primitiveShapes)
  };
}
function primitiveShapes(primitive) {
  switch (primitive.kind) {
    case "points":
      return pointsShapes(primitive);
    case "polygon":
      return [polygonShape(primitive)];
    case "circle":
      return [circleShape(primitive)];
    case "text":
      return textShapes(primitive);
    default:
      return [];
  }
}
function colour(colour2) {
  if (colour2 == null) return "none";
  const channel = (value) => Math.round(value * 255);
  return `rgba(${channel(colour2.red)}, ${channel(colour2.green)}, ${channel(colour2.blue)}, ${colour2.alpha})`;
}
function pointsShapes({ type, points, outline_color, fill_color, thickness }) {
  const stroke = {
    stroke: colour(outline_color),
    "stroke-width": thickness,
    "stroke-linejoin": "round",
    "stroke-linecap": "round"
  };
  switch (type) {
    case "points":
      return points.map(([cx, cy]) => ({
        tag: "circle",
        attributes: { cx, cy, r: thickness / 2, fill: colour(outline_color) }
      }));
    case "line_strip":
      return [{ tag: "polyline", attributes: { points: pointList(points), fill: "none", ...stroke } }];
    case "line_loop":
      return [{ tag: "polygon", attributes: { points: pointList(points), fill: colour(fill_color), ...stroke } }];
    case "line_list":
      return [{ tag: "path", attributes: { d: segments(points), fill: "none", ...stroke } }];
    default:
      return [];
  }
}
function polygonShape({ rings, outline_color, fill_color, thickness }) {
  return {
    tag: "path",
    attributes: {
      d: rings.map((ring) => `M${ring.map(([x, y]) => `${x},${y}`).join(" L")} Z`).join(" "),
      "fill-rule": "evenodd",
      fill: colour(fill_color),
      stroke: colour(outline_color),
      "stroke-width": thickness,
      "stroke-linejoin": "round"
    }
  };
}
function circleShape({ position: [cx, cy], diameter, outline_color, fill_color, thickness }) {
  return {
    tag: "circle",
    attributes: {
      cx,
      cy,
      r: diameter / 2,
      fill: colour(fill_color),
      stroke: colour(outline_color),
      "stroke-width": thickness
    }
  };
}
function textShapes({ position: [x, y], text, font_size, text_color, background_color }) {
  const label = {
    tag: "text",
    attributes: { x, y, fill: colour(text_color), "font-size": font_size, "font-family": LABEL_FONT },
    text
  };
  if (background_color == null) return [label];
  const background = {
    tag: "rect",
    attributes: {
      x,
      y: y - font_size,
      width: text.length * font_size * LABEL_ADVANCE,
      height: font_size * (1 + LABEL_DESCENT),
      fill: colour(background_color)
    }
  };
  return [background, label];
}
function pointList(points) {
  return points.map(([x, y]) => `${x},${y}`).join(" ");
}
function segments(points) {
  const pairs = [];
  for (let i = 0; i + 1 < points.length; i += 2) {
    const [[x1, y1], [x2, y2]] = [points[i], points[i + 1]];
    pairs.push(`M${x1},${y1} L${x2},${y2}`);
  }
  return pairs.join(" ");
}

// src/playback.js
function lowerLatency(receiver) {
  if ("jitterBufferTarget" in receiver) receiver.jitterBufferTarget = 0;
  if ("playoutDelayHint" in receiver) receiver.playoutDelayHint = 0;
}
function framesPerSecond(previous, current) {
  if (previous === null || current.frames < previous.frames) return null;
  const seconds = (current.time - previous.time) / 1e3;
  if (seconds <= 0) return null;
  return (current.frames - previous.frames) / seconds;
}
function describePlayback(connectionState, fps) {
  if (connectionState !== "connected" || fps === null) return connectionState;
  return `${connectionState} \xB7 ${fps.toFixed(1)} fps`;
}

// src/player.js
function createPlayer(video, { iceServers = [], send, PeerConnection = globalThis.RTCPeerConnection }) {
  const pc = new PeerConnection({ iceServers });
  pc.ontrack = ({ track }) => {
    if (video.srcObject) {
      video.srcObject.addTrack(track);
    } else {
      video.srcObject = new MediaStream([track]);
    }
  };
  pc.onicecandidate = ({ candidate }) => send({ type: "ice_candidate", data: candidate });
  return {
    pc,
    async receive({ type, data }) {
      switch (type) {
        case "sdp_offer": {
          await pc.setRemoteDescription(data);
          const answer = await pc.createAnswer();
          await pc.setLocalDescription(answer);
          send({ type: "sdp_answer", data: answer });
          break;
        }
        case "ice_candidate":
          await pc.addIceCandidate(data);
          break;
      }
    },
    close() {
      pc.close();
    }
  };
}

// src/main.js
function init(ctx, view) {
  ctx.importCSS("main.css");
  if (view.error) {
    const error = element("div", "bb-cameras error");
    error.textContent = view.error;
    ctx.root.replaceChildren(error);
    return;
  }
  const root = element("div", "bb-cameras");
  const empty = element("p", "empty");
  const grid = element("div", "camera-grid");
  ctx.root.replaceChildren(root);
  const cards = /* @__PURE__ */ new Map();
  let iceServers = view.ice_servers;
  let hiddenLayers = /* @__PURE__ */ new Set();
  function render({ cameras, message, ice_servers }) {
    iceServers = ice_servers;
    if (cameras.length === 0) {
      empty.textContent = message;
      root.replaceChildren(empty);
    } else if (grid.parentNode !== root) {
      root.replaceChildren(grid);
    }
    const names = new Set(cameras.map(({ name }) => name));
    for (const [name, card] of cards) {
      if (!names.has(name)) {
        card.destroy();
        cards.delete(name);
      }
    }
    cameras.forEach((camera, index) => {
      let card = cards.get(camera.name);
      if (card == null) {
        card = createCard(camera.name);
        cards.set(camera.name, card);
      }
      card.update(camera);
      const current = grid.children[index] ?? null;
      if (current !== card.element) grid.insertBefore(card.element, current);
    });
  }
  function createCard(name) {
    const card = element("div", "camera");
    const header = element("div", "camera-header");
    const label = element("span", "camera-label");
    const status = element("span", "camera-status");
    const view2 = element("div", "camera-view");
    const placeholder = element("p", "camera-placeholder");
    const layers = element("div", "camera-layers");
    const footer = element("div", "camera-footer");
    const stream = element("span", "camera-stream");
    const description = document.createTextNode("");
    const playback = element("span", "camera-playback");
    const toggle = element("button", "camera-toggle");
    card.dataset.camera = name;
    toggle.type = "button";
    toggle.addEventListener("click", () => ctx.pushEvent("toggle_preview", { camera: name }));
    layers.addEventListener("click", ({ target }) => {
      const layerToggle = target.closest("[data-role=annotation-toggle]");
      if (layerToggle == null) return;
      hiddenLayers = toggleHidden(hiddenLayers, layerToggle.dataset.layer);
      preview?.draw();
    });
    header.append(label, status);
    stream.append(description, playback);
    footer.append(stream, toggle);
    card.append(header, view2, layers, footer);
    let preview = null;
    return {
      element: card,
      preview(session) {
        return preview?.session === session ? preview : null;
      },
      update(camera) {
        card.dataset.status = camera.status;
        label.textContent = camera.label;
        status.className = `camera-status ${camera.status}`;
        status.textContent = camera.status_text;
        description.textContent = camera.stream;
        toggle.hidden = camera.toggle == null;
        toggle.textContent = camera.toggle ?? "";
        if (preview?.session !== camera.session) {
          preview?.destroy();
          preview = camera.session == null ? null : createPreview(name, camera.session, { playback, layers });
        }
        if (preview) {
          if (preview.stage.parentNode !== view2) view2.replaceChildren(preview.stage);
        } else {
          placeholder.textContent = camera.placeholder;
          view2.replaceChildren(placeholder);
          layers.replaceChildren();
          playback.textContent = "";
        }
      },
      destroy() {
        preview?.destroy();
        card.remove();
      }
    };
  }
  function createPreview(name, session, { playback, layers }) {
    const stage = element("div", "camera-stage");
    const video = element("video", "camera-video");
    const overlay = element("div", "camera-overlay");
    video.muted = true;
    video.autoplay = true;
    video.playsInline = true;
    video.disablePictureInPicture = true;
    stage.append(video, overlay);
    const player = createPlayer(video, {
      iceServers,
      send: (message) => ctx.pushEvent("signal", { ...message, camera: name, session })
    });
    player.pc.addEventListener("track", ({ receiver }) => lowerLatency(receiver));
    player.pc.addEventListener("connectionstatechange", showPlayback);
    let fps = null;
    let presented = null;
    let frameCallback = null;
    let previous = null;
    let shownLayers = /* @__PURE__ */ new Map();
    if ("requestVideoFrameCallback" in video) {
      const onFrame = (_now, metadata) => {
        presented = metadata.presentedFrames;
        frameCallback = video.requestVideoFrameCallback(onFrame);
      };
      frameCallback = video.requestVideoFrameCallback(onFrame);
    }
    const meter = setInterval(() => {
      const frames = presented ?? video.getVideoPlaybackQuality?.().totalVideoFrames;
      if (frames == null) return;
      const current = { frames, time: performance.now() };
      fps = framesPerSecond(previous, current);
      previous = current;
      showPlayback();
    }, 1e3);
    const expiry = expiryTimer(() => draw());
    function showPlayback() {
      playback.textContent = describePlayback(player.pc.connectionState, fps);
    }
    function draw() {
      shownLayers = expireLayers(shownLayers, performance.now());
      expiry.schedule(shownLayers);
      const objectFit = getComputedStyle(video).objectFit;
      overlay.replaceChildren(
        ...overlayShapes(shownLayers, hiddenLayers, objectFit).map((shape) => buildShape(shape, SVG_NS))
      );
      layers.replaceChildren(...toggleShapes(shownLayers, hiddenLayers).map((shape) => buildShape(shape, HTML_NS)));
    }
    showPlayback();
    layers.replaceChildren();
    return {
      session,
      stage,
      draw,
      annotate(layer) {
        shownLayers = applyLayer(shownLayers, layer, performance.now());
        draw();
      },
      receive(message) {
        player.receive(message);
      },
      destroy() {
        expiry.cancel();
        clearInterval(meter);
        if (frameCallback != null) video.cancelVideoFrameCallback(frameCallback);
        player.close();
        stage.remove();
      }
    };
  }
  function previewFor(camera, session) {
    return cards.get(camera)?.preview(session) ?? null;
  }
  render(view);
  ctx.handleEvent("view", render);
  ctx.handleEvent("signal", ({ camera, session, message }) => previewFor(camera, session)?.receive(message));
  ctx.handleEvent("annotation", ({ camera, session, ...layer }) => previewFor(camera, session)?.annotate(layer));
}
function element(tag, className) {
  const node = document.createElement(tag);
  node.className = className;
  return node;
}
function buildShape({ tag, attributes, children = [], text }, namespace) {
  const node = document.createElementNS(namespace, tag);
  for (const [name, value] of Object.entries(attributes)) node.setAttribute(name, value);
  if (text != null) node.textContent = text;
  node.append(...children.map((child) => buildShape(child, namespace)));
  return node;
}
export {
  init
};
