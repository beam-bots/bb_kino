// SPDX-FileCopyrightText: 2026 James Harton
//
// SPDX-License-Identifier: Apache-2.0

/**
 * Plays one `BB.Camera.WebRTC` stream in a <video>.
 *
 * The server's `Membrane.WebRTC.Sink` makes the offer; this answers it and
 * trades ICE candidates. Messages from the sink are handed to `receive`, and
 * everything this side has to say goes to `send` — the widget carries both
 * over the Kino connection. Neither knows anything about Kino.
 *
 * No ICE servers by default: the browser reaches the robot directly. Pass the
 * same STUN and TURN servers given to `watch/4` when it can't.
 *
 * `PeerConnection` is only a parameter so the tests can stand in for the
 * browser's.
 */
export function createPlayer(video, { iceServers = [], send, PeerConnection = globalThis.RTCPeerConnection }) {
  const pc = new PeerConnection({ iceServers });

  // Attached when the first track arrives rather than as an empty stream up
  // front: the element autoplays, and replacing a stream it has started
  // loading aborts that load, which browsers report as an uncaught error.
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
    },
  };
}
