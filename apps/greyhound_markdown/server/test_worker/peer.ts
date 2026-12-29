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

  /** Connects without saying hello. */
  static async connect(room: string) {
    const response = await exports.default.fetch(
      `http://relay.test/room/${room}`,
      { headers: { Upgrade: "websocket" } },
    );
    if (!response.webSocket) throw new Error(`HTTP ${response.status}`);
    return new Peer(room, response.webSocket);
  }

  /** Connects and says hello. `welcome` and `presence` are the answers of the
   * room. */
  static async joined(room: string) {
    const peer = await Peer.connect(room);
    peer.send(MessageType.relayHello, { author: "author" });
    const presence = await peer.next(MessageType.awarenessState);
    const welcome = await peer.next(MessageType.relayWelcome);
    return { peer, welcome, presence };
  }

  /** Sends a binary frame, as the Dart client does. */
  send(type: number, fields: Json = {}) {
    const message = { type, documentId: this.room, ...fields };
    this.socket.send(new TextEncoder().encode(JSON.stringify(message)));
  }

  close() {
    this.socket.close(1000);
  }

  /** What arrived and nobody read. The frames of a socket are in order: a
   * pong comes after everything the room sent before it. */
  async unread(): Promise<Json[]> {
    this.send(MessageType.ping, { timestamp: -1 });
    const messages: Json[] = [];
    for (;;) {
      const message = await this.next();
      if (
        message.type === MessageType.pong &&
        message.originalTimestamp === -1
      ) {
        return messages;
      }
      messages.push(message);
    }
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

  /** The next message, which must be of `type` when given. */
  async next(type?: number): Promise<Json> {
    const deadline = performance.now() + WAIT_MS;
    while (this.inbox.length === 0) {
      const left = deadline - performance.now();
      if (left <= 0) throw new Error(`Timed out waiting for type ${type ?? "any"}`);
      await new Promise<void>((resolve) => {
        const timer = setTimeout(resolve, left);
        this.wake = () => {
          clearTimeout(timer);
          resolve();
        };
      });
    }
    const message = this.inbox.shift()!;
    if (type !== undefined && message.type !== type) {
      throw new Error(JSON.stringify(message));
    }
    return message;
  }
}
