// The signaling protocol of `crdt_lf_sync`, copied by hand. Keep in sync with,
// under packages/core/crdt_lf_sync/lib/src/:
//   peer/signaling/common/{message,protocol}.dart   (60-64, limits, errors)
//   peer/signaling/server/signaling_host.dart       (behaviour)
//   common/common/{message,protocol}.dart           (ping/pong/error, version)
//   common/server/client_session.dart               (refusals, unread frames)

export const PROTOCOL_VERSION = 1;
export const MAX_PEERS = 8;
// In UTF-16 units, as a Dart `String.length`.
export const MAX_PAYLOAD_LENGTH = 64 * 1024;

// JSON can spend six bytes on one character (`\u0001`).
const MAX_FRAME_LENGTH = 6 * MAX_PAYLOAD_LENGTH + 1024;

export const MessageType = {
  ping: 5,
  pong: 6,
  error: 7,
  join: 60,
  joined: 61,
  peerJoined: 62,
  peerLeft: 63,
  signal: 64,
} as const;

const FIRST_PLUGIN_TYPE = 100;

export const ErrorCode = {
  invalidMessage: "INVALID_MESSAGE",
  messageTooLarge: "MESSAGE_TOO_LARGE",
  unsupportedProtocolVersion: "UNSUPPORTED_PROTOCOL_VERSION",
  roomFull: "ROOM_FULL",
  joinRefused: "JOIN_REFUSED",
  peerReplaced: "PEER_REPLACED",
  peerNotFound: "PEER_NOT_FOUND",
} as const;

export type ErrorCode = (typeof ErrorCode)[keyof typeof ErrorCode];

export interface PingMessage {
  type: typeof MessageType.ping;
  documentId: string;
  timestamp: number;
}

export interface JoinMessage {
  type: typeof MessageType.join;
  documentId: string;
  peerId: string;
  token: string | null;
  protocolVersion: number;
}

export interface SignalMessage {
  type: typeof MessageType.signal;
  documentId: string;
  to: string;
  payload: string;
}

export type ClientMessage = PingMessage | JoinMessage | SignalMessage;

export type ServerMessage =
  | {
      type: typeof MessageType.pong;
      documentId: string;
      originalTimestamp: number;
      responseTimestamp: number;
    }
  | {
      type: typeof MessageType.error;
      documentId: string;
      code: ErrorCode;
      message: string;
    }
  | {
      type: typeof MessageType.joined;
      documentId: string;
      peers: string[];
      protocolVersion: number;
    }
  | {
      type: typeof MessageType.peerJoined | typeof MessageType.peerLeft;
      documentId: string;
      peerId: string;
    }
  | (SignalMessage & { from: string });

// Never put the content of a frame in the message: it may hold a token.
export class FrameError extends Error {
  constructor(
    readonly code: ErrorCode,
    message: string,
  ) {
    super(message);
  }
}

export function decode(frame: string | ArrayBuffer): ClientMessage | null {
  const length = typeof frame === "string" ? frame.length : frame.byteLength;
  if (length > MAX_FRAME_LENGTH) {
    throw new FrameError(
      ErrorCode.messageTooLarge,
      `A frame is at most ${MAX_FRAME_LENGTH} bytes.`,
    );
  }

  const json = parseObject(frame);
  const type = json.type;
  if (!isInteger(type)) throw unreadable();
  // The peer has a plugin this server lacks: an error on each of its frames
  // would only be noise.
  if (type >= FIRST_PLUGIN_TYPE) return null;

  switch (type) {
    case MessageType.ping:
      return {
        type,
        documentId: readString(json.documentId),
        timestamp: readInteger(json.timestamp),
      };
    case MessageType.join:
      return {
        type,
        documentId: readString(json.documentId),
        peerId: readPeerId(json.peerId),
        token: json.token == null ? null : readString(json.token),
        protocolVersion:
          json.protocolVersion == null ? 1 : readInteger(json.protocolVersion),
      };
    case MessageType.signal:
      if (json.from != null) readPeerId(json.from);
      return {
        type,
        documentId: readString(json.documentId),
        to: readPeerId(json.to),
        payload: readString(json.payload),
      };
    case MessageType.pong:
    case MessageType.error:
    case MessageType.joined:
    case MessageType.peerJoined:
    case MessageType.peerLeft:
      return null;
    default:
      throw unreadable();
  }
}

const PEER_ID =
  /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

const unreadable = () =>
  new FrameError(ErrorCode.invalidMessage, "This frame could not be read.");

function parseObject(frame: string | ArrayBuffer): Record<string, unknown> {
  let json: unknown;
  try {
    const text =
      typeof frame === "string"
        ? frame
        : new TextDecoder("utf-8", { fatal: true }).decode(frame);
    json = JSON.parse(text);
  } catch {
    throw unreadable();
  }
  if (typeof json !== "object" || json === null) throw unreadable();
  return json as Record<string, unknown>;
}

const isInteger = (value: unknown): value is number =>
  Number.isSafeInteger(value);

function readInteger(value: unknown): number {
  if (!isInteger(value)) throw unreadable();
  return value;
}

function readString(value: unknown): string {
  if (typeof value !== "string") throw unreadable();
  return value;
}

function readPeerId(value: unknown): string {
  const peerId = readString(value);
  if (!PEER_ID.test(peerId)) throw unreadable();
  return peerId;
}
