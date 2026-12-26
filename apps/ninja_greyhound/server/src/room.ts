import { DurableObject } from "cloudflare:workers";
import { Attempts } from "./attempts";
import {
  ClientMessage,
  decode,
  ErrorCode,
  FrameError,
  JoinMessage,
  MAX_PAYLOAD_LENGTH,
  MAX_PEERS,
  MessageType,
  PingMessage,
  PROTOCOL_VERSION,
  ServerMessage,
  SignalMessage,
} from "./protocol";

// The app pings every 60 s: two missed pings and a margin.
const SILENCE_LIMIT_MS = 150_000;

interface Membership {
  peerId: string;
  codeHash: ArrayBuffer;
}

// The state of the room is only here, because hibernation clears the memory.
// A `null` attachment marks a socket on its way out: after `close()` it can
// stay in `getWebSockets()` until its side answers.
interface Attachment {
  room: string;
  address: string;
  lastMessageAt: number;
  member: Membership | null;
}

interface Member extends Membership {
  ws: WebSocket;
}

export class RoomDO extends DurableObject {
  // Lost with hibernation, and that is fine: a join in progress keeps the room
  // awake, and the attempts are only a brake.
  private readonly joining = new WeakSet<WebSocket>();
  private readonly attempts = new Attempts();

  override async fetch(request: Request): Promise<Response> {
    const { 0: client, 1: server } = new WebSocketPair();
    this.ctx.acceptWebSocket(server);
    write(server, {
      room: new URL(request.url).pathname.slice("/room/".length),
      address: request.headers.get("CF-Connecting-IP") ?? "",
      lastMessageAt: Date.now(),
      member: null,
    });
    return new Response(null, { status: 101, webSocket: client });
  }

  override async webSocketMessage(
    ws: WebSocket,
    frame: string | ArrayBuffer,
  ): Promise<void> {
    const attachment = read(ws);
    if (!attachment) return;
    attachment.lastMessageAt = Date.now();
    write(ws, attachment);

    let message: ClientMessage | null;
    try {
      message = decode(frame);
    } catch (e) {
      if (!(e instanceof FrameError)) throw e;
      return reject(ws, "", e.code, e.message);
    }

    switch (message?.type) {
      case MessageType.join:
        return this.join(ws, attachment, message);
      case MessageType.signal:
        return this.forward(ws, attachment, message);
      case MessageType.ping:
        return pong(ws, message);
    }
  }

  override async webSocketClose(ws: WebSocket): Promise<void> {
    this.leave(ws);
    // The automatic close reply does not cover hibernatable sockets.
    close(ws);
  }

  override async webSocketError(ws: WebSocket): Promise<void> {
    this.leave(ws);
    close(ws);
  }

  private async join(
    ws: WebSocket,
    { room, address, member }: Attachment,
    message: JoinMessage,
  ): Promise<void> {
    const { documentId, peerId, token, protocolVersion } = message;

    if (member || this.joining.has(ws)) {
      return reject(
        ws,
        documentId,
        ErrorCode.invalidMessage,
        "This connection already joined a room.",
      );
    }
    if (protocolVersion !== PROTOCOL_VERSION) {
      return this.refuse(
        ws,
        documentId,
        ErrorCode.unsupportedProtocolVersion,
        `The client speaks protocol version ${protocolVersion}, ` +
          `this server speaks ${PROTOCOL_VERSION}.`,
      );
    }
    if (documentId !== room) {
      return this.refuse(
        ws,
        documentId,
        ErrorCode.joinRefused,
        "This address serves another room.",
      );
    }
    if (!token) {
      return this.refuse(
        ws,
        room,
        ErrorCode.joinRefused,
        "This room needs an access code.",
      );
    }

    this.joining.add(ws);
    let codeHash: ArrayBuffer;
    try {
      codeHash = await crypto.subtle.digest(
        "SHA-256",
        new TextEncoder().encode(token),
      );
    } finally {
      this.joining.delete(ws);
    }

    // The socket may have closed during the hash.
    const attachment = read(ws);
    if (
      !attachment ||
      attachment.member ||
      ws.readyState !== WebSocket.OPEN
    ) {
      return;
    }

    // No `await` from here to the write of the attachment: two first joins at
    // the same time would set two codes.
    const now = Date.now();
    this.dropSilent(now);

    if (this.attempts.isBlocked(address, now)) {
      return this.refuse(
        ws,
        room,
        ErrorCode.joinRefused,
        "Too many wrong access codes: try again in a minute.",
      );
    }

    const members = this.members();
    if (
      members.length > 0 &&
      !crypto.subtle.timingSafeEqual(members[0].codeHash, codeHash)
    ) {
      this.attempts.fail(address, now);
      return this.refuse(
        ws,
        room,
        ErrorCode.joinRefused,
        "The access code is not the one of this room.",
      );
    }

    const replaced = members.find((other) => other.peerId === peerId);
    if (!replaced && members.length >= MAX_PEERS) {
      return this.refuse(
        ws,
        room,
        ErrorCode.roomFull,
        `The room is full (${MAX_PEERS} peers).`,
      );
    }
    if (replaced) {
      this.refuse(
        replaced.ws,
        room,
        ErrorCode.peerReplaced,
        "A newer connection joined the room with this peer id.",
      );
    }

    const others = members.filter((other) => other !== replaced);
    write(ws, { ...attachment, member: { peerId, codeHash } });
    send(ws, {
      type: MessageType.joined,
      documentId: room,
      peers: others.map((other) => other.peerId),
      protocolVersion: PROTOCOL_VERSION,
    });
    for (const other of others) {
      send(other.ws, {
        type: MessageType.peerJoined,
        documentId: room,
        peerId,
      });
    }
  }

  private forward(
    ws: WebSocket,
    { room, member }: Attachment,
    { documentId, to, payload }: SignalMessage,
  ): void {
    if (!member || documentId !== room) {
      return reject(
        ws,
        documentId,
        ErrorCode.invalidMessage,
        "Join the room before sending to its peers.",
      );
    }
    if (payload.length > MAX_PAYLOAD_LENGTH) {
      return reject(
        ws,
        room,
        ErrorCode.messageTooLarge,
        `A signal payload is at most ${MAX_PAYLOAD_LENGTH} characters.`,
      );
    }
    const target = this.members().find((other) => other.peerId === to);
    if (!target) {
      return reject(
        ws,
        room,
        ErrorCode.peerNotFound,
        `Peer ${to} is not in the room.`,
      );
    }
    send(target.ws, {
      type: MessageType.signal,
      documentId: room,
      to,
      from: member.peerId,
      payload,
    });
  }

  private members(): Member[] {
    return this.ctx.getWebSockets().flatMap((ws) => {
      const member = read(ws)?.member;
      return member ? [{ ws, ...member }] : [];
    });
  }

  private dropSilent(now: number): void {
    for (const ws of this.ctx.getWebSockets()) {
      const attachment = read(ws);
      if (attachment && now - attachment.lastMessageAt > SILENCE_LIMIT_MS) {
        this.leave(ws);
        close(ws);
      }
    }
  }

  private refuse(
    ws: WebSocket,
    documentId: string,
    code: ErrorCode,
    reason: string,
  ): void {
    // The others must hear `peerLeft` before the `peerJoined` of a replacement:
    // a client drops the join of a peer it already has.
    this.leave(ws);
    reject(ws, documentId, code, reason);
    close(ws);
  }

  private leave(ws: WebSocket): void {
    const attachment = read(ws);
    ws.serializeAttachment(null);
    if (!attachment?.member) return;
    for (const other of this.members()) {
      send(other.ws, {
        type: MessageType.peerLeft,
        documentId: attachment.room,
        peerId: attachment.member.peerId,
      });
    }
  }
}

const read = (ws: WebSocket) => ws.deserializeAttachment() as Attachment | null;

const write = (ws: WebSocket, attachment: Attachment) =>
  ws.serializeAttachment(attachment);

function send(ws: WebSocket, message: ServerMessage): void {
  try {
    ws.send(JSON.stringify(message));
  } catch {
    // The socket is gone: its close event takes the peer out.
  }
}

function close(ws: WebSocket): void {
  try {
    ws.close(1000);
  } catch {
    // Already closed.
  }
}

function reject(
  ws: WebSocket,
  documentId: string,
  code: ErrorCode,
  message: string,
): void {
  send(ws, { type: MessageType.error, documentId, code, message });
}

function pong(ws: WebSocket, { documentId, timestamp }: PingMessage): void {
  send(ws, {
    type: MessageType.pong,
    documentId,
    originalTimestamp: timestamp,
    responseTimestamp: Date.now(),
  });
}
