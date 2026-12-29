import {
  evictDurableObject,
  runInDurableObject,
} from "cloudflare:test";
import { env } from "cloudflare:workers";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { ALICE, BOB, CAROL, Peer, peerIdOf } from "./peer";

const CODE = "code-1";
const OTHER_CODE = "code-2";

let room: string;
let rooms = 0;

beforeEach(() => {
  rooms += 1;
  room = `room-${rooms}`;
});

afterEach(() => {
  vi.restoreAllMocks();
});

const joined = (...peers: string[]) => ({
  type: 61,
  documentId: room,
  peers,
  protocolVersion: 1,
});
const peerJoined = (peerId: string) => ({ type: 62, documentId: room, peerId });
const peerLeft = (peerId: string) => ({ type: 63, documentId: room, peerId });
const error = (code: string, documentId = room) =>
  expect.objectContaining({ type: 7, documentId, code });

const stub = () => env.ROOM.get(env.ROOM.idFromName(room));

const serverSockets = () =>
  runInDurableObject(stub(), (_, state) =>
    state.getWebSockets().map((ws) => ws.deserializeAttachment() as unknown),
  );

const roomIsEmpty = () =>
  vi.waitFor(async () => expect(await serverSockets()).toEqual([]));

function advance(ms: number) {
  const now = Date.now() + ms;
  vi.spyOn(Date, "now").mockImplementation(() => now);
}

describe("join", () => {
  it("the first peer finds an empty room", async () => {
    const alice = await Peer.connect(room);
    alice.join(ALICE, CODE);
    expect(await alice.next()).toEqual(joined());
  });

  it("the right code meets the others", async () => {
    const alice = await Peer.joined(room, ALICE, CODE);
    const bob = await Peer.connect(room);
    bob.join(BOB, CODE);
    expect(await bob.next()).toEqual(joined(ALICE));
    expect(await alice.next()).toEqual(peerJoined(BOB));
  });

  it("a wrong code is refused, and nobody hears of it", async () => {
    const alice = await Peer.joined(room, ALICE, CODE);
    const bob = await Peer.connect(room);
    bob.join(BOB, OTHER_CODE);
    expect(await bob.next()).toEqual(error("JOIN_REFUSED"));
    await bob.untilClosed();
    expect(await alice.unread()).toEqual([]);
  });

  it.each([undefined, null, ""])("the token %j is refused", async (token) => {
    const alice = await Peer.connect(room);
    alice.join(ALICE, undefined, { token });
    expect(await alice.next()).toEqual(error("JOIN_REFUSED"));
    await alice.untilClosed();
  });

  it("of two first joins at once with two codes, one gets in", async () => {
    const alice = await Peer.connect(room);
    const bob = await Peer.connect(room);
    alice.join(ALICE, CODE);
    bob.join(BOB, OTHER_CODE);
    const answers = [await alice.next(), await bob.next()];
    expect(answers).toContainEqual(joined());
    expect(answers).toContainEqual(error("JOIN_REFUSED"));
  });

  it("an emptied room takes another code", async () => {
    const alice = await Peer.joined(room, ALICE, CODE);
    alice.close();
    // The room answers the close frame.
    await alice.untilClosed();
    await roomIsEmpty();
    const bob = await Peer.connect(room);
    bob.join(BOB, OTHER_CODE);
    expect(await bob.next()).toEqual(joined());
  });

  it("a full room refuses the ninth peer, not a replacement", async () => {
    for (let i = 0; i < 8; i += 1) {
      await Peer.joined(room, peerIdOf(i), CODE);
    }
    const ninth = await Peer.connect(room);
    ninth.join(ALICE, CODE);
    expect(await ninth.next()).toEqual(error("ROOM_FULL"));
    await ninth.untilClosed();

    const again = await Peer.connect(room);
    again.join(peerIdOf(0), CODE);
    expect(await again.next()).toMatchObject({ type: 61 });
  });

  it("the documentId must be the room of the path", async () => {
    const alice = await Peer.connect(room);
    alice.join(ALICE, CODE, { documentId: "elsewhere" });
    expect(await alice.next()).toEqual(error("JOIN_REFUSED", "elsewhere"));
    await alice.untilClosed();
  });

  it("another protocol version is refused, before the code", async () => {
    const alice = await Peer.connect(room);
    alice.join(ALICE, undefined, { protocolVersion: 2 });
    expect(await alice.next()).toEqual(error("UNSUPPORTED_PROTOCOL_VERSION"));
    await alice.untilClosed();
  });

  it("a join without a version speaks version 1", async () => {
    const alice = await Peer.connect(room);
    alice.join(ALICE, CODE, { protocolVersion: undefined });
    expect(await alice.next()).toEqual(joined());
  });

  it("a second join is answered, the first holds", async () => {
    const alice = await Peer.connect(room);
    alice.join(ALICE, CODE);
    // Sent before the first one is answered.
    alice.join(BOB, CODE);
    expect(await alice.next()).toEqual(joined());
    expect(await alice.next()).toEqual(error("INVALID_MESSAGE"));
    alice.join(BOB, CODE);
    expect(await alice.next()).toEqual(error("INVALID_MESSAGE"));
    expect(await alice.unread()).toEqual([]);
  });

  it("a socket closed right after its join does not stay", async () => {
    const carol = await Peer.joined(room, CAROL, CODE);
    const alice = await Peer.connect(room);
    alice.join(ALICE, CODE);
    alice.close();
    await alice.untilClosed();
    const bob = await Peer.connect(room);
    bob.join(BOB, CODE);
    expect(await bob.next()).toEqual(joined(CAROL));
    expect(await carol.unread()).toEqual([
      peerJoined(ALICE),
      peerLeft(ALICE),
      peerJoined(BOB),
    ]);
  });
});

describe("leave", () => {
  it("a peer that closes is announced once", async () => {
    const alice = await Peer.joined(room, ALICE, CODE);
    const bob = await Peer.joined(room, BOB, CODE);
    await alice.next();
    bob.close();
    expect(await alice.next()).toEqual(peerLeft(BOB));
    expect(await alice.unread()).toEqual([]);
  });

  it("a newer join replaces the peer id: left, then joined", async () => {
    const alice = await Peer.joined(room, ALICE, CODE);
    const old = await Peer.joined(room, BOB, CODE, { answersClose: false });
    await alice.next();

    const bob = await Peer.connect(room);
    bob.join(BOB, CODE);
    expect(await bob.next()).toEqual(joined(ALICE));
    expect(await old.next()).toEqual(error("PEER_REPLACED"));
    expect(await alice.next()).toEqual(peerLeft(BOB));
    expect(await alice.next()).toEqual(peerJoined(BOB));

    // The old socket is still in the room object until its side answers.
    await old.untilClosed();
    expect(await serverSockets()).toHaveLength(3);
    old.close();
    await vi.waitFor(async () =>
      expect(await serverSockets()).toHaveLength(2),
    );
    expect(await alice.unread()).toEqual([]);
    expect(await bob.unread()).toEqual([]);
  });

  it("a replacement needs the right code", async () => {
    const alice = await Peer.joined(room, ALICE, CODE);
    const thief = await Peer.connect(room);
    thief.join(ALICE, OTHER_CODE);
    expect(await thief.next()).toEqual(error("JOIN_REFUSED"));
    expect(await alice.unread()).toEqual([]);
  });

  it("a join drops the peers silent for more than 150 s", async () => {
    const alice = await Peer.joined(room, ALICE, CODE);
    const bob = await Peer.joined(room, BOB, CODE);
    await alice.next();
    advance(100_000);
    await alice.unread();
    advance(51_000);

    const carol = await Peer.connect(room);
    carol.join(CAROL, CODE);
    expect(await carol.next()).toEqual(joined(ALICE));
    expect(await alice.next()).toEqual(peerLeft(BOB));
    expect(await alice.next()).toEqual(peerJoined(CAROL));
    await bob.untilClosed();
    expect(await alice.unread()).toEqual([]);
  });

  it("dead peers do not keep their code", async () => {
    // It never answers the close: the dead socket stays in the object.
    await Peer.joined(room, ALICE, CODE, { answersClose: false });
    advance(150_001);
    const bob = await Peer.connect(room);
    bob.join(BOB, OTHER_CODE);
    expect(await bob.next()).toEqual(joined());
    const carol = await Peer.connect(room);
    carol.join(CAROL, OTHER_CODE);
    expect(await carol.next()).toEqual(joined(BOB));
  });
});

describe("signal", () => {
  it("goes to its target only, with the real sender", async () => {
    const alice = await Peer.joined(room, ALICE, CODE);
    const bob = await Peer.joined(room, BOB, CODE);
    const carol = await Peer.joined(room, CAROL, CODE);
    await alice.unread();
    await bob.unread();

    alice.signal(BOB, "offer", { from: CAROL });
    expect(await bob.next()).toEqual({
      type: 64,
      documentId: room,
      to: BOB,
      from: ALICE,
      payload: "offer",
    });
    expect(await alice.unread()).toEqual([]);
    expect(await carol.unread()).toEqual([]);
  });

  it("needs a join, the same room and a present target", async () => {
    const alice = await Peer.connect(room);
    alice.signal(BOB, "offer");
    expect(await alice.next()).toEqual(error("INVALID_MESSAGE"));
    alice.join(ALICE, CODE);
    await alice.next();
    alice.signal(ALICE, "offer", { documentId: "elsewhere" });
    expect(await alice.next()).toEqual(error("INVALID_MESSAGE", "elsewhere"));
    alice.signal(BOB, "offer");
    expect(await alice.next()).toEqual(error("PEER_NOT_FOUND"));
  });

  it("carries 64 Ki characters, not one more", async () => {
    const alice = await Peer.joined(room, ALICE, CODE);
    const bob = await Peer.joined(room, BOB, CODE);
    await alice.next();

    // The longest JSON form of a character: six bytes.
    const payload = "\u0001".repeat(64 * 1024);
    alice.signal(BOB, payload);
    expect((await bob.next()).payload).toBe(payload);

    alice.signal(BOB, `${payload}x`);
    expect(await alice.next()).toEqual(error("MESSAGE_TOO_LARGE"));
    alice.sendRaw("x".repeat(500_000));
    expect(await alice.next()).toEqual(error("INVALID_MESSAGE", ""));
    expect(await bob.unread()).toEqual([]);
  });
});

describe("ping", () => {
  it("is answered, also before a join", async () => {
    const alice = await Peer.connect(room);
    alice.send({ type: 5, documentId: room, timestamp: 42 });
    expect(await alice.next()).toEqual({
      type: 6,
      documentId: room,
      originalTimestamp: 42,
      responseTimestamp: expect.any(Number),
    });
  });
});

describe("hostile input", () => {
  const join = { type: 60, documentId: "x", peerId: ALICE, token: CODE };
  const signal = { type: 64, documentId: "x", to: BOB, payload: "" };

  it.each([
    "",
    "{",
    "null",
    "[]",
    "60",
    "{}",
    JSON.stringify({ type: "60" }),
    JSON.stringify({ type: 60.5 }),
    JSON.stringify({ type: 20 }),
    JSON.stringify({ type: 5, documentId: "x", timestamp: "now" }),
    JSON.stringify({ type: 5, documentId: {}, timestamp: 1 }),
    JSON.stringify({ ...join, documentId: 1 }),
    JSON.stringify({ ...join, peerId: "alice" }),
    JSON.stringify({ ...join, peerId: ALICE.repeat(2_000) }),
    JSON.stringify({ ...join, token: { length: 1 } }),
    JSON.stringify({ ...join, protocolVersion: "1" }),
    JSON.stringify({ ...signal, to: [BOB] }),
    JSON.stringify({ ...signal, payload: 1 }),
    JSON.stringify({ ...signal, from: "alice" }),
    "[".repeat(200_000),
    new Uint8Array([0xff, 0xfe]),
  ])("the frame %# is answered INVALID_MESSAGE", async (frame) => {
    const alice = await Peer.connect(room);
    alice.sendRaw(frame);
    expect(await alice.next()).toEqual(error("INVALID_MESSAGE", ""));
    alice.join(ALICE, CODE);
    expect(await alice.next()).toEqual(joined());
  });

  it("frames of a plugin and of the server side are ignored", async () => {
    const alice = await Peer.joined(room, ALICE, CODE);
    alice.send({ type: 100 });
    alice.send(peerLeft(ALICE));
    alice.send({ type: 7, documentId: room, code: "X", message: "" });
    expect(await alice.unread()).toEqual([]);
  });

  it("a very long token is a code like any other", async () => {
    const token = "k".repeat(100_000);
    await Peer.joined(room, ALICE, token);
    await Peer.joined(room, BOB, token);
    expect(JSON.stringify(await serverSockets())).not.toContain("kkk");
  });
});

describe("attempts", () => {
  const wrong = async (ip: string) => {
    const peer = await Peer.connect(room, { ip });
    peer.join(BOB, OTHER_CODE);
    expect(await peer.next()).toEqual(error("JOIN_REFUSED"));
  };

  it("ten wrong codes in a minute block the address", async () => {
    const start = Date.now();
    const clock = vi.spyOn(Date, "now").mockReturnValue(start);
    await Peer.joined(room, ALICE, CODE, { ip: "10.0.0.2" });
    // A right code does not count.
    await Peer.joined(room, CAROL, CODE, { ip: "10.0.0.1" });
    for (let i = 0; i < 9; i += 1) await wrong("10.0.0.1");
    const bob = await Peer.joined(room, BOB, CODE, { ip: "10.0.0.1" });
    bob.close();
    await wrong("10.0.0.1");

    const blocked = await Peer.connect(room, { ip: "10.0.0.1" });
    blocked.join(BOB, CODE);
    expect(await blocked.next()).toEqual(error("JOIN_REFUSED"));
    await blocked.untilClosed();
    await Peer.joined(room, peerIdOf(1), CODE, { ip: "10.0.0.3" });

    clock.mockReturnValue(start + 60_000);
    await Peer.joined(room, BOB, CODE, { ip: "10.0.0.1" });
  });
});

describe("hibernation", () => {
  it("the room comes back from the attachments, not the storage", async () => {
    const alice = await Peer.joined(room, ALICE, CODE);
    const bob = await Peer.joined(room, BOB, CODE);
    await alice.next();
    await evictDurableObject(stub());

    const carol = await Peer.connect(room);
    carol.join(CAROL, OTHER_CODE);
    expect(await carol.next()).toEqual(error("JOIN_REFUSED"));
    alice.signal(BOB, "offer");
    expect(await bob.next()).toMatchObject({ from: ALICE, payload: "offer" });
    bob.close();
    expect(await alice.next()).toEqual(peerLeft(BOB));

    const stored = await runInDurableObject(stub(), (_, state) =>
      state.storage.list(),
    );
    expect(stored.size).toBe(0);
  });
});

describe("after hibernation", () => {
  const stored = async () =>
    (await runInDurableObject(stub(), (_, state) => state.storage.list()))
      .size;

  it("a leave as the first event reaches the others", async () => {
    const alice = await Peer.joined(room, ALICE, CODE);
    const bob = await Peer.joined(room, BOB, CODE);
    await alice.next();
    expect(await stored()).toBe(0);
    await evictDurableObject(stub());

    bob.close();

    expect(await alice.next()).toEqual(peerLeft(BOB));
    expect(await alice.unread()).toEqual([]);
    expect(await stored()).toBe(0);
  });
});

describe("log", () => {
  const spies = () =>
    (["error", "log", "warn"] as const).map((level) =>
      vi.spyOn(console, level),
    );

  it("a broken frame writes nothing", async () => {
    const console = spies();
    const alice = await Peer.joined(room, ALICE, CODE);

    alice.sendRaw(`{"token": ${CODE}`);

    expect(await alice.next()).toEqual(error("INVALID_MESSAGE", ""));
    for (const spy of console) expect(spy).not.toHaveBeenCalled();
  });

  it("a room that cannot be restored writes nothing", async () => {
    const console = spies();
    const alice = await Peer.joined(room, ALICE, CODE);
    await runInDurableObject(stub(), (_, state) => {
      for (const ws of state.getWebSockets()) {
        ws.serializeAttachment(`{${CODE}`);
      }
    });
    await evictDurableObject(stub());

    alice.send({ type: 5, documentId: room, timestamp: 1 });

    await alice.untilClosed();
    for (const spy of console) expect(spy).not.toHaveBeenCalled();
  });
});
