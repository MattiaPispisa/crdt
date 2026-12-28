import { evictDurableObject, runInDurableObject } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { beforeEach, describe, expect, it } from "vitest";
import { Peer } from "./peer";

let room: string;
let rooms = 0;

beforeEach(() => {
  rooms += 1;
  room = `room-${rooms}`;
});

const stub = () => env.ROOM.get(env.ROOM.idFromName(room));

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
  const stored = (seq: number, logged: number[]) =>
    runInDurableObject(stub(), (_, state) =>
      state.storage.put({
        meta: { seq, snapChunks: 1 },
        "snap:0": "stored",
        ...Object.fromEntries(
          logged.map((n) => [`log:${String(n).padStart(10, "0")}`, `c${n}`]),
        ),
      }),
    );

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
