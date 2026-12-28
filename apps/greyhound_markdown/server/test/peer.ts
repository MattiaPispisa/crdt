import { exports } from "cloudflare:workers";
import { MessageType } from "../src/protocol";

export type Json = Record<string, unknown>;

const WAIT_MS = 2_000;

/** The client side of one connection to a room. */
export class Peer {
  private readonly inbox: Json[] = [];
  private wake: (() => void) | null = null;

  private constructor(
    private readonly room: string,
    private readonly socket: WebSocket,
  ) {
    socket.addEventListener("message", (event) => {
      this.inbox.push(JSON.parse(event.data as string) as Json);
      this.wake?.();
    });
    socket.accept();
  }

  /** Connects and says hello. `welcome` is the answer of the room. */
  static async joined(room: string) {
    const response = await exports.default.fetch(
      `http://relay.test/room/${room}`,
      { headers: { Upgrade: "websocket" } },
    );
    if (!response.webSocket) throw new Error(`HTTP ${response.status}`);
    const peer = new Peer(room, response.webSocket);
    peer.send(MessageType.relayHello, { author: "author" });
    await peer.next(MessageType.awarenessState);
    const welcome = await peer.next(MessageType.relayWelcome);
    return { peer, welcome };
  }

  /** Sends a binary frame, as the Dart client does. */
  private send(type: number, fields: Json = {}) {
    const message = { type, documentId: this.room, ...fields };
    this.socket.send(new TextEncoder().encode(JSON.stringify(message)));
  }

  /** Pushes `changes` and returns the ack. */
  push(changes: string[]) {
    this.send(MessageType.relayPush, { changes });
    return this.next(MessageType.relayAck);
  }

  /** The room sends no answer to an upload: read its effect with `state`. */
  upload(snapshot: string, upToSeq: number) {
    this.send(MessageType.relaySnapshotUpload, { snapshot, upToSeq });
  }

  /** The stored state of the room, as a welcome. */
  state() {
    this.send(MessageType.relayStateRequest);
    return this.next(MessageType.relayWelcome);
  }

  /** The next message, which must be of `type`. */
  private async next(type: number): Promise<Json> {
    const deadline = performance.now() + WAIT_MS;
    while (this.inbox.length === 0) {
      const left = deadline - performance.now();
      if (left <= 0) throw new Error(`Timed out waiting for type ${type}`);
      await new Promise<void>((resolve) => {
        const timer = setTimeout(resolve, left);
        this.wake = () => {
          clearTimeout(timer);
          resolve();
        };
      });
    }
    const message = this.inbox.shift()!;
    if (message.type !== type) throw new Error(JSON.stringify(message));
    return message;
  }
}
