// SPDX-FileCopyrightText: 2026 James Harton
//
// SPDX-License-Identifier: Apache-2.0

/**
 * The browser half of `BB.Kino.Camera`.
 *
 * The server decides everything about what this client sees — which cameras
 * there are, which of them it is watching and under which session, what each
 * placeholder says — and sends it whole as a `view`. This renders it, and
 * keeps one player per watched camera:
 *
 *   - a camera whose session changes gets a new <video> and a new peer
 *     connection, and the old ones are closed;
 *   - `signal` events carry the camera's half of the WebRTC signalling, and
 *     the player's replies go back as `signal` events tagged with the camera
 *     and session they belong to, so the server can drop one from a stream
 *     that has already ended;
 *   - `annotation` events are layers drawn over the video, as in
 *     `bb_liveview`, with a toggle under it for each one that is up.
 *
 * Everything is reconciled rather than re-rendered, so refreshing the camera
 * list never interrupts a picture that is playing.
 */

import {
  HTML_NS,
  SVG_NS,
  applyLayer,
  expireLayers,
  expiryTimer,
  overlayShapes,
  toggleHidden,
  toggleShapes,
} from "./annotations.js";

import { describePlayback, framesPerSecond, lowerLatency } from "./playback.js";
import { createPlayer } from "./player.js";

export function init(ctx, view) {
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

  const cards = new Map();
  let iceServers = view.ice_servers;

  // Shared by every preview in this widget, and kept across the previews a
  // re-watch replaces, so a hidden layer stays hidden until the notebook is
  // closed. Layers are keyed by their full path, which already names the
  // camera.
  let hiddenLayers = new Set();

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

      // Moved only when out of place: a <video> taken out of the document
      // and put back is fine, but there is no reason to do it every render.
      const current = grid.children[index] ?? null;
      if (current !== card.element) grid.insertBefore(card.element, current);
    });
  }

  function createCard(name) {
    const card = element("div", "camera");
    const header = element("div", "camera-header");
    const label = element("span", "camera-label");
    const status = element("span", "camera-status");
    const view = element("div", "camera-view");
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
    card.append(header, view, layers, footer);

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
          if (preview.stage.parentNode !== view) view.replaceChildren(preview.stage);
        } else {
          placeholder.textContent = camera.placeholder;
          view.replaceChildren(placeholder);
          layers.replaceChildren();
          playback.textContent = "";
        }
      },

      destroy() {
        preview?.destroy();
        card.remove();
      },
    };
  }

  function createPreview(name, session, { playback, layers }) {
    const stage = element("div", "camera-stage");
    const video = element("video", "camera-video");
    const overlay = element("div", "camera-overlay");

    // Autoplay without a user gesture needs the property set, not only the
    // attribute.
    video.muted = true;
    video.autoplay = true;
    video.playsInline = true;
    video.disablePictureInPicture = true;
    stage.append(video, overlay);

    const player = createPlayer(video, {
      iceServers,
      send: (message) => ctx.pushEvent("signal", { ...message, camera: name, session }),
    });

    player.pc.addEventListener("track", ({ receiver }) => lowerLatency(receiver));
    player.pc.addEventListener("connectionstatechange", showPlayback);

    let fps = null;
    let presented = null;
    let frameCallback = null;
    let previous = null;
    let shownLayers = new Map();

    // Frames presented, from requestVideoFrameCallback where the browser has
    // it, otherwise from the playback quality counters.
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
    }, 1000);

    const expiry = expiryTimer(() => draw());

    function showPlayback() {
      playback.textContent = describePlayback(player.pc.connectionState, fps);
    }

    // Redrawn whole on every change: a layer is replaced whole by each
    // message anyway, and there are only ever a handful of them.
    function draw() {
      shownLayers = expireLayers(shownLayers, performance.now());
      expiry.schedule(shownLayers);

      const objectFit = getComputedStyle(video).objectFit;
      overlay.replaceChildren(
        ...overlayShapes(shownLayers, hiddenLayers, objectFit).map((shape) => buildShape(shape, SVG_NS)),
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
      },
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
