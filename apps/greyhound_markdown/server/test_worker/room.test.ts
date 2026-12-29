import { evictDurableObject, runInDurableObject } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { MessageType } from "./messages";
import { Peer } from "./peer";

let room: string;
let rooms = 0;

beforeEach(() => {
  rooms += 1;
  room = `room-${rooms}`;
});

afterEach(() => {
  vi.restoreAllMocks();
});

const stub = () => env.ROOM.get(env.ROOM.idFromName(room));

/** Writes a room as the TypeScript Worker left it. */
const stored = (seq: number, logged: number[], chunks = ["stored"]) =>
  runInDurableObject(stub(), (_, state) =>
    state.storage.put({
      meta: { seq, snapChunks: chunks.length },
      ...Object.fromEntries(chunks.map((chunk, i) => [`snap:${i}`, chunk])),
      ...Object.fromEntries(
        logged.map((n) => [`log:${String(n).padStart(10, "0")}`, `c${n}`]),
      ),
    }),
  );

const changes = (from: number, to: number) =>
  Array.from({ length: to - from + 1 }, (_, i) => `c${from + i}`);

describe("join", () => {
  it("the first peer finds an empty room", async () => {
    const { welcome } = await Peer.joined(room);

    expect(welcome).toEqual({
      type: 21,
      documentId: room,
      protocolVersion: 1,
      sessionId: expect.any(String),
      snapshot: null,
      changes: [],
      seq: 0,
      logLength: 0,
      compact: false,
      acceptsFragments: true,
    });
  });

  it("a later peer receives the log and its last seq", async () => {
    const { peer: alice } = await Peer.joined(room);
    expect(await alice.push(changes(1, 2))).toMatchObject({ seq: 2 });

    const { welcome } = await Peer.joined(room);

    expect(welcome).toMatchObject({
      changes: changes(1, 2),
      seq: 2,
      logLength: 2,
    });
  });
});

describe("relay", () => {
  it("sends a change to the other peers, not back to its sender", async () => {
    const { peer: alice, welcome } = await Peer.joined(room);
    const { peer: bob } = await Peer.joined(room);
    await alice.next(MessageType.awarenessUpdate);

    await alice.push(["c1"]);

    expect(await bob.unread()).toEqual([
      {
        type: MessageType.relayChanges,
        documentId: room,
        changes: ["c1"],
        seq: 1,
        from: welcome.sessionId,
      },
    ]);
    expect(await alice.unread()).toEqual([]);
  });

  it("ignores a frame that comes before the hello", async () => {
    const stranger = await Peer.connect(room);
    const { peer } = await Peer.joined(room);

    stranger.send(MessageType.relayPush, { changes: ["c1"] });

    expect(await stranger.unread()).toEqual([]);
    expect(await peer.unread()).toEqual([]);
    expect(await peer.state()).toMatchObject({ changes: [], seq: 0 });
  });

  it("ignores a change for another document", async () => {
    const { peer: alice } = await Peer.joined(room);
    const { peer: bob } = await Peer.joined(room);
    await alice.next(MessageType.awarenessUpdate);

    alice.send(MessageType.relayPush, {
      documentId: "another",
      changes: ["c1"],
    });

    expect(await alice.unread()).toEqual([]);
    expect(await bob.unread()).toEqual([]);
    expect(await bob.state()).toMatchObject({ changes: [], seq: 0 });
  });
});

describe("presence", () => {
  it("reaches the peers, and leaves with its peer", async () => {
    const { peer: alice, welcome } = await Peer.joined(room);
    const { peer: bob, welcome: bobWelcome } = await Peer.joined(room);
    await alice.next(MessageType.awarenessUpdate);
    const id = welcome.sessionId as string;
    const state = { clientId: id, metadata: { name: "Ann" } };
    const other = bobWelcome.sessionId as string;
    const bobState = { clientId: other, metadata: {} };

    alice.send(MessageType.awarenessUpdate, { state });

    expect(await bob.next(MessageType.awarenessUpdate)).toMatchObject({
      state,
    });
    expect(await alice.unread()).toEqual([]);
    const { peer: carol, presence } = await Peer.joined(room);
    expect(presence).toMatchObject({
      awareness: { states: { [id]: state, [other]: bobState } },
    });
    await bob.next(MessageType.awarenessUpdate);

    alice.close();

    const left = await bob.next(MessageType.awarenessState);
    const states = (left.awareness as { states: object }).states;
    expect(Object.keys(states)).toHaveLength(2);
    expect(states).not.toHaveProperty(id);
    expect(states).toHaveProperty(other);
    await carol.next(MessageType.awarenessState);
  });
});

describe("snapshot upload", () => {
  it("replaces the log entries it covers", async () => {
    const { peer } = await Peer.joined(room);
    await peer.push(changes(1, 3));

    peer.upload("up-to-2", 2);

    expect(await peer.state()).toMatchObject({
      snapshot: "up-to-2",
      changes: ["c3"],
      seq: 3,
      logLength: 1,
    });
  });

  it("replaces a snapshot with the same end", async () => {
    const { peer } = await Peer.joined(room);
    await peer.push(changes(1, 2));

    peer.upload("first", 2);
    peer.upload("second", 2);

    expect(await peer.state()).toMatchObject({ snapshot: "second" });
  });

  it("is ignored when it is older than the stored one", async () => {
    const { peer } = await Peer.joined(room);
    await peer.push(changes(1, 5));
    peer.upload("up-to-4", 4);
    await peer.state();
    // The end of the stored snapshot must come from the storage.
    await evictDurableObject(stub());

    peer.upload("up-to-2", 2);

    expect(await peer.state()).toMatchObject({
      snapshot: "up-to-4",
      changes: ["c5"],
      seq: 5,
    });
  });

  it("is ignored when it ends after the last entry", async () => {
    const { peer } = await Peer.joined(room);
    await peer.push(changes(1, 2));

    peer.upload("up-to-3", 3);

    expect(await peer.state()).toMatchObject({
      snapshot: null,
      changes: changes(1, 2),
    });
    // The next good snapshot is accepted.
    peer.upload("up-to-2", 2);
    expect(await peer.state()).toMatchObject({
      snapshot: "up-to-2",
      changes: [],
    });
  });

  it.each([
    ["older than the stored one", 1],
    ["ending after the last entry", 500],
  ])(
    "when ignored (%s), keeps the wait before the next request",
    async (_, upToSeq) => {
      const { peer } = await Peer.joined(room);
      await peer.push(changes(1, 2));
      peer.upload("up-to-2", 2);
      // The room asks for a snapshot when the log is longer than 200.
      expect(await peer.push(changes(3, 203))).toMatchObject({
        compact: true,
      });

      peer.upload("ignored", upToSeq);

      expect(await peer.push(["c204"])).toMatchObject({
        logLength: 202,
        compact: false,
      });
    },
  );
});

describe("a room loaded from the storage", () => {
  it("sends a snapshot over 1 MiB to a client that takes no fragments", async () => {
    // Longer than the send limit of a host, and than one stored value.
    const chunks = Array.from({ length: 15 }, () => "a".repeat(100_000));
    await stored(1, [], chunks);

    const { welcome } = await Peer.joined(room);

    expect(welcome.snapshot).toHaveLength(1_500_000);
    expect(welcome.seq).toBe(1);
  });

  it("goes on working", async () => {
    await stored(3, [3]);

    const { peer, welcome } = await Peer.joined(room);
    expect(welcome).toMatchObject({
      snapshot: "stored",
      changes: ["c3"],
      seq: 3,
    });
    expect(await peer.push(["c4"])).toMatchObject({ seq: 4 });

    peer.upload("up-to-3", 3);

    expect(await peer.state()).toMatchObject({
      snapshot: "up-to-3",
      changes: ["c4"],
    });
  });

  it.each([
    ["with entries in the log", [9, 10]],
    ["with an empty log", []],
  ])("ignores an older snapshot, %s", async (_, logged) => {
    await stored(10, logged);
    const { peer } = await Peer.joined(room);

    peer.upload("up-to-5", 5);

    expect(await peer.state()).toMatchObject({
      snapshot: "stored",
      changes: logged.map((n) => `c${n}`),
      seq: 10,
    });
  });
});

describe("a room that hibernates", () => {
  const statesOf = (message: Record<string, unknown>) =>
    (message.awareness as { states: Record<string, unknown> }).states;

  const idOf = (joined: { welcome: Record<string, unknown> }) =>
    joined.welcome.sessionId as string;

  it("keeps its peers, their ids and their presence", async () => {
    const alice = await Peer.joined(room);
    const bob = await Peer.joined(room);
    await alice.peer.next(MessageType.awarenessUpdate);
    const state = { clientId: idOf(alice), metadata: { name: "Ann" } };
    alice.peer.send(MessageType.awarenessUpdate, { state });
    await bob.peer.next(MessageType.awarenessUpdate);

    await evictDurableObject(stub());
    expect(await alice.peer.push(["c1"])).toMatchObject({ seq: 1 });

    expect(await bob.peer.unread()).toEqual([
      {
        type: MessageType.relayChanges,
        documentId: room,
        changes: ["c1"],
        seq: 1,
        from: idOf(alice),
      },
    ]);
    expect(await alice.peer.unread()).toEqual([]);
    bob.peer.send(MessageType.awarenessQuery);
    expect(
      statesOf(await bob.peer.next(MessageType.awarenessState)),
    ).toEqual({
      [idOf(alice)]: state,
      [idOf(bob)]: { clientId: idOf(bob), metadata: {} },
    });
  });

  it("tells the others when the first event is a leave", async () => {
    const alice = await Peer.joined(room);
    const bob = await Peer.joined(room);
    const carol = await Peer.joined(room);
    await alice.peer.unread();
    await bob.peer.unread();

    await evictDurableObject(stub());
    alice.peer.close();

    for (const { peer } of [bob, carol]) {
      const left = await peer.next(MessageType.awarenessState);
      expect(Object.keys(statesOf(left)).sort()).toEqual(
        [idOf(bob), idOf(carol)].sort(),
      );
      expect(await peer.unread()).toEqual([]);
    }
  });

  it("goes on with a room stored by the TypeScript Worker", async () => {
    await stored(3, [3]);
    const { peer: alice } = await Peer.joined(room);
    const { peer: bob } = await Peer.joined(room);
    await alice.next(MessageType.awarenessUpdate);

    await evictDurableObject(stub());
    expect(await alice.push(["c4"])).toMatchObject({ seq: 4, logLength: 2 });
    await bob.next(MessageType.relayChanges);
    alice.upload("up-to-3", 3);

    expect(await alice.state()).toMatchObject({
      snapshot: "up-to-3",
      changes: ["c4"],
      seq: 4,
    });
  });
});

describe("the log", () => {
  it("tells a broken frame without its text", async () => {
    const error = vi.spyOn(console, "error");
    const { peer } = await Peer.joined(room);

    peer.sendText('{"type": hippopotamus');
    await peer.unread();

    expect(error.mock.calls).toEqual([["Relay error: data"]]);
  });
});
