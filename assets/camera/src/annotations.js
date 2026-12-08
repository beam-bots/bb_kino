// SPDX-FileCopyrightText: 2026 James Harton
//
// SPDX-License-Identifier: Apache-2.0

/**
 * The parts of a camera's annotation overlay that don't need a browser: which
 * layers are up and when they expire, what SVG draws each one, and the
 * toggles that show and hide them.
 *
 * A layer arrives from the server as
 * `{layer, label, width, height, ttl, primitives}`. It replaces whatever that
 * layer held; with no primitives, or with no time left, it clears it. `ttl` is
 * in milliseconds and `null` for a layer that doesn't expire. It is counted
 * from when the browser hears it, because the server measured it from the
 * frame's capture time on a clock this page can't read.
 *
 * Shapes are described as `{tag, attributes, children, text}` rather than
 * built, so this module can be exercised without a DOM.
 */

export const HTML_NS = "http://www.w3.org/1999/xhtml";
export const SVG_NS = "http://www.w3.org/2000/svg";

// A label's background is sized from an estimate rather than measured:
// `getBBox()` would force a layout pass on every redraw. Monospaced, because
// most monospace faces advance close to 0.6em per character.
const LABEL_FONT = "ui-monospace, SFMono-Regular, Menlo, monospace";
const LABEL_ADVANCE = 0.6;
const LABEL_DESCENT = 0.25;

export function applyLayer(layers, { layer, label, width, height, ttl, primitives }, now) {
  const next = new Map(layers);

  if (primitives.length === 0 || (ttl !== null && ttl <= 0)) {
    next.delete(layer);
  } else {
    next.set(layer, { label, width, height, primitives, expiresAt: ttl === null ? Infinity : now + ttl });
  }

  return next;
}

export function expireLayers(layers, now) {
  return new Map([...layers].filter(([, { expiresAt }]) => expiresAt > now));
}

export function nextExpiry(layers) {
  return Math.min(Infinity, ...[...layers.values()].map(({ expiresAt }) => expiresAt));
}

// One timer for the whole overlay, always set for the layer due to expire
// first. `onExpire` is expected to expire layers and schedule again.
export function expiryTimer(onExpire, clock = globalThis.performance) {
  let timeout;

  return {
    schedule(layers) {
      clearTimeout(timeout);
      const at = nextExpiry(layers);
      timeout = at === Infinity ? undefined : setTimeout(onExpire, Math.max(0, at - clock.now()));
    },

    cancel() {
      clearTimeout(timeout);
    },
  };
}

// The viewer's choices are kept by layer path rather than on the toggles, so
// they outlive a layer that clears and comes back.
export function toggleHidden(hidden, layer) {
  const next = new Set(hidden);
  if (next.has(layer)) next.delete(layer);
  else next.add(layer);
  return next;
}

export function overlayShapes(layers, hidden, objectFit) {
  return [...layers]
    .filter(([name]) => !hidden.has(name))
    .map(([name, layer]) => layerShape(layer, name, objectFit));
}

// A toggle for each layer that is up, and nothing at all when none is.
export function toggleShapes(layers, hidden) {
  if (layers.size === 0) return [];

  const label = { tag: "span", attributes: { class: "bb-camera-layers-label" }, text: "Overlays" };

  const toggles = [...layers].map(([name, layer]) => ({
    tag: "button",
    attributes: {
      type: "button",
      class: "bb-camera-layer-toggle",
      "data-role": "annotation-toggle",
      "data-layer": name,
      "aria-pressed": String(!hidden.has(name)),
    },
    text: layer.label,
  }));

  return [label, ...toggles];
}

// Every layer is scaled the way the video's picture is, so it lines up with
// the picture rather than with the element box around it.
export function preserveAspectRatio(objectFit) {
  switch (objectFit) {
    case "fill":
      return "none";
    case "cover":
      return "xMidYMid slice";
    default:
      return "xMidYMid meet";
  }
}

export function layerShape(layer, name, objectFit) {
  return {
    tag: "svg",
    attributes: {
      "data-layer": name,
      viewBox: `0 0 ${layer.width} ${layer.height}`,
      preserveAspectRatio: preserveAspectRatio(objectFit),
    },
    children: layer.primitives.flatMap(primitiveShapes),
  };
}

export function primitiveShapes(primitive) {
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

export function colour(colour) {
  if (colour == null) return "none";
  const channel = (value) => Math.round(value * 255);
  return `rgba(${channel(colour.red)}, ${channel(colour.green)}, ${channel(colour.blue)}, ${colour.alpha})`;
}

function pointsShapes({ type, points, outline_color, fill_color, thickness }) {
  const stroke = {
    stroke: colour(outline_color),
    "stroke-width": thickness,
    "stroke-linejoin": "round",
    "stroke-linecap": "round",
  };

  switch (type) {
    case "points":
      return points.map(([cx, cy]) => ({
        tag: "circle",
        attributes: { cx, cy, r: thickness / 2, fill: colour(outline_color) },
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

// One path of closed rings, filled even-odd, so a ring inside another cuts a
// hole whichever way round either runs.
function polygonShape({ rings, outline_color, fill_color, thickness }) {
  return {
    tag: "path",
    attributes: {
      d: rings.map((ring) => `M${ring.map(([x, y]) => `${x},${y}`).join(" L")} Z`).join(" "),
      "fill-rule": "evenodd",
      fill: colour(fill_color),
      stroke: colour(outline_color),
      "stroke-width": thickness,
      "stroke-linejoin": "round",
    },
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
      "stroke-width": thickness,
    },
  };
}

// Foxglove places a label by its bottom-left corner, which is where SVG puts
// text's baseline start; the background reaches a little below the baseline
// to take in descenders.
function textShapes({ position: [x, y], text, font_size, text_color, background_color }) {
  const label = {
    tag: "text",
    attributes: { x, y, fill: colour(text_color), "font-size": font_size, "font-family": LABEL_FONT },
    text,
  };

  if (background_color == null) return [label];

  const background = {
    tag: "rect",
    attributes: {
      x,
      y: y - font_size,
      width: text.length * font_size * LABEL_ADVANCE,
      height: font_size * (1 + LABEL_DESCENT),
      fill: colour(background_color),
    },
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
