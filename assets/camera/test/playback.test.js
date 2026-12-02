// SPDX-FileCopyrightText: 2026 James Harton
//
// SPDX-License-Identifier: Apache-2.0

import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { describePlayback, framesPerSecond, lowerLatency } from "../src/playback.js";

describe("lowerLatency", () => {
  test("asks for the smallest jitter buffer through whichever knob the browser has", () => {
    const standard = { jitterBufferTarget: 500 };
    const chrome = { playoutDelayHint: 0.5 };

    lowerLatency(standard);
    lowerLatency(chrome);

    assert.deepEqual(standard, { jitterBufferTarget: 0 });
    assert.deepEqual(chrome, { playoutDelayHint: 0 });
  });

  test("adds no knob the browser doesn't have", () => {
    const receiver = {};
    lowerLatency(receiver);
    assert.deepEqual(receiver, {});
  });
});

describe("framesPerSecond", () => {
  test("is the frames shown between two samples, per second", () => {
    assert.equal(framesPerSecond({ frames: 10, time: 1000 }, { frames: 40, time: 2000 }), 30);
  });

  test("has no rate from a single sample", () => {
    assert.equal(framesPerSecond(null, { frames: 10, time: 1000 }), null);
  });

  test("has no rate when the counter went backwards, as it does for a new stream", () => {
    assert.equal(framesPerSecond({ frames: 400, time: 1000 }, { frames: 5, time: 2000 }), null);
  });

  test("has no rate when no time has passed", () => {
    assert.equal(framesPerSecond({ frames: 10, time: 1000 }, { frames: 12, time: 1000 }), null);
  });
});

describe("describePlayback", () => {
  test("shows the frame rate once connected and measured", () => {
    assert.equal(describePlayback("connected", 29.97), "connected · 30.0 fps");
  });

  test("shows only the connection state otherwise", () => {
    assert.equal(describePlayback("connecting", 12), "connecting");
    assert.equal(describePlayback("connected", null), "connected");
  });
});
