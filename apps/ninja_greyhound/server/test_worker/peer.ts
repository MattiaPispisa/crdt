import { exports } from "cloudflare:workers";

export type Json = Record<string, unknown>;

export const ALICE = "11111111-1111-4111-8111-111111111111";
export const BOB = "22222222-2222-4222-8222-222222222222";
export const CAROL = "33333333-3333-4333-8333-333333333333";

export const peerIdOf = (n: number) =>
  `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;

const WAIT_MS = 2_000;

async function textOf(data: string | ArrayBuffer | Blob) {
  if (typeof data === "string") return data;
  if (data instanceof Blob) return data.text();
  return new TextDecoder().decode(data);
}

export interface ConnectOptions {
  ip?: string;
  origin?: string;
  /** Leaves the server's close frame unanswered until `close`. */
  answersClose?: boolean;
}

export function openRoom(path: string, options: ConnectOptions = {}) {
  const headers: Record<string, string> = { Upgrade: "websocket" };
  if (options.ip) headers["CF-Connecting-IP"] = options.ip;
  if (options.origin) headers["Origin"] = options.origin;
  return exports.default.fetch(`http://signaling.test${path}`, { headers });
}

/** The client side of one connection to a room. */
export class Peer {
  private readonly inbox: Json[] = [];
  private wake: (() => void) | null = null;
  private closed = false;

  private constructor(
    readonly room: string,
    private readonly socket: WebSocket,
    answersClose: boolean,
  ) {
    // Reading a `Blob` takes time: the chain keeps the order of the events.
    let read = Promise.resolve();
    socket.addEventListener("message", (event) => {
      read = read.then(async () => {
        this.inbox.push(JSON.parse(await textOf(event.data)) as Json);
        this.wake?.();
      });
    });
    socket.addEventListener("close", () => {
      read = read.then(() => {
        this.closed = true;
        this.wake?.();
      });
    });
    socket.accept({ allowHalfOpen: !answersClose });
  }

  static async connect(room: string, options: ConnectOptions = {}) {
    const response = await openRoom(`/room/${room}`, options);
    if (!response.webSocket) throw new Error(`HTTP ${response.status}`);
    return new Peer(room, response.webSocket, options.answersClose ?? true);
  }

  static async joined(
    room: string,
    peerId: string,
    token: string,
    options: ConnectOptions = {},
  ) {
    const peer = await Peer.connect(room, options);
    peer.join(peerId, token);
    const answer = await peer.next();
    if (answer.type !== 61) throw new Error(JSON.stringify(answer));
    return peer;
  }

  /** Sends a binary frame, as the Dart client does. */
  send(message: unknown) {
    this.socket.send(new TextEncoder().encode(JSON.stringify(message)));
  }

  sendRaw(frame: string | Uint8Array) {
    this.socket.send(frame);
  }

  join(peerId: string, token?: string, more: Json = {}) {
    this.send({
      type: 60,
      documentId: this.room,
      peerId,
      token,
      protocolVersion: 1,
      ...more,
    });
  }

  signal(to: string, payload: string, more: Json = {}) {
    this.send({ type: 64, documentId: this.room, to, payload, ...more });
  }

  close() {
    this.socket.close(1000);
  }

  async next(): Promise<Json> {
    await this.until(() => this.inbox.length > 0, "a message");
    return this.inbox.shift()!;
  }

  async untilClosed(): Promise<void> {
    await this.until(() => this.closed, "the close");
  }

  /** What arrived and nobody read. The frames of a socket are in order: a
   * pong comes after everything the server sent before it. */
  async unread(): Promise<Json[]> {
    this.send({ type: 5, documentId: this.room, timestamp: -1 });
    const messages: Json[] = [];
    for (;;) {
      const message = await this.next();
      if (message.type === 6 && message.originalTimestamp === -1) {
        return messages;
      }
      messages.push(message);
    }
  }

  private async until(ready: () => boolean, what: string) {
    const deadline = performance.now() + WAIT_MS;
    while (!ready()) {
      const left = deadline - performance.now();
      if (left <= 0) throw new Error(`Timed out waiting for ${what}`);
      await new Promise<void>((resolve) => {
        const timer = setTimeout(resolve, left);
        this.wake = () => {
          clearTimeout(timer);
          resolve();
        };
      });
    }
  }
}
