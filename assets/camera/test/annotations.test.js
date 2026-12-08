// SPDX-FileCopyrightText: 2026 James Harton
//
// SPDX-License-Identifier: Apache-2.0

import assert from "node:assert/strict";
import { afterEach, beforeEach, describe, mock, test } from "node:test";

import {
  applyLayer,
  colour,
  expireLayers,
  expiryTimer,
  layerShape,
  nextExpiry,
  overlayShapes,
  preserveAspectRatio,
  primitiveShapes,
  toggleHidden,
  toggleShapes,
} from "../src/annotations.js";

const RED = { red: 1, green: 0, blue: 0, alpha: 1 };
const CIRCLE = { kind: "circle", position: [10, 20], diameter: 8, fill_color: RED, outline_color: null, thickness: 1 };

function message(layer, { ttl = 1000, primitives = [CIRCLE] } = {}) {
  return { layer, label: layer.split("/").at(-1), width: 320, height: 240, ttl, primitives };
}

describe("applyLayer", () => {
  test("adds a layer that expires its ttl after now", () => {
    const layers = applyLayer(new Map(), message("eye/markers", { ttl: 250 }), 1000);

    assert.deepEqual(layers.get("eye/markers"), {
      label: "markers",
      width: 320,
      height: 240,
      primitives: [CIRCLE],
      expiresAt: 1250,
    });
  });

  test("replaces a layer whole", () => {
    const moved = { ...CIRCLE, position: [30, 40] };
    let layers = applyLayer(new Map(), message("eye/markers"), 0);
    layers = applyLayer(layers, message("eye/markers", { primitives: [moved] }), 10);

    assert.deepEqual(layers.get("eye/markers").primitives, [moved]);
    assert.equal(layers.get("eye/markers").expiresAt, 1010);
  });

  test("leaves other layers alone", () => {
    let layers = applyLayer(new Map(), message("eye/markers"), 0);
    layers = applyLayer(layers, message("eye/faces"), 0);

    assert.deepEqual([...layers.keys()], ["eye/markers", "eye/faces"]);
  });

  test("clears a layer with no primitives", () => {
    let layers = applyLayer(new Map(), message("eye/markers"), 0);
    layers = applyLayer(layers, message("eye/markers", { primitives: [] }), 0);

    assert.equal(layers.has("eye/markers"), false);
  });

  test("clears a layer with no time left", () => {
    let layers = applyLayer(new Map(), message("eye/markers"), 0);
    layers = applyLayer(layers, message("eye/markers", { ttl: 0 }), 0);

    assert.equal(layers.has("eye/markers"), false);
  });

  test("keeps a layer with a null ttl forever", () => {
    const layers = applyLayer(new Map(), message("eye/markers", { ttl: null }), 0);

    assert.equal(layers.get("eye/markers").expiresAt, Infinity);
  });

  test("doesn't change the layers it was given", () => {
    const layers = new Map();
    applyLayer(layers, message("eye/markers"), 0);

    assert.equal(layers.size, 0);
  });
});

describe("expireLayers", () => {
  test("drops the layers whose time has come, and keeps the rest", () => {
    let layers = applyLayer(new Map(), message("eye/soon", { ttl: 100 }), 0);
    layers = applyLayer(layers, message("eye/later", { ttl: 500 }), 0);
    layers = applyLayer(layers, message("eye/never", { ttl: null }), 0);

    assert.deepEqual([...expireLayers(layers, 100).keys()], ["eye/later", "eye/never"]);
    assert.deepEqual([...expireLayers(layers, 499).keys()], ["eye/later", "eye/never"]);
    assert.deepEqual([...expireLayers(layers, 500).keys()], ["eye/never"]);
  });
});

describe("nextExpiry", () => {
  test("is the earliest expiry of any layer", () => {
    let layers = applyLayer(new Map(), message("eye/later", { ttl: 500 }), 0);
    layers = applyLayer(layers, message("eye/soon", { ttl: 100 }), 0);

    assert.equal(nextExpiry(layers), 100);
  });

  test("is Infinity when nothing expires", () => {
    assert.equal(nextExpiry(new Map()), Infinity);
    assert.equal(nextExpiry(applyLayer(new Map(), message("eye/never", { ttl: null }), 0)), Infinity);
  });
});

describe("expiryTimer", () => {
  let now;
  const clock = { now: () => now };

  beforeEach(() => {
    now = 0;
    mock.timers.enable({ apis: ["setTimeout"] });
  });

  afterEach(() => mock.timers.reset());

  function advance(milliseconds) {
    now += milliseconds;
    mock.timers.tick(milliseconds);
  }

  test("fires when the earliest layer expires, and not before", () => {
    const onExpire = mock.fn();
    let layers = applyLayer(new Map(), message("eye/later", { ttl: 500 }), now);
    layers = applyLayer(layers, message("eye/soon", { ttl: 100 }), now);

    expiryTimer(onExpire, clock).schedule(layers);

    advance(99);
    assert.equal(onExpire.mock.callCount(), 0);
    advance(1);
    assert.equal(onExpire.mock.callCount(), 1);
  });

  test("counts from the clock's time when it is scheduled", () => {
    const onExpire = mock.fn();
    const layers = applyLayer(new Map(), message("eye/markers", { ttl: 100 }), now);
    now = 60;

    expiryTimer(onExpire, clock).schedule(layers);

    advance(39);
    assert.equal(onExpire.mock.callCount(), 0);
    advance(1);
    assert.equal(onExpire.mock.callCount(), 1);
  });

  test("replaces the timer it had when scheduled again", () => {
    const onExpire = mock.fn();
    const timer = expiryTimer(onExpire, clock);

    timer.schedule(applyLayer(new Map(), message("eye/markers", { ttl: 100 }), now));
    timer.schedule(applyLayer(new Map(), message("eye/markers", { ttl: 300 }), now));

    advance(100);
    assert.equal(onExpire.mock.callCount(), 0);
    advance(200);
    assert.equal(onExpire.mock.callCount(), 1);
  });

  test("sets no timer when nothing expires", () => {
    const onExpire = mock.fn();

    expiryTimer(onExpire, clock).schedule(applyLayer(new Map(), message("eye/never", { ttl: null }), now));
    mock.timers.runAll();

    assert.equal(onExpire.mock.callCount(), 0);
  });

  test("fires nothing once cancelled", () => {
    const onExpire = mock.fn();
    const timer = expiryTimer(onExpire, clock);

    timer.schedule(applyLayer(new Map(), message("eye/markers", { ttl: 100 }), now));
    timer.cancel();
    mock.timers.runAll();

    assert.equal(onExpire.mock.callCount(), 0);
  });
});

describe("preserveAspectRatio", () => {
  test("follows the video's object-fit", () => {
    assert.equal(preserveAspectRatio("contain"), "xMidYMid meet");
    assert.equal(preserveAspectRatio("cover"), "xMidYMid slice");
    assert.equal(preserveAspectRatio("fill"), "none");
  });

  test("treats anything else as contain, which is the video's default", () => {
    assert.equal(preserveAspectRatio("scale-down"), "xMidYMid meet");
    assert.equal(preserveAspectRatio(""), "xMidYMid meet");
  });
});

describe("layerShape", () => {
  test("is an svg sized to the frame, scaled the way the picture is", () => {
    const layers = applyLayer(new Map(), message("eye/markers"), 0);

    assert.deepEqual(layerShape(layers.get("eye/markers"), "eye/markers", "cover"), {
      tag: "svg",
      attributes: {
        "data-layer": "eye/markers",
        viewBox: "0 0 320 240",
        preserveAspectRatio: "xMidYMid slice",
      },
      children: [
        {
          tag: "circle",
          attributes: { cx: 10, cy: 20, r: 4, fill: "rgba(255, 0, 0, 1)", stroke: "none", "stroke-width": 1 },
        },
      ],
    });
  });
});

describe("primitiveShapes", () => {
  const stroke = {
    stroke: "rgba(255, 0, 0, 1)",
    "stroke-width": 2,
    "stroke-linejoin": "round",
    "stroke-linecap": "round",
  };

  function points(type, fill_color = null) {
    return {
      kind: "points",
      type,
      points: [
        [0, 0],
        [10, 0],
        [10, 10],
        [0, 10],
      ],
      outline_color: RED,
      fill_color,
      thickness: 2,
    };
  }

  test("draws points as dots the stroke's width", () => {
    assert.deepEqual(primitiveShapes(points("points")), [
      { tag: "circle", attributes: { cx: 0, cy: 0, r: 1, fill: "rgba(255, 0, 0, 1)" } },
      { tag: "circle", attributes: { cx: 10, cy: 0, r: 1, fill: "rgba(255, 0, 0, 1)" } },
      { tag: "circle", attributes: { cx: 10, cy: 10, r: 1, fill: "rgba(255, 0, 0, 1)" } },
      { tag: "circle", attributes: { cx: 0, cy: 10, r: 1, fill: "rgba(255, 0, 0, 1)" } },
    ]);
  });

  test("draws a line strip as an open polyline", () => {
    assert.deepEqual(primitiveShapes(points("line_strip")), [
      { tag: "polyline", attributes: { points: "0,0 10,0 10,10 0,10", fill: "none", ...stroke } },
    ]);
  });

  test("draws a line loop as a closed polygon, filled", () => {
    assert.deepEqual(primitiveShapes(points("line_loop", { red: 0, green: 0, blue: 1, alpha: 0.5 })), [
      { tag: "polygon", attributes: { points: "0,0 10,0 10,10 0,10", fill: "rgba(0, 0, 255, 0.5)", ...stroke } },
    ]);
  });

  test("draws a line list as separate segments, one per pair of points", () => {
    assert.deepEqual(primitiveShapes(points("line_list")), [
      { tag: "path", attributes: { d: "M0,0 L10,0 M10,10 L0,10", fill: "none", ...stroke } },
    ]);
  });

  test("leaves the odd point of a line list out", () => {
    const odd = { ...points("line_list"), points: [[0, 0], [10, 0], [5, 5]] };

    assert.equal(primitiveShapes(odd)[0].attributes.d, "M0,0 L10,0");
  });

  test("draws a polygon's rings as one path, filled even-odd so inner rings are holes", () => {
    const polygon = {
      kind: "polygon",
      rings: [
        [
          [0, 0],
          [10, 0],
          [10, 10],
        ],
        [
          [2, 1],
          [8, 1],
          [8, 7],
        ],
      ],
      outline_color: RED,
      fill_color: { red: 0, green: 0, blue: 1, alpha: 0.5 },
      thickness: 2,
    };

    assert.deepEqual(primitiveShapes(polygon), [
      {
        tag: "path",
        attributes: {
          d: "M0,0 L10,0 L10,10 Z M2,1 L8,1 L8,7 Z",
          "fill-rule": "evenodd",
          fill: "rgba(0, 0, 255, 0.5)",
          stroke: "rgba(255, 0, 0, 1)",
          "stroke-width": 2,
          "stroke-linejoin": "round",
        },
      },
    ]);
  });

  test("draws nothing for a points type it doesn't know", () => {
    assert.deepEqual(primitiveShapes(points("triangle_list")), []);
  });

  test("draws a circle by its centre and diameter", () => {
    const outlined = { ...CIRCLE, outline_color: RED, fill_color: null, thickness: 3 };

    assert.deepEqual(primitiveShapes(outlined), [
      {
        tag: "circle",
        attributes: { cx: 10, cy: 20, r: 4, fill: "none", stroke: "rgba(255, 0, 0, 1)", "stroke-width": 3 },
      },
    ]);
  });

  test("draws text from its baseline, in a monospace face", () => {
    const text = { kind: "text", position: [5, 30], text: "id 7", font_size: 10, text_color: RED, background_color: null };

    assert.deepEqual(primitiveShapes(text), [
      {
        tag: "text",
        attributes: {
          x: 5,
          y: 30,
          fill: "rgba(255, 0, 0, 1)",
          "font-size": 10,
          "font-family": "ui-monospace, SFMono-Regular, Menlo, monospace",
        },
        text: "id 7",
      },
    ]);
  });

  test("puts a background behind text, estimated at 0.6em a character", () => {
    const black = { red: 0, green: 0, blue: 0, alpha: 0.5 };
    const text = { kind: "text", position: [5, 30], text: "id 7", font_size: 10, text_color: RED, background_color: black };

    const [background, label] = primitiveShapes(text);

    assert.deepEqual(background, {
      tag: "rect",
      attributes: { x: 5, y: 20, width: 24, height: 12.5, fill: "rgba(0, 0, 0, 0.5)" },
    });
    assert.equal(label.tag, "text");
  });

  test("draws nothing for a kind it doesn't know", () => {
    assert.deepEqual(primitiveShapes({ kind: "arrow" }), []);
  });
});

describe("colour", () => {
  test("is an rgba() of 0-255 channels and the alpha as given", () => {
    assert.equal(colour({ red: 0.5, green: 0.25, blue: 1, alpha: 0.75 }), "rgba(128, 64, 255, 0.75)");
  });

  test("is none for no colour", () => {
    assert.equal(colour(null), "none");
    assert.equal(colour(undefined), "none");
  });
});

describe("overlayShapes", () => {
  test("draws every layer the viewer hasn't hidden", () => {
    let layers = applyLayer(new Map(), message("eye/markers"), 0);
    layers = applyLayer(layers, message("eye/faces"), 0);

    const shapes = overlayShapes(layers, new Set(["eye/faces"]), "contain");

    assert.deepEqual(
      shapes.map(({ attributes }) => attributes["data-layer"]),
      ["eye/markers"],
    );
  });
});

describe("toggles", () => {
  test("are a label and a pressed button per layer that is up", () => {
    let layers = applyLayer(new Map(), message("eye/markers"), 0);
    layers = applyLayer(layers, message("eye/faces"), 0);

    const [label, ...toggles] = toggleShapes(layers, new Set());

    assert.deepEqual(label, { tag: "span", attributes: { class: "bb-camera-layers-label" }, text: "Overlays" });
    assert.deepEqual(toggles, [
      {
        tag: "button",
        attributes: {
          type: "button",
          class: "bb-camera-layer-toggle",
          "data-role": "annotation-toggle",
          "data-layer": "eye/markers",
          "aria-pressed": "true",
        },
        text: "markers",
      },
      {
        tag: "button",
        attributes: {
          type: "button",
          class: "bb-camera-layer-toggle",
          "data-role": "annotation-toggle",
          "data-layer": "eye/faces",
          "aria-pressed": "true",
        },
        text: "faces",
      },
    ]);
  });

  test("show a hidden layer as not pressed", () => {
    const layers = applyLayer(new Map(), message("eye/markers"), 0);

    const [, toggle] = toggleShapes(layers, new Set(["eye/markers"]));

    assert.equal(toggle.attributes["aria-pressed"], "false");
  });

  test("go when their layer is cleared", () => {
    let layers = applyLayer(new Map(), message("eye/markers"), 0);
    layers = applyLayer(layers, message("eye/faces"), 0);
    layers = applyLayer(layers, message("eye/faces", { primitives: [] }), 0);

    const [, ...toggles] = toggleShapes(layers, new Set());

    assert.deepEqual(
      toggles.map(({ attributes }) => attributes["data-layer"]),
      ["eye/markers"],
    );
  });

  test("go when their layer expires", () => {
    let layers = applyLayer(new Map(), message("eye/markers", { ttl: 500 }), 0);
    layers = applyLayer(layers, message("eye/faces", { ttl: 100 }), 0);

    const [, ...toggles] = toggleShapes(expireLayers(layers, 100), new Set());

    assert.deepEqual(
      toggles.map(({ attributes }) => attributes["data-layer"]),
      ["eye/markers"],
    );
  });

  test("are nothing at all, label included, when no layer is up", () => {
    const layers = applyLayer(new Map(), message("eye/markers", { primitives: [] }), 0);

    assert.deepEqual(toggleShapes(layers, new Set()), []);
  });
});

describe("toggleHidden", () => {
  test("hides a shown layer, and shows it again", () => {
    const hidden = toggleHidden(new Set(), "eye/markers");

    assert.deepEqual([...hidden], ["eye/markers"]);
    assert.deepEqual([...toggleHidden(hidden, "eye/markers")], []);
  });

  test("doesn't change the set it was given", () => {
    const hidden = new Set();
    toggleHidden(hidden, "eye/markers");

    assert.equal(hidden.size, 0);
  });

  test("is remembered for a layer that clears and comes back", () => {
    const hidden = toggleHidden(new Set(), "eye/markers");
    let layers = applyLayer(new Map(), message("eye/markers"), 0);
    layers = applyLayer(layers, message("eye/markers", { primitives: [] }), 0);
    assert.deepEqual(toggleShapes(layers, hidden), []);

    layers = applyLayer(layers, message("eye/markers"), 0);

    const [, toggle] = toggleShapes(layers, hidden);
    assert.equal(toggle.attributes["aria-pressed"], "false");
    assert.deepEqual(overlayShapes(layers, hidden, "contain"), []);
  });
});
