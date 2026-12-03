// SPDX-FileCopyrightText: 2026 James Harton
//
// SPDX-License-Identifier: Apache-2.0

import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { createPlayer } from "../src/player.js";

// Stands in for the browser's RTCPeerConnection, recording what the player
// asks of it.
class FakePeerConnection {
  constructor(configuration) {
    this.configuration = configuration;
    this.calls = [];
    this.closed = false;
  }

  async setRemoteDescription(description) {
    this.calls.push(["setRemoteDescription", description]);
  }

  async createAnswer() {
    return { type: "answer", sdp: "v=0 answer" };
  }

  async setLocalDescription(description) {
    this.calls.push(["setLocalDescription", description]);
  }

  async addIceCandidate(candidate) {
    this.calls.push(["addIceCandidate", candidate]);
  }

  close() {
    this.closed = true;
  }
}

function player(options = {}) {
  const sent = [];
  const video = {};
  const instance = createPlayer(video, {
    send: (message) => sent.push(message),
    PeerConnection: FakePeerConnection,
    ...options,
  });
  return { instance, sent, video };
}

describe("createPlayer", () => {
  test("uses no ICE servers unless given some", () => {
    assert.deepEqual(player().instance.pc.configuration, { iceServers: [] });

    const iceServers = [{ urls: "turn:turn.example.com", username: "u", credential: "c" }];
    assert.deepEqual(player({ iceServers }).instance.pc.configuration, { iceServers });
  });

  test("answers the camera's offer", async () => {
    const { instance, sent } = player();
    const offer = { type: "offer", sdp: "v=0 offer" };

    await instance.receive({ type: "sdp_offer", data: offer });

    assert.deepEqual(instance.pc.calls, [
      ["setRemoteDescription", offer],
      ["setLocalDescription", { type: "answer", sdp: "v=0 answer" }],
    ]);
    assert.deepEqual(sent, [{ type: "sdp_answer", data: { type: "answer", sdp: "v=0 answer" } }]);
  });

  test("adds the camera's candidates", async () => {
    const { instance, sent } = player();
    const candidate = { candidate: "candidate:1 1 UDP 1 192.0.2.1 5000 typ host", sdpMLineIndex: 0 };

    await instance.receive({ type: "ice_candidate", data: candidate });

    assert.deepEqual(instance.pc.calls, [["addIceCandidate", candidate]]);
    assert.deepEqual(sent, []);
  });

  test("sends its own candidates, including the end of gathering", () => {
    const { instance, sent } = player();
    const candidate = { candidate: "candidate:2 1 UDP 1 192.0.2.2 6000 typ host" };

    instance.pc.onicecandidate({ candidate });
    instance.pc.onicecandidate({ candidate: null });

    assert.deepEqual(sent, [
      { type: "ice_candidate", data: candidate },
      { type: "ice_candidate", data: null },
    ]);
  });

  test("ignores anything that isn't signalling", async () => {
    const { instance, sent } = player();

    await instance.receive({ type: "something_else", data: {} });

    assert.deepEqual(instance.pc.calls, []);
    assert.deepEqual(sent, []);
  });

  test("closing closes the peer connection", () => {
    const { instance } = player();
    instance.close();
    assert.equal(instance.pc.closed, true);
  });
});
